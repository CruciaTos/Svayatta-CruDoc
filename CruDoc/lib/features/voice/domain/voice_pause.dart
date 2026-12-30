import 'dart:collection';
import 'dart:math' as math;

/// Tells speech from quiet on the phone's mic, so the end of a command is
/// noticed soon after its last word. Pure Dart.
///
/// The room's own noise is the quietest moment of the last two seconds: a fan
/// or a waiting room is learnt in one chunk, and is not taken for speech that
/// never ends.
class VoicePause {
  static const _window = Duration(seconds: 2);

  /// Speech is at least this loud, however silent the room.
  static const _minSpeech = 0.012;

  /// Never taken for room noise above this: listening may begin mid-word.
  static const _maxNoise = 0.04;

  /// A mic starting up sends digital silence, which says nothing of the room.
  static const _dead = 0.0005;

  final _recent = ListQueue<({DateTime at, double rms})>();
  DateTime? _lastVoice;

  /// Someone has spoken since [reset].
  bool get heard => _lastVoice != null;

  void reset() {
    _recent.clear();
    _lastVoice = null;
  }

  /// The next chunk's loudness (RMS, 0–1).
  void add(double rms, DateTime now) {
    if (rms > _dead) _recent.addLast((at: now, rms: rms));
    while (_recent.isNotEmpty && now.difference(_recent.first.at) > _window) {
      _recent.removeFirst();
    }
    var noise = _maxNoise;
    for (final r in _recent) {
      noise = math.min(noise, r.rms);
    }
    if (rms > math.max(_minSpeech, noise * 3)) _lastVoice = now;
  }

  /// How long it has been quiet since the last speech; zero before any.
  Duration quietFor(DateTime now) => now.difference(_lastVoice ?? now);
}
