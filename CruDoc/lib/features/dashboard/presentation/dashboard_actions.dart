import 'package:doctor_management_app/core/ui/cru_route.dart';
import 'package:doctor_management_app/core/utils/app_notice.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:doctor_management_app/core/errors/queue_exceptions.dart';
import 'package:doctor_management_app/core/providers/specialty_provider.dart';
import 'package:doctor_management_app/features/dashboard/domain/dashboard_models.dart';
import 'package:doctor_management_app/features/patients/data/models/patient.dart';
import 'package:doctor_management_app/features/patients/presentation/add_patient.dart';
import 'package:doctor_management_app/features/patients/presentation/patient_details_view.dart';
import 'package:doctor_management_app/features/queue/data/provider/queue_providers.dart';
import 'package:doctor_management_app/features/queue/data/repo/queue_repository.dart';
import 'package:doctor_management_app/features/queue/presentation/check_in_dialog.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:doctor_management_app/features/patients/data/providers/patients_list_providers.dart';
import 'package:doctor_management_app/core/utils/plan_modules.dart';

/// Desktop tab indices (see DesktopShell). Kept in one place so the
/// dashboard can jump to a screen.
abstract final class DesktopTab {
  static const dashboard = 0;
  static const patients = 1;
  static const inventory = 2;
  static const revenue = 3;
  static const appointments = 4;
  static const campaigns = 5;
  static const scribe = 6;
  static const queue = 7;

  /// Not in the sidebar: opened from the account menu.
  static const settings = 8;

  /// Dentists only.
  static const treatmentPlans = 9;
  static const sterilization = 10;
  static const procedures = 11;

  static bool isDental(int tab) =>
      tab == treatmentPlans ||
      tab == sterilization ||
      tab == procedures ||
      tab == recalls ||
      tab == perioPatients ||
      tab == rootCanals ||
      tab == dentalReferrals ||
      tab == pedoChildren ||
      tab == biopsies ||
      tab == oralMedLesions ||
      tab == oralMedForms ||
      tab == sedationCases ||
      tab == labCases ||
      tab == orthoPatients ||
      tab == healthCamps ||
      tab == population ||
      tab == surgeries ||
      tab == implants ||
      tab == emergency ||
      tab == charting;

  /// Dentists: who should come back.
  static const recalls = 15;

  /// Periodontists only: their patient list, scoped to periodontal care.
  static const perioPatients = 16;

  /// Endodontists only.
  static const rootCanals = 17;
  static const dentalReferrals = 18;

  /// Pediatric dentists only.
  static const pedoChildren = 19;

  /// Oral & Maxillofacial Pathologists only.
  static const biopsies = 20;

  /// Oral Medicine Specialists only.
  static const oralMedLesions = 21;
  static const oralMedForms = 22;

  /// Dental Anesthesiologists only.
  static const sedationCases = 23;

  /// Prosthodontists only.
  static const labCases = 24;

  /// Orthodontists only.
  static const orthoPatients = 25;

  /// Public Health Dentists only.
  static const healthCamps = 26;
  static const population = 27;

  /// Oral & Maxillofacial Surgeons only.
  static const surgeries = 28;
  static const implants = 29;

  /// Dental Anesthesiologists: the clinic's emergency protocols.
  static const emergency = 30;

  /// Patient files (pictures, X-rays, reports) and the folders they're in.
  static const files = 31;

  /// Templates, letterhead and signatures for printed documents.
  static const documents = 32;

  /// Dentists: chairside charting (teeth, perio, root canals) for the
  /// patient picked on the page.
  static const charting = 33;

  /// To-dos and reminders (bills, renewals, jobs for colleagues).
  static const todos = 34;

  /// Desktop Tasks, first tab: every scan, report, plan and lab case in one
  /// list. Desktop only; the phone's Tasks tab already combines them.
  static const allTasks = 35;

  /// Physiotherapy workspace for the patient picked on the page.
  static const physio = 36;

  /// Oral & Maxillofacial Radiologists only.
  static const worklist = 12;
  static const reports = 13;
  static const referrers = 14;

  static bool isRadiology(int tab) =>
      tab == worklist || tab == reports || tab == referrers;

  /// Sidebar name, for "‹ Schedule" style back links.
  static String label(int tab) => switch (tab) {
    dashboard => 'Dashboard',
    patients => 'Patients',
    inventory => 'Inventory',
    revenue => 'Revenue',
    appointments || queue => 'Schedule',
    campaigns => 'Campaigns',
    scribe => 'Scribe',
    settings => 'Settings',
    treatmentPlans => 'Treatment plans',
    sterilization => 'Sterilization',
    procedures => 'Procedures',
    worklist => 'Worklist',
    reports => 'Reports',
    referrers => 'Referrers',
    recalls => 'Recalls',
    perioPatients => 'Perio patients',
    rootCanals => 'Root canals',
    dentalReferrals => 'Consults',
    pedoChildren => 'Children',
    biopsies => 'Biopsies',
    oralMedLesions => 'Lesions',
    oralMedForms => 'Forms',
    sedationCases => 'Sedation cases',
    labCases => 'Lab cases',
    orthoPatients => 'Ortho patients',
    healthCamps => 'Camps',
    population => 'Population',
    surgeries => 'Surgeries',
    implants => 'Implants',
    emergency => 'Emergency',
    files => 'Files',
    documents => 'Documents',
    charting => 'Charting',
    physio => 'Physio',
    todos => 'To-do',
    allTasks => 'All tasks',
    _ => 'Back',
  };
}

/// The desktop shell's tab switch while it is on screen: returns false
/// once the shell is gone. Null outside the desktop shell (the phone).
final shellNavigatorProvider = StateProvider<bool Function(int tab)?>(
  (ref) => null,
);

/// The tab the desktop shell is showing.
final shellCurrentTabProvider = StateProvider<int>(
  (ref) => DesktopTab.dashboard,
);

/// A screen has opened something full screen (Charting's perio chart):
/// the sidebar shows collapsed until it closes. Never saved.
final shellFocusProvider = StateProvider<bool>((ref) => false);

/// Where patient details go back to when opened from another screen
/// ("Open patient" in Schedule); null when opened from the Patients list.
final patientDetailsReturnTabProvider = StateProvider<int?>((ref) => null);

/// What the dashboard can do. Existing dialogs and screens were built
/// for the Day palette, so they are opened from the root navigator's
/// context: they pick up the app (Day) theme even in the evening.
abstract final class DashboardActions {
  static BuildContext _root(BuildContext context) =>
      Navigator.of(context, rootNavigator: true).context;

  static Future<void> addPatient(BuildContext context) =>
      showAddPatientSheet(_root(context));

  /// Checks a patient or walk-in into today's queue.
  /// Checks a walk-in into the queue: the Walk-in Queue module.
  static Future<void> newVisit(BuildContext context) async {
    if (!PlanModules.instance.require(context, 'queue', 'Walk-in Queue')) {
      return;
    }
    await CheckInDialog.show(_root(context));
  }

  /// Patient details. On the desktop they open in the Patients tab with
  /// the sidebar kept (Back returns to the screen they came from); on the
  /// phone they are pushed as a page.
  static void openPatient(BuildContext context, Patient patient) {
    final container = ProviderScope.containerOf(context, listen: false);
    final navigate = container.read(shellNavigatorProvider);
    if (navigate != null) {
      final from = container.read(shellCurrentTabProvider);
      // Close any sheet or dialog the action came from.
      Navigator.of(context, rootNavigator: true).popUntil((r) => r.isFirst);
      container.read(patientDetailsReturnTabProvider.notifier).state =
          from == DesktopTab.patients ? null : from;
      container
          .read(patientsListControllerProvider.notifier)
          .openDetails(patient.id);
      if (navigate(DesktopTab.patients)) return;
      container.read(patientDetailsReturnTabProvider.notifier).state = null;
    }
    Navigator.of(context, rootNavigator: true).push(
      CruPageRoute(
        builder: (_) => PatientDetailsScreen(patientId: patient.id),
      ),
    );
  }

  /// Calls the Up next token and starts the consultation.
  ///
  /// The card and the repository share one call order, so the patient shown
  /// is the one called. The call and the start are one write
  /// (`callAndStart`): a failure leaves the token waiting, never stuck as
  /// called. Someone already being served blocks it unless sessions run in
  /// parallel (physiotherapy), the same rule the Queue screen uses.
  static Future<bool> startConsultation(
    BuildContext context,
    WidgetRef ref,
    UpNextData upNext, {
    required ValueChanged<int> navigate,
    bool outOfTurn = false,
  }) async {
    if (!mayStart(
      context,
      ref,
      upNext,
      navigate: navigate,
      outOfTurn: outOfTurn,
    )) {
      return false;
    }
    final messenger = ScaffoldMessenger.maybeOf(context);
    void say(String m) => messenger?.showIsland(
      SnackBar(content: Text(m), behavior: SnackBarBehavior.floating),
    );
    final allowConcurrent = ref.read(isPhysiotherapyProvider);
    // A second tap while the first is still writing does nothing.
    if (!_inFlight.add('start:${upNext.entryId}')) return false;
    final repo = ref.read(queueRepositoryProvider);
    try {
      final (_, undo) = await repo.undoable(
        () => repo.callAndStart(
          entryId: upNext.entryId,
          allowConcurrent: allowConcurrent,
        ),
        entryIds: [upNext.entryId],
      );
      AppNotices.undo(
        'Started consultation with ${upNext.name}.',
        undo?.apply,
        messenger: messenger,
      );
      return true;
    } on QueueException catch (e) {
      say(e.message);
    } catch (e, st) {
      debugPrint('startConsultation failed: $e\n$st');
      say("Couldn't start the consultation. Try again.");
    } finally {
      _inFlight.remove('start:${upNext.entryId}');
    }
    return false;
  }

  /// Whether [upNext] can be called in now; says why when not. [outOfTurn]:
  /// chosen by name from further down the line, so the order doesn't matter.
  static bool mayStart(
    BuildContext context,
    WidgetRef ref,
    UpNextData upNext, {
    required ValueChanged<int> navigate,
    bool outOfTurn = false,
  }) {
    final String why;
    if (upNext.servingName != null && !ref.read(isPhysiotherapyProvider)) {
      why = 'Finish the consultation with ${upNext.servingName} first.';
    } else if (!outOfTurn && !upNext.isNextInCallOrder) {
      why =
          'Another token is ahead in the queue order. Call ${upNext.name} '
          'from the Queue screen.';
    } else {
      return true;
    }
    ScaffoldMessenger.maybeOf(context)?.showIsland(
      SnackBar(content: Text(why), behavior: SnackBarBehavior.floating),
    );
    navigate(DesktopTab.queue);
    return false;
  }

  /// Actions on their way, so a double tap cannot fire one twice.
  static final Set<String> _inFlight = {};

  /// Finishes the consultation that is blocking the Up next card.
  static Future<void> finishServing(
    BuildContext context,
    WidgetRef ref,
    UpNextData u,
  ) {
    final id = u.servingEntryId;
    if (id == null) return Future.value();
    return _run(
      context,
      ref,
      id,
      (repo) => repo.complete(id),
      'Finished with ${u.servingName}.',
      key: 'finish:$id',
    );
  }

  /// The blocking token was called but never started: back to waiting, in
  /// its place in line.
  static Future<void> releaseServing(
    BuildContext context,
    WidgetRef ref,
    UpNextData u,
  ) {
    final id = u.servingEntryId;
    if (id == null) return Future.value();
    return _run(
      context,
      ref,
      id,
      (repo) => repo.releaseCalled(id),
      '${u.servingName} is back in the line.',
      key: 'release:$id',
    );
  }

  static Future<void> skip(BuildContext context, WidgetRef ref, UpNextData u) =>
      _run(
        context,
        ref,
        u.entryId,
        (repo) => repo.skip(u.entryId),
        '${u.name} moved out of the line. Requeue from the Queue screen.',
        key: 'skip:${u.entryId}',
      );

  static Future<void> cancel(
    BuildContext context,
    WidgetRef ref,
    UpNextData u,
  ) => _run(
    context,
    ref,
    u.entryId,
    (repo) => repo.cancel(u.entryId),
    'Token cancelled for ${u.name}.',
    key: 'cancel:${u.entryId}',
  );

  /// Changes token [id] and says [done], with Undo.
  static Future<void> _run(
    BuildContext context,
    WidgetRef ref,
    String id,
    Future<void> Function(QueueRepository repo) action,
    String done, {
    required String key,
  }) async {
    if (!_inFlight.add(key)) return;
    final messenger = ScaffoldMessenger.maybeOf(context);
    final repo = ref.read(queueRepositoryProvider);
    try {
      final (_, undo) = await repo.undoable(() => action(repo), entryIds: [id]);
      AppNotices.undo(done, undo?.apply, messenger: messenger);
    } catch (e, st) {
      debugPrint('queue action failed: $e\n$st');
      messenger?.showIsland(
        SnackBar(
          content: Text(
            e is QueueException
                ? e.message
                : "Couldn't update the queue. Try again.",
          ),
          behavior: SnackBarBehavior.floating,
        ),
      );
    } finally {
      _inFlight.remove(key);
    }
  }
}
