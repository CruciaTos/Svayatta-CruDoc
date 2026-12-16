import 'dart:async';

import 'package:flutter/foundation.dart';

import 'package:doctor_management_app/features/voice/services/speech_engine.dart';

/// Where the time goes in one held utterance, as one logcat line:
///
///   [VoiceTiming] fast 420 · relay 910 · release 1630 · final 2210 ·
///   nav:schedule@460(fast) · words 3
///
/// Milliseconds from the press. Ids and counts only, never the words.
/// Read it with `adb logcat -s flutter | findstr VoiceTiming`.
abstract final class VoiceTiming {
  static Stopwatch? _watch;
  static int? _fast;
  static int? _accurate;
  static int? _release;
  static int? _final;
  static final List<String> _actions = [];
  static String _lastSource = '-';
  static int _words = 0;
  static Timer? _flush;

  /// Talk key down (or a tap on the mic).
  static void press() {
    _report();
    _watch = Stopwatch()..start();
    _fast = _accurate = _release = _final = null;
    _actions.clear();
    _lastSource = '-';
    _words = 0;
  }

  /// Talk key up.
  static void release() => _release ??= _now;

  /// Every transcript the controller sees.
  static void transcript(VoiceTranscript t) {
    final at = _now;
    if (at == null) return;
    _lastSource = t.source == 'fast' && !t.isFinal ? 'fast' : 'relay';
    if (t.text.trim().isNotEmpty) {
      _words = t.text.trim().split(RegExp(r'\s+')).length;
      if (t.source == 'fast') {
        _fast ??= at;
      } else {
        _accurate ??= at;
      }
    }
    if (t.isFinal && t.source != 'fast') {
      _final ??= at;
      // Actions follow the final words; give them a moment, then print.
      _flush?.cancel();
      _flush = Timer(const Duration(seconds: 3), _report);
    }
  }

  /// Something visible happened: a screen opened, a form, an answer.
  static void action(String id) {
    final at = _now;
    if (at == null || _actions.length > 6) return;
    _actions.add('$id@$at($_lastSource)');
  }

  static int? get _now => _watch?.elapsedMilliseconds;

  static void _report() {
    _flush?.cancel();
    _flush = null;
    if (_watch == null) return;
    String f(String k, int? v) => '$k ${v ?? '-'}';
    debugPrint(
      '[VoiceTiming] ${f('fast', _fast)} · ${f('relay', _accurate)} · '
      '${f('release', _release)} · ${f('final', _final)} · '
      '${_actions.isEmpty ? 'no action' : _actions.join(' ')} · '
      'words $_words',
    );
    _watch = null;
  }
}
