/// Who sees which advisor suggestions. Pure domain mapping and viewer scoping.
library;

import 'package:doctor_management_app/core/clinic/clinic_access.dart';
import 'package:doctor_management_app/core/clinic/clinic_models.dart';
import 'package:doctor_management_app/core/clinic/clinic_permission.dart';
import 'package:doctor_management_app/features/advisor/domain/advisor_models.dart';

/// Clinic roles that receive advisor suggestions.
enum AdvisorRole {
  doctor('Doctor'),
  receptionist('Receptionist'),
  assistant('Assistant'),
  accountant('Accountant'),
  admin('Admin');

  const AdvisorRole(this.label);
  final String label;
}

/// Every [AdviceKind] mapped to the roles that act on it.
const Map<AdviceKind, Set<AdvisorRole>> adviceKindRoles = {
  AdviceKind.congestion: {AdvisorRole.doctor, AdvisorRole.receptionist},
  AdviceKind.runningLate: {AdvisorRole.receptionist},
  AdviceKind.consultationRunningLong: {AdvisorRole.doctor},
  AdviceKind.skippedTokenForgotten: {AdvisorRole.receptionist},
  AdviceKind.longWait: {AdvisorRole.receptionist},
  AdviceKind.pastClosing: {AdvisorRole.doctor},
  AdviceKind.sterilisationNotLogged: {AdvisorRole.assistant},
  AdviceKind.stockRunningOut: {AdvisorRole.assistant},
  AdviceKind.labNotBack: {AdvisorRole.assistant},
  AdviceKind.freedSlot: {AdvisorRole.receptionist},
  AdviceKind.requestsWaiting: {AdvisorRole.receptionist},
  AdviceKind.notSynced: {AdvisorRole.admin},
  AdviceKind.storageFull: {AdvisorRole.admin},
  AdviceKind.remindersOff: {AdvisorRole.admin},
  AdviceKind.noShowRisk: {AdvisorRole.receptionist},
  AdviceKind.repeatCanceller: {AdvisorRole.receptionist},
  AdviceKind.oftenMissedSlot: {AdvisorRole.receptionist},
  AdviceKind.noBreak: {AdvisorRole.doctor},
  AdviceKind.noTravelTime: {AdvisorRole.receptionist},
  AdviceKind.oneDoctorOverloaded: {AdvisorRole.receptionist},
  AdviceKind.oldDues: {AdvisorRole.receptionist, AdvisorRole.accountant},
  AdviceKind.duesOver30: {AdvisorRole.accountant},
  AdviceKind.paymentUnconfirmed: {
    AdvisorRole.receptionist,
    AdvisorRole.accountant,
  },
  AdviceKind.invoicesUnpaid: {AdvisorRole.accountant},
  AdviceKind.unbilled: {
    // The doctor who finished the visit takes the money too.
    AdvisorRole.doctor,
    AdvisorRole.receptionist,
    AdvisorRole.accountant,
  },
  AdviceKind.unclosed: {AdvisorRole.receptionist},
  AdviceKind.notesUnfinished: {AdvisorRole.doctor},
  AdviceKind.consentMissing: {AdvisorRole.assistant},
  AdviceKind.noPhone: {AdvisorRole.receptionist},
  AdviceKind.followUpOverdue: {AdvisorRole.receptionist},
  AdviceKind.treatmentNotBooked: {AdvisorRole.receptionist},
  AdviceKind.findingNoPlan: {AdvisorRole.doctor},
  AdviceKind.openWorkToday: {AdvisorRole.doctor},
  AdviceKind.stalledPackage: {AdvisorRole.receptionist},
  AdviceKind.packageExpiring: {AdvisorRole.receptionist},
  AdviceKind.treatmentStopped: {AdvisorRole.doctor},
  AdviceKind.homePainUp: {AdvisorRole.doctor},
  AdviceKind.homeExerciseStopped: {AdvisorRole.doctor},
  AdviceKind.referralSilent: {AdvisorRole.doctor},
  AdviceKind.painNotImproving: {AdvisorRole.doctor},
  AdviceKind.packageUsedUp: {AdvisorRole.receptionist},
  AdviceKind.newNoReturn: {AdvisorRole.receptionist},
  AdviceKind.notSeenIn6Months: {AdvisorRole.receptionist},
  AdviceKind.quietDay: {AdvisorRole.receptionist},
  AdviceKind.busyDay: {AdvisorRole.receptionist},
  AdviceKind.visitLength: {AdvisorRole.doctor},
  AdviceKind.walkInHours: {AdvisorRole.doctor},
  AdviceKind.lateStart: {AdvisorRole.doctor},
  AdviceKind.weekdayRunsLate: {AdvisorRole.doctor},
  AdviceKind.homeRoute: {AdvisorRole.doctor},
  AdviceKind.collectionLow: {AdvisorRole.accountant},
  AdviceKind.expenseHigh: {AdvisorRole.accountant},
  AdviceKind.staffTasksOverdue: {AdvisorRole.admin},
  AdviceKind.subscriptionExpiring: {AdvisorRole.admin},
  AdviceKind.creditsLow: {AdvisorRole.admin},
  AdviceKind.documentsIncomplete: {AdvisorRole.admin},
  AdviceKind.confirmHours: {AdvisorRole.admin},
};

/// Effective roles for [advice].
///
/// Movable congestion cards go to the receptionist; unmovable crowded-day
/// cards go to the doctor.
Set<AdvisorRole> rolesForAdvice(Advice advice) {
  if (advice.kind == AdviceKind.congestion) {
    final movable = advice.rows.any((r) => r.action == AdviceDo.move);
    return movable
        ? const {AdvisorRole.receptionist}
        : const {AdvisorRole.doctor};
  }
  return adviceKindRoles[advice.kind] ?? const {};
}

bool adviceMatchesRoles(Advice advice, Set<AdvisorRole> roles) =>
    rolesForAdvice(advice).any(roles.contains);

/// Who is currently looking at the advisor.
class AdvisorViewer {
  const AdvisorViewer({
    required this.isOwner,
    required this.roles,
    this.doctorUid,
    this.ownPatientIds = const {},
  });

  final bool isOwner;
  final Set<AdvisorRole> roles;
  final String? doctorUid;
  final Set<String> ownPatientIds;

  static final AdvisorViewer owner = AdvisorViewer(
    isOwner: true,
    roles: AdvisorRole.values.toSet(),
  );

  static const AdvisorViewer none = AdvisorViewer(isOwner: false, roles: {});

  AdvisorViewer withOwnPatients(Set<String> patientIds) => AdvisorViewer(
    isOwner: isOwner,
    roles: roles,
    doctorUid: doctorUid,
    ownPatientIds: patientIds,
  );

  /// Resolves the viewer from [access].
  ///
  /// Built-in roles map directly by `roleId`. Custom roles map by permissions:
  /// schedule -> receptionist, clinical -> assistant, revenue -> accountant,
  /// settings -> admin (plus doctor if `kind == MemberKind.doctor`).
  factory AdvisorViewer.fromAccess(
    ClinicAccess? access, {
    bool isDemo = false,
    Set<String> ownPatientIds = const {},
  }) {
    if (access == null) return isDemo ? owner : none;
    if (access.isOwner) return owner;

    final roles = switch (access.roleId) {
      'admin' => const {AdvisorRole.admin},
      'doctor' => const {AdvisorRole.doctor},
      'receptionist' => const {AdvisorRole.receptionist},
      'assistant' => const {AdvisorRole.assistant},
      'accountant' => const {AdvisorRole.accountant},
      _ => <AdvisorRole>{
        if (access.kind == MemberKind.doctor) AdvisorRole.doctor,
        if (access.can(ClinicPermission.schedule)) AdvisorRole.receptionist,
        if (access.can(ClinicPermission.clinicalView) ||
            access.can(ClinicPermission.clinicalEdit))
          AdvisorRole.assistant,
        if (access.can(ClinicPermission.revenue)) AdvisorRole.accountant,
        if (access.can(ClinicPermission.settings)) AdvisorRole.admin,
      },
    };
    return AdvisorViewer(
      isOwner: false,
      roles: roles,
      doctorUid: roles.contains(AdvisorRole.doctor) ? access.uid : null,
      ownPatientIds: ownPatientIds,
    );
  }
}

/// Patients assigned to or seen by [doctorUid].
Set<String> ownPatientIdsForDoctor(AdvisorSnapshot s, String doctorUid) {
  final ids = <String>{};
  for (final e in s.patients.entries) {
    if (e.value.assignedDoctorUids.contains(doctorUid)) {
      ids.add(e.key);
    }
  }
  for (final v in s.visits) {
    if (!v.isDeleted && v.attendingDoctorUid == doctorUid) {
      ids.add(v.patientId);
    }
  }
  for (final q in s.queue) {
    if (!q.isDeleted &&
        q.attendingDoctorUid == doctorUid &&
        (q.patientId?.isNotEmpty ?? false)) {
      ids.add(q.patientId!);
    }
  }
  return ids;
}
