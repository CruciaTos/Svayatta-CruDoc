import 'package:doctor_management_app/core/services/low_end_mode.dart';
import 'package:flutter/foundation.dart';

/// iPhone and iPad get Apple-style pickers, alerts, sheets and swipe-back.
/// Uses defaultTargetPlatform (not dart:io) so tests can switch it on with
/// debugDefaultTargetPlatformOverride.
bool get iosStyle => !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;

/// Glass (blurred, see-through) bars: iPhone style and not in Low-end mode.
bool get iosGlass => iosStyle && !LowEndMode.enabled.value;
