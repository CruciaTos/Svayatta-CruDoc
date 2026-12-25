import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:doctor_management_app/core/services/api_gateway.dart';

/// Records what reaches the network and answers 200.
(MockClient, List<http.Request>) recorder() {
  final seen = <http.Request>[];
  return (
    MockClient((request) async {
      seen.add(request);
      return http.Response('{}', 200);
    }),
    seen,
  );
}

void main() {
  tearDown(() => ApiGateway.urlForTesting = null);

  test('with no gateway set, calls go to the vendor unchanged', () async {
    ApiGateway.urlForTesting = '';
    final (mock, seen) = recorder();
    await GatewayHttpClient(mock).post(
      Uri.parse('https://places.googleapis.com/v1/places:autocomplete'),
      headers: {'X-Goog-Api-Key': 'ours'},
      body: '{}',
    );
    expect(seen.single.url.host, 'places.googleapis.com');
    expect(seen.single.headers['X-Goog-Api-Key'], 'ours');
  });

  group('through the gateway', () {
    setUp(() {
      ApiGateway.urlForTesting = 'https://api.svayatta.test/';
      ApiGateway.idToken = () async => 'firebase-id-token';
    });

    test('Gemini: the native route, and the key never leaves', () async {
      final (mock, seen) = recorder();
      await GatewayHttpClient(mock).post(
        Uri.parse(
          'https://generativelanguage.googleapis.com/v1beta/models/'
          'gemini-3.5-flash:generateContent?key=SECRET',
        ),
        headers: {'x-goog-api-key': 'SECRET', 'Content-Type': 'application/json'},
        body: '{"contents":[]}',
      );
      final r = seen.single;
      expect(
        r.url.toString(),
        'https://api.svayatta.test/v1/gemini/native/v1beta/models/'
        'gemini-3.5-flash:generateContent',
      );
      expect(r.headers['Authorization'], 'Bearer firebase-id-token');
      expect(r.headers.containsKey('x-goog-api-key'), isFalse);
      expect(r.body, '{"contents":[]}');
    });

    test('Google Maps goes direct, with its own key', () async {
      final (mock, seen) = recorder();
      final c = GatewayHttpClient(mock);
      for (final url in [
        'https://places.googleapis.com/v1/places:autocomplete',
        'https://places.googleapis.com/v1/places/ChIJabc12345',
        'https://routes.googleapis.com/directions/v2:computeRoutes',
        'https://maps.googleapis.com/maps/api/geocode/json?latlng=19.07%2C72.87&key=ours',
      ]) {
        await c.post(Uri.parse(url), headers: {'X-Goog-Api-Key': 'ours'});
        expect(seen.last.url.toString(), url);
        expect(seen.last.headers['X-Goog-Api-Key'], 'ours');
        expect(seen.last.headers.containsKey('Authorization'), isFalse);
      }
    });

    test('Google sign-in: our client secret is removed', () async {
      final (mock, seen) = recorder();
      await GatewayHttpClient(mock).post(
        Uri.parse('https://oauth2.googleapis.com/token'),
        body: {
          'client_id': 'id',
          'client_secret': 'ours',
          'code': 'abc',
          'grant_type': 'authorization_code',
        },
      );
      final r = seen.single;
      expect(r.url.path, '/v1/relay/google.oauth-token');
      expect(jsonDecode(r.headers['X-Relay-Params']!), {'client': 'desktop'});
      expect(r.body, isNot(contains('client_secret')));
      expect(r.body, contains('code=abc'));
    });

    test("Gmail: the user's Google token goes as X-Vendor-Authorization", () async {
      final (mock, seen) = recorder();
      await GatewayHttpClient(mock).post(
        Uri.parse('https://gmail.googleapis.com/gmail/v1/users/me/messages/send'),
        headers: {'Authorization': 'Bearer ya29.user'},
        body: '{}',
      );
      expect(seen.single.headers['X-Vendor-Authorization'], 'Bearer ya29.user');
      expect(seen.single.headers['Authorization'], 'Bearer firebase-id-token');
    });

    test('Google sign-in while signed out goes direct, as built', () async {
      final signedIn = ApiGateway.idToken;
      ApiGateway.idToken = () async => throw http.ClientException('signed out');
      addTearDown(() => ApiGateway.idToken = signedIn);
      final (mock, seen) = recorder();
      final c = GatewayHttpClient(mock);
      await c.post(
        Uri.parse('https://oauth2.googleapis.com/token'),
        body: {'client_id': 'id', 'client_secret': 'ours', 'code': 'abc'},
      );
      expect(seen.single.url.host, 'oauth2.googleapis.com');
      expect(seen.single.body, contains('client_secret=ours'));
      // Everything else still needs someone signed in.
      await expectLater(
        c.post(Uri.parse(
          'https://gmail.googleapis.com/gmail/v1/users/me/messages/send',
        )),
        throwsA(isA<http.ClientException>()),
      );
    });

    test('update checks and unknown hosts go direct', () async {
      final (mock, seen) = recorder();
      final c = GatewayHttpClient(mock);
      await c.get(
        Uri.parse('https://api.github.com/repos/svayatta/crudoc/releases/latest'),
      );
      expect(seen[0].url.host, 'api.github.com');
      expect(seen[0].headers.containsKey('Authorization'), isFalse);
      await c.get(Uri.parse('https://example.org/x'));
      expect(seen[1].url.toString(), 'https://example.org/x');
    });
  });
}
