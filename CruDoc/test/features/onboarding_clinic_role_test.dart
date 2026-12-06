import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:doctor_management_app/core/clinic/clinic_access.dart';
import 'package:doctor_management_app/core/clinic/clinic_models.dart';
import 'package:doctor_management_app/core/clinic/clinic_permission.dart';
import 'package:doctor_management_app/core/models/doctor_specialty.dart';
import 'package:doctor_management_app/core/theme/cru_theme.dart';
import 'package:doctor_management_app/features/campaigns/data/providers/campaign_providers.dart';
import 'package:doctor_management_app/features/onboarding/presentation/onboarding_flow.dart';

/// Signup: a clinic owner says whether they see patients; a manager-owner
/// runs the clinic without medical records. Solo doctors keep everything.
void main() {
  group('WorkMode', () {
    test('only a clinic manager is a non-doctor owner', () {
      expect(WorkMode.solo.ownerIsDoctor, isTrue);
      expect(WorkMode.clinicDoctor.ownerIsDoctor, isTrue);
      expect(WorkMode.clinicManager.ownerIsDoctor, isFalse);
    });

    test('both clinic choices set up a clinic; solo does not', () {
      expect(WorkMode.solo.isClinic, isFalse);
      expect(WorkMode.clinicDoctor.isClinic, isTrue);
      expect(WorkMode.clinicManager.isClinic, isTrue);
      expect(WorkMode.invited.isClinic, isFalse);
    });

    test('clinics get multi-device access; solo does not', () {
      final spec = DoctorSpecialty.ofType(DoctorSpecialtyType.dentist);
      expect(
        trialModules(WorkMode.clinicManager, spec),
        contains('multi_device_access'),
      );
      expect(
        trialModules(WorkMode.solo, spec),
        isNot(contains('multi_device_access')),
      );
    });
  });

  testWidgets('a manager is asked what the clinic practises', (tester) async {
    tester.view.physicalSize = const Size(1200, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          whatsAppConnectionProvider.overrideWith((ref) => Stream.value(null)),
        ],
        child: MaterialApp(
          theme: CruTheme.day(),
          home: OnboardingFlow(onDone: () {}, initialName: 'Priya Nair'),
        ),
      ),
    );
    await tester.pump(const Duration(seconds: 1));
    expect(find.text(WorkMode.clinicManager.label), findsOneWidget);
    await tester.tap(find.text(WorkMode.clinicManager.label));
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('What does your clinic practise?'), findsOneWidget);
  });

  group('ClinicAccess.owner', () {
    test('a doctor-owner (and every solo doctor) keeps everything', () {
      final a = ClinicAccess.owner('u1');
      expect(a.perms, ClinicPermission.values.toSet());
      expect(a.kind, MemberKind.doctor);
    });

    test('a manager-owner runs the clinic without medical records', () {
      final a = ClinicAccess.owner('u1', clinical: false);
      expect(a.isOwner, isTrue);
      expect(a.kind, MemberKind.staff);
      expect(a.can(ClinicPermission.clinicalView), isFalse);
      expect(a.can(ClinicPermission.clinicalEdit), isFalse);
      for (final p in [
        ClinicPermission.team,
        ClinicPermission.settings,
        ClinicPermission.billing,
        ClinicPermission.revenue,
        ClinicPermission.patientsView,
        ClinicPermission.patientsEdit,
      ]) {
        expect(a.can(p), isTrue, reason: '$p');
      }
      expect(a.allowsModule('patients'), isTrue);
    });

    test("a manager-owner's restriction survives the offline cache", () {
      final a = ClinicAccess.fromJson(
        ClinicAccess.owner('u1', clinical: false).toJson(),
      );
      expect(a.can(ClinicPermission.clinicalView), isFalse);
      expect(a.can(ClinicPermission.team), isTrue);
    });
  });
}
