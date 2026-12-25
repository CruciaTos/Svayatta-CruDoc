import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// What the trip card says.
@immutable
class TripCard {
  const TripCard({
    required this.title,
    required this.text,
    this.chip,
    this.progress,
    this.directions,
  });

  final String title;
  final String text;

  /// The few letters that fit in the status bar, "12 min".
  final String? chip;

  /// How much of the way is behind, 0 to 100.
  final int? progress;

  /// Opens the way in Google Maps.
  final String? directions;

  Map<String, Object?> toMap() => {
    'title': title,
    'text': text,
    'chip': chip,
    'progress': progress,
    'directions': directions,
  };
}

/// The live card of a drive to a home visit in the notification shade
/// (Android only, TripService.kt). While it is up, the app keeps hearing
/// where the phone is with another app in front.
abstract final class TripNotice {
  static const _channel = MethodChannel('crudoc/trip');
  static Map<String, Object?>? _shown;

  static bool get supported =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  /// [on] hears what was tapped on the card: "arrived", "open", "dismissed".
  static void listen(void Function(String what) on) {
    if (!supported) return;
    _channel.setMethodCallHandler((call) async => on(call.method));
  }

  static Future<void> show(TripCard card) async {
    final map = card.toMap();
    if (!supported || mapEquals(map, _shown)) return;
    _shown = map;
    await _send('show', map);
  }

  static Future<void> hide() async {
    if (_shown == null) return;
    _shown = null;
    await _send('hide');
  }

  static Future<void> _send(String method, [Object? with_]) async {
    try {
      await _channel.invokeMethod<void>(method, with_);
    } catch (e) {
      debugPrint('[TripNotice] $e');
    }
  }
}
