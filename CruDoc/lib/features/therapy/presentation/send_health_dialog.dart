import 'package:flutter/material.dart' hide Dialog, showDialog;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:doctor_management_app/core/ui/pop_from_below.dart';
import 'package:doctor_management_app/features/dashboard/data/providers/doctor_identity_provider.dart';
import 'package:doctor_management_app/features/dental/presentation/desktop/dental_ui.dart';
import 'package:doctor_management_app/features/dental/records/dental_records_repo.dart';
import 'package:doctor_management_app/features/patients/data/models/patient.dart';
import 'package:doctor_management_app/features/therapy/data/care_share.dart';
import 'package:doctor_management_app/features/therapy/data/health_check.dart';
import 'package:doctor_management_app/features/therapy/data/home_report_sync.dart';
import 'package:doctor_management_app/features/therapy/presentation/send_session_dialog.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

/// Sends the health questions of [check] to the patient's own page, to be
/// filled in before the visit.
Future<void> showSendHealth(
  BuildContext context,
  Patient patient,
  HealthCheck check,
) => showDialog<void>(
  context: context,
  builder: (_) => _SendHealthDialog(patient: patient, check: check),
);

class _SendHealthDialog extends ConsumerStatefulWidget {
  const _SendHealthDialog({required this.patient, required this.check});

  final Patient patient;
  final HealthCheck check;

  @override
  ConsumerState<_SendHealthDialog> createState() => _SendHealthDialogState();
}

class _SendHealthDialogState extends ConsumerState<_SendHealthDialog> {
  late DateTime? _sentAt = (widget.check.form?.waiting ?? false)
      ? widget.check.form!.askedAt
      : null;
  bool _busy = false;
  String? _notice;

  Future<void> _send(CareVia via) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _notice = null;
    });
    final me = ref.read(doctorIdentityProvider);
    final clinic = me.clinicName ?? '';
    final patient = widget.patient;
    final save = recordSaver(ref);
    final repo = ref.read(dentalRecordsRepoProvider);
    try {
      final url = await ref
          .read(careShareApiProvider)
          .askHealth(
            patient: patient,
            ask: widget.check.items,
            clinicName: clinic,
            doctorName: me.fullName ?? '',
          );
      final now = DateTime.now();
      final old = await repo.byId(HomeReportSync.healthFormId(patient.id));
      await save(
        HomeReportSync.healthFormRecord(patient.id, old, {
          ...?old?.data,
          'askedAt': now.toIso8601String(),
        }),
      );
      _sentAt = now;
      _notice = await sendCareMessage(
        via,
        patient: patient,
        text: careHealthMessage(
          firstName: patient.firstName,
          clinicName: clinic,
          url: url,
        ),
        url: url,
        subject: clinic.isEmpty
            ? 'A few health questions'
            : 'A few health questions from $clinic',
      );
    } catch (e) {
      _notice = careSendError(e);
    }
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final sent = _sentAt;
    return CruFormDialog(
      title: 'Send to ${widget.patient.firstName}',
      submitLabel: 'WhatsApp',
      cancelLabel: 'Close',
      busy: _busy,
      notice: _notice,
      footerHint: sent == null ? null : 'Sent ${DentalFormat.shortDate(sent)}',
      onSubmit: () => _send(CareVia.whatsapp),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            '${widget.check.items.length} health questions to tap through '
            'before the visit.',
            style: CruType.body.tint(context.cru.label),
          ),
          const SizedBox(height: CruSpace.s16),
          Wrap(
            spacing: CruSpace.s8,
            runSpacing: CruSpace.s8,
            children: [
              CruButton(
                label: 'Email',
                kind: CruButtonKind.inset,
                onPressed: _busy ? null : () => _send(CareVia.email),
              ),
              CruButton(
                label: 'Copy link',
                kind: CruButtonKind.inset,
                onPressed: _busy ? null : () => _send(CareVia.copy),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
