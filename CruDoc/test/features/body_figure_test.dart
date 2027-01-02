import 'dart:convert';
import 'dart:io';

import 'package:doctor_management_app/features/therapy/body/body_figure.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _viewer = 'assets/body_viewer';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('the chosen figure is kept on this device', () async {
    SharedPreferences.setMockInitialValues({});
    await BodyFigure.load();
    expect(BodyFigure.person.value, isFalse);
    BodyFigure.choose(true);
    await pumpEventQueue();
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getBool('body.person'), isTrue);
    expect(BodyFigure.person.value, isTrue);
  });

  test('every exercise and treatment has a picture of both figures', () {
    Set<String> names(String d) => {
      for (final f in Directory('$_viewer/$d').listSync())
        f.uri.pathSegments.last,
    };
    final anatomy = names('art');
    expect(anatomy, isNotEmpty);
    expect(names('art_person'), anatomy);
  });

  test('the dressed person is whole', () {
    final j = jsonDecode(
      File('$_viewer/dress.json').readAsStringSync(),
    ) as Map<String, dynamic>;
    final parts = (j['parts'] as List).cast<List<dynamic>>();
    expect(parts, hasLength(6));
    var at = 0;
    for (final p in parts) {
      expect(p[0], at);
      expect((p[1] as int) % 3, 0);
      expect(p[1], greaterThan(0));
      at += p[1] as int;
    }
    expect(at, j['ni']);
    // Indices are 16 bits, and the whole figure must load at once.
    expect(j['nv'], lessThan(65536));
    expect(
      File('$_viewer/dress.bin').lengthSync() +
          File('$_viewer/dress.webp').lengthSync(),
      lessThan(900 * 1024),
    );
  });

  test('the switch is on both pages, and both tell the app', () {
    for (final page in ['host.js', 'studio.js']) {
      final s = File('$_viewer/$page').readAsStringSync();
      expect(s, contains("import('./dress.js')"));
      expect(s, contains(' figure(o)'));
      expect(s, contains("say({type:'figure'"));
    }
  });
}
