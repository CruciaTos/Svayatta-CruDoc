import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:doctor_management_app/core/utils/doctor_feature_guard.dart';
import 'package:doctor_management_app/core/layout/device_layout.dart';
import 'package:doctor_management_app/core/utils/plan_modules.dart';
import 'package:doctor_management_app/core/utils/store_policy.dart';
import 'package:doctor_management_app/features/appointments/data/providers/appointments_providers.dart';
import 'package:doctor_management_app/features/appointments/data/providers/visit_providers.dart';
import 'package:doctor_management_app/features/appointments/domain/appointments_models.dart';
import 'package:doctor_management_app/features/appointments/presentation/patient_picker_dialog.dart';
import 'package:doctor_management_app/features/appointments/presentation/schedule_visit_sheet.dart';
import 'package:doctor_management_app/features/inventory/presentation/desktop_add_edit_medicine_dialog.dart';
import 'package:doctor_management_app/features/revenue/presentation/desktop_create_invoice_dialog.dart';
import 'package:doctor_management_app/features/revenue/presentation/session_collect_screen.dart';
import 'package:doctor_management_app/features/scan/presentation/scan_flow.dart';
import 'package:doctor_management_app/features/scribe/presentation/scribe_recording_sheet.dart';
import 'package:doctor_management_app/features/dashboard/presentation/dashboard_actions.dart';
import 'package:doctor_management_app/features/mobile/check_in_now.dart';
import 'package:doctor_management_app/features/mobile/mobile_kit.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';
import 'package:doctor_management_app/core/clinic/clinic_permission.dart';
import 'package:doctor_management_app/core/clinic/clinic_session.dart';

/// One everyday "make something" task: Home's Quick actions, and the same
/// ones on the phone's Quick actions widget (home_widgets.dart).
class HomeAction {
  const HomeAction(this.id, this.label, this.icon, this.run);

  /// Names its icon in the widget too (`ic_w_<id>.xml`).
  final String id;
  final String label;
  final CruIconData icon;
  final Future<void> Function(BuildContext context, WidgetRef ref) run;
}

/// What this person can make, most used first. [modules] are the ones their
/// plan and role allow. [phone]: booking there also checks people in, so
/// Check in is only for a plan that cannot book.
List<HomeAction> homeQuickActions(
  List<String> modules, {
  required bool billing,
  bool phone = true,
}) {
  bool on(String m) => DoctorFeatureGuard.isEnabled(modules, m);
  return [
    // Check-in adds a walk-in to the queue; booking needs Appointments.
    if (on('queue') && !(phone && on('appointments')))
      HomeAction(
        'checkin', 'Check in',
        CruIcons.userCheck,
        (ctx, _) => DashboardActions.newVisit(ctx),
      ),
    // Paper in: handwritten notes, reports, supplier bills.
    if (documentScanSupported)
      HomeAction(
        'scan', 'Scan',
        CruIcons.scan,
        (ctx, r) => startScanFlow(
          ctx,
          clinical: r.read(clinicCanProvider(ClinicPermission.clinicalEdit)),
          inventory:
              on('inventory') &&
              r.read(clinicCanProvider(ClinicPermission.inventory)),
          revenue:
              on('revenue') &&
              r.read(clinicCanProvider(ClinicPermission.revenue)),
        ),
      ),
    if (on('appointments'))
      HomeAction('book', 'Book visit', CruIcons.calendar, openBookVisit),
    HomeAction(
      'patient', 'New patient',
      CruIcons.userPlus,
      (ctx, _) => DashboardActions.addPatient(ctx),
    ),
    if (on('revenue')) ...[
      if (billing)
        HomeAction(
          'payment', 'Payment',
          CruIcons.rupee,
          (ctx, _) => openSessionCollect(ctx),
        ),
      HomeAction(
        'invoice', 'Invoice',
        CruIcons.fileText,
        (ctx, _) => showDesktopCreateInvoiceDialog(mobileRoot(ctx)),
      ),
    ],
    if (on('ai_assistant')) HomeAction('dictate', 'Dictate', CruIcons.mic, _dictate),
    if (on('inventory'))
      HomeAction(
        'medicine', 'Medicine',
        CruIcons.box,
        (ctx, _) => showDesktopAddEditMedicineDialog(mobileRoot(ctx)),
      ),
  ];
}

/// Books a visit. On the phone, Quick add there can also check in someone new
/// who is here now. [day] is the day being looked at, if any.
Future<void> openBookVisit(
  BuildContext context,
  WidgetRef ref, {
  DateTime? day,
}) async {
  final root = mobileRoot(context);
  final hereNow =
      !usesDesktopLayout(root) &&
      PlanModules.instance.isOn('queue') &&
      (day == null || DateUtils.isSameDay(day, DateTime.now()));
  final patient = await showPatientPickerDialog(
    root,
    title: 'Book a visit for',
    onWalkIn: hereNow
        ? (p) {
            if (root.mounted) unawaited(checkInNow(root, p));
          }
        : null,
  );
  if (patient == null || !root.mounted) return;
  await showScheduleVisitSheet(
    root,
    patient: patient,
    initialDate: day,
    visitRepository: ref.read(visitRepositoryProvider),
  );
}

/// Scribe writes up the consultation in progress; any other is recorded from
/// its own appointment.
Future<void> _dictate(BuildContext context, WidgetRef ref) async {
  final today = DateTime.now();
  final items =
      ref
          .read(
            apptDayItemsProvider(
              DateTime(today.year, today.month, today.day),
            ),
          )
          .value ??
      const <ApptItem>[];
  for (final i in items) {
    if (i.status == ApptStatus.inConsultation) {
      await showScribeFlow(
        mobileRoot(context),
        visit: i.visit,
        patient: i.patient,
      );
      return;
    }
  }
  if (context.mounted) {
    mobileSay(context, 'Open a visit, then tap Record with AI Scribe.');
  }
}
