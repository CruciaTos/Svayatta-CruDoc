import 'dart:async';
import 'dart:convert';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:http/http.dart' as http;

import 'package:doctor_management_app/core/clinic/clinic_session.dart';
import 'package:doctor_management_app/core/services/local_env.dart';

/// A change Curo prepared (a booking or cancellation). Nothing happens until
/// the person presses Confirm; the server then makes it, without the AI.
class CuroAction {
  const CuroAction({
    required this.id,
    required this.kind,
    required this.summary,
  });

  factory CuroAction.fromJson(Map<String, dynamic> j) => CuroAction(
    id: j['id'] as String? ?? '',
    kind: j['kind'] as String? ?? '',
    summary: j['summary'] as String? ?? '',
  );

  final String id;

  /// "book" or "cancel".
  final String kind;

  /// What will happen, with real names (filled in by the server, never by
  /// the AI, which only ever sees ids).
  final String summary;
}

class CuroReply {
  const CuroReply({
    required this.conversationId,
    required this.reply,
    this.refused = false,
    this.actions = const [],
  });

  factory CuroReply.fromJson(Map<String, dynamic> j) => CuroReply(
    conversationId: j['conversation_id'] as String? ?? '',
    reply: j['reply'] as String? ?? '',
    refused: j['refused'] == true,
    actions: [
      for (final a in (j['actions'] as List?) ?? const [])
        if (a is Map<String, dynamic>) CuroAction.fromJson(a),
    ],
  );

  final String conversationId;
  final String reply;

  /// Curo declined: the question wasn't about CruDoc.
  final bool refused;
  final List<CuroAction> actions;
}

class CuroException implements Exception {
  const CuroException(this.status, this.message);
  final int status;
  final String message;

  @override
  String toString() => message;
}

/// Talks to Curo AI (voice-receptionist/app/curo) as the signed-in person.
///
/// Every request carries their Firebase ID token and clinic; the server
/// checks both and reads clinic data as them, so Curo can never show or
/// change more than they could in the app. The server address comes from
/// `--dart-define=CURO_API_URL=…` or `CURO_API_URL` in `.env.local`.
class CuroClient {
  CuroClient({
    http.Client? httpClient,
    String? baseUrl,
    Future<String?> Function()? idToken,
    String? Function()? clinicId,
  }) : _http = httpClient ?? http.Client(),
       baseUrl = (baseUrl ?? resolveBaseUrl()).replaceAll(RegExp(r'/+$'), ''),
       _idToken = idToken ?? _firebaseToken,
       _clinicId = clinicId ?? _currentClinic;

  static const _defined = String.fromEnvironment('CURO_API_URL');
  static const _timeout = Duration(seconds: 60);

  static String resolveBaseUrl() =>
      _defined.isNotEmpty ? _defined : LocalEnv.read('CURO_API_URL');

  final http.Client _http;
  final String baseUrl;
  final Future<String?> Function() _idToken;
  final String? Function() _clinicId;

  bool get configured => baseUrl.isNotEmpty;

  static Future<String?> _firebaseToken() async =>
      FirebaseAuth.instance.currentUser?.getIdToken();

  /// The clinic the person works in: their own uid for a solo practice.
  static String? _currentClinic() {
    final tenant = ClinicSession.instance.tenantId;
    if (tenant != null && tenant.isNotEmpty) return tenant;
    return FirebaseAuth.instance.currentUser?.uid;
  }

  Future<CuroReply> send({String? conversationId, required String message}) async {
    final j = await _request('POST', '/api/curo/chat', {
      'clinic_id': _clinic,
      'conversation_id': ?conversationId,
      'message': message,
    });
    return CuroReply.fromJson(j!);
  }

  Future<CuroReply> confirm({
    required String conversationId,
    required String actionId,
  }) async {
    final j = await _request('POST', '/api/curo/actions/$actionId/confirm', {
      'clinic_id': _clinic,
      'conversation_id': conversationId,
    });
    return CuroReply.fromJson(j!);
  }

  Future<void> dismiss({
    required String conversationId,
    required String actionId,
  }) => _request('POST', '/api/curo/actions/$actionId/dismiss', {
    'clinic_id': _clinic,
    'conversation_id': conversationId,
  });

  /// Ends the conversation on the server, so it forgets it.
  Future<void> forget(String conversationId) => _request(
    'DELETE',
    '/api/curo/conversations/$conversationId?clinic_id=${Uri.encodeQueryComponent(_clinic)}',
    null,
  );

  String get _clinic {
    final id = _clinicId();
    if (id == null || id.isEmpty) {
      throw const CuroException(401, 'Sign in again to use Curo.');
    }
    return id;
  }

  Future<Map<String, dynamic>?> _request(
    String method,
    String path,
    Map<String, dynamic>? body,
  ) async {
    if (!configured) {
      throw const CuroException(
        503,
        "Curo isn't connected yet: its server address (CURO_API_URL) is not set.",
      );
    }
    final token = await _idToken();
    if (token == null) throw const CuroException(401, 'Sign in again to use Curo.');
    final request = http.Request(method, Uri.parse('$baseUrl$path'))
      ..headers['Authorization'] = 'Bearer $token'
      ..headers['Content-Type'] = 'application/json';
    if (body != null) request.body = jsonEncode(body);

    final http.Response res;
    try {
      res = await http.Response.fromStream(
        await _http.send(request).timeout(_timeout),
      );
    } on TimeoutException {
      throw const CuroException(504, 'Curo is taking too long. Try again.');
    } catch (_) {
      throw const CuroException(503, "Couldn't reach Curo. Check the connection.");
    }
    if (res.statusCode == 204) return null;
    Map<String, dynamic>? json;
    try {
      final decoded = jsonDecode(utf8.decode(res.bodyBytes));
      if (decoded is Map<String, dynamic>) json = decoded;
    } catch (_) {}
    if (res.statusCode >= 200 && res.statusCode < 300 && json != null) {
      return json;
    }
    final detail = json?['detail'];
    throw CuroException(
      res.statusCode,
      detail is String && detail.isNotEmpty
          ? detail
          : 'Curo ran into a problem (${res.statusCode}). Try again.',
    );
  }
}
