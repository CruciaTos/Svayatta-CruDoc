import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';

import 'package:doctor_management_app/core/clinic/clinic_access.dart';
import 'package:doctor_management_app/core/clinic/clinic_models.dart';
import 'package:doctor_management_app/core/clinic/clinic_permission.dart';
import 'package:doctor_management_app/core/providers/specialty_provider.dart';
import 'package:doctor_management_app/features/dashboard/data/providers/morning_huddle_provider.dart';
import 'package:doctor_management_app/features/dashboard/domain/morning_huddle.dart';

import 'dashboard_fixtures.dart';
import 'huddle_fixtures.dart';

Future<MorningHuddle?> _read(
  List<Override> overrides, {
  ClinicAccess? access,
}) async {
  final container = ProviderContainer(
    overrides: [
      ...dashboardOverrides(evening: false, access: access),
      ...overrides,
    ],
    retry: (_, _) => null,
  );
  addTearDown(container.dispose);
  container.listen(morningHuddleProvider, (_, _) {});
  for (var i = 0; i < 10; i++) {
    await Future<void>.delayed(Duration.zero);
  }
  return container.read(morningHuddleProvider);
}

HuddlePatient _of(MorningHuddle h, String id) =>
    h.patients.singleWhere((p) => p.visit.patient?.id == id);

void main() {
  test(
    'gathers treatment, dues and recalls for the patients still to come',
    () async {
      final h = (await _read(huddleOverrides()))!;
      // Five were seen this morning; eight are left.
      expect(h.patients, hasLength(8));
      expect(
        [for (final p in h.pending) p.visit.patient!.id],
        ['kavya', 'lakshmi', 'rohan'],
      );
      expect(_of(h, 'kavya').untreated!.items, hasLength(2));
      expect(_of(h, 'kavya').due, 4500);
      expect(_of(h, 'lakshmi').recalls.single.due, DateTime(2026, 8, 12));
      expect(_of(h, 'sneha').hasPending, isFalse);
      expect(h.notLoaded, isEmpty);
    },
  );

  test('says nothing while the records are loading', () async {
    expect(await _read(huddleOverrides(untreated: () => null)), isNull);
    expect(
      await _read(huddleOverrides(payments: () => const Stream.empty())),
      isNull,
    );
  });

  test(
    'payments that fail to load are named, not shown as nothing owed',
    () async {
      final h = (await _read(
        huddleOverrides(payments: () => Stream.error('offline')),
      ))!;
      expect(h.notLoaded, ['payments']);
      expect(_of(h, 'kavya').untreated, isNotNull);
    },
  );

  test('dues are kept from people whose role has no billing', () async {
    final h = (await _read(
      huddleOverrides(),
      access: const ClinicAccess(
        clinicId: 'c',
        uid: 'u',
        roleId: 'dentist',
        roleName: 'Dentist',
        kind: MemberKind.doctor,
        perms: {ClinicPermission.clinicalView},
      ),
    ))!;
    expect(_of(h, 'kavya').due, 0);
    expect(_of(h, 'kavya').untreated, isNotNull);
    expect(h.notLoaded, isEmpty);
  });

  test('is for dentists only', () async {
    expect(
      await _read([
        ...huddleOverrides().skip(1),
        isDentistProvider.overrideWithValue(false),
      ]),
      isNull,
    );
  });
}
