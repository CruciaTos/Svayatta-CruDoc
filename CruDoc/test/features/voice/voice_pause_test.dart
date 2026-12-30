import 'package:flutter_test/flutter_test.dart';

import 'package:doctor_management_app/features/voice/domain/voice_pause.dart';

/// Feeds 40 ms chunks and returns how long it has been quiet at the end.
Duration _quiet(VoicePause p, List<(int ms, double rms)> parts) {
  var now = DateTime(2026);
  for (final (ms, rms) in parts) {
    for (var t = 0; t < ms; t += 40) {
      now = now.add(const Duration(milliseconds: 40));
      p.add(rms, now);
    }
  }
  return p.quietFor(now);
}

void main() {
  test('a quiet room: the pause starts at the last word', () {
    final p = VoicePause();
    final q = _quiet(p, [(200, 0.003), (800, 0.1), (400, 0.003)]);
    expect(p.heard, isTrue);
    expect(q.inMilliseconds, 400);
  });

  test('a steady fan is not speech that never ends', () {
    final p = VoicePause();
    final q = _quiet(p, [(300, 0.025), (800, 0.15), (400, 0.025)]);
    expect(q.inMilliseconds, 400);
  });

  test('a fan alone is never heard as speech', () {
    final p = VoicePause();
    _quiet(p, [(3000, 0.025)]);
    expect(p.heard, isFalse);
  });

  test('digital silence as the mic starts says nothing of the room', () {
    final p = VoicePause();
    _quiet(p, [(200, 0), (1000, 0.025)]);
    expect(p.heard, isFalse);
  });

  test('listening that begins mid-word still hears it', () {
    final p = VoicePause();
    final q = _quiet(p, [(400, 0.15), (400, 0.003)]);
    expect(p.heard, isTrue);
    expect(q.inMilliseconds, 400);
  });
}
