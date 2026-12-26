import 'dart:async';

import 'package:firebase_remote_config/firebase_remote_config.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Features that can be turned off for everyone without a new version of the
/// app: Firebase console, Remote Config, add [key] as a boolean and set it to
/// false. On when the key is missing or cannot be read.
///
/// An open app looks again within the hour. See docs/feature_switches.md.
enum FeatureSwitch {
  /// "Not done yet": the list, the patient's banner and the suggestion.
  untreatedFinder('untreated_finder'),

  /// What patients mark on their exercise page. The server reads this one too
  /// and takes the questions off the page.
  homeReports('home_reports');

  const FeatureSwitch(this.key);
  final String key;
}

/// The switches turned off, as last fetched. Also for the background run,
/// which has no providers.
Future<Set<FeatureSwitch>> featuresOff() async {
  try {
    final rc = FirebaseRemoteConfig.instance;
    await rc.ensureInitialized();
    return _off(rc);
  } catch (_) {
    return const {};
  }
}

Set<FeatureSwitch> _off(FirebaseRemoteConfig rc) => {
  for (final f in FeatureSwitch.values)
    if (rc.getValue(f.key) case final v
        when v.source == ValueSource.valueRemote && !v.asBool())
      f,
};

class FeatureSwitches extends Notifier<Set<FeatureSwitch>> {
  @override
  Set<FeatureSwitch> build() {
    unawaited(refresh());
    return const {};
  }

  /// What was fetched last time, then what the console says now.
  Future<void> refresh() async {
    try {
      final rc = FirebaseRemoteConfig.instance;
      await rc.ensureInitialized();
      _set(_off(rc));
      await rc.setConfigSettings(
        RemoteConfigSettings(
          fetchTimeout: const Duration(seconds: 10),
          // The default is 12 hours: too long for something being turned off.
          minimumFetchInterval: const Duration(minutes: 30),
        ),
      );
      await rc.fetchAndActivate();
      _set(_off(rc));
    } catch (_) {
      // Offline: what was known stands.
    }
  }

  void _set(Set<FeatureSwitch> off) {
    if (!ref.mounted) return;
    if (off.length != state.length || !off.containsAll(state)) state = off;
  }
}

final featureSwitchesProvider =
    NotifierProvider<FeatureSwitches, Set<FeatureSwitch>>(FeatureSwitches.new);

/// Whether [FeatureSwitch] is on.
final featureOnProvider = Provider.family<bool, FeatureSwitch>(
  (ref, f) => !ref.watch(featureSwitchesProvider).contains(f),
);
