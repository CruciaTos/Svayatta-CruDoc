// lib/features/radiology/ai/rad_ai.dart
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:http/http.dart' as http;
import 'package:uuid/uuid.dart';

import 'package:doctor_management_app/core/services/ai_consent.dart';
import 'package:doctor_management_app/core/services/gemini_json_client.dart';
import 'package:doctor_management_app/core/services/api_gateway.dart';
import 'package:doctor_management_app/core/services/api_usage_service.dart';
import 'package:doctor_management_app/core/utils/json_isolate.dart';
import 'package:doctor_management_app/features/radiology/ai/finding_kinds.dart';
import 'package:doctor_management_app/features/radiology/ai/xray_prompt.dart';
import 'package:doctor_management_app/features/radiology/ai/xray_ai_server.dart';
import 'package:doctor_management_app/features/radiology/ai/xray_reply.dart';
import 'package:doctor_management_app/features/radiology/data/radiology_models.dart'
    show RadModality;

export 'package:doctor_management_app/features/radiology/ai/finding_kinds.dart';

// Regulatory note: AI findings shown to clinicians may fall under India's
// CDSCO Software-as-a-Medical-Device rules. Keep them clearly labelled as
// suggestions that need confirmation.

/// One finding on an X-ray: suggested by the AI, or marked by the dentist.
class RadAiFinding {
  const RadAiFinding({
    required this.id,
    required this.kind,
    required this.label,
    required this.confidence,
    this.box,
    this.tooth = '',
    this.status = 'pending',
    this.surface = '',
    this.boneLossMm,
    this.chartId = '',
    this.decayDepth = '',
    this.boneGrade = '',
    this.boneShape = '',
  });

  final String id;
  final RadAiKind kind;
  final String label; // "Distal caries", "Horizontal bone loss ~30%"
  final double confidence; // 0..1
  final Rect? box; // normalised 0..1 on the image, null if none
  final String tooth; // FDI or ''
  final String status; // 'pending' | 'accepted' | 'rejected' | 'edited'
  final String surface; // M/O/D/B/L letters or ''
  final double? boneLossMm;

  /// The tooth chart entry made from it; empty when it is not in the chart.
  final String chartId;

  /// What the dentist picked by hand, as enum names (see finding_kinds.dart);
  /// empty when not said. A name from a newer version is kept as it is.
  final String decayDepth, boneGrade, boneShape;

  /// Waiting for the dentist (an edit alone does not accept it).
  bool get isPending => status == 'pending' || status == 'edited';
  bool get isAccepted => status == 'accepted';
  bool get isRejected => status == 'rejected';
  bool get isEdited => status == 'edited';

  RadAiFinding copyWith({
    String? id,
    RadAiKind? kind,
    String? label,
    double? confidence,
    Rect? box,
    String? tooth,
    String? status,
    String? surface,
    double? boneLossMm,
    String? chartId,
    String? decayDepth,
    String? boneGrade,
    String? boneShape,
  }) => RadAiFinding(
    id: id ?? this.id,
    kind: kind ?? this.kind,
    label: label ?? this.label,
    confidence: confidence ?? this.confidence,
    box: box ?? this.box,
    tooth: tooth ?? this.tooth,
    status: status ?? this.status,
    surface: surface ?? this.surface,
    boneLossMm: boneLossMm ?? this.boneLossMm,
    chartId: chartId ?? this.chartId,
    decayDepth: decayDepth ?? this.decayDepth,
    boneGrade: boneGrade ?? this.boneGrade,
    boneShape: boneShape ?? this.boneShape,
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'kind': kind.name,
    'label': label,
    'confidence': confidence,
    'box': box == null ? null : [box!.left, box!.top, box!.right, box!.bottom],
    'tooth': tooth,
    'status': status,
    'surface': surface,
    'boneLossMm': boneLossMm,
    if (chartId.isNotEmpty) 'chartId': chartId,
    if (decayDepth.isNotEmpty) 'decayDepth': decayDepth,
    if (boneGrade.isNotEmpty) 'boneGrade': boneGrade,
    if (boneShape.isNotEmpty) 'boneShape': boneShape,
  };

  /// A value of the wrong type is left out, never the whole finding.
  factory RadAiFinding.fromJson(Map<String, dynamic> j) {
    double? number(Object? v) => v is num ? v.toDouble() : null;
    Rect? parseBox(dynamic b) {
      if (b is List && b.length == 4 && b.every((v) => v is num)) {
        final n0 = (b[0] as num).toDouble().clamp(0.0, 1.0);
        final n1 = (b[1] as num).toDouble().clamp(0.0, 1.0);
        final n2 = (b[2] as num).toDouble().clamp(0.0, 1.0);
        final n3 = (b[3] as num).toDouble().clamp(0.0, 1.0);
        final x0 = math.min(n0, n2);
        final x1 = math.max(n0, n2);
        final y0 = math.min(n1, n3);
        final y1 = math.max(n1, n3);
        return Rect.fromLTRB(x0, y0, x1, y1);
      }
      return null;
    }

    return RadAiFinding(
      id: j['id'] as String? ?? const Uuid().v4(),
      kind: RadAiKind.fromName(j['kind']),
      label: '${j['label'] ?? ''}',
      confidence: number(j['confidence'])?.clamp(0.0, 1.0) ?? 0.0,
      box: parseBox(j['box']),
      tooth: '${j['tooth'] ?? ''}'.trim(),
      status: j['status'] as String? ?? 'pending',
      surface: '${j['surface'] ?? ''}',
      boneLossMm: number(j['boneLossMm']),
      chartId: '${j['chartId'] ?? ''}',
      decayDepth: '${j['decayDepth'] ?? ''}',
      boneGrade: '${j['boneGrade'] ?? ''}',
      boneShape: '${j['boneShape'] ?? ''}',
    );
  }
}

/// Decay depth and bone grade are the dentist's to say, never a model's.
const _noHandDetail = {'decayDepth': '', 'boneGrade': '', 'boneShape': ''};

/// Abstract contract for radiology second reading.
abstract class RadAiProvider {
  bool get connected;

  /// Which model answered last, kept with every reading.
  String get model;
  Future<List<RadAiFinding>> secondRead(
    Uint8List pngPixelsOnly, {
    required String modality,
  });
}

/// Fallback provider used when no API key is configured.
class NoAiProvider implements RadAiProvider {
  @override
  bool get connected => false;

  @override
  String get model => '';

  @override
  Future<List<RadAiFinding>> secondRead(
    Uint8List pngPixelsOnly, {
    required String modality,
  }) async {
    throw StateError('No AI key connected');
  }
}

/// Reads the Gemini API key from environment, dart-defines, or `.env.local`.
String resolveGeminiApiKey() {
  const envKey = String.fromEnvironment('GEMINI_API_KEY');
  if (envKey.isNotEmpty) return envKey;
  final platKey = Platform.environment['GEMINI_API_KEY'];
  if (platKey != null && platKey.isNotEmpty) return platKey;
  try {
    final file = File('.env.local');
    if (file.existsSync()) {
      for (final line in file.readAsLinesSync()) {
        final i = line.indexOf('=');
        if (line.trim().startsWith('#') || i <= 0) continue;
        if (line.substring(0, i).trim() == 'GEMINI_API_KEY') {
          final val = line.substring(i + 1).trim();
          if (val.isNotEmpty) return val;
        }
      }
    }
  } catch (_) {}
  return '';
}

/// Real AI second reader calling Gemini 3.5 Flash via REST.
class GeminiRadAiProvider implements RadAiProvider {
  GeminiRadAiProvider({String? apiKey, http.Client? client})
    : _apiKey = apiKey ?? resolveGeminiApiKey(),
      _http = client ?? ApiGateway.client();

  final String _apiKey;
  final http.Client _http;

  @override
  bool get connected => ApiGateway.enabled || _apiKey.isNotEmpty;

  @override
  String get model => GeminiJsonClient.fallbackModel;

  @override
  Future<List<RadAiFinding>> secondRead(
    Uint8List pngPixelsOnly, {
    required String modality,
  }) async {
    if (!connected) throw StateError('No AI key connected');
    if (!await AiConsent.granted) throw const AiConsentRequired();

    final String text;
    final uri = Uri.parse(
      'https://generativelanguage.googleapis.com/v1beta/models/$model:generateContent',
    );

    final response = await _http
        .post(
          uri,
          headers: {
            'Content-Type': 'application/json',
            'x-goog-api-key': _apiKey,
          },
          body: jsonEncode({
            'systemInstruction': {
              'parts': [
                {'text': kXraySystemPrompt},
              ],
            },
            'contents': [
              {
                'role': 'user',
                'parts': [
                  {'text': xrayPrompt(modality)},
                  {
                    'inlineData': {
                      'mimeType': 'image/png',
                      'data': base64Encode(pngPixelsOnly),
                    },
                  },
                ],
              },
            ],
            'generationConfig': {
              'temperature': 0.1,
              'maxOutputTokens': 4096,
              'responseMimeType': 'application/json',
            },
          }),
        )
        .timeout(const Duration(seconds: 45));

    final raw = utf8.decode(response.bodyBytes, allowMalformed: true);
    ApiUsage.recordGeminiRest(
      response.statusCode,
      raw,
      feature: 'radiology_ai',
    );
    if (response.statusCode != 200) {
      throw GeminiHttpException(response.statusCode, raw);
    }

    final body = await decodeJsonInBackground(raw);
    final rawCandidates = body is Map ? body['candidates'] : null;
    final parts = rawCandidates is List
        ? (rawCandidates.firstOrNull as Map?)?['content']?['parts']
        : null;
    if (parts is! List) throw const FormatException('The AI gave no answer.');

    text = parts
        .whereType<Map>()
        .where((p) => p['thought'] != true)
        .map((p) => p['text'])
        .whereType<String>()
        .join();

    return [
      for (final f in findingsInReply(text).take(20))
        RadAiFinding.fromJson({...f, ..._noHandDetail}),
    ];
  }
}

/// Our own X-ray AI ([XrayAiServer]).
class OwnRadAiProvider implements RadAiProvider {
  OwnRadAiProvider({XrayAiServer? server}) : _server = server ?? XrayAiServer();

  final XrayAiServer _server;

  @override
  bool get connected => true;

  @override
  String model = '';

  @override
  Future<List<RadAiFinding>> secondRead(
    Uint8List pngPixelsOnly, {
    required String modality,
  }) async {
    if (!await AiConsent.granted) throw const AiConsentRequired();
    // The server knows the short names ("OPG", not "Panoramic (OPG)").
    final short =
        RadModality.values
            .where((m) => m.label == modality)
            .firstOrNull
            ?.short ??
        modality;
    // A picture it would turn away does not leave the device.
    final status = await _server.status();
    if (status.findingsOff) {
      throw const XrayAiException(501, task: 'findings');
    }
    final reads = status.findings?.modalities ?? const [];
    if (reads.isNotEmpty && !reads.contains(short)) {
      throw const XrayAiException(422, task: 'findings', code: 'modality');
    }
    final (name, answer) = await _server.send('findings', pngPixelsOnly, {
      'modality': short,
    });
    model = name;
    return [
      // "other" too: the server says so, with a label, when its model is not
      // sure enough of what a thing is to name it.
      for (final f in findingsInReply(
        answer,
        kinds: {for (final k in RadAiKind.values) k.name},
      ))
        // Every finding waits for the dentist, whatever the server says.
        RadAiFinding.fromJson({
          ...f,
          ..._noHandDetail,
          'status': 'pending',
          'chartId': '',
        }),
    ];
  }
}

/// Provider for the AI second reader: our own X-ray AI once its address is
/// set (XRAY_AI_URL), else what the app had before. None in a build with
/// XRAY_AI=off.
final radAiProviderProvider = Provider<RadAiProvider>((ref) {
  if (XrayAiServer.off) return NoAiProvider();
  if (XrayAiServer.enabled) return OwnRadAiProvider();
  final key = resolveGeminiApiKey();
  if (key.isEmpty && !ApiGateway.enabled) return NoAiProvider();
  return GeminiRadAiProvider(apiKey: key);
});

/// Whether the findings' boxes are drawn on the image.
final radShowMarksProvider = StateProvider<bool>((ref) => true);
