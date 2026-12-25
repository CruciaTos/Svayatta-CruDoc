import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Whether this device can draw a live Google map.
///
/// On an iPhone or iPad, drawing one before Google's SDK has been given its
/// key ends the app, so there it counts as unavailable until the app itself
/// says the key was accepted (ios/Runner/AppDelegate.swift).
abstract final class MapSdk {
  static const _channel = MethodChannel('crudoc/display');

  static bool _iosReady = false;

  static bool get available =>
      kIsWeb ||
      switch (defaultTargetPlatform) {
        TargetPlatform.android => true,
        TargetPlatform.iOS => _iosReady,
        _ => false,
      };

  /// Asked once at startup, before any screen that could hold a map.
  static Future<void> load() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.iOS) return;
    try {
      _iosReady = await _channel.invokeMethod<bool>('mapsReady') ?? false;
    } catch (_) {
      _iosReady = false;
    }
  }
}
