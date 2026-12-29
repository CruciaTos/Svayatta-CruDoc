import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:doctor_management_app/core/clinic/clinic_access.dart';
import 'package:doctor_management_app/core/clinic/clinic_doctors_provider.dart';
import 'package:doctor_management_app/core/clinic/clinic_models.dart';
import 'package:doctor_management_app/core/clinic/clinic_permission.dart';
import 'package:doctor_management_app/core/clinic/clinic_session.dart';
import 'package:doctor_management_app/features/appointments/data/model/visits_model.dart';
import 'package:doctor_management_app/features/appointments/data/providers/visit_providers.dart';
import 'package:doctor_management_app/features/dashboard/data/providers/dashboard_providers.dart';
import 'package:doctor_management_app/features/radiology/data/radiology_models.dart';
import 'package:doctor_management_app/features/radiology/data/radiology_providers.dart';
import 'package:doctor_management_app/features/revenue/data/models/revenue_entry.dart';
import 'package:doctor_management_app/features/revenue/data/providers/revenue_providers.dart';
import 'package:doctor_management_app/features/revenue/domain/doctor_work.dart';
import 'package:doctor_management_app/features/revenue/domain/revenue_models.dart';
import 'package:doctor_management_app/features/revenue/presentation/widgets/overview/doctor_work_card.dart';
import 'package:doctor_management_app/features/team/data/team_providers.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

Visit _visit(
  String id, {
  required String patientId,
  required DateTime at,
  String doctorUid = '',
  VisitStatus status = VisitStatus.completed,
  bool deleted = false,
}) => Visit.fromMap({'patientId': patientId}, id: id).copyWith(
  scheduledStart: at,
  attendingDoctorUid: doctorUid,
  status: status,
  isDeleted: deleted,
);

void main() {
  final spanStart = DateTime(2026, 11, 1);
  final spanEnd = DateTime(2026, 12, 1);
  final span = DateSpan(spanStart, spanEnd);
  final inPeriod = DateTime(2026, 11, 10, 11);
  final outOfPeriod = DateTime(2026, 10, 28, 11);

  group('clinicWork domain calculation', () {
    test(
      'counts unique patients, signed reports, X-rays and Not recorded without guessing',
      () {
        final doctors = const [
          (uid: 'd1', name: 'Dr. Asha Rao'),
          (uid: 'd2', name: 'Dr. Kiran Menon'),
        ];

        final visits = [
          // d1 sees p1 twice and p2 once -> 2 unique patients.
          _visit('v1', patientId: 'p1', at: inPeriod, doctorUid: 'd1'),
          _visit(
            'v2',
            patientId: 'p1',
            at: inPeriod.add(const Duration(days: 1)),
            doctorUid: 'd1',
          ),
          _visit('v3', patientId: 'p2', at: inPeriod, doctorUid: 'd1'),
          // Scheduled / cancelled / deleted / out-of-period visits are ignored.
          _visit(
            'v4',
            patientId: 'p3',
            at: inPeriod,
            doctorUid: 'd2',
            status: VisitStatus.scheduled,
          ),
          _visit(
            'v5',
            patientId: 'p4',
            at: inPeriod,
            doctorUid: 'd2',
            deleted: true,
          ),
          _visit('v6', patientId: 'p5', at: outOfPeriod, doctorUid: 'd2'),
          // Missing doctor -> counted under "Not recorded", never guessed.
          _visit('v7', patientId: 'p6', at: inPeriod, doctorUid: ''),
          _visit('v8', patientId: 'p7', at: inPeriod, doctorUid: 'former-doc'),
        ];

        final ms = inPeriod.millisecondsSinceEpoch;
        final oldMs = outOfPeriod.millisecondsSinceEpoch;
        final studies = [
          RadStudy.fromJson({
            'id': 's1',
            'patientId': 'p1',
            'patientName': 'A',
            'modality': 'opg',
            'studyDate': ms,
            'receivedAt': ms,
          }),
          RadStudy.fromJson({
            'id': 's2',
            'patientId': 'p2',
            'patientName': 'B',
            'modality': 'iopa',
            'studyDate': ms,
            'receivedAt': ms,
          }),
          RadStudy.fromJson({
            'id': 's3',
            'patientId': 'p5',
            'patientName': 'C',
            'modality': 'opg',
            'studyDate': oldMs,
            'receivedAt': oldMs,
          }),
        ];

        final reports = [
          // Matches "Dr. Asha Rao" even without "Dr." prefix and extra spaces.
          RadReport.fromJson({
            'id': 'r1',
            'studyId': 's1',
            'patientId': 'p1',
            'status': 'finalised',
            'signedBy': 'asha   rao',
            'signedAt': ms,
          }),
          // Empty signedBy -> Not recorded.
          RadReport.fromJson({
            'id': 'r2',
            'studyId': 's2',
            'patientId': 'p2',
            'status': 'finalised',
            'signedBy': '',
            'signedAt': ms,
          }),
          // Draft report not yet signed -> ignored.
          RadReport.fromJson({
            'id': 'r3',
            'studyId': 's2',
            'patientId': 'p2',
            'status': 'draft',
            'signedBy': 'Dr. Kiran Menon',
            'signedAt': ms,
          }),
        ];

        final work = clinicWork(
          doctors: doctors,
          visits: visits,
          studies: studies,
          reports: reports,
          span: span,
          left: {'former-doc'},
        );

        expect(work.isEmpty, isFalse);
        expect(work.hasReports, isTrue);
        expect(work.doctors[0], (name: 'Dr. Asha Rao', patients: 2, xrays: 2, reportsSigned: 1));
        expect(work.doctors[1], (name: 'Dr. Kiran Menon', patients: 0, xrays: 0, reportsSigned: 0));
        expect(work.patientsNotRecorded, 1);
        expect(work.patientsLeft, 1);
        expect(work.patientsOther, 0);
        expect(work.reportsNotRecorded, 1);
        expect(work.xraysNotRecorded, 0);
      },
    );

    test('two doctors sharing the same name never guess signed reports', () {
      final ms = inPeriod.millisecondsSinceEpoch;
      final work = clinicWork(
        doctors: const [
          (uid: 'd1', name: 'Dr. Raj Patel'),
          (uid: 'd2', name: 'Dr. Raj Patel'),
        ],
        visits: const [],
        studies: const [],
        reports: [
          RadReport.fromJson({
            'id': 'r1',
            'studyId': 's1',
            'patientId': 'p1',
            'status': 'finalised',
            'signedBy': 'Dr. Raj Patel',
            'signedAt': ms,
          }),
        ],
        span: span,
      );

      expect(work.doctors.every((d) => d.reportsSigned == 0), isTrue);
      expect(work.reportsNotRecorded, 1);
    });
  });

  group('who signed, and which X-rays', () {
    final ms = inPeriod.millisecondsSinceEpoch;
    RadReport signed(String uid, String name) => RadReport.fromJson({
      'id': uid + name,
      'studyId': 's',
      'patientId': 'p',
      'status': 'finalised',
      'signedBy': name,
      'signedByUid': uid,
      'signedAt': ms,
    });

    test('the signer account counts, not the printed name', () {
      final work = clinicWork(
        doctors: const [
          (uid: 'd1', name: 'Dr. Asha Rao'),
          (uid: 'd2', name: 'Dr. Kiran Menon'),
        ],
        visits: const [],
        studies: const [],
        reports: [
          signed('d2', 'Dr. Asha Rao'),
          signed('gone', 'Dr. Asha Rao'),
          signed('desk', 'Dr. Asha Rao'),
          signed('', 'Dr. Asha Rao'),
          signed('', 'Dr. Asha Rao, MDS'),
        ],
        span: span,
        left: {'gone'},
      );
      expect(work.doctors.map((d) => d.reportsSigned), [1, 1]);
      expect(work.reportsLeft, 1);
      expect(work.reportsOther, 1);
      expect(work.reportsNotRecorded, 1);
    });

    test('X-rays are counted by their date, without photos or 3D pictures', () {
      RadStudy xray(String id, DateTime at, {String modality = 'opg'}) =>
          RadStudy.fromJson({
            'id': id,
            'modality': modality,
            'studyDate': at.millisecondsSinceEpoch,
            'receivedAt': ms,
          });
      final work = clinicWork(
        doctors: const [],
        visits: const [],
        studies: [
          xray('now', inPeriod),
          xray('old', DateTime(2019)),
          xray('photo', inPeriod, modality: 'photo'),
          xray('from3d', inPeriod).copyWith(
            extras: {'madeFrom3dScan': true},
          ),
        ],
        reports: const [],
        span: span,
      );
      expect(work.xraysNotRecorded, 1);
    });

    test('an X-ray goes only with the one doctor who saw the patient that day', () {
      RadStudy xray(String id, String patient, DateTime at) => RadStudy.fromJson({
        'id': id,
        'patientId': patient,
        'modality': 'iopa',
        'studyDate': at.millisecondsSinceEpoch,
        'receivedAt': ms,
      });
      final next = inPeriod.add(const Duration(days: 1));
      final work = clinicWork(
        doctors: const [
          (uid: 'd1', name: 'Dr. Asha Rao'),
          (uid: 'd2', name: 'Dr. Kiran Menon'),
        ],
        visits: [
          _visit('a', patientId: 'one', at: inPeriod, doctorUid: 'd1'),
          _visit('b', patientId: 'both', at: inPeriod, doctorUid: 'd1'),
          _visit('c', patientId: 'both', at: inPeriod, doctorUid: 'd2'),
          _visit('d', patientId: 'nobody', at: inPeriod),
          _visit('e', patientId: 'left', at: inPeriod, doctorUid: 'gone'),
          _visit(
            'f',
            patientId: 'booked',
            at: inPeriod,
            doctorUid: 'd2',
            status: VisitStatus.scheduled,
          ),
        ],
        studies: [
          xray('1', 'one', inPeriod.add(const Duration(hours: 5))),
          xray('2', 'one', next), // not seen that day
          xray('3', 'both', inPeriod),
          xray('4', 'nobody', inPeriod),
          xray('5', 'left', inPeriod),
          xray('6', 'booked', inPeriod),
          xray('7', '', inPeriod),
        ],
        reports: const [],
        span: span,
        left: {'gone'},
      );
      expect(work.doctors.map((d) => d.xrays), [1, 0]);
      expect(work.xraysLeft, 1);
      expect(work.xraysOther, 0);
      expect(work.xraysNotRecorded, 5);
    });
  });

  group('DoctorWorkCard visibility and layout', () {
    Widget buildCard({
      required ClinicAccess access,
      required List<ClinicMember> doctors,
      required List<Visit> visits,
      List<RadStudy> studies = const [],
      List<RadReport> reports = const [],
    }) {
      return ProviderScope(
        overrides: [
          clinicAccessProvider.overrideWith((_) => Stream.value(access)),
          clinicDoctorsProvider.overrideWith((_) => Stream.value(doctors)),
          dashboardNowProvider.overrideWithValue(inPeriod),
          recentRevenueEntriesProvider.overrideWith(
            (_) => Stream.value(const <RevenueEntry>[]),
          ),
          allVisitsProvider.overrideWith((_) => Stream.value(visits)),
          radStudiesProvider.overrideWith((_) async => studies),
          radReportsProvider.overrideWith((_) async => reports),
          clinicMembersProvider.overrideWith(
            (_) => Stream.value([
              ...doctors,
              ClinicMember.fromMap('left', {
                'name': 'Dr. Meera Nair',
                'kind': 'doctor',
                'active': false,
              }),
            ]),
          ),
        ],
        child: MaterialApp(
          theme: CruTheme.day(),
          home: const Scaffold(body: DoctorWorkCard()),
        ),
      );
    }

    final doc1 = ClinicMember.fromMap('d1', {
      'name': 'Dr. Asha Rao',
      'kind': 'doctor',
      'active': true,
    });
    final doc2 = ClinicMember.fromMap('d2', {
      'name': 'Dr. Kiran Menon',
      'kind': 'doctor',
      'active': true,
    });

    testWidgets('hidden for solo doctor and for role without revenue permission', (
      tester,
    ) async {
      await tester.pumpWidget(
        buildCard(
          access: ClinicAccess.owner('d1'),
          doctors: [doc1],
          visits: [_visit('v1', patientId: 'p1', at: inPeriod, doctorUid: 'd1')],
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Work by doctor'), findsNothing);

      const frontDesk = ClinicAccess(
        clinicId: 'c1',
        uid: 'u-rec',
        roleId: 'receptionist',
        roleName: 'Receptionist',
        kind: MemberKind.staff,
        perms: {ClinicPermission.schedule, ClinicPermission.patientsView},
      );
      await tester.pumpWidget(
        buildCard(
          access: frontDesk,
          doctors: [doc1, doc2],
          visits: [_visit('v1', patientId: 'p1', at: inPeriod, doctorUid: 'd1')],
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Work by doctor'), findsNothing);
    });

    testWidgets(
      'shows doctor counts, Not recorded row, and X-rays for multi-doctor clinic with clinicalView',
      (tester) async {
        final ms = inPeriod.millisecondsSinceEpoch;
        await tester.pumpWidget(
          buildCard(
            access: ClinicAccess.owner('d1'),
            doctors: [doc1, doc2],
            visits: [
              _visit('v1', patientId: 'p1', at: inPeriod, doctorUid: 'd1'),
              _visit('v2', patientId: 'p2', at: inPeriod, doctorUid: ''),
              _visit('v3', patientId: 'p3', at: inPeriod, doctorUid: 'left'),
            ],
            studies: [
              RadStudy.fromJson({
                'id': 's1',
                'patientId': 'p1',
                'patientName': 'A',
                'modality': 'opg',
                'studyDate': ms,
                'receivedAt': ms,
              }),
            ],
            reports: [
              RadReport.fromJson({
                'id': 'r1',
                'studyId': 's1',
                'patientId': 'p1',
                'status': 'finalised',
                'signedBy': 'Dr. Asha Rao',
                'signedAt': ms,
              }),
            ],
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Work by doctor'), findsOneWidget);
        expect(find.text('Patients'), findsOneWidget);
        expect(find.text('Reports'), findsOneWidget);
        expect(find.text('Dr. Asha Rao'), findsOneWidget);
        expect(find.text('Not recorded'), findsOneWidget);
        expect(find.text('Doctors who left'), findsOneWidget);
        expect(find.text('Not in doctor list'), findsNothing);
        expect(find.text('X-rays'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'accountant with revenue but without clinicalView sees patients without X-rays or reports',
      (tester) async {
        final ms = inPeriod.millisecondsSinceEpoch;
        const accountant = ClinicAccess(
          clinicId: 'c1',
          uid: 'u-acc',
          roleId: 'accountant',
          roleName: 'Accountant',
          kind: MemberKind.staff,
          perms: {ClinicPermission.revenue},
        );
        await tester.pumpWidget(
          buildCard(
            access: accountant,
            doctors: [doc1, doc2],
            visits: [
              _visit('v1', patientId: 'p1', at: inPeriod, doctorUid: 'd1'),
            ],
            studies: [
              RadStudy.fromJson({
                'id': 's1',
                'patientId': 'p1',
                'patientName': 'A',
                'modality': 'opg',
                'studyDate': ms,
                'receivedAt': ms,
              }),
            ],
            reports: [
              RadReport.fromJson({
                'id': 'r1',
                'studyId': 's1',
                'patientId': 'p1',
                'status': 'finalised',
                'signedBy': 'Dr. Asha Rao',
                'signedAt': ms,
              }),
            ],
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Work by doctor'), findsOneWidget);
        expect(find.text('Patients'), findsOneWidget);
        expect(find.text('Reports'), findsNothing);
        expect(find.text('X-rays'), findsNothing);
      },
    );
  });
}
