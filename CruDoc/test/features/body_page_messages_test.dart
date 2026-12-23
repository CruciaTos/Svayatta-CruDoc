import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// The full-screen 3D page asks the app for things by name. A name the app
/// does not listen for is dropped without a sound, and its button does
/// nothing.
void main() {
  test('the app listens for everything the 3D page says', () {
    final page = File('assets/body_viewer/studio.js').readAsStringSync();
    final app = File(
      'lib/features/therapy/body/body_view.dart',
    ).readAsStringSync();
    final said = {
      for (final m in RegExp(r"(?:say|tell)\(\{type:'(\w+)'").allMatches(page))
        m[1]!,
    };
    expect(said, containsAll(['back', 'sessions', 'send', 'exercises']));
    final heard = {
      for (final m in RegExp(r"'(\w+)'(?= \|\||:)").allMatches(app)) m[1]!,
    };
    expect(said.difference(heard), isEmpty);
  });
}
