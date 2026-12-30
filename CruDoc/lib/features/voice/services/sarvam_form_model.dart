import 'dart:convert';

import 'package:firebase_ai/firebase_ai.dart' show Schema, SchemaType;
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import 'package:doctor_management_app/core/services/ai_consent.dart';
import 'package:doctor_management_app/core/services/api_gateway.dart';
import 'package:doctor_management_app/core/services/api_usage_service.dart';
import 'package:doctor_management_app/core/services/gemini_json_client.dart';
import 'package:doctor_management_app/core/services/json_model.dart';
import 'package:doctor_management_app/core/utils/pii_scrub.dart';
import 'package:doctor_management_app/features/voice/services/speech_engine.dart';

/// Reads spoken words into forms with Sarvam's chat model, through the same
/// server that hears them: the API gateway (Windows) or the voice relay
/// (phones, tool/voice_relay). The server holds the key and picks the model.
class SarvamFormModel implements JsonModel {
  SarvamFormModel({
    http.Client? httpClient,
    Uri? url,
    Future<String?> Function()? idToken,
  }) : _http = httpClient ?? http.Client(),
       _url = url ?? defaultUrl(),
       _idToken = idToken ?? _firebaseIdToken;

  @visibleForTesting
  static Uri defaultUrl() => Uri.parse(
    ApiGateway.enabled
        ? '${ApiGateway.url}/v1/sarvam/form'
        : '${SpeechEngine.relayHttpUrl}/form',
  );

  final http.Client _http;
  final Uri _url;
  final Future<String?> Function() _idToken;

  static Future<String?> _firebaseIdToken() => ApiGateway.idToken();

  /// Throws [SarvamHttpException] for an error status, [FormatException] for
  /// a reply that isn't a JSON object, and passes through timeouts and
  /// network errors.
  @override
  Future<Map<String, dynamic>> generateJson({
    required String systemPrompt,
    required String prompt,
    required Schema schema,
    int maxOutputTokens = 1024,
    Duration timeout = const Duration(seconds: 4),
    bool quick = true,
    String feature = 'voice_form',
    List<String>? maskNames,
    bool scrub = true,
  }) async {
    if (!await AiConsent.granted) throw const AiConsentRequired();
    final mask = scrub ? PiiMask(names: maskNames ?? const []) : null;
    if (mask != null) {
      prompt = mask.mask(prompt);
      if (mask.removedAny) systemPrompt = '$systemPrompt\n\n${PiiMask.rule}';
    }
    final Map<dynamic, dynamic> reply;
    try {
      final token = await _idToken();
      if (token == null || token.isEmpty) {
        throw http.ClientException('Not signed in');
      }
      final response = await _http
          .post(
            _url,
            headers: {
              'Content-Type': 'application/json',
              'Authorization': 'Bearer $token',
            },
            body: jsonEncode({
              'system': '$systemPrompt\n$_replyRule\n${describe(schema)}',
              'prompt': prompt,
              'maxTokens': maxOutputTokens,
            }),
          )
          .timeout(timeout);
      if (response.statusCode != 200) {
        throw SarvamHttpException(response.statusCode);
      }
      final body = jsonDecode(utf8.decode(response.bodyBytes));
      reply = body is Map ? body : const {};
    } catch (_) {
      ApiUsage.record(ApiService.sarvam, feature: feature, error: true);
      rethrow;
    }
    int tokens(String key) => (reply[key] as num?)?.toInt() ?? 0;
    ApiUsage.record(
      ApiService.sarvam,
      feature: feature,
      inputTokens: tokens('inputTokens'),
      outputTokens: tokens('outputTokens'),
    );
    final text = reply['text'];
    final decoded = jsonDecode(
      GeminiJsonClient.extractJson(text is String ? text : ''),
    );
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('Response was not a JSON object.');
    }
    final restored = mask == null ? decoded : mask.restoreJson(decoded);
    return _conform(restored, schema)! as Map<String, dynamic>;
  }

  static const _replyRule = '''
Reply with one JSON object only, with every field listed under "Fields" and
no others. A field this sentence does not mention is null ([] for a list):
no date unless a day is said, no yes/no unless it is said, no medicine
strength unless it is said.

Fields:''';

  /// [schema]'s fields in words. Sarvam's own schema mode was tried and left
  /// fields empty or never ended the reply (30 Dec 2026).
  @visibleForTesting
  static String describe(Schema schema) => [
    for (final MapEntry(:key, :value) in schema.properties!.entries)
      '- $key (${_kind(value)})'
          '${value.description == null ? '' : ': ${value.description}'}',
  ].join('\n');

  static String _kind(Schema s) {
    if (s.enumValues case final values?) return values.join(' | ');
    if (s.type == SchemaType.array) return 'list of ${_kind(s.items!)}';
    if (s.type == SchemaType.object) {
      final fields = [
        for (final e in s.properties!.entries) '${e.key} (${_kind(e.value)})',
      ];
      return '{${fields.join(', ')}}';
    }
    if (s.type == SchemaType.integer) return 'whole number';
    if (s.type == SchemaType.number) return 'number';
    if (s.type == SchemaType.boolean) return 'true | false';
    return 'text';
  }

  /// Keeps [schema]'s fields only, with choices written as it writes them
  /// ("paid" → "Paid"); a choice it doesn't have is null.
  static Object? _conform(Object? v, Schema schema) {
    if (schema.enumValues case final values?) {
      final said = v is String ? v.trim().toLowerCase() : null;
      for (final option in values) {
        if (option.toLowerCase() == said) return option;
      }
      return null;
    }
    if (v is Map && schema.properties != null) {
      return <String, dynamic>{
        for (final MapEntry(:key, :value) in schema.properties!.entries)
          if (v.containsKey(key)) key: _conform(v[key], value),
      };
    }
    if (v is List && schema.items != null) {
      return [for (final e in v) _conform(e, schema.items!)];
    }
    return v;
  }
}

/// The voice server answered with an error.
class SarvamHttpException implements ModelHttpError {
  const SarvamHttpException(this.statusCode);

  @override
  final int statusCode;

  @override
  String toString() => 'SarvamHttpException($statusCode)';
}
