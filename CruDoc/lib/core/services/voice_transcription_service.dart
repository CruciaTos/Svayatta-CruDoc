import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';
import 'package:record/record.dart';
import 'package:uuid/uuid.dart';
import 'package:firebase_ai/firebase_ai.dart';
import 'package:doctor_management_app/core/services/ai_consent.dart';
import 'package:doctor_management_app/core/services/callable_client.dart';
import 'package:doctor_management_app/core/services/api_usage_service.dart';
import 'package:doctor_management_app/core/services/gateway_client.dart';
import 'package:doctor_management_app/core/services/gateway_gemini.dart';
import 'package:doctor_management_app/core/services/gemini_json_client.dart';
import 'package:doctor_management_app/core/utils/json_isolate.dart';

/// Exception thrown when audio recording or transcription fails.
class VoiceTranscriptionException implements Exception {
  final String message;
  const VoiceTranscriptionException(this.message);

  @override
  String toString() => message;
}

/// Service that handles microphone audio recording and speech-to-text
/// transcription using Gemini 2.0 Flash multimodal audio processing.
class VoiceTranscriptionService {
  VoiceTranscriptionService._();
  static final instance = VoiceTranscriptionService._();

  final AudioRecorder _recorder = AudioRecorder();
  String? _currentAudioPath;
  DateTime? _recordingStartTime;

  // gemini-2.0-flash was shut down on 1 Jun 2026; every call to it failed.
  static const String _model = GeminiJsonClient.fallbackModel;
  static const String _baseUrl =
      'https://generativelanguage.googleapis.com/v1beta/models';

  /// Resolves optional developer Gemini key via explicit --dart-define.
  /// NOTE: Firebase client key is NEVER used as a fallback to prevent secret misuse.
  String get _apiKey {
    const envKey = String.fromEnvironment('GEMINI_API_KEY');
    return envKey;
  }

  /// Checks if microphone permission is granted. Requests permission if not.
  Future<bool> hasPermission() async {
    try {
      return await _recorder.hasPermission();
    } catch (e) {
      debugPrint('[VoiceTranscriptionService] Permission check error: $e');
      return false;
    }
  }

  /// Starts recording microphone audio to a local AAC file.
  Future<void> startRecording() async {
    try {
      final hasPerm = await hasPermission();
      if (!hasPerm) {
        throw const VoiceTranscriptionException(
          'Microphone permission was denied. Please allow microphone access in Settings.',
        );
      }

      // If already recording, stop first
      if (await _recorder.isRecording()) {
        await _recorder.stop();
      }

      final tempDir = await getTemporaryDirectory();
      final id = const Uuid().v4();
      _currentAudioPath = '${tempDir.path}/chat_voice_$id.m4a';
      _recordingStartTime = DateTime.now();

      await _recorder.start(
        const RecordConfig(
          encoder: AudioEncoder.aacLc,
          bitRate: 64000,
          sampleRate: 16000,
          numChannels: 1,
        ),
        path: _currentAudioPath!,
      );
    } catch (e) {
      debugPrint('[VoiceTranscriptionService] Start recording failed: $e');
      if (e is VoiceTranscriptionException) rethrow;
      throw VoiceTranscriptionException('Could not start recording: $e');
    }
  }

  /// Retrieves the current audio amplitude for waveform visualization.
  Future<Amplitude> getAmplitude() async {
    try {
      return await _recorder.getAmplitude();
    } catch (_) {
      return Amplitude(current: -160.0, max: -160.0);
    }
  }

  /// Stops audio recording, validates audio length, and transcribes the speech.
  Future<String> stopAndTranscribe() async {
    try {
      final audioPath = await _recorder.stop();
      final path = audioPath ?? _currentAudioPath;

      if (path == null) {
        throw const VoiceTranscriptionException('No audio recording found.');
      }

      final file = File(path);
      if (!await file.exists()) {
        throw const VoiceTranscriptionException(
          'Audio file could not be found.',
        );
      }

      final fileSizeBytes = await file.length();
      final duration = _recordingStartTime != null
          ? DateTime.now().difference(_recordingStartTime!)
          : Duration.zero;

      // Validate audio length and minimum bytes
      if (duration.inMilliseconds < 400 || fileSizeBytes < 800) {
        throw const VoiceTranscriptionException(
          'Recording was too short. Please hold the mic and speak clearly.',
        );
      }

      final audioBytes = await file.readAsBytes();

      // Transcribe via Gemini
      final transcript = await _transcribeAudio(audioBytes);

      // Clean up temporary audio file
      try {
        await file.delete();
      } catch (_) {}

      if (transcript.trim().isEmpty) {
        throw const VoiceTranscriptionException(
          'No clear speech detected. Please speak louder or closer to the microphone.',
        );
      }

      return transcript.trim();
    } catch (e) {
      debugPrint('[VoiceTranscriptionService] Stop & transcribe failed: $e');
      if (e is VoiceTranscriptionException) rethrow;
      throw VoiceTranscriptionException('Voice transcription failed: $e');
    } finally {
      _currentAudioPath = null;
      _recordingStartTime = null;
    }
  }

  /// Cancels and deletes the current audio recording without transcribing.
  Future<void> cancelRecording() async {
    try {
      if (await _recorder.isRecording()) {
        await _recorder.stop();
      }
      if (_currentAudioPath != null) {
        final file = File(_currentAudioPath!);
        if (await file.exists()) {
          await file.delete();
        }
      }
    } catch (e) {
      debugPrint('[VoiceTranscriptionService] Cancel recording error: $e');
    } finally {
      _currentAudioPath = null;
      _recordingStartTime = null;
    }
  }

  /// Internal speech-to-text transcription engine using Gemini multimodal audio.
  Future<String> _transcribeAudio(Uint8List audioBytes) async {
    if (!await AiConsent.granted) throw const AiConsentRequired();
    const prompt =
        'Transcribe the spoken audio query verbatim. '
        'The speaker is a doctor asking a question or giving a command. '
        'Return ONLY the direct transcribed text. '
        'Do NOT include formatting tags, quotes, explanations, or timestamps.';

    if (GatewayClient.instance.enabled) {
      try {
        final resp = await GatewayGemini.generate(
          model: _model,
          contents: GatewayGemini.contentsFrom([
            Content.multi([
              const TextPart(prompt),
              InlineDataPart('audio/mp4', audioBytes),
            ]),
          ]),
          generationConfig: const {
            'temperature': 0.1,
            'maxOutputTokens': 256,
          },
          timeout: const Duration(seconds: 12),
        );
        final usage = GatewayGemini.usageOf(resp);
        ApiUsage.record(
          ApiService.gemini,
          feature: 'voice_transcription',
          inputTokens: usage.inputTokens,
          outputTokens: usage.outputTokens,
        );
        final text = GatewayGemini.textOf(resp).trim();
        if (text.isNotEmpty) {
          return _cleanTranscript(text);
        }
      } catch (e) {
        ApiUsage.record(
          ApiService.gemini,
          feature: 'voice_transcription',
          error: true,
        );
        debugPrint('[VoiceTranscriptionService] Gateway note: $e');
      }
      return '';
    }

    // Try Firebase AI first
    try {
      final model = FirebaseAI.googleAI().generativeModel(model: _model);

      final audioPart = InlineDataPart('audio/mp4', audioBytes);
      final response = await model
          .generateContent([
            Content.multi([TextPart(prompt), audioPart]),
          ])
          .timeout(const Duration(seconds: 8));

      final text = response.text?.trim() ?? '';
      if (text.isNotEmpty) {
        return _cleanTranscript(text);
      }
    } catch (e) {
      debugPrint('[VoiceTranscriptionService] FirebaseAI note: $e');
    }

    // 2. Production Secure Route: Firebase Cloud Function (Server-Side Secret Management)
    try {
      // CallableClient: the cloud_functions plugin has no Windows build.
      final base64Audio = base64Encode(audioBytes);
      final data = await CallableClient()
          .call('transcribeVoiceAudio', {
            'audioBase64': base64Audio,
            'mimeType': 'audio/mp4',
          })
          .timeout(const Duration(seconds: 12));
      if (data is Map && data['text'] is String) {
        final text = (data['text'] as String).trim();
        if (text.isNotEmpty) {
          return _cleanTranscript(text);
        }
      }
    } catch (e) {
      debugPrint(
        '[VoiceTranscriptionService] Cloud Function transcription note: $e',
      );
    }

    // 3. Optional Direct REST Fallback (only if explicit developer key provided via --dart-define)
    final apiKey = _apiKey;
    if (apiKey.isNotEmpty) {
      try {
        final url = Uri.parse('$_baseUrl/$_model:generateContent?key=$apiKey');
        final base64Audio = base64Encode(audioBytes);

        final response = await http
            .post(
              url,
              headers: {'Content-Type': 'application/json'},
              body: jsonEncode({
                'contents': [
                  {
                    'role': 'user',
                    'parts': [
                      {'text': prompt},
                      {
                        'inline_data': {
                          'mime_type': 'audio/mp4',
                          'data': base64Audio,
                        },
                      },
                    ],
                  },
                ],
                'generationConfig': {
                  'temperature': 0.1,
                  'maxOutputTokens': 256,
                },
              }),
            )
            .timeout(const Duration(seconds: 8));
        ApiUsage.recordGeminiRest(
          response.statusCode,
          response.body,
          feature: 'voice_transcription',
        );

        if (response.statusCode == 200) {
          final body =
              await decodeJsonInBackground(response.body)
                  as Map<String, dynamic>;
          final candidates = body['candidates'] as List<dynamic>?;
          if (candidates != null && candidates.isNotEmpty) {
            final content = candidates[0]['content'] as Map<String, dynamic>?;
            final parts = content?['parts'] as List<dynamic>?;
            if (parts != null && parts.isNotEmpty) {
              final text = parts[0]['text'] as String? ?? '';
              return _cleanTranscript(text);
            }
          }
        }
      } catch (e) {
        debugPrint('[VoiceTranscriptionService] REST fallback error: $e');
      }
    }

    return '';
  }

  String _cleanTranscript(String text) {
    var cleaned = text.trim();
    // Remove surrounding quotes if model returned '"How to add patient"'
    if ((cleaned.startsWith('"') && cleaned.endsWith('"')) ||
        (cleaned.startsWith("'") && cleaned.endsWith("'"))) {
      cleaned = cleaned.substring(1, cleaned.length - 1).trim();
    }
    // Remove potential "Transcript:" prefix
    if (cleaned.toLowerCase().startsWith('transcript:')) {
      cleaned = cleaned.substring(11).trim();
    }
    return cleaned;
  }

  /// Disposes the internal recorder resource.
  void dispose() {
    _recorder.dispose();
  }
}
