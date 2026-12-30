// The one place the app talks to CruDoc's own AI server (X-rays and 3D
// scans). It is off until the app is built with its address:
//
//   --dart-define=XRAY_AI_URL=https://…
//
// Without the address the app uses Gemini for X-rays, as before. To build an
// app in which no AI reads X-rays, ceph films or 3D scans at all:
//
//   --dart-define=XRAY_AI=off
//
// Contract (signed in with the Firebase token, except status):
//   GET  /v1/status    -> {findings, ceph, parts}: null, or {model, …}
//   POST /v1/findings  {image, modality}  -> {model, findings: [...]}
//   POST /v1/ceph      {image, landmarks} -> {model, landmarks: [...]}
//   POST /v1/parts     gzip int16 voxels, X-Geometry header -> 202 {job}
//   GET  /v1/parts/<job>         -> {state, parts: [{id, name, group, file}],
//                                     missing: [name]}
//   GET  /v1/parts/<job>/<file>  -> STL
//   DELETE /v1/parts/<job>
// `image` is a base64 PNG with names already covered. Boxes and points are
// fractions of the picture. No patient detail is ever sent.

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;

import 'package:doctor_management_app/core/services/api_gateway.dart';

/// Why nothing was sent, or nothing came of it, in words for the dentist.
class XrayNotSent implements Exception {
  const XrayNotSent(this.message);
  final String message;
  @override
  String toString() => message;
}

/// The AI server refused, or could not be used. [status] is its HTTP answer;
/// 0 when it could not be reached, -1 when its address is not safe.
class XrayAiException implements XrayNotSent {
  const XrayAiException(this.status, {this.task = '', this.code = ''});
  final int status;
  final String task; // 'findings', 'ceph' or 'parts'
  final String code; // the server's "error"

  @override
  String get message => switch (status) {
    -1 => "The AI's address is not secure, so nothing was sent.",
    0 => "Couldn't reach the AI. Check the internet and try again.",
    401 => 'Sign in again to use the AI.',
    408 =>
      'The internet here is too slow to send this '
          "${task == 'parts' ? 'scan' : 'picture'}.",
    413 => 'This is too large for the AI.',
    422 when code == 'modality' =>
      'The X-ray AI reads full-mouth X-rays (OPG) only for now.',
    422 when code == 'tilted' => 'This scan is tilted too far for the AI.',
    429 || 503 => 'The AI is busy. Try again in a minute.',
    504 => 'The AI took too long. Try again.',
    501 => switch (task) {
      'ceph' => 'Ceph auto-place is not ready yet.',
      'parts' => 'The 3D scan AI is not ready yet.',
      _ => 'The X-ray AI is not ready yet.',
    },
    _ => 'The AI had a problem. Try again.',
  };

  @override
  String toString() => message;
}

/// One model the server has loaded.
class XrayAiModel {
  const XrayAiModel(
    this.name, {
    this.modalities = const [],
    this.kinds = const [],
    this.unproven = false,
  });

  final String name;
  final List<String> modalities;

  /// The finding kinds the server looks for; empty when it does not say.
  final List<String> kinds;

  /// Not yet shown to be right often enough; say so where its answers show.
  final bool unproven;

  static XrayAiModel? fromJson(Object? j) => j is Map && j['model'] is String
      ? XrayAiModel(
          j['model'] as String,
          modalities: [
            if (j['modalities'] case final List m) ...m.whereType<String>(),
          ],
          kinds: [if (j['kinds'] case final List k) ...k.whereType<String>()],
          unproven: j['unproven'] == true,
        )
      : null;
}

/// What the server can do right now; null means that part is not ready.
class XrayAiStatus {
  const XrayAiStatus({
    this.findings,
    this.ceph,
    this.parts,
    this.findingsOff = false,
  });

  final XrayAiModel? findings;
  final XrayAiModel? ceph;
  final XrayAiModel? parts;

  /// The server answered that it reads no X-rays; false when it did not say.
  final bool findingsOff;

  /// The finding kinds the X-ray model looks for; empty when not said.
  List<String> get kinds => findings?.kinds ?? const [];
}

/// Null when the app has no AI server of its own. Asked again each time a
/// screen that shows it is opened.
final xrayAiStatusProvider = FutureProvider.autoDispose<XrayAiStatus?>((
  ref,
) async {
  if (!XrayAiServer.enabled) return null;
  final server = XrayAiServer();
  try {
    return await server.status();
  } finally {
    server.close();
  }
});

class XrayAiServer {
  XrayAiServer({String? url, http.Client? client, this.token})
    : _url = url ?? address,
      _http = client ?? http.Client();

  static const address = String.fromEnvironment('XRAY_AI_URL');

  /// This build has no X-ray AI of any kind, ours or Google's.
  static const off = String.fromEnvironment('XRAY_AI') == 'off';
  static bool get enabled => !off && address.isNotEmpty;

  final String _url;
  final http.Client _http;

  /// Who is asking; the signed-in user's token when left out.
  final Future<String> Function()? token;

  static const _maxJson = 4 * 1024 * 1024;

  /// Drops the connections, including one still in use.
  void close() => _http.close();

  /// The address of [path]. Only https, or this computer itself: the sign-in
  /// token must never travel in the clear.
  Uri _uri(String path) {
    final u = Uri.tryParse('${_url.replaceFirst(RegExp(r'/+$'), '')}/v1/$path');
    final local = const {'127.0.0.1', 'localhost', '::1'}.contains(u?.host);
    if (u == null || !(u.scheme == 'https' || u.scheme == 'http' && local)) {
      throw const XrayAiException(-1);
    }
    return u;
  }

  /// One request. Gives the answer's stream only when the status is 2xx.
  Future<http.StreamedResponse> _ask(
    String method,
    String path, {
    String task = 'parts',
    Stream<List<int>>? body,
    int length = 0,
    Map<String, String> headers = const {},
    Duration timeout = const Duration(seconds: 60),
    bool signIn = true,
  }) async {
    final request = _Request(method, _uri(path), body ?? const Stream.empty())
      // A redirect could take the token somewhere else.
      ..followRedirects = false
      ..contentLength = length
      ..headers.addAll(headers);
    if (signIn) {
      final String id;
      try {
        id = await (token ?? ApiGateway.idToken)();
      } on Exception {
        throw XrayAiException(401, task: task);
      }
      request.headers['Authorization'] = 'Bearer $id';
    }
    final http.StreamedResponse reply;
    try {
      reply = await _http.send(request).timeout(timeout);
    } on XrayNotSent {
      rethrow;
    } on TimeoutException {
      // Ten minutes and the scan is still leaving: the line is too slow.
      // A picture is small: there it is the AI that is slow.
      throw XrayAiException(
        method != 'POST'
            ? 0
            : task == 'parts'
            ? 408
            : 504,
        task: task,
      );
    } on Exception {
      throw XrayAiException(0, task: task);
    }
    if (reply.statusCode >= 200 && reply.statusCode < 300) return reply;
    var code = '';
    try {
      final j = jsonDecode(await _text(reply, task));
      if (j is Map) code = '${j['error'] ?? ''}';
    } on Object {
      // The status alone says enough.
    }
    throw XrayAiException(reply.statusCode, task: task, code: code);
  }

  Future<String> _text(http.StreamedResponse reply, String task) async {
    final out = BytesBuilder(copy: false);
    try {
      await for (final chunk in reply.stream.timeout(
        const Duration(seconds: 60),
      )) {
        out.add(chunk);
        if (out.length > _maxJson) throw const FormatException('Too long.');
      }
    } on FormatException {
      rethrow;
    } on Exception {
      throw XrayAiException(0, task: task);
    }
    return utf8.decode(out.takeBytes(), allowMalformed: true);
  }

  /// What is ready. Never throws: a server that can't say has nothing ready.
  Future<XrayAiStatus> status({
    Duration timeout = const Duration(seconds: 4),
  }) async {
    try {
      final reply = await _ask(
        'GET',
        'status',
        signIn: false,
        timeout: timeout,
      );
      final j = jsonDecode(await _text(reply, '').timeout(timeout)) as Map;
      return XrayAiStatus(
        findings: XrayAiModel.fromJson(j['findings']),
        ceph: XrayAiModel.fromJson(j['ceph']),
        parts: XrayAiModel.fromJson(j['parts']),
        findingsOff: j.containsKey('findings') && j['findings'] == null,
      );
    } on Object {
      return const XrayAiStatus();
    }
  }

  /// Sends [png] to [task] and gives the model's name and the answer as
  /// JSON text.
  Future<(String model, String answer)> send(
    String task,
    Uint8List png,
    Map<String, Object?> options,
  ) async {
    final bytes = utf8.encode(
      jsonEncode({...options, 'image': base64Encode(png)}),
    );
    final reply = await _ask(
      'POST',
      task,
      task: task,
      body: Stream.value(bytes),
      length: bytes.length,
      headers: {'Content-Type': 'application/json'},
      // Without a graphics card the server can need two minutes.
      timeout: const Duration(minutes: 3),
    );
    final text = await _text(reply, task);
    final body = jsonDecode(text);
    if (body is! Map) throw const FormatException('Not an answer.');
    return ('${body['model'] ?? ''}', text);
  }

  /// Sends the gzipped voxels in [gzipped] and gives the job's id. [onSent]
  /// gets 0..1 of the file as it leaves; [check] may throw to stop.
  Future<String> startParts(
    File gzipped,
    Map<String, Object?> geometry, {
    void Function(double sent)? onSent,
    void Function()? check,
  }) async {
    final length = await gzipped.length();
    var sent = 0;
    final reply = await _ask(
      'POST',
      'parts',
      body: gzipped.openRead().map((chunk) {
        check?.call();
        sent += chunk.length;
        onSent?.call(sent / length);
        return chunk;
      }),
      length: length,
      headers: {
        'Content-Type': 'application/octet-stream',
        'Content-Encoding': 'gzip',
        'X-Geometry': jsonEncode(geometry),
      },
      timeout: const Duration(minutes: 10),
    );
    final j = jsonDecode(await _text(reply, 'parts'));
    final job = j is Map ? j['job'] : null;
    if (job is! String || !_jobId.hasMatch(job)) {
      throw const FormatException('No job.');
    }
    return job;
  }

  static final _jobId = RegExp(r'^[A-Za-z0-9_-]{1,80}$');

  /// Where the job is, and its parts and the names of those not found, as the
  /// server wrote them (not checked).
  Future<(String state, Object? parts, Object? missing)> partsJob(
    String job,
  ) async {
    final reply = await _ask(
      'GET',
      'parts/$job',
      timeout: const Duration(seconds: 30),
    );
    final j = jsonDecode(await _text(reply, 'parts'));
    if (j is! Map) throw const FormatException('Not an answer.');
    return ('${j['state'] ?? ''}', j['parts'], j['missing']);
  }

  /// Writes one part to [to], no more than [maxBytes]. The caller has checked
  /// that [file] is a safe name.
  Future<int> partFile(
    String job,
    String file,
    File to, {
    required int maxBytes,
    void Function()? check,
  }) async {
    final reply = await _ask('GET', 'parts/$job/$file');
    if ((reply.contentLength ?? 0) > maxBytes) {
      throw const XrayAiException(413, task: 'parts');
    }
    var length = 0;
    final sink = to.openWrite();
    try {
      await for (final chunk in reply.stream.timeout(
        const Duration(seconds: 60),
      )) {
        check?.call();
        length += chunk.length;
        if (length > maxBytes) {
          throw const XrayAiException(413, task: 'parts');
        }
        sink.add(chunk);
        await sink.flush();
      }
    } on XrayNotSent {
      rethrow;
    } on http.ClientException {
      throw const XrayAiException(0, task: 'parts');
    } on HttpException {
      throw const XrayAiException(0, task: 'parts');
    } on TimeoutException {
      throw const XrayAiException(0, task: 'parts');
    } finally {
      await sink.close();
    }
    return length;
  }

  Future<void> deleteParts(String job) async {
    final reply = await _ask(
      'DELETE',
      'parts/$job',
      timeout: const Duration(seconds: 15),
    );
    await reply.stream.drain<void>();
  }
}

/// A request whose body is read only as fast as it can be sent.
class _Request extends http.BaseRequest {
  _Request(super.method, super.url, this._body);

  final Stream<List<int>> _body;

  @override
  http.ByteStream finalize() {
    super.finalize();
    return http.ByteStream(_body);
  }
}
