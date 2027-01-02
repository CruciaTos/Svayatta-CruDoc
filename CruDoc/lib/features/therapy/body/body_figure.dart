import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Which body exercises and treatments are shown on: a dressed person, or the
/// anatomy. One choice for the whole app, kept on this device. The chart always
/// shows the anatomy, because the physio taps its muscles.
abstract final class BodyFigure {
  static const _key = 'body.person';

  /// True: the dressed person. False: the muscles.
  static final ValueNotifier<bool> person = ValueNotifier(false);

  static Future<void>? _loaded;

  /// Reads the stored choice once. Never throws: without it the muscles show.
  static Future<void> load() => _loaded ??= () async {
    try {
      final prefs = await SharedPreferences.getInstance();
      person.value = prefs.getBool(_key) ?? person.value;
    } catch (_) {}
  }();

  static void choose(bool value) {
    if (person.value == value) return;
    person.value = value;
    SharedPreferences.getInstance()
        .then((p) => p.setBool(_key, value))
        .ignore();
  }
}
