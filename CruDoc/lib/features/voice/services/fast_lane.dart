import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sherpa_onnx/sherpa_onnx.dart' as sherpa;

/// The fast lane: a small English model (sherpa-onnx streaming zipformer,
/// 20M, int8) that runs on the phone, offline, and writes down what is being
/// said as it is said, leaning toward the names of CruDoc's screens and
/// places (hotwords). It is only good enough to open a screen quickly; the
/// accurate words come from Sarvam.
///
/// The model lives in a background isolate: decoding is native code and must
/// never run on the UI isolate. It is loaded the first time voice is used and
/// kept warm. Audio fed before it is ready waits and is decoded once it is.
class FastLane {
  FastLane._();
  static final instance = FastLane._();

  static const _assetDir = 'assets/voice/fast_en';
  static const _files = [
    'encoder.int8.onnx',
    'decoder.int8.onnx',
    'joiner.int8.onnx',
    'tokens.txt',
    'bpe.vocab',
  ];

  /// 100 ms of 16 kHz audio.
  static const _chunk = 1600;

  SendPort? _worker;
  Future<void>? _loading;
  final _waiting = <Object>[];
  int _generation = 0;

  final _partials = StreamController<(int, String)>.broadcast();
  final _finals = <int, Completer<String>>{};

  Float32List _buffer = Float32List(_chunk);
  int _buffered = 0;

  /// What it has heard so far, as (utterance number from [begin], text),
  /// each time the text changes.
  Stream<(int, String)> get partials => _partials.stream;

  bool get ready => _worker != null;

  /// Loads the model (copying it out of the app's assets the first time).
  /// Safe to call repeatedly; failures are logged and leave the lane off.
  Future<void> load() => _loading ??= _load().catchError((Object e) {
    debugPrint('[FastLane] unavailable: $e');
    _loading = null;
  });

  Future<void> _load() async {
    final dir = await _modelDir();
    final fromWorker = ReceivePort();
    final started = Completer<SendPort>();
    fromWorker.listen((msg) {
      if (msg is SendPort) {
        started.complete(msg);
      } else if (msg is (int, String)) {
        _partials.add(msg);
      } else if (msg is (int, String, bool)) {
        _finals.remove(msg.$1)?.complete(msg.$2);
      } else if (msg is String && !started.isCompleted) {
        started.completeError(StateError(msg));
      }
    });
    await Isolate.spawn(_workerMain, (fromWorker.sendPort, dir));
    final worker = await started.future;
    _worker = worker;
    for (final m in _waiting) {
      worker.send(m);
    }
    _waiting.clear();
  }

  /// The model files, copied once into the app's support folder: the native
  /// library reads paths, not the asset bundle.
  static Future<String> _modelDir() async {
    final root = await getApplicationSupportDirectory();
    final dir = Directory(p.join(root.path, 'voice_fast_en'));
    await dir.create(recursive: true);
    for (final name in _files) {
      final data = await rootBundle.load('$_assetDir/$name');
      final file = File(p.join(dir.path, name));
      if (file.existsSync() && file.lengthSync() == data.lengthInBytes) {
        continue;
      }
      final tmp = File('${file.path}.part');
      await tmp.writeAsBytes(
        data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
        flush: true,
      );
      await tmp.rename(file.path);
    }
    return dir.path;
  }

  void _send(Object message) {
    final w = _worker;
    if (w != null) {
      w.send(message);
    } else {
      _waiting.add(message);
    }
  }

  /// Starts a new utterance, with [hotwords] (upper-case phrases) to favour.
  /// Returns its number, which [partials] carry.
  int begin(List<String> hotwords) {
    _generation++;
    _buffered = 0;
    // An utterance still waiting for the model to load is dropped.
    _waiting.clear();
    _send(('begin', _generation, hotwords.join('/')));
    return _generation;
  }

  /// Audio of the utterance in progress, in whatever sizes the mic gives.
  void feed(Float32List samples) {
    var i = 0;
    while (i < samples.length) {
      final n = (_chunk - _buffered).clamp(0, samples.length - i);
      _buffer.setRange(_buffered, _buffered + n, samples, i);
      _buffered += n;
      i += n;
      if (_buffered == _chunk) {
        _send(('feed', _generation, TransferableTypedData.fromList([_buffer])));
        _buffer = Float32List(_chunk);
        _buffered = 0;
      }
    }
  }

  /// The utterance is over: the rest of the audio is decoded and the whole
  /// text comes back. Empty if the lane isn't loaded.
  Future<String> end() async {
    final gen = _generation;
    if (_buffered > 0) {
      _send((
        'feed',
        gen,
        TransferableTypedData.fromList([
          Float32List.sublistView(_buffer, 0, _buffered),
        ]),
      ));
      _buffer = Float32List(_chunk);
      _buffered = 0;
    }
    if (!ready) return '';
    final done = _finals[gen] = Completer<String>();
    _send(('end', gen, null));
    return done.future.timeout(
      const Duration(seconds: 3),
      onTimeout: () {
        _finals.remove(gen);
        return '';
      },
    );
  }
}

/// Background isolate: owns the recognizer and one stream at a time.
void _workerMain((SendPort, String) args) {
  final (reply, dir) = args;
  final sherpa.OnlineRecognizer recognizer;
  try {
    sherpa.initBindings();
    String g(String name) => p.join(dir, name);
    recognizer = sherpa.OnlineRecognizer(
      sherpa.OnlineRecognizerConfig(
        model: sherpa.OnlineModelConfig(
          transducer: sherpa.OnlineTransducerModelConfig(
            encoder: g('encoder.int8.onnx'),
            decoder: g('decoder.int8.onnx'),
            joiner: g('joiner.int8.onnx'),
          ),
          tokens: g('tokens.txt'),
          numThreads: 2,
          debug: false,
          // Hotwords are plain text, turned into tokens here.
          modelingUnit: 'bpe',
          bpeVocab: g('bpe.vocab'),
        ),
        // Hotwords only work with this decoder.
        decodingMethod: 'modified_beam_search',
        maxActivePaths: 4,
        // One held key is one utterance: the text keeps growing.
        enableEndpoint: false,
        hotwordsScore: 2.0,
      ),
    );
  } catch (e) {
    reply.send('Fast speech model failed to load: $e');
    return;
  }

  sherpa.OnlineStream? stream;
  var generation = 0;
  var last = '';

  String decode() {
    final s = stream;
    if (s == null) return '';
    while (recognizer.isReady(s)) {
      recognizer.decode(s);
    }
    return recognizer.getResult(s).text.trim();
  }

  final inbox = ReceivePort();
  reply.send(inbox.sendPort);
  inbox.listen((msg) {
    final m = msg as (Object, Object, Object?);
    switch (m.$1) {
      case 'begin':
        stream?.free();
        generation = m.$2 as int;
        last = '';
        final hotwords = m.$3 as String;
        try {
          stream = recognizer.createStream(hotwords: hotwords);
        } catch (_) {
          // Hotwords that can't be encoded: listen without them.
          stream = recognizer.createStream();
        }
      case 'feed':
        if (m.$2 != generation) return;
        final samples = (m.$3 as TransferableTypedData)
            .materialize()
            .asFloat32List();
        stream?.acceptWaveform(samples: samples, sampleRate: 16000);
        final text = decode();
        if (text != last) {
          last = text;
          reply.send((generation, text));
        }
      case 'end':
        final s = stream;
        if (s != null && m.$2 == generation) {
          // A little silence lets the model finish its last word.
          s.acceptWaveform(samples: Float32List(6400), sampleRate: 16000);
          s.inputFinished();
        }
        final text = decode();
        if (text != last) {
          last = text;
          reply.send((generation, text));
        }
        reply.send((m.$2 as int, text, true));
    }
  });
}
