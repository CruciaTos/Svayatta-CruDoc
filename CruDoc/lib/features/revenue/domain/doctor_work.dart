/// What each doctor of a clinic did in a period, counted only from what the
/// records say. Nothing is credited to anyone a record doesn't name.
library;

import 'package:doctor_management_app/features/appointments/data/model/visits_model.dart';
import 'package:doctor_management_app/features/radiology/data/radiology_models.dart';
import 'package:doctor_management_app/features/revenue/domain/revenue_models.dart';

typedef DoctorWork = ({
  String name,
  int patients,
  int xrays,
  int reportsSigned,
});

class ClinicWork {
  const ClinicWork({
    required this.doctors,
    required this.patientsNotRecorded,
    required this.reportsNotRecorded,
    this.xraysNotRecorded = 0,
    this.patientsLeft = 0,
    this.reportsLeft = 0,
    this.xraysLeft = 0,
    this.patientsOther = 0,
    this.reportsOther = 0,
    this.xraysOther = 0,
  });

  final List<DoctorWork> doctors;

  /// Patients seen on visits that name no doctor.
  final int patientsNotRecorded;
  final int reportsNotRecorded;

  /// Work recorded under a doctor who has since left the clinic.
  final int patientsLeft;
  final int reportsLeft;
  final int xraysLeft;

  /// Work recorded under an account that is neither.
  final int patientsOther;
  final int reportsOther;
  final int xraysOther;

  /// X-rays of patients no doctor, or more than one, saw that day.
  final int xraysNotRecorded;

  bool get hasXrays =>
      xraysNotRecorded > 0 ||
      xraysLeft > 0 ||
      xraysOther > 0 ||
      doctors.any((d) => d.xrays > 0);

  bool get hasReports =>
      reportsNotRecorded > 0 ||
      reportsLeft > 0 ||
      reportsOther > 0 ||
      doctors.any((d) => d.reportsSigned > 0);
  bool get isEmpty =>
      patientsNotRecorded == 0 &&
      patientsLeft == 0 &&
      patientsOther == 0 &&
      !hasXrays &&
      !hasReports &&
      doctors.every((d) => d.patients == 0);
}

/// "Dr. Asha Rao" and "asha rao" are one person.
String _person(String name) => name
    .toLowerCase()
    .replaceFirst(RegExp(r'^\s*dr\b\.?'), '')
    .replaceAll(RegExp(r'\s+'), ' ')
    .trim();

ClinicWork clinicWork({
  required List<({String uid, String name})> doctors,
  required Iterable<Visit> visits,
  required Iterable<RadStudy> studies,
  required Iterable<RadReport> reports,
  required DateSpan span,
  Set<String> left = const {},
}) {
  final patients = {for (final d in doctors) d.uid: <String>{}};
  final unnamed = <String>{};
  final gone = <String>{};
  final other = <String>{};
  for (final v in visits) {
    if (v.isDeleted ||
        v.status != VisitStatus.completed ||
        !span.contains(v.scheduledStart)) {
      continue;
    }
    final uid = v.attendingDoctorUid;
    (patients[uid] ??
            (uid.isEmpty
                ? unnamed
                : left.contains(uid)
                ? gone
                : other))
        .add(v.patientId);
  }

  // Who took an X-ray isn't recorded: it goes with the one doctor who saw
  // the patient on its date.
  String dayKey(String patientId, DateTime at) {
    final d = at.toLocal();
    return '$patientId ${d.year}-${d.month}-${d.day}';
  }

  final seenBy = <String, Set<String>>{};
  for (final v in visits) {
    if (v.isDeleted || v.status != VisitStatus.completed) continue;
    (seenBy[dayKey(v.patientId, v.scheduledStart)] ??= {}).add(
      v.attendingDoctorUid,
    );
  }
  final xrays = {for (final d in doctors) d.uid: 0};
  var xraysUnknown = 0, xraysGone = 0, xraysOther = 0;
  for (final s in studies) {
    // By the date on the X-ray, not the day it was imported. Photos and
    // pictures saved from a 3D scan are not X-rays taken.
    if (!span.contains(s.studyDate) ||
        s.modality == RadModality.photo ||
        s.modality == RadModality.other ||
        s.extras['madeFrom3dScan'] == true) {
      continue;
    }
    final by = s.patientId.isEmpty
        ? const <String>{}
        : seenBy[dayKey(s.patientId, s.studyDate)] ?? const <String>{};
    final uid = by.length == 1 ? by.single : '';
    if (uid.isEmpty) {
      xraysUnknown++;
    } else if (xrays.containsKey(uid)) {
      xrays[uid] = xrays[uid]! + 1;
    } else if (left.contains(uid)) {
      xraysGone++;
    } else {
      xraysOther++;
    }
  }

  // Newer reports keep the account that signed; older ones only the name.
  final byName = <String, List<String>>{};
  for (final d in doctors) {
    (byName[_person(d.name)] ??= []).add(d.uid);
  }
  final signed = {for (final d in doctors) d.uid: 0};
  var signedUnknown = 0, signedGone = 0, signedOther = 0;
  for (final r in reports) {
    final at = r.signedAt;
    if (!r.isSigned || at == null || !span.contains(at)) continue;
    final uid = r.signedByUid;
    if (uid.isNotEmpty) {
      if (signed.containsKey(uid)) {
        signed[uid] = signed[uid]! + 1;
      } else if (left.contains(uid)) {
        signedGone++;
      } else {
        signedOther++;
      }
      continue;
    }
    final match = byName[_person(r.signedBy)];
    // Two doctors of one name can't be told apart.
    if (match == null || match.length != 1) {
      signedUnknown++;
    } else {
      signed[match.single] = signed[match.single]! + 1;
    }
  }

  return ClinicWork(
    doctors: [
      for (final d in doctors)
        (
          name: d.name,
          patients: patients[d.uid]!.length,
          xrays: xrays[d.uid]!,
          reportsSigned: signed[d.uid]!,
        ),
    ],
    patientsNotRecorded: unnamed.length,
    reportsNotRecorded: signedUnknown,
    patientsLeft: gone.length,
    reportsLeft: signedGone,
    patientsOther: other.length,
    reportsOther: signedOther,
    xraysNotRecorded: xraysUnknown,
    xraysLeft: xraysGone,
    xraysOther: xraysOther,
  );
}
