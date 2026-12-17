import 'package:firebase_ai/firebase_ai.dart';
import 'package:flutter/foundation.dart';

import 'package:doctor_management_app/core/services/ai_consent.dart';
import 'package:doctor_management_app/core/services/api_usage_service.dart';
import 'package:doctor_management_app/core/services/gateway_client.dart';
import 'package:doctor_management_app/core/services/gateway_gemini.dart';
import 'package:doctor_management_app/core/services/gemini_json_client.dart';
import 'package:doctor_management_app/core/utils/pii_scrub.dart';
import 'package:doctor_management_app/features/patients/data/providers/patient_providers.dart';

import 'package:doctor_management_app/features/ai_tools/core/ai_tool.dart';
import 'package:doctor_management_app/features/ai_tools/core/ai_tool_executor.dart';
import 'package:doctor_management_app/features/ai_tools/core/ai_tool_registry.dart';

/// One step the agent took, for the UI (tool chips, Undo buttons).
class AiAgentStep {
  const AiAgentStep(this.tool, this.args, this.result);
  final String tool;
  final Map<String, Object?> args;
  final AiToolResult result;
}

class AiAgentReply {
  const AiAgentReply({required this.text, required this.steps});

  /// What the model says back to the user.
  final String text;
  final List<AiAgentStep> steps;

  /// Undo for every write that ran, newest first.
  List<Future<void> Function()> get undos => [
    for (final s in steps.reversed)
      if (s.result.undo != null) s.result.undo!,
  ];
}

/// Keeps patient names on the phone. Each word of a known name (3 or more
/// letters) is swapped for a stable token ("P1", "P2"...) before text or a
/// tool result goes to the model, and swapped back in what the model says
/// and in the arguments it sends to tools, so "open P1" still finds the
/// patient. Names are learned from the patient list and from tool results.
class AiNameMask {
  final _tokenOf = <String, String>{};
  final _wordOf = <String, String>{};

  static final _word = RegExp(r'[\p{L}\p{M}]{3,}', unicode: true);
  static final _token = RegExp(
    r'(?<![\p{L}\p{N}])P(\d+)(?![\p{L}\p{N}])',
    unicode: true,
  );
  static const _nameKeys = {
    'patientName',
    'recipientName',
    'firstName',
    'lastName',
  };

  void learn(String name) {
    for (final m in _word.allMatches(name)) {
      final w = m[0]!;
      _tokenOf.putIfAbsent(w.toLowerCase(), () {
        final t = 'P${_tokenOf.length + 1}';
        _wordOf[t] = w;
        return t;
      });
    }
  }

  void clear() {
    _tokenOf.clear();
    _wordOf.clear();
  }

  /// Text for the model: known name words become tokens.
  String out(String text) => text.replaceAllMapped(
    _word,
    (m) => _tokenOf[m[0]!.toLowerCase()] ?? m[0]!,
  );

  /// A tool result for the model: names learned, then masked; phone numbers,
  /// e-mails and ID numbers inside text removed. Id fields are left alone.
  Object? outJson(Object? v) {
    _learnFrom(v);
    return _walk(v, (s) => out(scrubPii(s)));
  }

  /// Text from the model with the tokens turned back into names.
  String back(String text) =>
      text.replaceAllMapped(_token, (m) => _wordOf[m[0]!] ?? m[0]!);

  /// Tool arguments from the model with the tokens turned back into names.
  Map<String, Object?> backArgs(Map<String, Object?> args) =>
      _walk(args, back) as Map<String, Object?>;

  void _learnFrom(Object? v) {
    if (v is Map) {
      final isPatient =
          v.containsKey('patientId') || v.containsKey('phoneLast4');
      for (final e in v.entries) {
        final val = e.value;
        if (val is String &&
            (_nameKeys.contains(e.key) || (isPatient && e.key == 'name'))) {
          learn(val);
        } else {
          _learnFrom(val);
        }
      }
    } else if (v is List) {
      v.forEach(_learnFrom);
    }
  }

  static Object? _walk(Object? v, String Function(String) f) => switch (v) {
    String() => f(v),
    List() => [for (final e in v) _walk(e, f)],
    Map() => <String, Object?>{
      for (final e in v.entries)
        '${e.key}':
            (e.key == 'id' || '${e.key}'.endsWith('Id')) && e.value is String
            ? e.value
            : _walk(e.value, f),
    },
    _ => v,
  };
}

/// Runs a request through Gemini with function calling: send tools, run the
/// calls the model asks for, feed results back, until it answers in text or
/// [maxSteps] tool rounds pass. Keeps chat history between [send] calls.
class AiAgent {
  AiAgent({
    required this.registry,
    required this.executor,
    this.maxSteps = 8,
    GeminiJsonClient? modelSource,
  }) : _modelSource = modelSource ?? GeminiJsonClient();

  final AiToolRegistry registry;
  final AiToolExecutor executor;
  final int maxSteps;
  final GeminiJsonClient _modelSource;

  final List<Content> _history = [];
  final List<Map<String, dynamic>> _gatewayHistory = [];
  final _mask = AiNameMask();

  void reset() {
    _history.clear();
    _gatewayHistory.clear();
    _mask.clear();
  }

  /// Teaches the mask every patient name on the phone, so the user's own
  /// words are masked before the first tool result is back.
  Future<void> _learnPatients(AiToolContext ctx) async {
    try {
      final all = await ctx
          .read(patientsStreamProvider.future)
          .timeout(const Duration(seconds: 3));
      for (final p in all) {
        _mask.learn(p.fullName);
      }
    } catch (e) {
      debugPrint('[AiAgent] patient names not loaded: $e');
    }
  }

  static String systemPrompt(AiToolContext ctx) {
    final today = DateTime.now();
    final d =
        '${today.year}-${today.month.toString().padLeft(2, '0')}-${today.day.toString().padLeft(2, '0')}';
    return '''
You are the assistant inside CruDoc, a clinic management app used in India.
You act only through the tools you are given. Today is $d (local time, India).
Rules:
- Write tools need IDs. Find the patient/appointment first with a find or list tool.
- If a search returns more than one match, ask the user which one. Never guess.
- Never invent clinical facts, doses, fees or dates the user did not give.
- If a tool says the user declined, stop and say so.
- If you lack a tool for something, say what the user can open instead.
- Answer in one or two short sentences, in the user's language (English, Hindi or Marathi).
- Times are 24-hour HH:MM in tool calls; dates are YYYY-MM-DD.
${ctx.screen == null ? '' : 'The user is on the "${ctx.screen}" screen.'}
${ctx.openPatientId == null ? '' : 'The open patient has id ${ctx.openPatientId}; "this patient" means them.'}
''';
  }

  Future<AiAgentReply> send(
    AiToolContext ctx,
    String userText, {
    Set<AiToolGroup>? groups,
  }) async {
    if (!await AiConsent.granted) throw const AiConsentRequired();
    await _learnPatients(ctx);

    final tools = registry.forRequest(
      ctx,
      groups: groups ?? AiToolRegistry.groupsForScreen(ctx.screen),
    );
    if (GatewayClient.instance.enabled) {
      return _sendViaGateway(ctx, userText, tools);
    }
    final model = FirebaseAI.googleAI().generativeModel(
      model: await _modelSource.modelName(),
      systemInstruction: Content.system(systemPrompt(ctx)),
      generationConfig: GenerationConfig(temperature: 0.1),
      tools: [
        Tool.functionDeclarations([for (final t in tools) t.toDeclaration()]),
      ],
    );

    _history.add(Content.text(_mask.out(userText)));
    final steps = <AiAgentStep>[];

    for (var round = 0; round <= maxSteps; round++) {
      final GenerateContentResponse response;
      try {
        response = await model.generateContent(_history);
      } catch (e) {
        ApiUsage.record(ApiService.gemini, feature: 'ai_agent', error: true);
        rethrow;
      }
      final usage = response.usageMetadata;
      ApiUsage.record(
        ApiService.gemini,
        feature: 'ai_agent',
        inputTokens: usage?.promptTokenCount ?? 0,
        outputTokens: usage?.candidatesTokenCount ?? 0,
      );

      final candidate = response.candidates.firstOrNull;
      if (candidate == null) break;
      _history.add(candidate.content);

      final calls = response.functionCalls.toList();
      if (calls.isEmpty) {
        return AiAgentReply(
          text: _mask.back(response.text?.trim() ?? ''),
          steps: steps,
        );
      }
      if (round == maxSteps) break;

      final responses = <FunctionResponse>[];
      for (final call in calls) {
        final args = _mask.backArgs(call.args);
        final result = await executor.execute(ctx, call.name, args);
        steps.add(AiAgentStep(call.name, args, result));
        responses.add(
          FunctionResponse(
            call.name,
            _mask.outJson(result.toModelJson())! as Map<String, Object?>,
            id: call.id,
          ),
        );
      }
      _history.add(Content.functionResponses(responses));
    }

    debugPrint('[AiAgent] stopped after $maxSteps tool rounds');
    return AiAgentReply(
      text: steps.isEmpty
          ? 'Sorry, I could not do that.'
          : 'I stopped partway. Check what was done.',
      steps: steps,
    );
  }

  Future<AiAgentReply> _sendViaGateway(
    AiToolContext ctx,
    String userText,
    List<AiTool> tools,
  ) async {
    final modelName = await _modelSource.modelName();
    final sys = systemPrompt(ctx);
    final genConfig = GatewayGemini.configFrom(
      GenerationConfig(temperature: 0.1),
    );
    final restTools = tools.isEmpty
        ? null
        : [
            GatewayGemini.functionTool([
              for (final t in tools) t.toDeclaration(),
            ]),
          ];

    _gatewayHistory.add(
      Map<String, dynamic>.from(Content.text(_mask.out(userText)).toJson()),
    );
    final steps = <AiAgentStep>[];

    for (var round = 0; round <= maxSteps; round++) {
      final Map<String, dynamic> resp;
      try {
        resp = await GatewayGemini.generate(
          model: modelName,
          systemInstruction: sys,
          contents: _gatewayHistory,
          generationConfig: genConfig,
          tools: restTools,
          // The agent masks names itself; a phone number the user dictates
          // for a new patient must reach the create tool.
          scrub: false,
        );
      } catch (e) {
        ApiUsage.record(ApiService.gemini, feature: 'ai_agent', error: true);
        rethrow;
      }
      final usage = GatewayGemini.usageOf(resp);
      ApiUsage.record(
        ApiService.gemini,
        feature: 'ai_agent',
        inputTokens: usage.inputTokens,
        outputTokens: usage.outputTokens,
      );

      final candidateContent = GatewayGemini.candidateContentOf(resp);
      if (candidateContent == null) break;
      _gatewayHistory.add(candidateContent);

      final calls = GatewayGemini.functionCallsOf(resp);
      if (calls.isEmpty) {
        return AiAgentReply(
          text: _mask.back(GatewayGemini.textOf(resp).trim()),
          steps: steps,
        );
      }
      if (round == maxSteps) break;

      final responses = <FunctionResponse>[];
      for (final call in calls) {
        final name = call['name'] as String? ?? '';
        final rawArgs = call['args'];
        final args = _mask.backArgs(
          rawArgs is Map
              ? rawArgs.cast<String, Object?>()
              : <String, Object?>{},
        );
        final result = await executor.execute(ctx, name, args);
        steps.add(AiAgentStep(name, args, result));
        responses.add(
          FunctionResponse(
            name,
            _mask.outJson(result.toModelJson())! as Map<String, Object?>,
            id: call['id'] as String?,
          ),
        );
      }
      _gatewayHistory.add(
        Map<String, dynamic>.from(
          Content.functionResponses(responses).toJson(),
        ),
      );
    }

    debugPrint('[AiAgent] stopped after $maxSteps tool rounds');
    return AiAgentReply(
      text: steps.isEmpty
          ? 'Sorry, I could not do that.'
          : 'I stopped partway. Check what was done.',
      steps: steps,
    );
  }
}
