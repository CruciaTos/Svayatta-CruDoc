import 'dart:async';
import 'dart:convert';

import 'package:firebase_app_check/firebase_app_check.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import 'package:doctor_management_app/core/clinic/clinic_session.dart';

/// Error returned by the CruDoc API gateway (`{error, message, retryable}`).
class GatewayException implements Exception {
  const GatewayException(
    this.code,
    this.message,
    this.retryable, {
    this.statusCode,
  });

  final String code;
  final String message;
  final bool retryable;
  final int? statusCode;

  bool get isUnauthenticated => code == 'unauthenticated';
  bool get isForbidden => code == 'forbidden';
  bool get isDisabled => code == 'disabled';
  bool get isQuota => code == 'rate_limited';
  bool get isTimeout => code == 'timeout';

  @override
  String toString() => 'GatewayException($code: $message)';
}

/// HTTP client for the CruDoc API gateway.
///
/// Active only when `--dart-define=API_GATEWAY_URL=...` is set at build time
/// ([enabled] is true); when empty, callers keep their direct vendor paths.
class GatewayClient {
  GatewayClient({http.Client? client}) : _client = client;
  GatewayClient._() : _client = null;

  static final GatewayClient instance = GatewayClient._();

  final http.Client? _client;

  static const Duration _defaultTimeout = Duration(seconds: 60);

  /// Base URL configured at build time (`--dart-define=API_GATEWAY_URL=...`).
  String get baseUrl => const String.fromEnvironment('API_GATEWAY_URL');

  /// True only when [baseUrl] was supplied at compile time.
  bool get enabled => baseUrl.isNotEmpty;

  Uri _uri(String route) {
    final base = baseUrl.endsWith('/')
        ? baseUrl.substring(0, baseUrl.length - 1)
        : baseUrl;
    final path = route.startsWith('/') ? route : '/$route';
    return Uri.parse('$base$path');
  }

  String? _resolveClinicId(String? clinicId) {
    final explicit = clinicId?.trim();
    if (explicit != null && explicit.isNotEmpty) return explicit;
    try {
      final tid = ClinicSession.instance.tenantId?.trim();
      if (tid != null && tid.isNotEmpty) return tid;
    } catch (_) {}
    return null;
  }

  Future<Map<String, String>> _headers({
    String? clinicId,
    String? contentType,
    String? accept,
  }) async {
    String? token;
    try {
      token = await FirebaseAuth.instance.currentUser?.getIdToken();
    } catch (_) {}
    final resolvedClinicId = _resolveClinicId(clinicId);
    String? appCheckToken;
    if (kIsWeb ||
        (defaultTargetPlatform != TargetPlatform.windows &&
            defaultTargetPlatform != TargetPlatform.linux)) {
      try {
        final raw = await FirebaseAppCheck.instance.getToken();
        if (raw != null && raw.isNotEmpty) {
          appCheckToken = raw;
        }
      } catch (_) {}
    }
    return {
      'Content-Type': ?contentType,
      'Accept': ?accept,
      'Authorization': ?(token == null ? null : 'Bearer $token'),
      'X-Clinic-Id': ?resolvedClinicId,
      'X-Firebase-AppCheck': ?appCheckToken,
    };
  }

  Future<Map<String, dynamic>> postJson(
    String route,
    Map<String, dynamic> body, {
    String? clinicId,
    Duration? timeout,
  }) async {
    final headers = await _headers(
      clinicId: clinicId,
      contentType: 'application/json',
    );
    final client = _client ?? http.Client();
    final http.Response res;
    try {
      res = await client
          .post(_uri(route), headers: headers, body: jsonEncode(body))
          .timeout(timeout ?? _defaultTimeout);
    } finally {
      if (_client == null) client.close();
    }
    return _decodeJsonMap(res.statusCode, res.bodyBytes);
  }

  Stream<Map<String, dynamic>> postSse(
    String route,
    Map<String, dynamic> body, {
    String? clinicId,
    Duration? timeout,
  }) async* {
    final headers = await _headers(
      clinicId: clinicId,
      contentType: 'application/json',
      accept: 'text/event-stream',
    );
    final req = http.Request('POST', _uri(route))
      ..headers.addAll(headers)
      ..body = jsonEncode(body);

    final client = _client ?? http.Client();
    try {
      final streamed = await client
          .send(req)
          .timeout(timeout ?? const Duration(seconds: 120));
      if (streamed.statusCode >= 400) {
        final bytes = await streamed.stream.toBytes();
        throw _errorFromResponse(streamed.statusCode, bytes);
      }

      final lines = utf8.decoder
          .bind(streamed.stream)
          .transform(const LineSplitter());
      await for (final line in lines) {
        if (!line.startsWith('data:')) continue;
        final payload = line.substring(5).trim();
        if (payload.isEmpty || payload == '[DONE]') continue;
        try {
          final decoded = jsonDecode(payload);
          if (decoded is Map<String, dynamic>) {
            yield decoded;
          } else if (decoded is Map) {
            yield Map<String, dynamic>.from(decoded);
          }
        } catch (e) {
          debugPrint('[GatewayClient] Skipping malformed SSE chunk: $e');
        }
      }
    } finally {
      if (_client == null) client.close();
    }
  }

  Future<Map<String, dynamic>> postMultipart(
    String route, {
    required List<int> bytes,
    required String filename,
    String fileField = 'file',
    Map<String, String> fields = const {},
    String? clinicId,
    Duration? timeout,
  }) async {
    final headers = await _headers(clinicId: clinicId);
    final req = http.MultipartRequest('POST', _uri(route))
      ..headers.addAll(headers)
      ..fields.addAll(fields)
      ..files.add(
        http.MultipartFile.fromBytes(fileField, bytes, filename: filename),
      );

    final client = _client ?? http.Client();
    final http.Response res;
    try {
      final streamed = await client
          .send(req)
          .timeout(timeout ?? _defaultTimeout);
      res = await http.Response.fromStream(streamed);
    } finally {
      if (_client == null) client.close();
    }
    return _decodeJsonMap(res.statusCode, res.bodyBytes);
  }

  Future<List<int>> postBytes(
    String route,
    Map<String, dynamic> body, {
    String? clinicId,
    Duration? timeout,
  }) async {
    final headers = await _headers(
      clinicId: clinicId,
      contentType: 'application/json',
    );
    final client = _client ?? http.Client();
    final http.Response res;
    try {
      res = await client
          .post(_uri(route), headers: headers, body: jsonEncode(body))
          .timeout(timeout ?? _defaultTimeout);
    } finally {
      if (_client == null) client.close();
    }
    if (res.statusCode >= 200 && res.statusCode < 300) {
      return res.bodyBytes;
    }
    throw _errorFromResponse(res.statusCode, res.bodyBytes);
  }

  Future<Map<String, dynamic>> getJson(
    String route, {
    String? clinicId,
    Duration? timeout,
  }) async {
    final headers = await _headers(clinicId: clinicId);
    final client = _client ?? http.Client();
    final http.Response res;
    try {
      res = await client
          .get(_uri(route), headers: headers)
          .timeout(timeout ?? _defaultTimeout);
    } finally {
      if (_client == null) client.close();
    }
    return _decodeJsonMap(res.statusCode, res.bodyBytes);
  }

  static Map<String, dynamic> _decodeJsonMap(int statusCode, List<int> bytes) {
    final raw = utf8.decode(bytes, allowMalformed: true);
    Object? decoded;
    try {
      decoded = jsonDecode(raw);
    } catch (_) {
      decoded = null;
    }
    if (decoded is Map && decoded['error'] is String) {
      throw GatewayException(
        decoded['error'] as String,
        '${decoded['message'] ?? ''}',
        decoded['retryable'] == true,
        statusCode: statusCode,
      );
    }
    if (statusCode >= 200 && statusCode < 300) {
      if (decoded is Map<String, dynamic>) return decoded;
      if (decoded is Map) return Map<String, dynamic>.from(decoded);
      throw GatewayException(
        'bad_response',
        'Unexpected non-object JSON response from gateway.',
        false,
        statusCode: statusCode,
      );
    }
    throw _errorFromDecoded(statusCode, decoded);
  }

  static GatewayException _errorFromResponse(int statusCode, List<int> bytes) {
    final raw = utf8.decode(bytes, allowMalformed: true);
    Object? decoded;
    try {
      decoded = jsonDecode(raw);
    } catch (_) {
      decoded = null;
    }
    return _errorFromDecoded(statusCode, decoded);
  }

  static GatewayException _errorFromDecoded(int statusCode, Object? decoded) {
    if (decoded is Map && decoded['error'] is String) {
      return GatewayException(
        decoded['error'] as String,
        '${decoded['message'] ?? ''}',
        decoded['retryable'] == true,
        statusCode: statusCode,
      );
    }
    return GatewayException(
      _fallbackCode(statusCode),
      'Gateway returned HTTP $statusCode',
      statusCode == 429 || statusCode >= 500,
      statusCode: statusCode,
    );
  }

  static String _fallbackCode(int status) => switch (status) {
    400 => 'bad_request',
    401 => 'unauthenticated',
    403 => 'forbidden',
    413 => 'too_large',
    429 => 'rate_limited',
    503 => 'disabled',
    504 => 'timeout',
    _ => 'vendor_error',
  };
}
