import 'package:doctor_management_app/core/clinic/clinic_access.dart';
import 'package:doctor_management_app/core/clinic/clinic_models.dart';
import 'package:doctor_management_app/core/clinic/clinic_permission.dart';
import 'package:doctor_management_app/core/clinic/role_templates.dart';
import 'package:doctor_management_app/features/advisor/domain/advisor_engine.dart';
import 'package:doctor_management_app/features/advisor/domain/advisor_models.dart';
import 'package:doctor_management_app/features/advisor/domain/advisor_roles.dart';
import 'package:doctor_management_app/features/advisor/domain/working_hours.dart';
import 'package:doctor_management_app/features/appointments/data/model/visits_model.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final now = DateTime(2026, 12, 14, 8);
  DateTime at(int plus, int h, [int m = 0]) =>
      DateTime(now.year, now.month, now.day + plus, h, m);

  final hours = WorkingHours(
    clinic: {
      for (var d = DateTime.monday; d <= DateTime.saturday; d++)
        d: const [HoursSpan(10 * 60, 19 * 60)],
    },
    confirmed: true,
  );

  Visit visit(
    String id,
    DateTime start, {
    String doctor = '',
    String? patient,
    int minutes = 30,
    VisitType type = VisitType.clinic,
    VisitStatus status = VisitStatus.scheduled,
    String? treatment,
  }) => Visit(
    id: id,
    patientId: patient ?? 'p-$id',
    attendingDoctorUid: doctor,
    scheduledStart: start,
    durationMinutes: minutes,
    address: '',
    status: status,
    visitType: type,
    treatmentType: treatment,
    createdAt: DateTime(2026, 12, 1),
    updatedAt: DateTime(2026, 12, 1),
  );

  ClinicAccess memberAccess({
    required String uid,
    required String roleId,
    required MemberKind kind,
    required Set<ClinicPermission> perms,
  }) => ClinicAccess(
    clinicId: 'owner-1',
    uid: uid,
    roleId: roleId,
    roleName: roleId,
    kind: kind,
    perms: perms,
  );

  ClinicAccess builtInAccess(String uid, String roleId) {
    final role = builtInRoles.firstWhere((r) => r.id == roleId);
    return memberAccess(
      uid: uid,
      roleId: role.id,
      kind: role.kind,
      perms: role.perms,
    );
  }

  test('every AdviceKind is mapped to at least one role', () {
    for (final kind in AdviceKind.values) {
      final roles = adviceKindRoles[kind];
      expect(roles, isNotNull, reason: '$kind missing from adviceKindRoles');
      expect(roles, isNotEmpty, reason: '$kind has no roles');
    }
    expect(adviceKindRoles.keys, hasLength(AdviceKind.values.length));
  });

  test('custom roles map by permissions and can match several', () {
    final frontAndAccounts = AdvisorViewer.fromAccess(
      memberAccess(
        uid: 'u1',
        roleId: 'custom_front_accounts',
        kind: MemberKind.staff,
        perms: const {
          ClinicPermission.patientsView,
          ClinicPermission.schedule,
          ClinicPermission.revenue,
        },
      ),
    );
    expect(
      frontAndAccounts.roles,
      equals({AdvisorRole.receptionist, AdvisorRole.accountant}),
    );

    final clinicalAndAdmin = AdvisorViewer.fromAccess(
      memberAccess(
        uid: 'u2',
        roleId: 'custom_nurse_lead',
        kind: MemberKind.staff,
        perms: const {
          ClinicPermission.clinicalView,
          ClinicPermission.settings,
        },
      ),
    );
    expect(
      clinicalAndAdmin.roles,
      equals({AdvisorRole.assistant, AdvisorRole.admin}),
    );
  });

  test('built-in roles see only their own kinds and owner sees all', () {
    final snapshot = AdvisorSnapshot(
      now: now,
      hours: hours.copyWith(confirmed: false),
      doctorNames: const {'': 'Dr Owner', 'doc-2': 'Dr Two'},
      patients: const {
        'p-a': AdvisorPatient(name: 'Asha'),
        'p-lab': AdvisorPatient(name: 'Ravi', phone: '1'),
        'p-due': AdvisorPatient(name: 'Meera', phone: '2'),
      },
      visits: [
        // Movable congestion -> receptionist.
        visit('a', at(0, 10), minutes: 60, type: VisitType.home),
        visit('b', at(0, 10)),
        // Crowded for doc-2 with nothing to move -> doctor (doc-2 only).
        for (var i = 0; i < 3; i++)
          visit('c$i', at(0, 11), doctor: 'doc-2', minutes: 40, type: VisitType.home),
        // Lab visit tomorrow -> assistant.
        visit('lab', at(1, 10), patient: 'p-lab'),
        // Due visit today -> receptionist + accountant.
        visit('due', at(0, 15), patient: 'p-due'),
      ],
      pendingLabCases: [
        AdvisorFact(patientId: 'p-lab', label: 'Crown', date: at(1, 0)),
      ],
      dues: const {'p-due': 1500},
      remindersOff: true,
    );

    final ownerKinds = adviseForViewer(
      snapshot,
      AdvisorViewer.fromAccess(ClinicAccess.owner('owner-1')),
    ).map((a) => a.kind).toSet();
    expect(
      ownerKinds,
      containsAll([
        AdviceKind.congestion,
        AdviceKind.labNotBack,
        AdviceKind.oldDues,
        AdviceKind.noPhone,
        AdviceKind.remindersOff,
        AdviceKind.confirmHours,
      ]),
    );

    final receptionistAdvice = adviseForViewer(
      snapshot,
      AdvisorViewer.fromAccess(builtInAccess('rec-1', 'receptionist')),
    );
    expect(
      receptionistAdvice.map((a) => a.kind),
      containsAll([AdviceKind.congestion, AdviceKind.oldDues, AdviceKind.noPhone]),
    );
    expect(
      receptionistAdvice
          .where((a) => a.kind == AdviceKind.congestion)
          .every((a) => a.rows.any((r) => r.action == AdviceDo.move)),
      isTrue,
    );
    expect(
      receptionistAdvice.map((a) => a.kind),
      isNot(contains(AdviceKind.labNotBack)),
    );
    expect(
      receptionistAdvice.map((a) => a.kind),
      isNot(contains(AdviceKind.remindersOff)),
    );

    final assistantAdvice = adviseForViewer(
      snapshot,
      AdvisorViewer.fromAccess(builtInAccess('asst-1', 'assistant')),
    );
    expect(assistantAdvice.map((a) => a.kind), [AdviceKind.labNotBack]);

    final accountantAdvice = adviseForViewer(
      snapshot,
      AdvisorViewer.fromAccess(builtInAccess('acc-1', 'accountant')),
    );
    expect(accountantAdvice.map((a) => a.kind), [AdviceKind.oldDues]);

    final adminAdvice = adviseForViewer(
      snapshot,
      AdvisorViewer.fromAccess(builtInAccess('adm-1', 'admin')),
    );
    expect(
      adminAdvice.map((a) => a.kind).toSet(),
      equals({AdviceKind.remindersOff, AdviceKind.confirmHours}),
    );
  });

  test('non-owner doctor sees only own day and own patients', () {
    final snapshot = AdvisorSnapshot(
      now: at(0, 18, 30),
      hours: hours,
      doctorNames: const {'': 'Dr Owner', 'doc-2': 'Dr Two'},
      patients: const {
        'p-own': AdvisorPatient(
          name: 'Own Patient',
          phone: '1',
          assignedDoctorUids: ['doc-2'],
        ),
        'p-other': AdvisorPatient(
          name: 'Other Patient',
          phone: '2',
          assignedDoctorUids: ['owner-1'],
        ),
      },
      visits: [
        // Owner finishing late (not doc-2).
        visit('o1', at(0, 18, 30), doctor: '', patient: 'p-other'),
        visit('o2', at(0, 18, 30), doctor: '', patient: 'p-other'),
        // Doc-2 crowded day with nothing to move.
        for (var i = 0; i < 3; i++)
          visit(
            'd$i',
            at(1, 11),
            doctor: 'doc-2',
            patient: 'p-own',
            minutes: 40,
            type: VisitType.home,
          ),
      ],
      awaitingReferrals: [
        AdvisorFact(patientId: 'p-own', label: 'Ortho', date: at(-20, 9)),
        AdvisorFact(patientId: 'p-other', label: 'Endo', date: at(-20, 9)),
      ],
    );

    final docViewer = AdvisorViewer.fromAccess(
      builtInAccess('doc-2', 'doctor'),
      ownPatientIds: ownPatientIdsForDoctor(snapshot, 'doc-2'),
    );
    final docAdvice = adviseForViewer(snapshot, docViewer);

    expect(
      docAdvice.map((a) => a.kind).toSet(),
      equals({AdviceKind.congestion, AdviceKind.referralSilent}),
    );
    expect(
      docAdvice
          .firstWhere((a) => a.kind == AdviceKind.congestion)
          .rows
          .any((r) => r.action == AdviceDo.move),
      isFalse,
    );
    expect(
      docAdvice
          .firstWhere((a) => a.kind == AdviceKind.referralSilent)
          .rows
          .map((r) => r.patientId),
      ['p-own'],
    );
  });
}
