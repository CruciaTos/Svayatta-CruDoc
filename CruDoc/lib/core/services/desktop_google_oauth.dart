import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:url_launcher/url_launcher.dart';

import 'package:doctor_management_app/core/services/gateway_client.dart';

/// Tokens from one Google sign-in in the browser.
class DesktopGoogleTokens {
  const DesktopGoogleTokens({
    required this.accessToken,
    required this.expiresIn,
    this.idToken,
    this.refreshToken,
  });

  final String accessToken;
  final String? idToken;

  /// Only when asked for offline access.
  final String? refreshToken;

  /// Seconds until [accessToken] expires.
  final int expiresIn;
}

/// Why a browser sign-in didn't finish.
class DesktopGoogleOAuthException implements Exception {
  const DesktopGoogleOAuthException(this.message, {this.cancelled = false});

  /// Plain words for the person signing in.
  final String message;

  /// They closed the page, said no, or took too long.
  final bool cancelled;

  @override
  String toString() => message;
}

/// Google sign-in where the google_sign_in plugin has no implementation
/// (Windows and Linux): opens Google's page in the browser and catches the
/// answer on a one-time local address (OAuth 2.0 with PKCE, RFC 8252).
///
/// Uses a Google Cloud "Desktop app" OAuth client in the Firebase project,
/// passed at build time:
/// `--dart-define-from-file=google_desktop_oauth.json` with
/// `GOOGLE_DESKTOP_CLIENT_ID` and `GOOGLE_DESKTOP_CLIENT_SECRET`. Google
/// doesn't treat a desktop client's secret as confidential, but the file is
/// kept out of git anyway.
abstract final class DesktopGoogleOAuth {
  static const clientId = String.fromEnvironment('GOOGLE_DESKTOP_CLIENT_ID');
  static const clientSecret = String.fromEnvironment(
    'GOOGLE_DESKTOP_CLIENT_SECRET',
  );

  static const _authHost = 'accounts.google.com';
  static const _tokenEndpoint = 'https://oauth2.googleapis.com/token';

  /// This platform signs in through the browser.
  static bool get usesBrowser =>
      !kIsWeb && (Platform.isWindows || Platform.isLinux);

  /// The build carries the desktop client.
  static bool get configured => GatewayClient.instance.enabled
      ? clientId.isNotEmpty
      : clientId.isNotEmpty && clientSecret.isNotEmpty;

  /// Signs in through the browser and returns Google's tokens.
  ///
  /// [offline] also asks for a refresh token (Gmail keeps sending while the
  /// app is closed); [forceConsent] shows the consent screen again, which
  /// Google needs before it hands out a new refresh token.
  static Future<DesktopGoogleTokens> authorize({
    required List<String> scopes,
    bool offline = false,
    bool forceConsent = false,
    http.Client? client,
  }) async {
    if (!configured) {
      throw const DesktopGoogleOAuthException(
        "Google sign-in isn't set up on this computer yet.",
      );
    }
    final round = await _browserRound(
      clientId: clientId,
      scopes: scopes,
      offline: offline,
      forceConsent: forceConsent,
      port: 0,
      usePkce: true,
    );
    final body = await _token(client, {
      'code': round.code,
      'code_verifier': round.verifier!,
      'redirect_uri': round.redirectUri,
      'grant_type': 'authorization_code',
    });
    return DesktopGoogleTokens(
      accessToken: body['access_token'] as String,
      idToken: body['id_token'] as String?,
      refreshToken: body['refresh_token'] as String?,
      expiresIn: body['expires_in'] as int? ?? 3600,
    );
  }

  /// Signs in through the browser for a server to finish: returns Google's
  /// one-time code and the redirect it was issued for, without exchanging it
  /// here. The server holds the client secret, so nothing secret ships in the
  /// app. [clientId] is a Web application client whose authorized redirect
  /// URIs include `http://127.0.0.1:<port>` (a Web client needs the exact
  /// port, unlike a Desktop client), always asking for offline access.
  static Future<({String code, String redirectUri})> authorizeForServer({
    required String clientId,
    required List<String> scopes,
    int port = 53682,
  }) async {
    final round = await _browserRound(
      clientId: clientId,
      scopes: scopes,
      offline: true,
      forceConsent: true,
      port: port,
      usePkce: false,
    );
    return (code: round.code, redirectUri: round.redirectUri);
  }

  /// One trip to Google's page in the browser, caught on a one-time local
  /// address. [port] 0 picks a free one.
  static Future<({String code, String? verifier, String redirectUri})>
  _browserRound({
    required String clientId,
    required List<String> scopes,
    required bool offline,
    required bool forceConsent,
    required int port,
    required bool usePkce,
  }) async {
    HttpServer? server;
    try {
      final verifier = _codeVerifier();
      final state = _codeVerifier();
      try {
        server = await HttpServer.bind(InternetAddress.loopbackIPv4, port);
      } on SocketException {
        throw const DesktopGoogleOAuthException(
          'Another sign-in is already open. Close it and try again.',
        );
      }
      final redirectUri = 'http://127.0.0.1:${server.port}';

      final authUri = Uri.https(_authHost, '/o/oauth2/v2/auth', {
        'client_id': clientId,
        'redirect_uri': redirectUri,
        'response_type': 'code',
        'scope': scopes.join(' '),
        if (usePkce) 'code_challenge': _codeChallenge(verifier),
        if (usePkce) 'code_challenge_method': 'S256',
        'state': state,
        if (offline) 'access_type': 'offline',
        if (forceConsent) 'prompt': 'consent' else 'prompt': 'select_account',
      });
      if (!await launchUrl(authUri, mode: LaunchMode.externalApplication)) {
        throw const DesktopGoogleOAuthException(
          "Couldn't open the browser for Google sign-in.",
        );
      }

      // Skip stray requests (a browser asking for /favicon.ico) until the
      // one carrying Google's answer arrives.
      final request = await server
          .firstWhere(
            (r) =>
                r.uri.queryParameters.containsKey('code') ||
                r.uri.queryParameters.containsKey('error'),
          )
          .timeout(
            const Duration(minutes: 3),
            onTimeout: () => throw const DesktopGoogleOAuthException(
              'Google sign-in timed out. Please try again.',
              cancelled: true,
            ),
          );
      final params = request.uri.queryParameters;
      final code = params['code'];
      final ok = code != null && params['state'] == state;
      request.response
        ..headers.contentType = ContentType.html
        ..write(_page(ok));
      await request.response.close();
      if (!ok) {
        throw const DesktopGoogleOAuthException(
          'Google sign-in was cancelled.',
          cancelled: true,
        );
      }
      return (
        code: code,
        verifier: usePkce ? verifier : null,
        redirectUri: redirectUri,
      );
    } finally {
      await server?.close(force: true);
    }
  }

  /// A new access token from a refresh token.
  static Future<DesktopGoogleTokens> refresh(
    String refreshToken, {
    http.Client? client,
  }) async {
    final body = await _token(client, {
      'refresh_token': refreshToken,
      'grant_type': 'refresh_token',
    });
    return DesktopGoogleTokens(
      accessToken: body['access_token'] as String,
      idToken: body['id_token'] as String?,
      refreshToken: refreshToken,
      expiresIn: body['expires_in'] as int? ?? 3600,
    );
  }

  static Future<Map<String, dynamic>> _token(
    http.Client? client,
    Map<String, String> fields,
  ) async {
    if (GatewayClient.instance.enabled) {
      try {
        final body = await GatewayClient.instance.postJson(
          '/v1/google/oauth-token',
          {...fields, 'client': 'desktop'},
        );
        if (body['access_token'] is! String) {
          debugPrint('[google-desktop] gateway token missing access_token');
          throw const DesktopGoogleOAuthException(
            "Google didn't accept the sign-in. Please try again.",
          );
        }
        return body;
      } on DesktopGoogleOAuthException {
        rethrow;
      } catch (e) {
        debugPrint('[google-desktop] gateway token error: $e');
        throw const DesktopGoogleOAuthException(
          "Google didn't accept the sign-in. Please try again.",
        );
      }
    }
    final c = client ?? http.Client();
    try {
      final response = await c.post(
        Uri.parse(_tokenEndpoint),
        headers: {'Content-Type': 'application/x-www-form-urlencoded'},
        body: {'client_id': clientId, 'client_secret': clientSecret, ...fields},
      );
      final body = jsonDecode(response.body);
      if (response.statusCode != 200 ||
          body is! Map<String, dynamic> ||
          body['access_token'] is! String) {
        debugPrint('[google-desktop] token ${response.statusCode}: ${response.body}');
        throw const DesktopGoogleOAuthException(
          "Google didn't accept the sign-in. Please try again.",
        );
      }
      return body;
    } finally {
      if (client == null) c.close();
    }
  }

  static String _codeVerifier() {
    final random = Random.secure();
    final bytes = List<int>.generate(32, (_) => random.nextInt(256));
    return base64UrlEncode(bytes).replaceAll('=', '');
  }

  static String _codeChallenge(String verifier) =>
      base64UrlEncode(sha256.convert(ascii.encode(verifier)).bytes)
          .replaceAll('=', '');

  /// What the browser tab shows once Google sends it back.
  static String _page(bool ok) {
    final title = ok ? 'Signed in to CruDoc' : 'Sign-in cancelled';
    final line = ok
        ? 'You can close this tab and go back to CruDoc.'
        : 'Nothing was changed. You can close this tab and try again in CruDoc.';
    return '<!DOCTYPE html><html><head><meta charset="utf-8">'
        '<title>$title</title></head>'
        '<body style="font-family:system-ui,sans-serif;text-align:center;'
        'padding-top:72px;color:#1d1d1f">'
        '<h2 style="font-weight:600">$title</h2><p>$line</p></body></html>';
  }
}
