import 'dart:async';

import 'package:firebase_ai/firebase_ai.dart';

import 'package:doctor_management_app/core/services/gateway_client.dart';
import 'package:doctor_management_app/core/utils/pii_scrub.dart';

/// Helper for calling Gemini through the CruDoc API gateway.
///
/// Builds Gemini REST `generateContent` bodies using `firebase_ai` `toJson()`
/// serializers where available and extracts text, function calls, and token
/// usage from the REST response map.
abstract final class GatewayGemini {
  /// Sends a `POST /v1/gemini/generate` request and returns the raw REST
  /// response map (already unmasked by the gateway).
  static Future<Map<String, dynamic>> generate({
    required String model,
    String? systemInstruction,
    required List<Map<String, dynamic>> contents,
    Map<String, dynamic>? generationConfig,
    List<Map<String, dynamic>>? tools,
    Map<String, dynamic>? toolConfig,
    List<String>? maskNames,
    bool scrub = true,
    String? clinicId,
    Duration? timeout,
    GatewayClient? client,
  }) {
    final body = _buildBody(
      model: model,
      systemInstruction: systemInstruction,
      contents: contents,
      generationConfig: generationConfig,
      tools: tools,
      toolConfig: toolConfig,
      maskNames: maskNames,
      scrub: scrub,
    );
    return (client ?? GatewayClient.instance).postJson(
      '/v1/gemini/generate',
      body,
      clinicId: clinicId,
      timeout: timeout,
    );
  }

  /// Sends a `POST /v1/gemini/stream` request and yields each SSE JSON chunk
  /// (already unmasked by the gateway).
  static Stream<Map<String, dynamic>> stream({
    required String model,
    String? systemInstruction,
    required List<Map<String, dynamic>> contents,
    Map<String, dynamic>? generationConfig,
    List<Map<String, dynamic>>? tools,
    Map<String, dynamic>? toolConfig,
    List<String>? maskNames,
    bool scrub = true,
    String? clinicId,
    Duration? timeout,
    GatewayClient? client,
  }) {
    final body = _buildBody(
      model: model,
      systemInstruction: systemInstruction,
      contents: contents,
      generationConfig: generationConfig,
      tools: tools,
      toolConfig: toolConfig,
      maskNames: maskNames,
      scrub: scrub,
    );
    return (client ?? GatewayClient.instance).postSse(
      '/v1/gemini/stream',
      body,
      clinicId: clinicId,
      timeout: timeout,
    );
  }

  static Map<String, dynamic> _buildBody({
    required String model,
    String? systemInstruction,
    required List<Map<String, dynamic>> contents,
    Map<String, dynamic>? generationConfig,
    List<Map<String, dynamic>>? tools,
    Map<String, dynamic>? toolConfig,
    List<String>? maskNames,
    bool scrub = true,
  }) {
    final cleanNames = maskNames
        ?.map((n) => n.trim())
        .where((n) => n.isNotEmpty)
        .toList();
    return {
      'model': model,
      'contents': scrub
          ? _scrubbed(contents, cleanNames ?? const []) as List
          : contents,
      if (systemInstruction != null && systemInstruction.isNotEmpty)
        'systemInstruction': {
          'parts': [
            {'text': systemInstruction},
          ],
        },
      if (generationConfig != null && generationConfig.isNotEmpty)
        'generationConfig': generationConfig,
      if (tools != null && tools.isNotEmpty) 'tools': tools,
      if (toolConfig != null && toolConfig.isNotEmpty) 'toolConfig': toolConfig,
      if (cleanNames != null && cleanNames.isNotEmpty)
        'mask': {'names': cleanNames},
    };
  }

  /// A copy of [v] with every string run through [scrubPii] (system prompts
  /// are developer text and are left alone). Inline audio and image data and thought
  /// signatures are skipped.
  static Object? _scrubbed(Object? v, List<String> names) => switch (v) {
    String() => scrubPii(v, names: names),
    List() => [for (final e in v) _scrubbed(e, names)],
    Map() => {
      for (final e in v.entries)
        e.key: e.key == 'inlineData' ||
                e.key == 'inline_data' ||
                e.key == 'thoughtSignature'
            ? e.value
            : _scrubbed(e.value, names),
    },
    _ => v,
  };

  /// Converts [Content] instances to REST JSON using `Content.toJson()`.
  static List<Map<String, dynamic>> contentsFrom(Iterable<Content> contents) => [
    for (final c in contents) Map<String, dynamic>.from(c.toJson()),
  ];

  /// Converts [GenerationConfig] to REST JSON using `GenerationConfig.toJson()`.
  static Map<String, dynamic> configFrom(GenerationConfig config) =>
      Map<String, dynamic>.from(config.toJson());

  /// Converts [FunctionDeclaration] items into a REST `Tool` map using
  /// `Tool.functionDeclarations(...).toJson()`.
  static Map<String, dynamic> functionTool(
    List<FunctionDeclaration> declarations,
  ) => Map<String, dynamic>.from(Tool.functionDeclarations(declarations).toJson());

  /// Joins non-thought text parts from the first candidate in [resp].
  static String textOf(Map resp) {
    final parts = _firstCandidateParts(resp);
    if (parts == null) return '';
    return parts
        .whereType<Map>()
        .where((p) => p['thought'] != true)
        .map((p) => p['text'])
        .whereType<String>()
        .join();
  }

  /// Extracts `functionCall` objects from the first candidate's parts in [resp].
  static List<Map<String, dynamic>> functionCallsOf(Map resp) {
    final parts = _firstCandidateParts(resp);
    if (parts == null) return const [];
    final calls = <Map<String, dynamic>>[];
    for (final part in parts) {
      if (part is Map && part['functionCall'] is Map) {
        calls.add(Map<String, dynamic>.from(part['functionCall'] as Map));
      }
    }
    return calls;
  }

  /// Returns the first candidate's `content` map, useful for preserving
  /// `functionCall` and `thoughtSignature` parts in multi-turn chat history.
  static Map<String, dynamic>? candidateContentOf(Map resp) {
    final candidates = resp['candidates'];
    if (candidates is! List || candidates.isEmpty) return null;
    final first = candidates.first;
    if (first is! Map) return null;
    final content = first['content'];
    if (content is! Map) return null;
    return Map<String, dynamic>.from(content);
  }

  /// Extracts prompt and output (candidates + thoughts) token counts from [resp].
  static ({int inputTokens, int outputTokens}) usageOf(Map resp) {
    final usage = resp['usageMetadata'];
    if (usage is! Map) return (inputTokens: 0, outputTokens: 0);
    int tok(String key) => (usage[key] as num?)?.toInt() ?? 0;
    return (
      inputTokens: tok('promptTokenCount'),
      outputTokens: tok('candidatesTokenCount') + tok('thoughtsTokenCount'),
    );
  }

  static List<dynamic>? _firstCandidateParts(Map resp) {
    final candidates = resp['candidates'];
    if (candidates is! List || candidates.isEmpty) return null;
    final first = candidates.first;
    if (first is! Map) return null;
    final content = first['content'];
    if (content is! Map) return null;
    final parts = content['parts'];
    return parts is List ? parts : null;
  }
}
