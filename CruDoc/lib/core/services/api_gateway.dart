import 'dart:async';
import 'dart:convert';
import 'dart:io' show Platform;

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

/// The Svayatta API gateway (CruDoc/api-gateway): the one server that holds
/// the vendor keys (Gemini, Google Places, the Google sign-in client secret,
/// GitHub) and calls the vendors for the app.
///
/// Off until the build sets it:
/// `--dart-define=API_GATEWAY_URL=https://api.svayatta.in`
/// While it is unset, every caller keeps calling the vendor directly, exactly
/// as before.
abstract final class ApiGateway {
  static const _envUrl = String.fromEnvironment('API_GATEWAY_URL');
  static String? _testUrl;

  /// The gateway's base address, or '' when the app calls vendors directly.
  static String get url {
    var value = _testUrl ?? _envUrl;
    if (value.isEmpty && !kIsWeb) {
      try {
        value = Platform.environment['API_GATEWAY_URL'] ?? '';
      } catch (_) {}
    }
    return value.trim().replaceAll(RegExp(r'/+$'), '');
  }

  static bool get enabled => url.isNotEmpty;

  @visibleForTesting
  static set urlForTesting(String? value) => _testUrl = value;

  /// The signed-in user's Firebase ID token; the gateway checks it and the
  /// user's clinic before calling a vendor. Replaceable in tests.
  static Future<String> Function() idToken = _firebaseIdToken;

  static Future<String> _firebaseIdToken() async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) {
      throw http.ClientException('Sign in to use this feature.');
    }
    return await user.getIdToken() ?? '';
  }

  /// An http client that sends vendor calls through the gateway when it is
  /// on, and straight to the vendor when it is off.
  static http.Client client([http.Client? inner]) =>
      GatewayHttpClient(inner ?? http.Client());

  /// Like `http.post`, through the gateway when it is on.
  static Future<http.Response> post(
    Uri url, {
    Map<String, String>? headers,
    Object? body,
    Encoding? encoding,
  }) => _once((c) => c.post(url, headers: headers, body: body, encoding: encoding));

  /// Like `http.get`, through the gateway when it is on.
  static Future<http.Response> get(Uri url, {Map<String, String>? headers}) =>
      _once((c) => c.get(url, headers: headers));

  static Future<http.Response> _once(
    Future<http.Response> Function(http.Client) call,
  ) async {
    final c = client();
    try {
      return await call(c);
    } finally {
      c.close();
    }
  }

  /// The gateway answered with its own error (not the vendor's).
  static bool isGatewayError(http.BaseResponse response) =>
      response.headers['x-gateway-error'] == '1';

  /// The gateway's message for one of its own errors.
  static String? gatewayMessage(http.Response response) {
    if (!isGatewayError(response)) return null;
    try {
      final body = jsonDecode(response.body);
      if (body is Map && body['message'] is String) {
        return body['message'] as String;
      }
    } catch (_) {}
    return null;
  }
}

/// Where a vendor call goes on the gateway.
@immutable
class GatewayRoute {
  const GatewayRoute.relay(this.connector, [this.params = const {}])
    : nativePath = null;
  const GatewayRoute.gemini(String path)
    : connector = 'gemini',
      params = const {},
      nativePath = path;

  final String connector;
  final Map<String, Object> params;

  /// Gemini's own REST shape, on the gateway's native route.
  final String? nativePath;

  /// The caller's Authorization is the user's own Google token: it goes to
  /// the gateway as X-Vendor-Authorization.
  bool get vendorAuth =>
      connector == 'google.userinfo' || connector == 'gmail.send';
}

/// The gateway route for a vendor address, or null if the gateway has no
/// connector for it (the call then goes direct).
GatewayRoute? gatewayRouteFor(Uri u) {
  RegExpMatch? m;
  final path = u.path;
  switch (u.host) {
    case 'generativelanguage.googleapis.com':
      m = RegExp(
        r'^/(v1beta|v1)/models/([A-Za-z0-9._-]+:(?:generateContent|streamGenerateContent))$',
      ).firstMatch(path);
      if (m != null) {
        final sse = u.queryParameters['alt'] == 'sse' ? '?alt=sse' : '';
        return GatewayRoute.gemini(
          '/v1/gemini/native/${m.group(1)}/models/${m.group(2)}$sse',
        );
      }
    case 'places.googleapis.com':
      if (path == '/v1/places:autocomplete') {
        return const GatewayRoute.relay('places.autocomplete');
      }
      m = RegExp(r'^/v1/places/([A-Za-z0-9_-]{5,400})$').firstMatch(path);
      if (m != null) {
        return GatewayRoute.relay('places.details', {'placeId': m.group(1)!});
      }
    case 'routes.googleapis.com':
      if (path == '/directions/v2:computeRoutes') {
        return const GatewayRoute.relay('routes.compute');
      }
    case 'maps.googleapis.com':
      if (path == '/maps/api/geocode/json') {
        final q = Map<String, Object>.of(u.queryParameters)..remove('key');
        return GatewayRoute.relay('places.geocode', q);
      }
    case 'oauth2.googleapis.com':
      // The app signs in with the desktop OAuth client; the gateway adds its
      // id and secret.
      if (path == '/token') {
        return const GatewayRoute.relay('google.oauth-token', {
          'client': 'desktop',
        });
      }
      if (path == '/revoke') {
        return const GatewayRoute.relay('google.oauth-revoke');
      }
    case 'www.googleapis.com':
      if (path == '/oauth2/v2/userinfo') {
        return const GatewayRoute.relay('google.userinfo');
      }
    case 'gmail.googleapis.com':
      if (path == '/gmail/v1/users/me/messages/send') {
        return const GatewayRoute.relay('gmail.send');
      }
    case 'api.github.com':
      m = RegExp(
        r'^/repos/([A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+)/releases/latest$',
      ).firstMatch(path);
      if (m != null) {
        return GatewayRoute.relay('github.latest-release', {
          'repo': m.group(1)!,
        });
      }
    case 'github.com':
      // Only the small JSON manifest; installers stay direct.
      if (RegExp(
        r'^/[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+/releases/download/[^/]+/[^/]+\.json$',
      ).hasMatch(path)) {
        return GatewayRoute.relay('github.release-asset', {
          'url': Uri(scheme: 'https', host: u.host, path: path).toString(),
        });
      }
  }
  return null;
}

/// Our own vendor keys: never sent to the gateway, which holds its own.
const _ourKeyHeaders = {
  'x-goog-api-key',
  'api-subscription-key',
  'x-api-key',
  'content-length',
  'host',
};

/// Sends vendor calls through the gateway when [ApiGateway.enabled].
class GatewayHttpClient extends http.BaseClient {
  GatewayHttpClient(this._inner);

  final http.Client _inner;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    if (!ApiGateway.enabled) return _inner.send(request);
    final route = gatewayRouteFor(request.url);
    if (route == null) {
      debugPrint(
        '[ApiGateway] no connector for ${request.url.host}; calling it directly',
      );
      return _inner.send(request);
    }

    var body = await request.finalize().toBytes();
    final headers = <String, String>{};
    String? vendorAuthorization;
    request.headers.forEach((name, value) {
      final key = name.toLowerCase();
      if (key == 'authorization') {
        if (route.vendorAuth) vendorAuthorization = value;
      } else if (!_ourKeyHeaders.contains(key)) {
        headers[name] = value;
      }
    });

    // The token exchange: the gateway adds the OAuth client's id and secret.
    if (route.connector == 'google.oauth-token') {
      final form = Uri.splitQueryString(utf8.decode(body))
        ..remove('client_secret')
        ..remove('client_id');
      body = Uint8List.fromList(
        utf8.encode(Uri(queryParameters: form).query),
      );
      headers['content-type'] = 'application/x-www-form-urlencoded';
    }

    final target = route.nativePath != null
        ? Uri.parse('${ApiGateway.url}${route.nativePath}')
        : Uri.parse('${ApiGateway.url}/v1/relay/${route.connector}');
    final out = http.Request('POST', target)
      ..followRedirects = request.followRedirects
      ..persistentConnection = request.persistentConnection
      ..headers.addAll(headers)
      ..headers['Authorization'] = 'Bearer ${await ApiGateway.idToken()}'
      ..bodyBytes = body;
    if (route.nativePath == null) {
      out.headers['X-Relay-Method'] = request.method;
      out.headers['X-Relay-Params'] = jsonEncode(route.params);
    }
    if (vendorAuthorization != null) {
      out.headers['X-Vendor-Authorization'] = vendorAuthorization!;
    }
    return _inner.send(out);
  }

  @override
  void close() => _inner.close();
}
