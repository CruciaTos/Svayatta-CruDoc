import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:doctor_management_app/core/utils/doctor_feature_guard.dart';

/// An expired doctor used to unlock the whole app by turning off their
/// wifi: with no answer from the server the app handed out the full paid
/// list. These pin the answer it gives instead.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await PlanCache.clear();
  });

  test('with nothing saved, no answer means the base modules only', () async {
    await PlanCache.load();

    final fallback = DoctorFeatureGuard.offlineFallback;

    expect(fallback, DoctorFeatureGuard.baseModules);
    for (final paid in const [
      'revenue',
      'ai_assistant',
      'ai_agentic_calling',
      'omnichannel_messaging',
      'home_visits',
      'multi_device_access',
      'queue',
    ]) {
      expect(
        DoctorFeatureGuard.isEnabled(fallback, paid),
        isFalse,
        reason: '$paid must not open without an answer from the server',
      );
    }
  });

  test('the plan last seen is kept, so a signal drop costs nothing', () async {
    await PlanCache.save(const [
      'dashboard',
      'patients',
      'appointments',
      'inventory',
      'revenue',
      'queue',
    ]);

    final fallback = DoctorFeatureGuard.offlineFallback;

    expect(DoctorFeatureGuard.isEnabled(fallback, 'revenue'), isTrue);
    expect(DoctorFeatureGuard.isEnabled(fallback, 'queue'), isTrue);
    // Still only what was actually in the plan.
    expect(DoctorFeatureGuard.isEnabled(fallback, 'ai_assistant'), isFalse);
  });

  test('an expired plan saves as base modules, so offline stays shut', () async {
    // What the server says about a doctor whose plan ran out yesterday.
    await PlanCache.save(const ['dashboard', 'patients', 'appointments']);

    final fallback = DoctorFeatureGuard.offlineFallback;

    expect(DoctorFeatureGuard.isEnabled(fallback, 'revenue'), isFalse);
    expect(DoctorFeatureGuard.isEnabled(fallback, 'patients'), isTrue);
  });

  test('an answer older than maxAge is not trusted', () async {
    final stale = DateTime.now().subtract(
      PlanCache.maxAge + const Duration(days: 1),
    );
    SharedPreferences.setMockInitialValues({
      'plan.modules.v1': <String>['dashboard', 'revenue', 'ai_assistant'],
      'plan.modules.v1.savedAt': stale.millisecondsSinceEpoch,
    });
    await PlanCache.load();

    expect(PlanCache.fresh, isNull);
    expect(DoctorFeatureGuard.offlineFallback, DoctorFeatureGuard.baseModules);
  });

  test('an answer inside maxAge is trusted', () async {
    final recent = DateTime.now().subtract(const Duration(days: 2));
    SharedPreferences.setMockInitialValues({
      'plan.modules.v1': <String>['dashboard', 'revenue'],
      'plan.modules.v1.savedAt': recent.millisecondsSinceEpoch,
    });
    await PlanCache.load();

    expect(DoctorFeatureGuard.isEnabled(PlanCache.fresh!, 'revenue'), isTrue);
  });

  test('the full paid list is never the answer to silence', () async {
    await PlanCache.load();
    expect(
      DoctorFeatureGuard.offlineFallback,
      isNot(DoctorFeatureGuard.defaultModules),
    );
  });
}
