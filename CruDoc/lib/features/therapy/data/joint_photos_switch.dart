import 'package:firebase_remote_config/firebase_remote_config.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// The on/off switch for measuring a joint from photos: Remote Config
/// `joint_photos`. Off until it has been compared with a goniometer (see
/// docs/joint_angles_from_photos.md); off on any error, and degrees are typed
/// in either way.
final jointPhotosOnProvider = FutureProvider<bool>((ref) async {
  // To try it: --dart-define=JOINT_PHOTOS=true
  if (const bool.fromEnvironment('JOINT_PHOTOS')) return true;
  try {
    final rc = FirebaseRemoteConfig.instance;
    await rc.fetchAndActivate().timeout(const Duration(seconds: 4));
    return rc.getBool('joint_photos');
  } catch (e) {
    debugPrint('joint photos switch: $e');
    return false;
  }
});
