import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// The widgets a doctor can put on the phone's home screen.
enum HomeWidgetKind {
  today('Today', 'Who is left to see, and how the day is going'),
  next('Up next', 'The next patient, with Call and Directions'),
  actions('Quick actions', 'Check in, scan, book and more in one tap'),
  money('Collected', 'Collections today and over the last 7 days');

  const HomeWidgetKind(this.label, this.detail);
  final String label;
  final String detail;
}

/// Talks to CruWidgets.kt (Android only; everywhere else it does nothing).
abstract final class HomeWidgetChannel {
  static const _channel = MethodChannel('crudoc/widgets');

  static bool get supported => !kIsWeb && Platform.isAndroid;

  static Future<void> setData(String json) =>
      _call<void>('setData', {'json': json});

  /// The leaves of the person's money plant, as a PNG.
  static Future<void> setPlant(Uint8List png) =>
      _call<void>('setPlant', {'png': png});

  /// Signed out: the widgets forget everyone.
  static Future<void> clear() => _call<void>('clear');

  /// The widget tap that opened the app, once.
  static Future<String?> takeAction() => _call<String>('takeAction');

  /// Taps while the app is running.
  static void onAction(void Function(String action)? handler) {
    if (!supported) return;
    _channel.setMethodCallHandler(
      handler == null
          ? null
          : (call) async {
              if (call.method == 'action') handler(call.arguments as String);
            },
    );
  }

  /// Whether this phone's home screen lets an app offer its widgets.
  static Future<bool> canPin() async => await _call<bool>('canPin') ?? false;

  /// Android asks the person where to put it.
  static Future<bool> pin(HomeWidgetKind kind) async =>
      await _call<bool>('pin', {'kind': kind.name}) ?? false;

  static Future<T?> _call<T>(String method, [Object? args]) async {
    if (!supported) return null;
    try {
      return await _channel.invokeMethod<T>(method, args);
    } catch (e) {
      debugPrint('[HomeWidgets] $method: $e');
      return null;
    }
  }
}
