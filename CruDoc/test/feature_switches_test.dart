import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:doctor_management_app/core/services/feature_switches.dart';
import 'package:doctor_management_app/features/dental/presentation/providers/dental_desktop_providers.dart';
import 'package:doctor_management_app/features/dental/presentation/providers/untreated_providers.dart';
import 'package:doctor_management_app/features/dental/records/dental_records_repo.dart';
import 'package:doctor_management_app/features/therapy/data/home_report_sync.dart';

class _Off extends FeatureSwitches {
  _Off(this.off);
  final Set<FeatureSwitch> off;

  @override
  Set<FeatureSwitch> build() => off;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('everything is on when the console cannot be read', () async {
    final c = ProviderContainer();
    addTearDown(c.dispose);
    for (final f in FeatureSwitch.values) {
      expect(c.read(featureOnProvider(f)), isTrue);
    }
    await c.read(featureSwitchesProvider.notifier).refresh();
    expect(c.read(featureSwitchesProvider), isEmpty);
    expect(await featuresOff(), isEmpty);
  });

  test('one turned off leaves the other on', () {
    final c = ProviderContainer(
      overrides: [
        featureSwitchesProvider.overrideWith(
          () => _Off({FeatureSwitch.untreatedFinder}),
        ),
      ],
    );
    addTearDown(c.dispose);
    expect(c.read(untreatedProvider), isEmpty);
    expect(c.read(patientUntreatedProvider('p')), isNull);
    expect(c.read(featureOnProvider(FeatureSwitch.homeReports)), isTrue);
  });

  test('home answers already in the record stop showing', () async {
    final today = DateTime.now();
    final report = DentalRecord.create('p', RecKind.physioHomeReport, {
      'stopAt': 7,
      'days': {
        '${today.year}-${'${today.month}'.padLeft(2, '0')}-'
            '${'${today.day}'.padLeft(2, '0')}': {
          'done': ['a'],
          'pain': 3,
          'feel': <String, dynamic>{},
        },
      },
    });
    Future<bool> shows(Set<FeatureSwitch> off) async {
      final c = ProviderContainer(
        overrides: [
          featureSwitchesProvider.overrideWith(() => _Off(off)),
          dentalDoctorIdProvider.overrideWithValue('d'),
          patientRecordsProvider.overrideWith(
            (_, k) async =>
                k.kind == RecKind.physioHomeReport ? [report] : const [],
          ),
        ],
      );
      addTearDown(c.dispose);
      c.listen(homeProgressProvider('p'), (_, _) {});
      await Future<void>.delayed(Duration.zero);
      return c.read(homeProgressProvider('p')) != null;
    }

    expect(await shows(const {}), isTrue);
    expect(await shows(const {FeatureSwitch.homeReports}), isFalse);
  });
}
