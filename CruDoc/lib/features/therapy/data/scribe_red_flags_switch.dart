import 'package:firebase_remote_config/firebase_remote_config.dart';

/// The on/off switch for the Scribe pointing out possible red flags: Remote
/// Config `scribe_red_flags`. Off until 100 acted conversations in three
/// languages have been tried; off on any error, and the hand-ticked list
/// works the same either way.
Future<bool> scribeRedFlagsOn() async {
  // To try it: --dart-define=SCRIBE_RED_FLAGS=true
  if (const bool.fromEnvironment('SCRIBE_RED_FLAGS')) return true;
  try {
    final rc = FirebaseRemoteConfig.instance;
    if (!_loaded) {
      _loaded = true;
      await rc.fetchAndActivate().timeout(const Duration(seconds: 4));
    }
    return rc.getBool('scribe_red_flags');
  } catch (_) {
    return false;
  }
}

bool _loaded = false;
