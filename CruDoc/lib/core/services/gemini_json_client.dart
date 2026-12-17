import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:firebase_ai/firebase_ai.dart';
import 'package:firebase_remote_config/firebase_remote_config.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import 'package:doctor_management_app/core/services/ai_consent.dart';
import 'package:doctor_management_app/core/services/api_usage_service.dart';
import 'package:doctor_management_app/core/services/gateway_client.dart';
import 'package:doctor_management_app/core/services/gateway_gemini.dart';
import 'package:doctor_management_app/core/utils/json_isolate.dart';
import 'package:doctor_management_app/core/utils/pii_scrub.dart';

/// Sends a prompt (with optional audio) to Gemini and returns the model's
/// JSON reply, constrained by a response [Schema]. Shared by the AI Scribe
/// and voice form filling.
///
/// Two transports:
/// - **Direct REST** when an API key is available via constructor,
///   `--dart-define=GEMINI_API_KEY=...`, environment variable, or `.env.local`.
/// - **Firebase AI Logic** (fallback when no API key is provided):
///   authenticates via Firebase project credentials.
///
/// The model name comes from constructor, `--dart-define=GEMINI_MODEL`,
/// `.env.local`, Remote Config key [remoteConfigModelKey], then [fallbackModel].
class GeminiJsonClient {
  GeminiJsonClient({String? apiKey, String? model, http.Client? httpClient})
    : _apiKey = apiKey ?? _resolveApiKey(),
      _modelOverride =
          model ?? (_resolveModel().isEmpty ? null : _resolveModel()),
      _http = httpClient ?? http.Client();

  static const _envApiKey = String.fromEnvironment('GEMINI_API_KEY');
  static const _envModel = String.fromEnvironment('GEMINI_MODEL');

  static String _readKeyFromEnvFile(File file, String keyName) {
    try {
      if (file.existsSync()) {
        for (final line in file.readAsLinesSync()) {
          final i = line.indexOf('=');
          if (line.trim().startsWith('#') || i <= 0) continue;
          if (line.substring(0, i).trim() == keyName) {
            final val = line.substring(i + 1).trim();
            if (val.isNotEmpty) return val;
          }
        }
      }
    } catch (_) {}
    return '';
  }

  static String _resolveApiKey() {
    if (_envApiKey.isNotEmpty) return _envApiKey;
    try {
      final platKey = Platform.environment['GEMINI_API_KEY'];
      if (platKey != null && platKey.isNotEmpty) return platKey;
    } catch (_) {}
    // Check .env.local in current directory or CruDoc subdirectory
    final localKey = _readKeyFromEnvFile(File('.env.local'), 'GEMINI_API_KEY');
    if (localKey.isNotEmpty) return localKey;
    final subLocalKey = _readKeyFromEnvFile(
      File('CruDoc/.env.local'),
      'GEMINI_API_KEY',
    );
    if (subLocalKey.isNotEmpty) return subLocalKey;

    // Check .env.local next to executable for standalone / release builds
    try {
      final exeDir = File(Platform.resolvedExecutable).parent;
      final exeKey = _readKeyFromEnvFile(
        File('${exeDir.path}${Platform.pathSeparator}.env.local'),
        'GEMINI_API_KEY',
      );
      if (exeKey.isNotEmpty) return exeKey;
    } catch (_) {}

    return '';
  }

  static String _resolveModel() {
    if (_envModel.isNotEmpty) return _envModel;
    try {
      final platModel = Platform.environment['GEMINI_MODEL'];
      if (platModel != null && platModel.isNotEmpty) return platModel;
    } catch (_) {}
    final localModel = _readKeyFromEnvFile(File('.env.local'), 'GEMINI_MODEL');
    if (localModel.isNotEmpty) return localModel;
    final subLocalModel = _readKeyFromEnvFile(
      File('CruDoc/.env.local'),
      'GEMINI_MODEL',
    );
    if (subLocalModel.isNotEmpty) return subLocalModel;
    return '';
  }

  static const remoteConfigModelKey = 'scribe_gemini_model';

  /// GA Flash model for clinical transcription and reasoning.
  static const fallbackModel = 'gemini-3.5-flash';

  /// Tried in order when the chosen model is retired or busy.
  /// (gemini-2.5-flash and 1.5-flash are gone for new keys.)
  static const _fallbackModels = ['gemini-3.8-flash', 'gemini-3.5-flash'];

  static const _restBase =
      'https://generativelanguage.googleapis.com/v1beta/models';

  final String _apiKey;
  final String? _modelOverride;
  final http.Client _http;
  bool _remoteConfigLoaded = false;

  /// True when calls go straight to the Gemini API with a developer key.
  bool get usesApiKey => _apiKey.isNotEmpty;

  Future<String> modelName() async {
    if (_modelOverride != null) return _modelOverride;
    try {
      final rc = FirebaseRemoteConfig.instance;
      if (!_remoteConfigLoaded) {
        _remoteConfigLoaded = true;
        await rc.setDefaults(const {remoteConfigModelKey: fallbackModel});
        await rc.fetchAndActivate().timeout(const Duration(seconds: 4));
      }
      final value = rc.getString(remoteConfigModelKey).trim();
      if (value.isNotEmpty) return value;
    } catch (e) {
      debugPrint('[GeminiJsonClient] Remote Config unavailable: $e');
    }
    return fallbackModel;
  }

  /// Returns the decoded JSON object. Throws [FormatException] for an empty
  /// or non-JSON reply, [GeminiHttpException] for a REST error status, and
  /// passes through Firebase AI, timeout and network exceptions.
  ///
  /// [audioBytes] null: the prompt alone. [images]: JPEG pages read along
  /// with the prompt (scanned documents). [quick]: no thinking on models
  /// that allow it, for short replies someone is waiting on. [feature]
  /// names the caller in the usage Super Admin sees (`scribe`,
  /// `voice_form`...).
  ///
  /// Before any transport the [prompt] is scrubbed of phone numbers,
  /// e-mails, Aadhaar/ABHA/PAN numbers and every name in [maskNames]. Only
  /// the callers that exist to read those from speech or a scan (patient
  /// intake) pass [scrub] false. Audio and images are not scrubbed.
  Future<Map<String, dynamic>> generateJson({
    required String systemPrompt,
    required String prompt,
    Uint8List? audioBytes,
    List<Uint8List> images = const [],
    required Schema schema,
    String mimeType = 'audio/mp4',
    int maxOutputTokens = 8192,
    Duration timeout = const Duration(seconds: 60),
    bool quick = false,
    String feature = 'other',
    List<String>? maskNames,
    bool scrub = true,
  }) async {
    if (!await AiConsent.granted) throw const AiConsentRequired();
    if (scrub) prompt = scrubPii(prompt, names: maskNames ?? const []);
    final model = await modelName();
    final _GeminiReply reply;
    try {
      if (GatewayClient.instance.enabled) {
        reply = await _viaGateway(
          model,
          systemPrompt,
          prompt,
          audioBytes,
          mimeType,
          images,
          schema,
          maxOutputTokens,
          timeout,
          quick,
          maskNames,
        );
      } else {
        reply = usesApiKey
            ? await _viaRest(
                model,
                systemPrompt,
                prompt,
                audioBytes,
                mimeType,
                images,
                schema,
                maxOutputTokens,
                timeout,
                quick,
              )
            : await _viaFirebase(
                model,
                systemPrompt,
                prompt,
                audioBytes,
                mimeType,
                images,
                schema,
                maxOutputTokens,
                timeout,
                quick,
              );
      }
    } catch (_) {
      ApiUsage.record(ApiService.gemini, feature: feature, error: true);
      rethrow;
    }
    ApiUsage.record(
      ApiService.gemini,
      feature: feature,
      inputTokens: reply.inputTokens,
      outputTokens: reply.outputTokens,
    );
    final text = reply.text;

    if (text.trim().isEmpty) {
      throw const FormatException('Empty response from the model.');
    }
    final decoded = await decodeJsonInBackground(extractJson(text));
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('Response was not a JSON object.');
    }
    return decoded;
  }

  /// Flash models (2.5 and later) take a zero thinking budget; Pro models
  /// can't switch thinking off.
  static bool _canSkipThinking(String model) =>
      model.startsWith('gemini-') && model.contains('flash');

  Future<_GeminiReply> _viaGateway(
    String model,
    String systemPrompt,
    String prompt,
    Uint8List? audioBytes,
    String mimeType,
    List<Uint8List> images,
    Schema schema,
    int maxOutputTokens,
    Duration timeout,
    bool quick,
    List<String>? maskNames,
  ) async {
    final resp = await GatewayGemini.generate(
      model: model,
      systemInstruction: systemPrompt,
      contents: GatewayGemini.contentsFrom([
        Content.multi([
          TextPart(prompt),
          if (audioBytes != null) InlineDataPart(mimeType, audioBytes),
          for (final page in images) InlineDataPart('image/jpeg', page),
        ]),
      ]),
      generationConfig: GatewayGemini.configFrom(
        GenerationConfig(
          temperature: 0.1,
          maxOutputTokens: maxOutputTokens,
          responseMimeType: 'application/json',
          responseSchema: schema,
          thinkingConfig: quick && _canSkipThinking(model)
              ? ThinkingConfig.withThinkingBudget(0)
              : null,
        ),
      ),
      maskNames: maskNames,
      scrub: false, // generateJson already scrubbed the prompt.
      timeout: timeout,
    );
    final usage = GatewayGemini.usageOf(resp);
    return _GeminiReply(
      GatewayGemini.textOf(resp),
      inputTokens: usage.inputTokens,
      outputTokens: usage.outputTokens,
    );
  }

  Future<_GeminiReply> _viaFirebase(
    String model,
    String systemPrompt,
    String prompt,
    Uint8List? audioBytes,
    String mimeType,
    List<Uint8List> images,
    Schema schema,
    int maxOutputTokens,
    Duration timeout,
    bool quick,
  ) async {
    final generative = FirebaseAI.googleAI().generativeModel(
      model: model,
      systemInstruction: Content.system(systemPrompt),
      generationConfig: GenerationConfig(
        temperature: 0.1,
        maxOutputTokens: maxOutputTokens,
        responseMimeType: 'application/json',
        responseSchema: schema,
        thinkingConfig: quick && _canSkipThinking(model)
            ? ThinkingConfig.withThinkingBudget(0)
            : null,
      ),
    );
    final response = await generative
        .generateContent([
          Content.multi([
            TextPart(prompt),
            if (audioBytes != null) InlineDataPart(mimeType, audioBytes),
            for (final page in images) InlineDataPart('image/jpeg', page),
          ]),
        ])
        .timeout(timeout);
    final usage = response.usageMetadata;
    return _GeminiReply(
      response.text ?? '',
      inputTokens: usage?.promptTokenCount ?? 0,
      // Thinking is billed as output.
      outputTokens:
          (usage?.candidatesTokenCount ?? 0) + (usage?.thoughtsTokenCount ?? 0),
    );
  }

  Future<_GeminiReply> _viaRest(
    String model,
    String systemPrompt,
    String prompt,
    Uint8List? audioBytes,
    String mimeType,
    List<Uint8List> images,
    Schema schema,
    int maxOutputTokens,
    Duration timeout,
    bool quick,
  ) async {
    // A retired (404) or busy (429/5xx) model: try the next one.
    final candidateModels = {model, ..._fallbackModels}.toList();

    GeminiHttpException? lastHttpException;
    for (final candidate in candidateModels) {
      final response = await _http
          .post(
            Uri.parse('$_restBase/$candidate:generateContent'),
            headers: {
              'Content-Type': 'application/json',
              'x-goog-api-key': _apiKey,
            },
            body: jsonEncode({
              'systemInstruction': {
                'parts': [
                  {'text': systemPrompt},
                ],
              },
              'contents': [
                {
                  'role': 'user',
                  'parts': [
                    {'text': prompt},
                    if (audioBytes != null)
                      {
                        'inlineData': {
                          'mimeType': mimeType,
                          'data': base64Encode(audioBytes),
                        },
                      },
                    for (final page in images)
                      {
                        'inlineData': {
                          'mimeType': 'image/jpeg',
                          'data': base64Encode(page),
                        },
                      },
                  ],
                },
              ],
              'generationConfig': {
                'temperature': 0.1,
                'maxOutputTokens': maxOutputTokens,
                'responseMimeType': 'application/json',
                'responseSchema': schema.toJson(),
                if (quick && _canSkipThinking(candidate))
                  'thinkingConfig': {'thinkingBudget': 0},
              },
            }),
          )
          .timeout(timeout);

      final raw = utf8.decode(response.bodyBytes, allowMalformed: true);
      final code = response.statusCode;
      final tryNext = code == 404 || code == 429 || code >= 500;
      if (tryNext && candidate != candidateModels.last) {
        debugPrint(
          '[GeminiJsonClient] Model $candidate returned $code, trying fallback...',
        );
        lastHttpException = GeminiHttpException(response.statusCode, raw);
        continue;
      }
      if (response.statusCode != 200) {
        throw GeminiHttpException(response.statusCode, raw);
      }
      final body = await decodeJsonInBackground(raw);
      final usage = body is Map ? body['usageMetadata'] : null;
      int tokens(String key) =>
          usage is Map ? (usage[key] as num?)?.toInt() ?? 0 : 0;
      final rawCandidates = body is Map ? body['candidates'] : null;
      final parts = rawCandidates is List
          ? (rawCandidates.firstOrNull as Map?)?['content']?['parts']
          : null;
      // Thinking models may return thought parts first; join the text parts.
      final text = parts is! List
          ? ''
          : parts
                .whereType<Map>()
                .where((p) => p['thought'] != true)
                .map((p) => p['text'])
                .whereType<String>()
                .join();
      return _GeminiReply(
        text,
        inputTokens: tokens('promptTokenCount'),
        // Thinking is billed as output.
        outputTokens:
            tokens('candidatesTokenCount') + tokens('thoughtsTokenCount'),
      );
    }
    if (lastHttpException != null) throw lastHttpException;
    return const _GeminiReply('');
  }

  /// Strips any surrounding markdown code fences or prose the model might
  /// have added despite instructions.
  static String extractJson(String text) {
    final trimmed = text.trim();
    if (trimmed.startsWith('{')) return trimmed;
    final start = trimmed.indexOf('{');
    final end = trimmed.lastIndexOf('}');
    if (start != -1 && end > start) return trimmed.substring(start, end + 1);
    return trimmed;
  }
}

/// The model's text and the tokens it was billed for.
class _GeminiReply {
  const _GeminiReply(this.text, {this.inputTokens = 0, this.outputTokens = 0});

  final String text;
  final int inputTokens;
  final int outputTokens;
}

/// A non-200 reply from the Gemini REST API.
class GeminiHttpException implements Exception {
  const GeminiHttpException(this.statusCode, this.body);

  final int statusCode;
  final String body;

  bool get isQuota => statusCode == 429;

  /// Bad/blocked key, API disabled, or unknown model.
  bool get isNotConfigured =>
      statusCode == 401 ||
      statusCode == 403 ||
      statusCode == 404 ||
      (statusCode == 400 && body.contains('API_KEY'));

  /// True if the Generative Language API is disabled in the Google Cloud project.
  bool get isServiceDisabled =>
      body.contains('SERVICE_DISABLED') ||
      body.contains('has not been used in project');

  /// True if the key has restrictions blocking this API.
  bool get isKeyBlocked => body.contains('API_KEY_SERVICE_BLOCKED');

  /// Human-readable error message from the Google API error response, if available.
  String? get apiErrorMessage {
    try {
      final decoded = jsonDecode(body);
      if (decoded is Map && decoded['error'] is Map) {
        final msg = decoded['error']['message'];
        if (msg is String && msg.isNotEmpty) return msg;
      }
    } catch (_) {}
    return null;
  }

  @override
  String toString() {
    final snippet = body.length > 300 ? '${body.substring(0, 300)}…' : body;
    return 'GeminiHttpException($statusCode): $snippet';
  }
}
