import 'package:doctor_management_app/core/utils/app_notice.dart';
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:doctor_management_app/core/clinic/clinic_permission.dart';
import 'package:doctor_management_app/core/clinic/clinic_session.dart';
import 'package:doctor_management_app/core/models/doctor_specialty.dart';
import 'package:doctor_management_app/core/providers/specialty_provider.dart';
import 'package:doctor_management_app/core/router/app_router.dart';
import 'package:doctor_management_app/features/appointments/data/model/visits_model.dart';
import 'package:doctor_management_app/features/appointments/data/providers/visit_providers.dart';
import 'package:doctor_management_app/features/patients/data/providers/patient_providers.dart';
import 'package:doctor_management_app/features/queue/data/model/queue_entry_model.dart';
import 'package:doctor_management_app/features/queue/data/repo/queue_repository.dart';
import 'package:doctor_management_app/features/scribe/data/models/consultation_note.dart';
import 'package:doctor_management_app/features/scribe/presentation/scribe_recording_sheet.dart';

/// The session-note specialty the scribe records automatically for a
/// doctor of [type], or null when consultations aren't recorded on start.
String? autoScribeSpecialtyFor(DoctorSpecialtyType type) => switch (type) {
  DoctorSpecialtyType.homeopathy => SessionSpecialty.homeopathy,
  DoctorSpecialtyType.physiotherapy => SessionSpecialty.physiotherapy,
  _ => null,
};

/// Visit id the scribe keeps a walk-in's draft under: the one the queue
/// gives the visit it makes when the walk-in is seen
/// ([QueueEntry.walkInVisitId]), so the note belongs to that visit.
String walkInVisitIdFor(String queueEntryId) => 'queue_$queueEntryId';

/// A stand-in for the visit a token does not have yet, to record against.
Visit walkInVisit(QueueEntry entry, String patientId) {
  final now = DateTime.now();
  return Visit(
    id: walkInVisitIdFor(entry.id),
    doctorId: entry.doctorId,
    patientId: patientId,
    scheduledStart: entry.consultationStartedAt ?? now,
    durationMinutes: 0,
    address: '',
    status: VisitStatus.scheduled,
    attendingDoctorUid: entry.attendingDoctorUid,
    createdAt: now,
    updatedAt: now,
  );
}

/// Opens the AI scribe as soon as a consultation starts on this device —
/// from the queue, the dashboard's Up next card or the mobile island — for
/// homeopathy and physiotherapy practices.
///
/// Sits above the app's Navigator (MaterialApp.builder), like VoiceOverlay,
/// so the scribe is opened from the router's navigator.
class ConsultationScribeLauncher extends ConsumerStatefulWidget {
  const ConsultationScribeLauncher({super.key, required this.child});

  final Widget child;

  @override
  ConsumerState<ConsultationScribeLauncher> createState() =>
      _ConsultationScribeLauncherState();
}

class _ConsultationScribeLauncherState
    extends ConsumerState<ConsultationScribeLauncher> {
  StreamSubscription<QueueEntry>? _sub;

  /// A scribe is open (or opening): a second start leaves it alone.
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _sub = QueueRepository.consultationStarts.listen(_onStarted);
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }

  Future<void> _onStarted(QueueEntry entry) async {
    if (_busy) return;
    _busy = true;
    try {
      await _launch(entry);
    } catch (e) {
      debugPrint('[ScribeLauncher] Could not open the scribe: $e');
    } finally {
      _busy = false;
    }
  }

  Future<void> _launch(QueueEntry entry) async {
    final specialty = await _sessionSpecialty();
    if (specialty == null) return;

    // Only someone who writes clinical records is seeing the patient; a
    // receptionist calling the token in doesn't get a recorder.
    final access = ClinicSession.instance.access;
    if (access != null && !access.can(ClinicPermission.clinicalEdit)) return;

    final patientId = entry.patientId;
    if (patientId == null || patientId.isEmpty) {
      _say(
        'Use "Register as patient" on token #${entry.tokenNumber} to keep session notes.',
      );
      return;
    }

    final patient = await ref
        .read(patientRepositoryProvider)
        .getPatient(patientId);
    final visit = await _visitFor(entry, patientId);

    final navContext = appRouter.routerDelegate.navigatorKey.currentContext;
    if (!mounted || navContext == null || !navContext.mounted) return;
    await showScribeFlow(
      navContext,
      visit: visit,
      patient: patient,
      specialty: specialty,
      queueEntryId: entry.id,
      tokenNumber: entry.tokenNumber,
    );
  }

  Future<String?> _sessionSpecialty() async {
    try {
      final specialty =
          ref.read(activeDoctorSpecialtyProvider).value ??
          await ref
              .read(activeDoctorSpecialtyProvider.future)
              .timeout(const Duration(seconds: 5));
      return autoScribeSpecialtyFor(specialty.type);
    } on TimeoutException {
      return null;
    }
  }

  /// The visit behind the token, or a stand-in should it be missing.
  Future<Visit> _visitFor(QueueEntry entry, String patientId) async {
    final linked = entry.linkedVisitId;
    if (linked != null && linked.isNotEmpty) {
      final visit = await ref.read(visitRepositoryProvider).getVisit(linked);
      if (visit != null) return visit;
    }
    return walkInVisit(entry, patientId);
  }

  void _say(String message) {
    final navContext = appRouter.routerDelegate.navigatorKey.currentContext;
    if (navContext == null || !navContext.mounted) return;
    ScaffoldMessenger.maybeOf(navContext)?.showIsland(
      SnackBar(content: Text(message), behavior: SnackBarBehavior.floating),
    );
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
