import 'package:doctor_management_app/core/layout/device_layout.dart';
import 'package:doctor_management_app/core/utils/app_notice.dart';
import 'package:flutter/material.dart' hide showDialog;
import 'package:doctor_management_app/core/ui/pop_from_below.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:url_launcher/url_launcher.dart';

import 'package:doctor_management_app/shared/widgets/cru/cru.dart';
import 'package:doctor_management_app/core/errors/visit_exceptions.dart';
import 'package:doctor_management_app/core/widgets/visit_location_map.dart';
import 'package:doctor_management_app/features/appointments/data/model/visits_model.dart';
import 'package:doctor_management_app/features/appointments/data/providers/visit_providers.dart';
import 'package:doctor_management_app/features/messaging/data/models/whatsapp_notification_log.dart';
import 'package:doctor_management_app/features/messaging/data/providers/whatsapp_providers.dart';
import 'package:doctor_management_app/features/messaging/data/services/whatsapp_template_service.dart';
import 'package:doctor_management_app/features/patients/data/models/patient.dart';
import 'package:doctor_management_app/features/scribe/presentation/scribe_recording_sheet.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:doctor_management_app/core/utils/doctor_profile_helper.dart';
import 'package:doctor_management_app/features/dashboard/data/providers/doctor_identity_provider.dart';
import 'package:doctor_management_app/features/revenue/presentation/desktop_create_invoice_dialog.dart';
import 'package:doctor_management_app/features/scribe/presentation/prescription_generation_sheet.dart';
import 'package:doctor_management_app/features/appointments/presentation/desktop_session_details_dialog.dart';
import 'package:doctor_management_app/features/therapy/presentation/physio_photos_dialog.dart';
export 'package:doctor_management_app/features/appointments/presentation/desktop_session_details_dialog.dart';

Color _colorForStatus(VisitStatus status, CruColors c) {
  switch (status) {
    case VisitStatus.scheduled:
      return c.accent;
    case VisitStatus.completed:
      return c.green;
    case VisitStatus.cancelled:
      return c.redText;
    case VisitStatus.missed:
      return c.amber;
  }
}

String _labelForStatus(VisitStatus status) {
  switch (status) {
    case VisitStatus.scheduled:
      return 'Scheduled';
    case VisitStatus.completed:
      return 'Completed';
    case VisitStatus.cancelled:
      return 'Cancelled';
    case VisitStatus.missed:
      return 'Missed';
  }
}

/// Opens the session-details bottom sheet for [vw].
///
/// Shows the Appointment Details layout for clinic visits
/// ([VisitType.clinic]) or the Visitation Details layout for home visits
/// ([VisitType.home]) — whichever matches the underlying visit. Pops up
/// from the bottom on mobile, or shows a dedicated desktop dialog on desktop.
Future<void> showSessionDetailsSheet(
  BuildContext context,
  VisitWithPatient vw,
) {
  if (usesDesktopLayout(context)) {
    return showDesktopSessionDetailsDialog(context, vw);
  }
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
    ),
    backgroundColor: context.cru.surface,
    builder: (_) => _SessionDetailsSheet(initial: vw),
  );
}

class _SessionDetailsSheet extends ConsumerStatefulWidget {
  final VisitWithPatient initial;
  const _SessionDetailsSheet({required this.initial});

  @override
  ConsumerState<_SessionDetailsSheet> createState() =>
      _SessionDetailsSheetState();
}

class _SessionDetailsSheetState extends ConsumerState<_SessionDetailsSheet> {
  late Visit _visit;
  late final TextEditingController _notesController;
  bool _savingNote = false;

  Patient? get _patient => widget.initial.patient;
  bool get _isVisitation => _visit.visitType == VisitType.home;

  @override
  void initState() {
    super.initState();
    _visit = widget.initial.visit;
    _notesController = TextEditingController(text: _visit.therapistNotes ?? '');
  }

  @override
  void dispose() {
    _notesController.dispose();
    super.dispose();
  }

  bool get _noteDirty =>
      _notesController.text.trim() != (_visit.therapistNotes ?? '').trim();

  Future<void> _saveNote() async {
    final text = _notesController.text.trim();
    setState(() => _savingNote = true);
    try {
      final repo = ref.read(visitRepositoryProvider);
      await repo.updateVisit(_visit.id, {
        'therapistNotes': text.isEmpty ? null : text,
      });
      final refreshed = await repo.getVisit(_visit.id);
      if (!mounted) return;
      setState(() {
        if (refreshed != null) _visit = refreshed;
      });
      ScaffoldMessenger.of(
        context,
      ).showIsland(const SnackBar(content: Text('Note saved.')));
    } on VisitException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showIsland(SnackBar(content: Text(e.message)));
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showIsland(
        const SnackBar(
          content: Text('Could not save the note. Please try again.'),
        ),
      );
    } finally {
      if (mounted) setState(() => _savingNote = false);
    }
  }

  /// Runs the AI scribe for this session, then reloads the visit so the
  /// note field shows what the confirmed scribe note appended.
  Future<void> _openScribe() async {
    // Keep unsaved typing: the refresh below replaces the field's text.
    if (_noteDirty) await _saveNote();
    if (!mounted) return;
    final confirmed = await showScribeFlow(
      context,
      visit: _visit,
      patient: _patient,
    );
    if (!confirmed || !mounted) return;
    final refreshed = await ref
        .read(visitRepositoryProvider)
        .getVisit(_visit.id);
    if (!mounted || refreshed == null) return;
    setState(() {
      _visit = refreshed;
      _notesController.text = refreshed.therapistNotes ?? '';
    });
  }

  Future<void> _deleteVisit() async {
    final c = context.cru;
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: c.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(CruRadius.card),
        ),
        title: Row(
          children: [
            Icon(PhosphorIconsRegular.trash, color: c.redText, size: 24),
            const SizedBox(width: CruSpace.s8),
            Expanded(
              child: Text(
                'Delete Appointment',
                style: CruType.headline.w700.tint(c.label),
              ),
            ),
          ],
        ),
        content: Text(
          'Are you sure you want to delete this appointment? It will be removed permanently.',
          style: CruType.text.tint(c.label),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: c.primaryButtonFill,
              foregroundColor: c.primaryButtonText,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(CruRadius.control),
              ),
            ),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );

    if (confirm == true && mounted) {
      try {
        final repo = ref.read(visitRepositoryProvider);
        await repo.softDeleteVisit(_visit.id);
        if (!mounted) return;
        ref.invalidate(visitsForPatientProvider(_visit.patientId));
        ref.invalidate(upcomingVisitsProvider);
        ref.invalidate(lastVisitPerPatientProvider);
        ScaffoldMessenger.of(
          context,
        ).showIsland(const SnackBar(content: Text('Appointment deleted.')));
        Navigator.pop(context);
      } catch (e) {
        debugPrint('delete appointment failed: $e');
        if (!mounted) return;
        ScaffoldMessenger.of(context).showIsland(
          const SnackBar(
            content: Text("Couldn't delete the appointment. Try again."),
          ),
        );
      }
    }
  }

  Future<void> _callPatient() async {
    final phone = _patient?.phone.trim();
    if (phone == null || phone.isEmpty) return;
    try {
      final uri = Uri(scheme: 'tel', path: phone);
      if (await canLaunchUrl(uri)) {
        await launchUrl(uri);
      } else if (mounted) {
        ScaffoldMessenger.of(context).showIsland(
          const SnackBar(content: Text('Could not open the dialer')),
        );
      }
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showIsland(
        const SnackBar(
          content: Text('Unable to place the call. Please try again.'),
        ),
      );
    }
  }

  String get _destinationUrl {
    final link = _visit.mapsLink?.trim();
    if (link != null && link.isNotEmpty) {
      return (link.startsWith('http://') || link.startsWith('https://'))
          ? link
          : 'https://$link';
    }
    final query = (_visit.latitude != null && _visit.longitude != null)
        ? '${_visit.latitude},${_visit.longitude}'
        : _visit.address;
    return 'https://www.google.com/maps/search/?api=1'
        '&query=${Uri.encodeComponent(query)}';
  }

  Future<void> _openMaps() async {
    try {
      final uri = Uri.parse(_destinationUrl);
      if (await canLaunchUrl(uri)) {
        await launchUrl(uri, mode: LaunchMode.externalApplication);
      } else if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showIsland(const SnackBar(content: Text('Could not open the link')));
      }
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showIsland(
        const SnackBar(content: Text('Unable to open link. Please try again.')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;
    final patient = _patient;
    final statusColor = _colorForStatus(_visit.status, c);
    final isPaid = _visit.isPaid;

    return Padding(
      padding: EdgeInsets.only(
        left: CruSpace.s24,
        right: CruSpace.s24,
        top: CruSpace.s16,
        bottom: CruSpace.s24 + bottomInset,
      ),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Center(
              child: Container(
                width: 40,
                height: 4,
                decoration: BoxDecoration(
                  color: c.label3,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            const SizedBox(height: CruSpace.s20),
            Text(
              _isVisitation ? 'Visitation' : 'Appointment',
              style: CruType.caption.tint(c.label3),
            ),
            const SizedBox(height: CruSpace.s2),
            Text(
              patient?.fullName ?? 'Unknown patient',
              style: CruType.title2.tint(c.label),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            const SizedBox(height: CruSpace.s12),
            Wrap(
              spacing: CruSpace.s8,
              runSpacing: CruSpace.s8,
              children: [
                _StatusPill(
                  color: statusColor,
                  label: _labelForStatus(_visit.status),
                ),
                if (patient != null)
                  _InfoPill(
                    icon: PhosphorIconsRegular.user,
                    label: '${patient.gender}, ${patient.age} yrs',
                  ),
                _InfoPill(
                  icon: isPaid
                      ? PhosphorIconsRegular.checkCircle
                      : PhosphorIconsRegular.warningCircle,
                  iconColor: isPaid ? c.green : c.amber,
                  label: isPaid ? 'Paid' : 'Payment Pending',
                ),
              ],
            ),
            const SizedBox(height: CruSpace.s20),
            // One card: when, how long, the phone, and the WhatsApp state.
            Container(
              decoration: BoxDecoration(
                color: c.inset,
                borderRadius: BorderRadius.circular(CruRadius.card),
              ),
              child: Column(
                children: [
                  _DetailRow(
                    icon: CruIcons.calendar,
                    text: DateFormat(
                      'EEEE, d MMM yyyy',
                    ).format(_visit.scheduledStart),
                  ),
                  const _RowDivider(),
                  _DetailRow(
                    icon: CruIcons.clock,
                    text:
                        '${DateFormat('h:mm a').format(_visit.scheduledStart)} – '
                        '${DateFormat('h:mm a').format(_visit.scheduledEnd)}'
                        ' · ${_visit.durationMinutes} min',
                  ),
                  const _RowDivider(),
                  _DetailRow(
                    icon: CruIcons.phone,
                    text: (patient?.phone.trim().isNotEmpty ?? false)
                        ? patient!.phone.trim()
                        : 'No phone number on file',
                    muted: !(patient?.phone.trim().isNotEmpty ?? false),
                    onTap: (patient?.phone.trim().isNotEmpty ?? false)
                        ? _callPatient
                        : null,
                    trailing: (patient?.phone.trim().isNotEmpty ?? false)
                        ? CruIcon(
                            CruIcons.chevronRight,
                            size: 16,
                            strokeWidth: 2,
                            color: c.label3,
                          )
                        : null,
                  ),
                  const _RowDivider(),
                  _WhatsAppNotificationSection(visit: _visit, patient: patient),
                ],
              ),
            ),

            if (_isVisitation) ...[
              const SizedBox(height: CruSpace.s20),
              const _SectionLabel(text: 'LOCATION'),
              const SizedBox(height: CruSpace.s10),
              _LocationInfo(
                address: _visit.address,
                latitude: _visit.latitude,
                longitude: _visit.longitude,
                onOpenMaps: _openMaps,
              ),
            ],

            const SizedBox(height: CruSpace.s24),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                const _SectionLabel(text: 'SESSION NOTE'),
                CruCapsuleButton(
                  label: 'AI Voice Scribe',
                  icon: CruIcons.mic,
                  kind: CruCapsuleKind.inset,
                  onPressed: _openScribe,
                ),
              ],
            ),
            const SizedBox(height: CruSpace.s10),
            _buildNoteField(),
            const SizedBox(height: CruSpace.s24),
            const _SectionLabel(text: 'DOCUMENTS'),
            const SizedBox(height: CruSpace.s10),
            Row(
              children: [
                Expanded(
                  child: CruButton(
                    label: 'Generate bill',
                    kind: CruButtonKind.inset,
                    expand: true,
                    onPressed: () {
                      showDesktopCreateInvoiceDialog(
                        context,
                        initialPatient: _patient,
                        attendingDoctorUid: _visit.attendingDoctorUid.isNotEmpty
                            ? _visit.attendingDoctorUid
                            : null,
                      );
                    },
                  ),
                ),
                const SizedBox(width: CruSpace.s8),
                Expanded(
                  child: CruButton(
                    label: 'Generate Rx',
                    kind: CruButtonKind.inset,
                    expand: true,
                    onPressed: () {
                      final profile = ref.read(doctorProfileProvider).value;
                      final user = FirebaseAuth.instance.currentUser;
                      final cfg = DoctorLetterheadConfig.fromProfileData(
                        profile,
                        user,
                      );
                      showModalBottomSheet(
                        context: context,
                        isScrollControlled: true,
                        backgroundColor: Colors.transparent,
                        builder: (_) => PrescriptionGenerationSheet(
                          letterheadConfig: cfg,
                          initialVisit: _visit,
                          initialPatient: _patient,
                        ),
                      );
                    },
                  ),
                ),
              ],
            ),
            const SizedBox(height: CruSpace.s20),
            Center(
              child: TextButton(
                onPressed: _deleteVisit,
                style: TextButton.styleFrom(foregroundColor: c.redText),
                child: Text(
                  'Delete appointment',
                  style: CruType.row.tint(c.redText),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildNoteField() {
    final c = context.cru;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        TextField(
          controller: _notesController,
          enabled: !_savingNote,
          maxLines: 4,
          minLines: 3,
          style: CruType.text.tint(c.label),
          onChanged: (_) => setState(() {}),
          decoration: InputDecoration(
            hintText: 'Add a note about this session…',
            hintStyle: CruType.caption.tint(c.label3),
            filled: true,
            fillColor: c.inset,
            contentPadding: const EdgeInsets.all(CruSpace.s14),
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(CruRadius.control),
              borderSide: BorderSide.none,
            ),
          ),
        ),
        const SizedBox(height: CruSpace.s10),
        Row(
          children: [
            if (_patient != null)
              CruCapsuleButton(
                label: 'Session photos',
                kind: CruCapsuleKind.inset,
                onPressed: () {
                  showDialog<void>(
                    context: context,
                    builder: (_) => PhysioPhotosDialog(
                      patient: _patient!,
                      initialVisitId: _visit.id,
                    ),
                  );
                },
              ),
            const Spacer(),
            // Save only appears once there is something to save.
            AnimatedSize(
              duration: CruMotion.of(context, CruMotion.standard),
              curve: CruMotion.curve,
              alignment: Alignment.centerRight,
              child: (_noteDirty || _savingNote)
                  ? CruButton(
                      label: _savingNote ? 'Saving…' : 'Save note',
                      onPressed: _savingNote ? null : _saveNote,
                    )
                  : const SizedBox.shrink(),
            ),
          ],
        ),
      ],
    );
  }
}

// ---------- Shared small pieces ----------

class _StatusPill extends StatelessWidget {
  final Color color;
  final String label;
  const _StatusPill({required this.color, required this.label});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: CruSpace.s10,
        vertical: CruSpace.s6,
      ),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.15),
        borderRadius: BorderRadius.circular(CruRadius.full),
        border: Border.all(color: color.withValues(alpha: 0.4)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 7,
            height: 7,
            decoration: BoxDecoration(shape: BoxShape.circle, color: color),
          ),
          const SizedBox(width: CruSpace.s6),
          Text(label, style: CruType.caption.w700.tint(color)),
        ],
      ),
    );
  }
}

class _InfoPill extends StatelessWidget {
  final IconData icon;
  final String label;
  final Color? iconColor;
  const _InfoPill({required this.icon, required this.label, this.iconColor});

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: CruSpace.s10,
        vertical: CruSpace.s6,
      ),
      decoration: BoxDecoration(
        color: c.inset,
        borderRadius: BorderRadius.circular(CruRadius.full),
        border: Border.all(color: c.separator),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 13, color: iconColor ?? c.label2),
          const SizedBox(width: CruSpace.s4),
          Text(label, style: CruType.caption.w500.tint(c.label2)),
        ],
      ),
    );
  }
}

class _SectionLabel extends StatelessWidget {
  final String text;
  const _SectionLabel({required this.text});

  @override
  Widget build(BuildContext context) {
    return Text(text, style: CruType.groupLabel.tint(context.cru.label3));
  }
}

/// One line of the details card: a small icon, the text, and whatever sits
/// at the end.
class _DetailRow extends StatelessWidget {
  final CruIconData icon;
  final String text;
  final Color? tone;
  final bool muted;
  final Widget? trailing;
  final VoidCallback? onTap;
  const _DetailRow({
    required this.icon,
    required this.text,
    this.tone,
    this.muted = false,
    this.trailing,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    return InkWell(
      borderRadius: BorderRadius.circular(CruRadius.card),
      onTap: onTap,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 52),
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: CruSpace.s16,
            vertical: CruSpace.s8,
          ),
          child: Row(
            children: [
              CruIcon(icon, size: 18, strokeWidth: 2, color: tone ?? c.label3),
              const SizedBox(width: CruSpace.s12),
              Expanded(
                child: Text(
                  text,
                  style: CruType.text.tabular.tint(
                    tone ?? (muted ? c.label3 : c.label),
                  ),
                ),
              ),
              ?trailing,
            ],
          ),
        ),
      ),
    );
  }
}

class _RowDivider extends StatelessWidget {
  const _RowDivider();

  @override
  Widget build(BuildContext context) =>
      const CruSeparator(indent: CruSpace.s16 + 18 + CruSpace.s12);
}

class _LocationInfo extends StatelessWidget {
  final String address;
  final double? latitude;
  final double? longitude;
  final VoidCallback onOpenMaps;
  const _LocationInfo({
    required this.address,
    this.latitude,
    this.longitude,
    required this.onOpenMaps,
  });

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    return Container(
      padding: const EdgeInsets.all(CruSpace.s16),
      decoration: BoxDecoration(
        color: c.inset,
        borderRadius: BorderRadius.circular(CruRadius.card),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          VisitLocationMap(
            latitude: latitude,
            longitude: longitude,
            height: 140,
            lite: true,
            onOpenMaps: onOpenMaps,
          ),
          const SizedBox(height: CruSpace.s12),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(PhosphorIconsRegular.mapPin, size: 16, color: c.label2),
              const SizedBox(width: CruSpace.s10),
              Expanded(
                child: Text(
                  address.trim().isNotEmpty ? address : 'No address on file',
                  style: CruType.text.tint(c.label),
                ),
              ),
            ],
          ),
          const SizedBox(height: CruSpace.s12),
          SizedBox(
            width: double.infinity,
            child: CruButton(
              label: 'Open in Google Maps',
              kind: CruButtonKind.secondary,
              expand: true,
              onPressed: onOpenMaps,
            ),
          ),
        ],
      ),
    );
  }
}

class _WhatsAppNotificationSection extends ConsumerWidget {
  final Visit visit;
  final Patient? patient;

  const _WhatsAppNotificationSection({
    required this.visit,
    required this.patient,
  });

  Future<void> _openDirectWhatsApp(BuildContext context) async {
    final rawPhone = patient?.phone;
    if (rawPhone == null ||
        !WhatsAppTemplateService.isValidWhatsAppPhone(rawPhone)) {
      ScaffoldMessenger.of(context).showIsland(
        const SnackBar(
          content: Text('No valid WhatsApp mobile number for this patient.'),
        ),
      );
      return;
    }

    final message = WhatsAppTemplateService.buildConfirmationMessage(
      visit: visit,
      patient:
          patient ??
          Patient(
            id: '',
            firstName: 'Valued',
            lastName: 'Patient',
            phone: rawPhone,
            gender: 'Other',
            dateOfBirth: DateTime(2000),
            diagnosis: const [],
            packageBalance: 0,
            isArchived: false,
            createdAt: DateTime.now(),
            updatedAt: DateTime.now(),
          ),
      doctorName: 'Doctor',
    );

    final uri = WhatsAppTemplateService.buildDirectWhatsAppUrl(
      rawPhone: rawPhone,
      message: message,
    );

    if (uri != null && await canLaunchUrl(uri)) {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    } else {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showIsland(
        const SnackBar(
          content: Text(
            'Could not launch WhatsApp. Please check if WhatsApp is installed.',
          ),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final statusAsync = ref.watch(visitWhatsAppStatusProvider(visit.id));
    final log = statusAsync.asData?.value;

    final hasPhone =
        patient?.phone != null &&
        WhatsAppTemplateService.isValidWhatsAppPhone(patient?.phone);

    Color badgeColor = context.cru.label2;
    String badgeLabel = 'WhatsApp Notified';

    if (log != null) {
      switch (log.status) {
        case WhatsAppNotificationStatus.delivered:
          badgeColor = context.cru.green;
          badgeLabel = 'WhatsApp: Delivered';
          break;
        case WhatsAppNotificationStatus.read:
          badgeColor = context.cru.green;
          badgeLabel = 'WhatsApp: Read by Patient';
          break;
        case WhatsAppNotificationStatus.sent:
          badgeColor = context.cru.label2;
          badgeLabel = 'WhatsApp: Sent';
          break;
        case WhatsAppNotificationStatus.pending:
          badgeColor = context.cru.amber;
          badgeLabel = 'WhatsApp: Sending...';
          break;
        case WhatsAppNotificationStatus.failed:
          badgeColor = context.cru.label2;
          badgeLabel = 'WhatsApp: Delivery Failed';
          break;
        case WhatsAppNotificationStatus.skipped:
          badgeColor = context.cru.label2;
          badgeLabel = 'WhatsApp: Skipped (No Mobile)';
          break;
      }
    } else if (!hasPhone) {
      badgeColor = context.cru.label2;
      badgeLabel = 'WhatsApp: No Mobile Number';
    }

    return _DetailRow(
      icon: CruIcons.whatsapp,
      tone: badgeColor,
      text: badgeLabel,
      trailing: hasPhone
          ? CruCapsuleButton(
              label: 'Chat',
              height: 32,
              onPressed: () => _openDirectWhatsApp(context),
            )
          : null,
    );
  }
}
