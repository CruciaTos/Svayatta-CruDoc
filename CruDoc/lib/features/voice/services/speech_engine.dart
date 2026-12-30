import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:record/record.dart';

import 'package:doctor_management_app/features/voice/domain/voice_pause.dart';
import 'package:doctor_management_app/features/voice/services/voice_timing.dart';
import 'package:doctor_management_app/core/services/api_gateway.dart';
import 'package:doctor_management_app/core/clinic/clinic_session.dart';
import 'package:doctor_management_app/core/services/ai_consent.dart';
import 'package:doctor_management_app/core/services/api_usage_service.dart';
import 'package:doctor_management_app/core/services/callable_client.dart';
import 'package:doctor_management_app/core/services/speech_style.dart';
import 'package:doctor_management_app/core/utils/store_policy.dart';

/// One transcript update. [isFinal] is true once the doctor lets go of the
/// talk key; partials arrive while they are still speaking.
class VoiceTranscript {
  const VoiceTranscript(
    this.text, {
    required this.isFinal,
    this.latencyMs,
    this.source = 'fast',
    this.dictation = false,
    this.settled = false,
  });

  final String text;
  final bool isFinal;

  /// How long the model took to produce this text.
  final int? latencyMs;

  /// Which stream produced this transcript: 'fast' (live) or 'accurate'.
  final String source;

  /// Part of a scribe dictation ([SpeechEngine.startDictation]): a
  /// consultation being written down, not a command.
  final bool dictation;

  /// A quick-lane partial that has held for 250 ms with nothing newer, or
  /// the lane's last words on release: take it as what was said so far.
  final bool settled;

  /// The same update saying [text] instead.
  VoiceTranscript withText(String text) => VoiceTranscript(
    text,
    isFinal: isFinal,
    latencyMs: latencyMs,
    source: source,
    dictation: dictation,
    settled: settled,
  );
}

/// Speech-to-text, always in the cloud (Sarvam saaras:v4): there is no speech
/// model in the app, so voice needs the internet.
///
/// Each utterance is streamed as it's spoken: live partials come back while
/// the doctor talks, and the final shortly after they stop. Phones stream
/// through a Cloud Run relay; the clinic PC through the API gateway or, in
/// development, tool/voice_server/server.py (which can also run Whisper on
/// the PC's own GPU).
class SpeechEngine {
  SpeechEngine._();
  static final instance = SpeechEngine._();

  static const _server = 'http://127.0.0.1:8765';
  static const _sampleRate = 16000;

  /// New audio needed before the next live pass. Every pass on the server
  /// runs large-v3-turbo, so going again every 120 ms only queued live
  /// passes in front of the accurate ones; a fifth of a second is plenty.
  static const _minNewSamples = 3200;

  /// Audio kept from just before the talk key goes down, so the first
  /// word isn't clipped, and after it comes up, for the last syllable.
  static const _prerollSamples = 4800;
  static const _tail = Duration(milliseconds: 150);

  /// Final passes shorter than this ("confirm") use the quicker model.
  static const _shortSeconds = 2.5;

  /// Patient names, passed to the server so it spells them right.
  List<String> hints = const [];
  Process? _serverProcess;

  final _recorder = AudioRecorder();
  final _transcripts = StreamController<VoiceTranscript>.broadcast();

  final _http = http.Client();
  bool _micOn = false;
  final _preroll = <Float32List>[];
  int _prerollCount = 0;
  final _audio = <Float32List>[];
  int _samples = 0;
  int _fastDecodedSamples = 0;
  int _accurateDecodedSamples = 0;
  bool _listening = false;
  int _utterance = 0;
  Future<void>? _initFuture;

  Stream<VoiceTranscript> get transcripts => _transcripts.stream;

  /// Fires when an utterance begins: talk key down or, hands-free, speech.
  Stream<void> get utteranceStarts => _starts.stream;
  final _starts = StreamController<void>.broadcast();

  /// How loud the mic is right now while listening, 0–1, for the pill's
  /// sound bars.
  final level = ValueNotifier<double>(0);

  /// Hands-free: always listening, utterances cut at pauses.
  bool get handsFree => _handsFree;
  bool _handsFree = false;
  bool _starting = false;
  double _noise = 0.01;
  DateTime? _lastVoice;
  DateTime? _began;
  static const _endSilence = Duration(milliseconds: 700);
  static const _maxUtterance = Duration(seconds: 15);

  /// Dictation pauses mid-thought more than commands do, and a sentence
  /// can run long; each piece is still one final pass with full context.
  static const _dictationEndSilence = Duration(milliseconds: 900);
  static const _dictationMaxUtterance = Duration(seconds: 25);

  /// The scribe is writing down a consultation: speech is cut into
  /// sentences at pauses, and push-to-talk can't stop it.
  bool get isDictating => _dictating;
  bool _dictating = false;

  /// Dictation written the way the doctor chose ([SpeechStyle]); off for
  /// numbers read out to a chart.
  bool _styled = true;

  /// The end of what has been dictated so far, sent with each piece so
  /// Whisper keeps names and spellings consistent across pauses.
  String _dictationContext = '';

  Future<void> setHandsFree(bool on) async {
    // Phones listen only while the island is held (or after a tap).
    if (!voiceInputSupported || onPhone) return;
    if (on && !await AiConsent.granted) {
      _problems.add(_consentOff);
      return;
    }
    await init();
    if (on) await _ensureMic();
    _handsFree = on;
    if (!on && _listening) await stop();
  }

  /// Starts writing down a consultation. Transcripts arrive with
  /// [VoiceTranscript.dictation] set: live partials for the sentence being
  /// spoken, and a final for each sentence once the speaker pauses.
  ///
  /// [styled]: in the doctor's chosen [SpeechStyle], from any language. Off:
  /// plain English, for numbers read out to a chart.
  Future<void> startDictation({bool styled = true}) async {
    if (!voiceInputSupported) return;
    // The phone's recognizer stops at every pause and can't share the mic
    // with the scribe's recording.
    if (onPhone) {
      throw StateError('Live transcription needs the clinic PC');
    }
    await _needConsent();
    await init();
    await _ensureMic();
    if (_dictating) return;
    _styled = styled;
    // A command half-spoken when the scribe opened is dropped.
    if (_listening) {
      _utterance++;
      _listening = false;
      level.value = 0;
      _dropStream();
    }
    _dictationContext = '';
    _dictating = true;
  }

  /// Stops dictation. With [keepLast], the sentence still being spoken is
  /// transcribed first; the returned future completes once its final is
  /// out, so a listener can wait for it before closing the transcript.
  Future<void> stopDictation({bool keepLast = true}) async {
    if (!_dictating) return;
    // Off at once, so a quick resume can start dictating again while the
    // last sentence is still being transcribed.
    _dictating = false;
    if (!_listening) return;
    if (keepLast) {
      await _end(dictation: true);
    } else {
      _utterance++;
      _listening = false;
      level.value = 0;
      _dropStream();
    }
  }

  bool get isListening => _listening;
  bool get isReady => _serverUp || _phoneReady;
  bool _serverUp = false;

  /// The server sends audio to Sarvam: each pass is a paid API call, so
  /// there is no separate fast stream and live passes are spaced out.
  bool _cloud = false;

  /// Port of the server's relay to Sarvam's realtime stream; 0 when it has
  /// none. With it, each utterance is streamed as it's spoken instead of
  /// being re-sent every second.
  int _streamPort = 0;

  /// This utterance's stream, once connected and caught up: mic chunks
  /// then go straight out.
  WebSocket? _stream;
  Future<WebSocket?>? _streamReady;
  Completer<(String, int)>? _streamFinal;

  /// Loads the model (or starts the GPU server). Safe to call repeatedly.
  Future<void> init() => _initFuture ??= () async {
    if (!voiceInputSupported) return;
    if (onPhone) return _initPhone();
    await _startServer();
    // Never open the mic for a doctor who has not allowed AI.
    if (!await AiConsent.granted) return;
    try {
      await _ensureMic();
    } catch (e) {
      debugPrint('[SpeechEngine] mic not ready yet: $e');
    }
  }();

  /// Keeps the mic open (audio is dropped unless the talk key is held),
  /// so pressing the key starts instantly.
  Future<void> _ensureMic() async {
    if (_micOn) return;
    if (!await _recorder.hasPermission()) {
      throw StateError('Microphone permission denied.');
    }
    final mic = await _recorder.startStream(
      const RecordConfig(
        encoder: AudioEncoder.pcm16bits,
        sampleRate: _sampleRate,
        numChannels: 1,
      ),
    );
    _micOn = true;
    mic.listen(
      _onMic,
      onDone: () => _micOn = false,
      onError: (_) => _micOn = false,
    );
  }

  void _onMic(Uint8List bytes) {
    final f = _toFloat32(bytes);
    if (_handsFree || _dictating) _detectSpeech(f);
    if (_listening) {
      var peak = 0.0;
      for (final x in f) {
        final a = x.abs();
        if (a > peak) peak = a;
      }
      level.value = math.min(1, peak * 3);
      _audio.add(f);
      _samples += f.length;
      _stream?.add(bytes);
      return;
    }
    _preroll.add(f);
    _prerollCount += f.length;
    while (_preroll.length > 1 &&
        _prerollCount - _preroll.first.length >= _prerollSamples) {
      _prerollCount -= _preroll.removeAt(0).length;
    }
  }

  /// Loudness against a slowly tracked noise floor: speech starts an
  /// utterance, 0.7 s of quiet ends it.
  void _detectSpeech(Float32List f) {
    var sum = 0.0;
    for (final x in f) {
      sum += x * x;
    }
    final rms = f.isEmpty ? 0.0 : math.sqrt(sum / f.length);
    final speaking = rms > math.max(0.012, _noise * 3);
    final now = DateTime.now();
    if (!_listening) {
      if (speaking) {
        _lastVoice = now;
        unawaited(_begin());
      } else {
        _noise = _noise * 0.95 + rms * 0.05;
      }
      return;
    }
    if (speaking) _lastVoice = now;
    final quiet =
        now.difference(_lastVoice ?? now) >
        (_dictating ? _dictationEndSilence : _endSilence);
    final tooLong =
        now.difference(_began ?? now) >
        (_dictating ? _dictationMaxUtterance : _maxUtterance);
    if (quiet || tooLong) unawaited(_end());
  }

  Future<bool> _ping() async {
    try {
      final r = await http
          .get(Uri.parse('$_server/health'))
          .timeout(const Duration(seconds: 2));
      if (r.statusCode != 200) return false;
      final j = jsonDecode(r.body) as Map<String, dynamic>;
      _cloud = j['engine'] == 'sarvam';
      _streamPort = (j['stream_port'] as num?)?.toInt() ?? 0;
      return true;
    } catch (_) {
      return false;
    }
  }

  /// Reuses a running server, otherwise launches it from
  /// tool/voice_server/.venv and waits for the model to load.
  Future<void> _startServer() async {
    // Through the API gateway: Sarvam with the gateway's key and no local
    // server; utterances stream to the gateway.
    if (ApiGateway.enabled) {
      _cloud = true;
      _streamPort = -1;
      _serverUp = true;
      return;
    }
    if (!await _ping()) {
      final dir = _serverDir();
      if (dir == null) {
        throw StateError(
          'tool/voice_server not found; start server.py by hand',
        );
      }
      final python = p.join(dir, '.venv', 'Scripts', 'python.exe');
      if (!File(python).existsSync()) {
        throw StateError(
          'voice server not installed — see tool/voice_server/README.md',
        );
      }
      // -u: unbuffered, so the server's log (and a crash) shows up here
      // as it happens instead of when the process ends.
      _serverProcess = await Process.start(python, [
        '-u',
        'server.py',
      ], workingDirectory: dir);
      // The last lines it printed: on a crash they say why.
      final tail = <String>[];
      void log(String line) {
        if (line.trim().isEmpty) return;
        debugPrint('[voice_server] $line');
        tail.add(line.trim());
        if (tail.length > 3) tail.removeAt(0);
      }

      for (final out in [_serverProcess!.stdout, _serverProcess!.stderr]) {
        out.transform(utf8.decoder).transform(const LineSplitter()).listen(log);
      }
      int? exitCode;
      unawaited(_serverProcess!.exitCode.then((c) => exitCode = c));
      final deadline = DateTime.now().add(const Duration(minutes: 3));
      while (!await _ping()) {
        if (exitCode != null) {
          _serverProcess = null;
          _initFuture = null; // let a later init try again
          throw StateError(
            'Voice server stopped (exit $exitCode): '
            '${tail.isEmpty ? 'no output' : tail.last}',
          );
        }
        if (DateTime.now().isAfter(deadline)) {
          throw StateError('Voice server did not start within 3 minutes');
        }
        await Future<void>.delayed(const Duration(seconds: 1));
      }
    }
    _serverUp = true;
  }

  /// Project folder: the working directory under `flutter run`, else
  /// walk up from the build/windows/x64/runner folder.
  static String? _serverDir() {
    var d = Directory.current;
    for (var i = 0; i < 2; i++) {
      final c = p.join(d.path, 'tool', 'voice_server');
      if (File(p.join(c, 'server.py')).existsSync()) return c;
      d = File(Platform.resolvedExecutable).parent;
    }
    for (var i = 0; i < 6; i++) {
      final c = p.join(d.path, 'tool', 'voice_server');
      if (File(p.join(c, 'server.py')).existsSync()) return c;
      d = d.parent;
    }
    return null;
  }

  /// Starts listening. Call on talk-key down. Ignored while dictating:
  /// the scribe owns the mic then, and cuts sentences itself.
  ///
  /// [untilQuiet], phones only: the finger may lift, and the speaker going
  /// quiet ends it (or [stop]).
  Future<void> start({bool untilQuiet = false}) async {
    if (!voiceInputSupported || _dictating) return;
    VoiceTiming.press();
    if (onPhone) {
      _phoneHeld = true;
      return _beginOnPhone(
        held: true,
        endSilence: untilQuiet ? _dictationEndSilence : null,
      );
    }
    if (!await AiConsent.granted) {
      _problems.add(_consentOff);
      return;
    }
    await _begin();
  }

  static const _offline = 'Voice needs the internet. Check your connection.';
  static const _consentOff =
      'Turn on AI in Settings > AI assistance to use voice';

  /// What is said goes to the cloud: only after the doctor said yes.
  Future<void> _needConsent() async {
    if (!await AiConsent.granted) throw StateError(_consentOff);
  }

  /// The [SpeechStyle] to ask the server for.
  Future<String> _style(bool dictation) async => dictation && !_styled
      ? ''
      : (await SpeechStyle.read()).wire(dictation: dictation);

  /// Phones: listens until the speaker pauses, for a tap on the mic
  /// rather than a hold.
  Future<void> listenOnce() async {
    if (!voiceInputSupported || _dictating || !onPhone) return;
    VoiceTiming.press();
    _phoneHeld = false;
    await _beginOnPhone(held: false, endSilence: _endSilence);
  }

  /// Stops listening and emits the final text. Call on talk-key up.
  /// Ignored while dictating, so Space (or a space typed in a field)
  /// can't cut the consultation's transcript short.
  Future<void> stop() async {
    if (_dictating) return;
    VoiceTiming.release();
    if (onPhone) _phoneHeld = false;
    await _end();
  }

  Future<void> _begin() async {
    if (_listening || _starting) return;
    _starting = true;
    try {
      await init();
      await _ensureMic();
    } finally {
      _starting = false;
    }
    if (_listening) return;
    _utterance++;
    _began = DateTime.now();
    _starts.add(null);
    _audio
      ..clear()
      ..addAll(_preroll);
    _samples = _prerollCount;
    _preroll.clear();
    _prerollCount = 0;
    _fastDecodedSamples = 0;
    _accurateDecodedSamples = 0;
    _listening = true;
    _stream = null;
    if (_streamPort != 0) {
      _streamReady = _openStream(_utterance, _dictating);
      return;
    }
    // Dictation only needs the accurate partials; a second live stream
    // would just compete with them for the GPU.
    if (!_dictating && !_cloud) unawaited(_pumpFast(_utterance));
    unawaited(_pumpAccurate(_utterance));
  }

  /// The final pass in progress, so a second caller waits for the same one.
  Future<void>? _ending;

  Future<void> _end({bool? dictation, bool tail = true}) {
    if (!_listening) return _ending ?? Future<void>.value();
    if (onPhone) {
      return _ending ??= _finishOnPhone(
        tail: tail,
      ).whenComplete(() => _ending = null);
    }
    return _ending ??= _finish(
      dictation ?? _dictating,
    ).whenComplete(() => _ending = null);
  }

  Future<void> _finish(bool dictation) async {
    final utterance = _utterance;
    await Future<void>.delayed(_tail);
    if (utterance != _utterance) return;
    _listening = false;
    level.value = 0;

    // This utterance's stream; the next one may start while it finishes.
    final ready = _streamReady;
    final done = _streamFinal;
    _stream = null;
    _streamReady = null;
    _streamFinal = null;

    if (_samples < _sampleRate ~/ 4) {
      unawaited(ready?.then((ws) => ws?.close()));
      _transcripts.add(
        VoiceTranscript(
          '',
          isFinal: true,
          source: 'accurate',
          dictation: dictation,
        ),
      );
      return;
    }
    final short = _samples < _sampleRate * _shortSeconds;
    // Taken now: a new utterance may reset the buffer while this one waits.
    final clip = _snapshot(maxSamples: _maxWindow);
    final pass = short && !dictation ? 'short' : 'accurate';
    final seconds = _samples / _sampleRate;
    final (text, ms) =
        await _streamedFinal(ready, done) ??
        await _transcribe(clip, pass: pass, dictation: dictation);
    // Sarvam bills by audio: one utterance's length (the live passes while
    // it was spoken are not counted separately).
    if (_cloud) {
      ApiUsage.record(
        ApiService.sarvam,
        feature: dictation ? 'scribe' : 'voice_command',
        seconds: seconds,
      );
    }
    if (utterance != _utterance) return;
    if (dictation && text.isNotEmpty) {
      final all = '$_dictationContext $text'.trim();
      _dictationContext = all.length > 400
          ? all.substring(all.length - 400)
          : all;
    }
    _transcripts.add(
      VoiceTranscript(
        text,
        isFinal: true,
        latencyMs: ms,
        source: 'accurate',
        dictation: dictation,
      ),
    );
  }

  /// Whisper always decodes a padded 30 s window, so sending less audio
  /// saves nothing; cutting it only loses the start of the sentence.
  /// Sarvam's REST endpoint also takes up to 30 s.
  static const _maxWindow = _sampleRate * 30;

  /// Connects to whatever relays speech to Sarvam, signed in. Phones use the
  /// relay in the cloud with the doctor's own token (asked for while
  /// connecting); through the API gateway, the gateway signs the stream in.
  Future<WebSocket> _connect() async {
    if (ApiGateway.enabled) {
      return WebSocket.connect(
        '${ApiGateway.url.replaceFirst(RegExp('^http'), 'ws')}'
        '/v1/sarvam/stt-stream',
        headers: {'Authorization': 'Bearer ${await ApiGateway.idToken()}'},
      ).timeout(const Duration(seconds: 6));
    }
    final token = onPhone ? _idToken() : null;
    final ws = await WebSocket.connect(
      onPhone ? _relayUrl : 'ws://127.0.0.1:$_streamPort',
    ).timeout(Duration(seconds: onPhone ? 5 : 2));
    if (token != null) {
      final t = await token;
      if (t == null) {
        unawaited(ws.close());
        throw StateError('not signed in');
      }
      ws.add(jsonEncode({'type': 'auth', 'token': t}));
    }
    return ws;
  }

  /// Streams this utterance to Sarvam through the server's relay: live
  /// partials as it's spoken, and the final soon after [_streamedFinal]
  /// says it ended. Null when the relay can't be reached.
  Future<WebSocket?> _openStream(int utterance, bool dictation) async {
    if (!await AiConsent.granted) return null;
    final done = Completer<(String, int)>();
    // A stream that fails while nobody waits is not an error to report.
    done.future.ignore();
    _streamFinal = done;
    final style = await _style(dictation);
    final spare = _spare;
    _spare = null;
    WebSocket? ws;
    if (spare != null && DateTime.now().difference(spare.at) < _spareLife) {
      try {
        ws = await spare.ws;
      } catch (_) {
        // Tried again below.
      }
    }
    try {
      ws ??= await _connect();
    } catch (e) {
      debugPrint('[SpeechEngine] stream unavailable: $e');
      return null;
    }
    if (utterance != _utterance) {
      unawaited(ws.close());
      return null;
    }
    ws.listen(
      (msg) {
        final j = jsonDecode(msg as String) as Map<String, dynamic>;
        final text = _clean(j['text'] as String? ?? '', keepCase: dictation);
        switch (j['type']) {
          case 'partial':
            if (_listening && utterance == _utterance && text.isNotEmpty) {
              _transcripts.add(
                VoiceTranscript(
                  text,
                  isFinal: false,
                  source: 'accurate',
                  dictation: dictation,
                ),
              );
            }
          case 'final':
            if (!done.isCompleted) {
              done.complete((text, (j['ms'] as num?)?.toInt() ?? 0));
            }
          case 'error':
            debugPrint('[SpeechEngine] stream error: ${j['message']}');
            if (identical(_stream, ws)) _stream = null;
            if (!done.isCompleted) done.completeError(StateError('stream'));
        }
      },
      onDone: () {
        if (identical(_stream, ws)) _stream = null;
        if (!done.isCompleted) done.completeError(StateError('closed'));
      },
      onError: (Object e) {
        if (identical(_stream, ws)) _stream = null;
        if (!done.isCompleted) done.completeError(e);
      },
    );
    ws.add(
      jsonEncode({
        'hints': hints.join(', '),
        'mode': dictation ? 'dictation' : '',
        'style': style,
        'context': dictation ? _dictationContext : '',
      }),
    );
    // Everything heard so far (pre-roll included); from here on, the mic
    // sends each chunk as it arrives.
    final caughtUp = _pcm16(_snapshot(maxSamples: _maxWindow));
    if (caughtUp.isNotEmpty) ws.add(caughtUp);
    if (_listening) _stream = ws;
    return ws;
  }

  Future<String?> _idToken() async {
    try {
      return await FirebaseAuth.instance.currentUser?.getIdToken();
    } catch (_) {
      return null;
    }
  }

  /// The streamed utterance's final text, or null to fall back to a
  /// one-off transcription (no stream, or it failed).
  Future<(String, int)?> _streamedFinal(
    Future<WebSocket?>? ready,
    Completer<(String, int)>? done,
  ) async {
    if (ready == null || done == null) return null;
    final ws = await ready;
    if (ws == null) return null;
    try {
      ws.add(jsonEncode({'event': 'end'}));
      return await done.future.timeout(const Duration(seconds: 5));
    } catch (e) {
      debugPrint('[SpeechEngine] stream final failed, transcribing whole: $e');
      return null;
    } finally {
      unawaited(ws.close());
    }
  }

  /// Hangs up the stream of an utterance being dropped (its counter has
  /// already moved on, so one still connecting closes itself).
  void _dropStream() {
    unawaited(_stream?.close());
    _stream = null;
    _streamReady = null;
    _streamFinal = null;
  }

  /// Live passes for the words as they're spoken.
  Future<void> _pumpFast(int utterance) async {
    while (_listening && utterance == _utterance) {
      // Wait for new audio, and for enough of it that Whisper doesn't
      // invent words from a fraction of a second.
      if (_samples - _fastDecodedSamples < _minNewSamples ||
          _samples < _sampleRate * 0.4) {
        await Future<void>.delayed(const Duration(milliseconds: 25));
        continue;
      }
      _fastDecodedSamples = _samples;
      final (text, ms) = await _transcribe(
        _snapshot(maxSamples: _maxWindow),
        pass: 'fast',
      );
      if (_listening && utterance == _utterance && text.isNotEmpty) {
        _transcripts.add(
          VoiceTranscript(text, isFinal: false, latencyMs: ms, source: 'fast'),
        );
      }
    }
  }

  /// Live accurate passes in parallel: clean field values. Fires whenever
  /// the last one is done and at least ~0.5 s of new audio is ready
  /// (1 s with Sarvam).
  Future<void> _pumpAccurate(int utterance) async {
    final dictation = _dictating;
    final every = _cloud ? _sampleRate : 8000;
    while (_listening && utterance == _utterance && _dictating == dictation) {
      if (_samples - _accurateDecodedSamples < every ||
          _samples < _sampleRate * 0.6) {
        await Future<void>.delayed(const Duration(milliseconds: 40));
        continue;
      }
      _accurateDecodedSamples = _samples;
      final (text, ms) = await _transcribe(
        _snapshot(maxSamples: _maxWindow),
        pass: 'accurate',
        dictation: dictation,
      );
      if (_listening && utterance == _utterance && text.isNotEmpty) {
        _transcripts.add(
          VoiceTranscript(
            text,
            isFinal: false,
            latencyMs: ms,
            source: 'accurate',
            dictation: dictation,
          ),
        );
      }
    }
  }

  Float32List _snapshot({int? maxSamples}) {
    final count = maxSamples != null
        ? math.min(_samples, maxSamples)
        : _samples;
    if (count <= 0) return Float32List(0);
    final out = Float32List(count);
    final skip = _samples - count;
    var current = 0;
    var written = 0;
    for (final chunk in _audio) {
      final chunkStart = current;
      final chunkEnd = current + chunk.length;
      current = chunkEnd;
      if (chunkEnd <= skip) continue;
      final offsetInChunk = math.max(0, skip - chunkStart);
      final take = math.min(chunk.length - offsetInChunk, count - written);
      out.setRange(written, written + take, chunk, offsetInChunk);
      written += take;
      if (written >= count) break;
    }
    return out;
  }

  /// [pass]: 'fast' (live), 'short' or 'accurate' (final). Only the GPU
  /// server has more than one model.
  ///
  /// [dictation]: a consultation, not a command; the server steers the
  /// model with clinical words (and, for Whisper, what was said before).
  Future<(String, int)> _transcribe(
    Float32List samples, {
    required String pass,
    bool dictation = false,
  }) => _transcribeOnServer(samples, pass, dictation);

  Future<(String, int)> _transcribeOnServer(
    Float32List samples,
    String pass,
    bool dictation,
  ) async {
    if (!await AiConsent.granted) return ('', 0);
    try {
      final style = await _style(dictation);
      final viaGateway = ApiGateway.enabled;
      final r = await _http.post(
        viaGateway
            ? Uri.parse('${ApiGateway.url}/v1/sarvam/stt')
            : Uri.parse('$_server/transcribe'),
        headers: {
          if (viaGateway) ...{
            'Authorization': 'Bearer ${await ApiGateway.idToken()}',
            'Content-Type': 'application/octet-stream',
          },
          'X-Hints': Uri.encodeComponent(hints.join(', ')),
          'X-Model': pass,
          if (dictation) 'X-Mode': 'dictation',
          if (style.isNotEmpty) 'X-Style': style,
          if (dictation && _dictationContext.isNotEmpty)
            'X-Context': Uri.encodeComponent(_dictationContext),
        },
        body: _pcm16(samples),
      );
      final j = jsonDecode(r.body) as Map<String, dynamic>;
      return (
        _clean(j['text'] as String? ?? '', keepCase: dictation),
        j['ms'] as int? ?? 0,
      );
    } catch (e) {
      debugPrint('[SpeechEngine] server error: $e');
      if (ApiGateway.enabled && !dictation) {
        // Once the empty final has gone out, which clears the pill.
        Timer.run(() => _problems.add(_offline));
      }
      return ('', 0);
    }
  }

  /// The option closest in meaning to [text], with a 0–1 score, from the
  /// GPU server's sentence matcher. Null when the server isn't in use.
  Future<(String, double)?> closestMeaning(
    String text,
    List<({String id, List<String> phrases})> options,
  ) async {
    // The sentence matcher runs only on the local GPU server.
    if (!_serverUp || ApiGateway.enabled) return null;
    try {
      final r = await _http
          .post(
            Uri.parse('$_server/intent'),
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode({
              'text': text,
              'options': [
                for (final o in options) {'id': o.id, 'phrases': o.phrases},
              ],
            }),
          )
          .timeout(const Duration(seconds: 2));
      final j = jsonDecode(r.body) as Map<String, dynamic>;
      final id = j['id'] as String?;
      if (id == null) return null;
      return (id, (j['score'] as num).toDouble());
    } catch (e) {
      debugPrint('[SpeechEngine] meaning match failed: $e');
      return null;
    }
  }

  // ── Phones ─────────────────────────────────────────────────────────

  /// Phones: the mic streams to the relay, and Sarvam's partials open screens
  /// while the doctor is still talking; its final words end the utterance.
  static bool get onPhone => !kIsWeb && (Platform.isAndroid || Platform.isIOS);

  /// The relay's address, from `--dart-define=VOICE_RELAY_URL=wss://...`.
  /// Defaults to the deployed relay: release builds didn't pass the
  /// define, so phones fell back to sending the whole clip after release.
  static const _relayUrl = String.fromEnvironment(
    'VOICE_RELAY_URL',
    defaultValue: 'wss://voice-relay-474729174031.asia-south1.run.app',
  );

  /// The relay's address for ordinary requests.
  static String get relayHttpUrl =>
      _relayUrl.replaceFirst(RegExp('^ws'), 'http');

  bool _phoneReady = false;

  /// The island is still held; false after a tap ([listenOnce]), which ends
  /// at a pause instead.
  bool _phoneHeld = false;

  /// How long a quiet ends the utterance; null while a finger decides.
  Duration? _phoneEndSilence;
  final _pause = VoicePause();

  /// What has been heard is a whole command ("open schedule"): a short quiet
  /// is enough to end it. Sarvam's final words come about 0.1 s after the end
  /// is called, so most of the wait for them is this silence. The controller
  /// sets it on each partial; only for listening that ends at a pause.
  bool finishSoon = false;
  static const _wholeEndSilence = Duration(milliseconds: 350);
  StreamSubscription<Uint8List>? _phoneMic;
  Future<void>? _micStopping;

  /// Why voice could not do what was asked, to show the doctor.
  Stream<String> get problems => _problems.stream;
  final _problems = StreamController<String>.broadcast();

  /// Asks for the mic the first time voice is used, not at launch.
  Future<void> _initPhone() async {
    if (!await _recorder.hasPermission()) {
      _initFuture = null; // ask again on the next hold
      throw StateError('Allow the microphone to talk to CruDoc');
    }
    _phoneReady = true;
  }

  DateTime? _wokenAt;

  /// Phones: the app came to the front. The relay sleeps when nobody talks
  /// and can take many seconds to start, which the first command would
  /// otherwise wait for. An empty request: nothing about the doctor is sent.
  Future<void> wake() async {
    if (!voiceInputSupported || !onPhone || ApiGateway.enabled) return;
    if (_relayUrl.isEmpty) return;
    final now = DateTime.now();
    final last = _wokenAt;
    if (last != null && now.difference(last) < const Duration(minutes: 5)) {
      return;
    }
    if (!await AiConsent.granted) return;
    _wokenAt = now;
    try {
      await _http
          .get(Uri.parse('$relayHttpUrl/health'))
          .timeout(const Duration(seconds: 60));
    } catch (_) {
      _wokenAt = null; // offline: tried again next time
    }
  }

  /// A connection opened ahead of the utterance that will use it.
  ({Future<WebSocket> ws, DateTime at})? _spare;
  static const _spareLife = Duration(seconds: 4);

  /// The finger is down and may become a hold: connects now, so the relay is
  /// there when the doctor speaks. Signs in and nothing more; no audio and no
  /// names are sent, and it hangs up if no command follows.
  Future<void> prepare() async {
    if (!voiceInputSupported || !onPhone || _listening || _spare != null) {
      return;
    }
    if (!await AiConsent.granted || _listening || _spare != null) return;
    final spare = _spare = (ws: _connect(), at: DateTime.now());
    spare.ws.ignore();
    Timer(_spareLife, () {
      if (!identical(_spare, spare)) return; // in use
      _spare = null;
      spare.ws.then((ws) => ws.close()).ignore();
    });
  }

  /// [held]: started by a hold, so a release while the mic permission
  /// prompt was up means it shouldn't start at all.
  Future<void> _beginOnPhone({required bool held, Duration? endSilence}) async {
    if (_listening || _starting) return;
    _starting = true;
    try {
      await init();
      await _needConsent();
    } finally {
      _starting = false;
    }
    if (_listening || (held && !_phoneHeld)) return;
    _utterance++;
    _began = DateTime.now();
    _pause.reset();
    finishSoon = false;
    _phoneEndSilence = endSilence;
    _starts.add(null);
    _audio.clear();
    _samples = 0;
    _listening = true;
    _stream = null;
    if (_relayUrl.isNotEmpty) _streamReady = _openStream(_utterance, false);
    try {
      await _micStopping;
      final mic = await _recorder.startStream(
        const RecordConfig(
          encoder: AudioEncoder.pcm16bits,
          sampleRate: _sampleRate,
          numChannels: 1,
        ),
      );
      _phoneMic = mic.listen(_onPhoneMic, onError: (_) {});
    } catch (e) {
      _listening = false;
      _phoneHeld = false;
      _dropStream();
      rethrow;
    }
  }

  void _onPhoneMic(Uint8List bytes) {
    if (!_listening) return;
    final f = _toFloat32(bytes);
    var sum = 0.0;
    var peak = 0.0;
    for (final x in f) {
      sum += x * x;
      final a = x.abs();
      if (a > peak) peak = a;
    }
    level.value = math.min(1, peak * 3);
    _audio.add(f);
    _samples += f.length;
    if (_stream?.readyState == WebSocket.open) {
      try {
        _stream!.add(bytes);
      } catch (_) {
        _stream = null;
      }
    }

    final now = DateTime.now();
    // Whatever the hold, an utterance has a limit (Sarvam's, 30 s).
    var over = now.difference(_began ?? now) > const Duration(seconds: 29);
    final endSilence = _phoneEndSilence;
    var paused = false;
    if (endSilence != null) {
      // Listens until the speaker pauses.
      _pause.add(f.isEmpty ? 0.0 : math.sqrt(sum / f.length), now);
      paused =
          _pause.heard &&
          _pause.quietFor(now) > (finishSoon ? _wholeEndSilence : endSilence);
      over =
          over ||
          paused ||
          (!_pause.heard &&
              now.difference(_began ?? now) > const Duration(seconds: 5));
    }
    // After a pause there is no last syllable left to wait for.
    if (over) unawaited(_end(tail: !paused));
  }

  /// The island is let go: the rest of the audio is sent, and the final
  /// words come back from Sarvam.
  Future<void> _finishOnPhone({bool tail = true}) async {
    final utterance = _utterance;
    if (tail) await Future<void>.delayed(_tail);
    if (utterance != _utterance) return;
    _listening = false;
    _phoneHeld = false;
    _phoneEndSilence = null;
    level.value = 0;
    final mic = _phoneMic;
    _phoneMic = null;
    _micStopping = () async {
      await mic?.cancel();
      try {
        await _recorder.stop();
      } catch (_) {}
    }();

    final ready = _streamReady;
    final done = _streamFinal;
    _stream = null;
    _streamReady = null;
    _streamFinal = null;
    if (_samples < _sampleRate ~/ 4) {
      unawaited(ready?.then((ws) => ws?.close()));
      _transcripts.add(
        const VoiceTranscript('', isFinal: true, source: 'accurate'),
      );
      return;
    }
    final clip = _snapshot(maxSamples: _maxWindow);
    final streamed = await _streamedFinal(ready, done);
    var failed = false;
    String text;
    int ms;
    if (streamed != null) {
      (text, ms) = streamed;
    } else {
      // No relay (or it failed): the whole utterance, in one call.
      final watch = Stopwatch()..start();
      final whole = await _transcribeWhole(clip);
      ms = watch.elapsedMilliseconds;
      text = whole ?? '';
      failed = whole == null;
    }
    if (utterance != _utterance) return;
    _transcripts.add(
      VoiceTranscript(text, isFinal: true, latencyMs: ms, source: 'accurate'),
    );
    // After the empty final, which clears what the pill says.
    if (failed) {
      _problems.add(_offline);
    }
  }

  /// The fallback when the relay isn't used: the utterance sent to the
  /// `voiceTranscribe` Cloud Function. Null when that can't be done either.
  Future<String?> _transcribeWhole(Float32List clip) async {
    if (!await AiConsent.granted) return null;
    final clinic = ClinicSession.instance.tenantId;
    if (clinic == null || clip.isEmpty) return null;
    try {
      final r = await CallableClient().call('voiceTranscribe', {
        'clinicId': clinic,
        'audioBase64': base64Encode(_pcm16(clip)),
        'hints': hints.join(', '),
        'style': await _style(false),
      }, timeout: const Duration(seconds: 20));
      final text = r is Map ? r['text'] : null;
      return text is String ? _clean(text) : null;
    } catch (e) {
      debugPrint('[SpeechEngine] voiceTranscribe failed: $e');
      return null;
    }
  }

  /// Whisper writes "Tomorrow at 5 p.m."; lower-case it for the parser,
  /// and drop the "Thank you." it sometimes invents from silence.
  static String _clean(String text, {bool keepCase = false}) {
    final t = keepCase ? text.trim() : text.trim().toLowerCase();
    // Said in an Indian language: nothing Whisper made up, and nothing here
    // to compare.
    if (RegExp('[\u0900-\u0D7F]').hasMatch(t)) return t;
    final bare = t.toLowerCase().replaceAll(RegExp(r'[^a-z ]'), '').trim();
    const invented = {
      'thank you',
      'thanks for watching',
      'thank you for watching',
      'thank you so much',
      'bye',
      'you',
      '',
    };
    return invented.contains(bare) ? '' : t;
  }

  /// Floats in [-1, 1] → PCM16 little-endian.
  static Uint8List _pcm16(Float32List samples) {
    final pcm = Int16List(samples.length);
    for (var i = 0; i < samples.length; i++) {
      pcm[i] = (samples[i] * 32767).round().clamp(-32768, 32767);
    }
    return pcm.buffer.asUint8List();
  }

  /// PCM16 little-endian → floats in [-1, 1].
  static Float32List _toFloat32(Uint8List bytes) {
    final data = ByteData.sublistView(bytes);
    final out = Float32List(bytes.length ~/ 2);
    for (var i = 0; i < out.length; i++) {
      out[i] = data.getInt16(i * 2, Endian.little) / 32768.0;
    }
    return out;
  }
}
