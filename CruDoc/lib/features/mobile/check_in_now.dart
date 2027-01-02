import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:doctor_management_app/core/clinic/clinic_doctors_provider.dart';
import 'package:doctor_management_app/core/clinic/clinic_models.dart';
import 'package:doctor_management_app/core/clinic/clinic_session.dart';
import 'package:doctor_management_app/core/errors/queue_exceptions.dart';
import 'package:doctor_management_app/core/utils/app_notice.dart';
import 'package:doctor_management_app/features/appointments/data/model/visits_model.dart';
import 'package:doctor_management_app/features/appointments/data/providers/visit_providers.dart';
import 'package:doctor_management_app/features/mobile/mobile_kit.dart';
import 'package:doctor_management_app/features/patients/data/models/patient.dart';
import 'package:doctor_management_app/features/queue/data/provider/queue_providers.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

/// [patient] is here now: they get a token, or the one of their booking
/// today is marked as here. [doctorUid] is who they are here to see; without
/// one, staff of a clinic with several doctors are asked.
///
/// [root] is the app's own context: the sheet this came from has closed.
Future<void> checkInNow(
  BuildContext root,
  Patient patient, {
  String? doctorUid,
}) async {
  final container = ProviderScope.containerOf(root, listen: false);
  final messenger = ScaffoldMessenger.maybeOf(root);
  final name = patient.fullName;
  void say(String text) =>
      messenger?.showIsland(SnackBar(content: Text(text)));

  // Listened to while this runs: an unwatched stream may not load.
  final visits = container.listen(todaysVisitsProvider.future, (_, _) {});
  try {
    // Booked today: with the doctor they booked.
    var doctor = doctorUid;
    final today = await visits.read().timeout(
      const Duration(seconds: 3),
      onTimeout: () => const [],
    );
    for (final v in today) {
      if (v.patientId == patient.id &&
          v.visitType == VisitType.clinic &&
          v.status == VisitStatus.scheduled) {
        doctor = v.attendingDoctorUid.isEmpty
            ? ClinicSession.instance.tenantId
            : v.attendingDoctorUid;
        break;
      }
    }
    if (doctor == null &&
        ClinicSession.instance.access?.kind != MemberKind.doctor) {
      final doctors =
          container.read(clinicDoctorsProvider).value ?? const <ClinicMember>[];
      if (doctors.length > 1) {
        if (!root.mounted) return;
        doctor = await _askDoctor(root, name, doctors);
        if (doctor == null) {
          say('$name is not checked in. Book them when you are ready.');
          return;
        }
      }
    }
    final repo = container.read(queueRepositoryProvider);
    final (token, undo) = await repo.undoable(
      () => repo.checkIn(patientId: patient.id, attendingDoctorUid: doctor),
    );
    AppNotices.undo(
      '$name is checked in: Token #${token.tokenNumber}',
      undo?.apply,
      messenger: messenger,
    );
  } catch (e, st) {
    debugPrint('check in now failed: $e\n$st');
    say(
      e is QueueException
          ? e.message
          : "Couldn't check $name in. Try again from their booking.",
    );
  } finally {
    visits.close();
  }
}

Future<String?> _askDoctor(
  BuildContext root,
  String name,
  List<ClinicMember> doctors,
) async {
  String? picked;
  await showMobileActionSheet(
    root,
    title: 'Who is $name here to see?',
    actions: [
      for (final d in doctors)
        MobileSheetAction(
          label: d.name,
          icon: CruIcons.user,
          onTap: () => picked = d.uid,
        ),
    ],
  );
  return picked;
}
