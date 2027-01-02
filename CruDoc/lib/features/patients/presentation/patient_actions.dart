import 'package:doctor_management_app/core/services/row_undo.dart';
import 'package:doctor_management_app/core/utils/app_notice.dart';
import 'dart:io' as io;
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart' hide Dialog, showDialog;
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:doctor_management_app/core/pdf/data/doc_repository.dart';
import 'package:doctor_management_app/core/utils/upi_payment.dart';
import 'package:doctor_management_app/features/revenue/data/upi_qr_image.dart';
import 'package:doctor_management_app/core/ui/pop_from_below.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import 'package:doctor_management_app/core/utils/search_normalisation.dart';
import 'package:doctor_management_app/features/appointments/data/model/visits_model.dart';
import 'package:doctor_management_app/features/appointments/data/providers/visit_providers.dart';
import 'package:doctor_management_app/features/appointments/presentation/schedule_visit_sheet.dart';
import 'package:doctor_management_app/features/dashboard/presentation/dashboard_actions.dart';
import 'package:doctor_management_app/features/messaging/data/services/whatsapp_template_service.dart';
import 'package:doctor_management_app/features/mobile/mobile_more.dart';
import 'package:doctor_management_app/features/settings/presentation/desktop_settings_screen.dart';
import 'package:doctor_management_app/features/patients/data/models/patient.dart';
import 'package:doctor_management_app/features/patients/data/patient_export.dart';
import 'package:doctor_management_app/features/patients/data/patient_import.dart';
import 'package:doctor_management_app/features/patients/data/providers/patient_providers.dart';
import 'package:doctor_management_app/features/patients/domain/patients_builder.dart';
import 'package:doctor_management_app/features/patients/domain/patients_models.dart';
import 'package:doctor_management_app/features/patients/presentation/desktop_add_edit_patient_dialog.dart';
import 'package:doctor_management_app/features/patients/presentation/widgets/patient_dialogs.dart';
import 'package:doctor_management_app/features/revenue/data/models/revenue_entry.dart';
import 'package:doctor_management_app/features/revenue/data/providers/revenue_providers.dart';
import 'package:doctor_management_app/features/revenue/presentation/widgets/payment_mode_picker.dart';
import 'package:doctor_management_app/features/scribe/presentation/scribe_recording_sheet.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

/// What the Patients list, preview pane and Patient details can do to a
/// patient. Every action goes through an existing repository, sheet or
/// dialog; nothing here touches SQLite or Firestore directly.
abstract final class PatientActions {
  /// Dials the patient's phone.
  static Future<void> call(BuildContext context, Patient p) async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    final digits = normalizePhoneDigits(p.phone);
    if (digits.isEmpty) {
      _say(messenger, 'No phone number on file for ${p.fullName}.');
      return;
    }
    var ok = false;
    try {
      ok = await launchUrl(Uri(scheme: 'tel', path: digits));
    } catch (_) {
      ok = false;
    }
    if (!ok) _say(messenger, "Couldn't start a call on this device.");
  }

  /// Opens a WhatsApp chat with the patient, optionally with [message]
  /// already typed. Returns whether it opened.
  static Future<bool> whatsApp(
    BuildContext context,
    Patient p, {
    String? message,
  }) async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    final uri = WhatsAppTemplateService.buildDirectWhatsAppUrl(
      rawPhone: p.phone,
      message: message ?? '',
    );
    if (uri == null) {
      _say(
        messenger,
        "${p.fullName}'s phone number can't be used for WhatsApp.",
      );
      return false;
    }
    var ok = false;
    try {
      ok = await launchUrl(uri, mode: LaunchMode.externalApplication);
    } catch (_) {
      ok = false;
    }
    if (!ok) _say(messenger, "Couldn't open WhatsApp.");
    return ok;
  }

  /// Books a visit for the patient.
  static Future<void> newVisit(
    BuildContext context,
    WidgetRef ref,
    Patient p,
  ) async {
    await showScheduleVisitSheet(
      context,
      patient: p,
      visitRepository: ref.read(visitRepositoryProvider),
    );
  }

  /// Records a payment against the package balance: lowers
  /// `Patient.packageBalance` and adds an income entry to Revenue.
  static Future<void> recordPayment(
    BuildContext context,
    WidgetRef ref,
    PatientSummary s,
  ) async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    final patients = ref.read(patientRepositoryProvider);
    final revenue = ref.read(revenueRepositoryProvider);
    final result = await showDialog<PaymentInput>(
      context: context,
      builder: (_) => RecordPaymentDialog(summary: s),
    );
    if (result == null) return;
    final now = DateTime.now();
    try {
      await revenue.createRevenueEntry(
        RevenueEntry(
          id: '',
          date: now,
          description: result.note.isEmpty
              ? 'Package payment'
              : 'Package payment · ${result.note}',
          amount: result.amount,
          type: RevenueType.miscellaneous,
          payer: s.name,
          paymentMode: result.mode.value,
          patientId: s.id,
          createdAt: now,
          updatedAt: now,
        ),
      );
      await PaymentModeMemory.save(result.mode);
      await patients.updatePatient(s.id, {
        'packageBalance': math.max(0, s.balance - result.amount).toDouble(),
      });
      _say(
        messenger,
        'Recorded ${PatientFormat.rupees(result.amount)} from ${s.name}.',
      );
    } catch (e) {
      _say(messenger, "Couldn't record the payment: $e");
    }
  }

  static Future<void> addPatient(BuildContext context, WidgetRef ref) async {
    await showDesktopAddEditPatientDialog(
      context,
      repository: ref.read(patientRepositoryProvider),
    );
  }

  static Future<void> edit(
    BuildContext context,
    WidgetRef ref,
    Patient p,
  ) async {
    await showDesktopAddEditPatientDialog(
      context,
      patient: p,
      repository: ref.read(patientRepositoryProvider),
    );
  }

  /// Asks, then soft-deletes the patient. True when deleted.
  static Future<bool> delete(
    BuildContext context,
    WidgetRef ref,
    Patient p,
  ) async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    final repo = ref.read(patientRepositoryProvider);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => PatientDialog(
        title: 'Delete ${p.fullName}?',
        body: Text(
          'Their record and visits are removed from your patient list.',
          style: CruType.text.tint(ctx.cru.label2),
        ),
        cancelLabel: 'Keep patient',
        confirmLabel: 'Delete patient',
        onConfirm: () => Navigator.of(ctx).pop(true),
      ),
    );
    if (confirmed != true) return false;
    try {
      final undo = await RowUndo.deletion(
        'patients',
        p.id,
        () => repo.deletePatient(p.id),
      );
      AppNotices.undo(
        '${p.fullName} deleted',
        undo?.apply,
        messenger: messenger,
      );
      return true;
    } catch (e) {
      _say(messenger, "Couldn't delete ${p.fullName}: $e");
      return false;
    }
  }

  /// Opens Scribe for today's visit. Scribe records against a visit, so
  /// without one today it says how to get one.
  static Future<void> dictate(
    BuildContext context,
    PatientSummary s,
    DateTime now,
  ) async {
    final visit = todaysVisit(s, now);
    if (visit == null) {
      _say(
        ScaffoldMessenger.maybeOf(context),
        "Scribe records against a visit. Add today's visit with New visit first.",
      );
      return;
    }
    await showScribeFlow(context, visit: visit, patient: s.patient);
  }

  /// Today's visit for the patient (not cancelled), if any.
  static Visit? todaysVisit(PatientSummary s, DateTime now) {
    for (final v in s.visits) {
      if (v.status == VisitStatus.cancelled) continue;
      if (PatientsBuilder.daysSince(v.scheduledStart, now) == 0) return v;
    }
    return null;
  }

  static const _shareChannel = MethodChannel('crudoc/whatsapp_share');

  /// Sends the payment reminder. With a clinic UPI ID and a balance due the
  /// reminder carries the UPI QR (with the amount) as a picture; otherwise it
  /// is the plain text reminder.
  static Future<void> paymentReminder(
    BuildContext context,
    PatientSummary s, {
    String? clinicName,
  }) => paymentReminderWithQr(
    context,
    s.patient,
    amount: s.balance,
    text: paymentReminderText(s, clinicName: clinicName),
    clinicName: clinicName,
  );

  /// [paymentReminder] for any message and amount (Revenue's pending
  /// payments use their own wording).
  static Future<void> paymentReminderWithQr(
    BuildContext context,
    Patient p, {
    required double amount,
    required String text,
    String? clinicName,
  }) async {
    if (kIsWeb || amount <= 0) {
      await whatsApp(context, p, message: text);
      return;
    }
    final messenger = ScaffoldMessenger.maybeOf(context);
    final container = ProviderScope.containerOf(context, listen: false);
    try {
      final settings = await container.read(clinicDocSettingsProvider.future);
      final ids = settings.upiIds;
      if (ids.isEmpty) {
        if (context.mounted) await whatsApp(context, p, message: text);
        return;
      }
      final payee = settings.upiName.trim().isNotEmpty
          ? settings.upiName
          : (clinicName?.trim().isNotEmpty ?? false)
          ? clinicName!
          : 'Clinic';
      final uri = buildUpiUri(
        upiId: ids.first,
        payeeName: payee,
        note: 'Payment',
        amount: amount,
      );
      final png = await upiQrPng(uri);
      final dir = await getTemporaryDirectory();
      final file = io.File('${dir.path}/payment_qr_${p.id}.png');
      await file.writeAsBytes(png, flush: true);
      final full =
          '$text\nScan the QR in any UPI app, or pay to UPI ID: ${ids.first}';
      if (io.Platform.isAndroid) {
        final phone = WhatsAppTemplateService.normalizePhone(p.phone);
        if (phone != null) {
          try {
            final ok = await _shareChannel.invokeMethod<bool>(
              'shareImageToChat',
              {'path': file.path, 'phone': phone, 'text': full},
            );
            if (ok == true) return;
          } catch (_) {}
        }
      }
      await SharePlus.instance.share(
        ShareParams(files: [XFile(file.path, mimeType: 'image/png')], text: full),
      );
    } catch (_) {
      if (context.mounted) {
        await whatsApp(context, p, message: text);
      } else {
        _say(messenger, "Couldn't prepare the payment QR.");
      }
    }
  }

  static String paymentReminderText(PatientSummary s, {String? clinicName}) =>
      'Hello ${_firstName(s)}, a friendly reminder from ${_clinic(clinicName)} '
      'that ${PatientFormat.rupees(s.balance)} is due. Thank you.';

  static String followUpReminderText(PatientSummary s, {String? clinicName}) =>
      'Hello ${_firstName(s)}, this is ${_clinic(clinicName)}. It is time for '
      'your follow-up visit. Please reply to book a time that suits you. '
      'Thank you.';

  /// Saves (or shares, on a phone) the headers-only import template.
  static Future<void> downloadTemplate(BuildContext context) async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    try {
      await deliverFile(
        'CruDoc patient import sample.csv',
        csvBytes([sampleHeaders]),
      );
    } catch (_) {
      _say(messenger, "Couldn't save the file. Try another folder.");
    }
  }

  /// Opens Settings → Import & export (its own page on the phone).
  static void openImportExport(BuildContext context, WidgetRef ref) {
    if (cruIsPhone(context)) {
      openMobileSettings(
        context,
        ref,
        SettingsSection.importExport,
        backLabel: 'Patients',
      );
      return;
    }
    ref.read(settingsSectionProvider.notifier).state =
        SettingsSection.importExport;
    ref.read(shellNavigatorProvider)?.call(DesktopTab.settings);
  }

  static String _firstName(PatientSummary s) {
    final f = s.patient.firstName.trim();
    return f.isNotEmpty ? f : s.name.trim();
  }

  static String _clinic(String? name) {
    final n = name?.trim();
    return n == null || n.isEmpty ? 'your clinic' : n;
  }

  static void _say(ScaffoldMessengerState? messenger, String text) =>
      messenger?.showIsland(
        SnackBar(content: Text(text), behavior: SnackBarBehavior.floating),
      );
}
