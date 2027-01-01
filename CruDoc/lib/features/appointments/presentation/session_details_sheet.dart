import 'package:doctor_management_app/core/ui/cru_route.dart';
import 'package:doctor_management_app/features/queue/data/provider/queue_providers.dart';
import 'package:doctor_management_app/core/layout/device_layout.dart';
import 'package:doctor_management_app/core/utils/app_notice.dart';
import 'package:flutter/material.dart' hide Dialog, showDialog;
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
import 'package:doctor_management_app/features/appointments/presentation/widgets/visit_stage_control.dart';
import 'package:doctor_management_app/shared/widgets/keyboard_inset.dart';
export 'package:doctor_management_app/features/appointments/presentation/desktop_session_details_dialog.dart';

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
  return showCruSheet<void>(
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
          'It is taken off the schedule.',
          style: CruType.text.tint(c.label),
        ),
        actions: [
          CruButton(
            label: 'Cancel',
            kind: CruButtonKind.secondary,
            onPressed: () => Navigator.pop(ctx, false),
          ),
          CruButton(label: 'Delete', onPressed: () => Navigator.pop(ctx, true)),
        ],
      ),
    );

    if (confirm == true && mounted) {
      try {
        final repo = ref.read(visitRepositoryProvider);
        final messenger = ScaffoldMessenger.maybeOf(context);
        final (_, undo) = await ref
            .read(queueRepositoryProvider)
            .undoable(
              () => repo.softDeleteVisit(_visit.id),
              visitIds: [_visit.id],
              deletes: true,
            );
        AppNotices.undo(
          'Appointment deleted',
          undo?.apply,
          messenger: messenger,
        );
        if (!mounted) return;
        ref.invalidate(visitsForPatientProvider(_visit.patientId));
        ref.invalidate(upcomingVisitsProvider);
        ref.invalidate(lastVisitPerPatientProvider);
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
    // Follow the visit: a stage changed here or anywhere else shows at once.
    ref.listen(visitsForPatientProvider(_visit.patientId), (_, next) {
      for (final v in next.value ?? const <Visit>[]) {
        if (v.id != _visit.id) continue;
        final typing = _noteDirty;
        setState(() => _visit = v);
        final note = v.therapistNotes ?? '';
        if (!typing && _notesController.text != note) {
          _notesController.text = note;
        }
      }
    });
    final patient = _patient;

    return KeyboardInset(
      extra: CruSpace.s24,
      child: Padding(
        padding: const EdgeInsets.only(
          left: CruSpace.s24,
          right: CruSpace.s24,
          top: CruSpace.s16,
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
              VisitPills(visit: _visit, patient: patient),
              const SizedBox(height: CruSpace.s20),
              VisitStageControl(visit: _visit),
              const SizedBox(height: CruSpace.s20),
              VisitDetailsCard(visit: _visit, patient: patient),

              if (_isVisitation) ...[
                const SizedBox(height: CruSpace.s20),
                const _SectionLabel(text: 'Location'),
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
                  const _SectionLabel(text: 'Session note'),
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
              const _SectionLabel(text: 'Documents'),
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
                          attendingDoctorUid:
                              _visit.attendingDoctorUid.isNotEmpty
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
                        showCruSheet(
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

// ---------- Shared with the visit's session page ----------

/// Who the patient is, and whether the visit is paid.
class VisitPills extends StatelessWidget {
  const VisitPills({super.key, required this.visit, required this.patient});

  final Visit visit;
  final Patient? patient;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    final patient = this.patient;
    final isPaid = visit.isPaid;
    return Wrap(
      spacing: CruSpace.s8,
      runSpacing: CruSpace.s8,
      children: [
        if (patient != null) PatientPill(patient: patient),
        _InfoPill(
          icon: isPaid
              ? PhosphorIconsRegular.checkCircle
              : PhosphorIconsRegular.warningCircle,
          iconColor: isPaid ? c.green : c.amber,
          label: _paymentWord(visit),
        ),
      ],
    );
  }
}

bool _noCharge(Visit v) =>
    v.isPaid && v.amountCharged == 0 && (v.packageId ?? '').isEmpty;

String _paymentWord(Visit v) => !v.isPaid
    ? 'Payment Pending'
    : _noCharge(v)
    ? 'No charge'
    : 'Paid';

/// Sex and age; nothing when neither is known.
class PatientPill extends StatelessWidget {
  const PatientPill({super.key, required this.patient});

  final Patient patient;

  String get label => [
    if (patient.gender.isNotEmpty) patient.gender,
    if (patient.age != null) '${patient.age} yrs',
  ].join(', ');

  @override
  Widget build(BuildContext context) {
    return label.isEmpty
        ? const SizedBox.shrink()
        : _InfoPill(icon: PhosphorIconsRegular.user, label: label);
  }
}

/// Whether the visit is paid, as a rupee coin: amber with a clock while it is
/// due, green with a tick once paid, hollow and struck through when nothing
/// was charged. It sits on the bottom right corner of the sex and age pill; a
/// tap on either says it in words.
class VisitPaymentIcon extends StatelessWidget {
  const VisitPaymentIcon({
    super.key,
    required this.visit,
    required this.patient,
  });

  final Visit visit;
  final Patient patient;

  static const _coin = 20.0;
  static const _badge = 11.0;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    final free = _noCharge(visit);
    final tone = visit.isPaid ? c.green : c.amber;
    final pill = PatientPill(patient: patient);
    final coin = SizedBox(
      width: _coin + CruSpace.s4,
      height: _coin + CruSpace.s4,
      child: ExcludeSemantics(
        child: Stack(
          children: [
            Positioned(
              left: 0,
              top: CruSpace.s2,
              child: Container(
                width: _coin,
                height: _coin,
                alignment: Alignment.center,
                decoration: ShapeDecoration(
                  // Solid, so the pill's edge does not show through.
                  color: free ? c.surface : tone,
                  shape: CircleBorder(
                    side: BorderSide(color: c.label, width: 1.5),
                  ),
                ),
                child: Text(
                  '₹',
                  textScaler: TextScaler.noScaling,
                  style: CruType.caption.w700.copyWith(height: 1).tint(c.label),
                ),
              ),
            ),
            if (free)
              Positioned(
                left: 0,
                top: CruSpace.s2,
                child: CustomPaint(
                  size: const Size.square(_coin),
                  painter: _PaymentMark(_Mark.strike, c.label),
                ),
              )
            else
              Positioned(
                right: 0,
                bottom: 0,
                child: Container(
                  width: _badge,
                  height: _badge,
                  decoration: ShapeDecoration(
                    color: c.label,
                    shape: CircleBorder(
                      side: BorderSide(
                        color: c.surface,
                        strokeAlign: BorderSide.strokeAlignOutside,
                      ),
                    ),
                  ),
                  child: CustomPaint(
                    painter: _PaymentMark(
                      visit.isPaid ? _Mark.tick : _Mark.clock,
                      c.surface,
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
    return Tooltip(
      message: _paymentWord(visit),
      triggerMode: TooltipTriggerMode.tap,
      child: pill.label.isEmpty
          ? coin
          // Over the pill's end padding only, never its words.
          : Padding(
              padding: const EdgeInsets.only(right: CruSpace.s12),
              child: Stack(
                clipBehavior: Clip.none,
                children: [
                  pill,
                  Positioned(
                    right: -CruSpace.s12 - CruSpace.s2,
                    bottom: -CruSpace.s6,
                    child: coin,
                  ),
                ],
              ),
            ),
    );
  }
}

enum _Mark { clock, tick, strike }

/// Drawn, not set from the icon font: its lines are too thin this small.
class _PaymentMark extends CustomPainter {
  const _PaymentMark(this.mark, this.color);

  final _Mark mark;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    Offset at(double x, double y) => Offset(size.width * x, size.height * y);
    final points = switch (mark) {
      _Mark.clock => [at(0.5, 0.22), at(0.5, 0.53), at(0.71, 0.66)],
      _Mark.tick => [at(0.27, 0.52), at(0.44, 0.69), at(0.74, 0.34)],
      _Mark.strike => [at(0.15, 0.85), at(0.85, 0.15)],
    };
    canvas.drawPath(
      Path()..addPolygon(points, false),
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round,
    );
  }

  @override
  bool shouldRepaint(_PaymentMark old) =>
      mark != old.mark || color != old.color;
}

/// One card: when, how long, the phone, and the WhatsApp state.
class VisitDetailsCard extends StatelessWidget {
  const VisitDetailsCard({
    super.key,
    required this.visit,
    required this.patient,
  });

  final Visit visit;
  final Patient? patient;

  Future<void> _callPatient(BuildContext context) async {
    final phone = patient?.phone.trim();
    if (phone == null || phone.isEmpty) return;
    try {
      final uri = Uri(scheme: 'tel', path: phone);
      if (await canLaunchUrl(uri)) {
        await launchUrl(uri);
      } else if (context.mounted) {
        ScaffoldMessenger.of(context).showIsland(
          const SnackBar(content: Text('Could not open the dialer')),
        );
      }
    } catch (_) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showIsland(
        const SnackBar(
          content: Text('Unable to place the call. Please try again.'),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    final patient = this.patient;
    return Container(
      decoration: BoxDecoration(
        color: c.inset,
        borderRadius: BorderRadius.circular(CruRadius.card),
      ),
      child: Column(
        children: [
          _DetailRow(
            icon: CruIcons.calendar,
            text: DateFormat('EEEE, d MMM yyyy').format(visit.scheduledStart),
          ),
          const _RowDivider(),
          _DetailRow(
            icon: CruIcons.clock,
            text:
                '${DateFormat('h:mm a').format(visit.scheduledStart)} – '
                '${DateFormat('h:mm a').format(visit.scheduledEnd)}'
                ' · ${visit.durationMinutes} min',
          ),
          const _RowDivider(),
          _DetailRow(
            icon: CruIcons.phone,
            text: (patient?.phone.trim().isNotEmpty ?? false)
                ? patient!.phone.trim()
                : 'No phone number on file',
            muted: !(patient?.phone.trim().isNotEmpty ?? false),
            onTap: (patient?.phone.trim().isNotEmpty ?? false)
                ? () => _callPatient(context)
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
          _WhatsAppNotificationSection(visit: visit, patient: patient),
        ],
      ),
    );
  }
}

// ---------- Shared small pieces ----------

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
