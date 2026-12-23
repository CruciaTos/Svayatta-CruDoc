import 'package:flutter/material.dart' hide Dialog, showDialog;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:url_launcher/url_launcher.dart';

import 'package:doctor_management_app/core/services/callable_client.dart';
import 'package:doctor_management_app/core/ui/adaptive_alerts.dart';
import 'package:doctor_management_app/core/ui/pop_from_below.dart';
import 'package:doctor_management_app/features/dashboard/data/providers/doctor_identity_provider.dart';
import 'package:doctor_management_app/features/messaging/data/services/whatsapp_template_service.dart';
import 'package:doctor_management_app/features/patients/data/models/patient.dart';
import 'package:doctor_management_app/features/team/presentation/team_widgets.dart';
import 'package:doctor_management_app/features/therapy/data/body_sessions.dart';
import 'package:doctor_management_app/features/therapy/data/care_share.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

final careShareApiProvider = Provider<CareShareApi>((_) => CareShareApi());

/// Picks what of [session] goes to the patient, and sends the link to their
/// own page over WhatsApp or email. [onSent] hears when it went, or null when
/// the link was turned off.
Future<void> showSendSession(
  BuildContext context, {
  required Patient patient,
  required BodySession session,
  required void Function(DateTime? at) onSent,
}) => showDialog<void>(
  context: context,
  builder: (_) =>
      SendSessionDialog(patient: patient, session: session, onSent: onSent),
);

enum _Via { whatsapp, email, copy }

class SendSessionDialog extends ConsumerStatefulWidget {
  const SendSessionDialog({
    super.key,
    required this.patient,
    required this.session,
    required this.onSent,
  });

  final Patient patient;
  final BodySession session;
  final void Function(DateTime? at) onSent;

  @override
  ConsumerState<SendSessionDialog> createState() => _SendSessionDialogState();
}

class _SendSessionDialogState extends ConsumerState<SendSessionDialog> {
  late final _exercises = widget.session.exercises;
  late final _treatments = widget.session.treatments;

  /// Everything goes unless it is unticked.
  final _leaveOut = <Object>{};
  late DateTime? _sentAt = widget.session.sentAt;
  bool _busy = false;
  String? _notice;

  Future<void> _send(_Via via) async {
    final exercises = _exercises.where((e) => !_leaveOut.contains(e)).toList();
    final treatments = _treatments
        .where((t) => !_leaveOut.contains(t))
        .toList();
    if (exercises.isEmpty && treatments.isEmpty) {
      setState(() => _notice = 'Tick something to send.');
      return;
    }
    final me = ref.read(doctorIdentityProvider);
    final clinic = me.clinicName ?? '';
    await _run(() async {
      final url = await ref
          .read(careShareApiProvider)
          .share(
            patient: widget.patient,
            session: widget.session,
            exercises: exercises,
            treatments: treatments,
            clinicName: clinic,
            doctorName: me.fullName ?? '',
          );
      final text = careMessage(
        firstName: widget.patient.firstName,
        clinicName: clinic,
        url: url,
        exercises: exercises.isNotEmpty,
      );
      if (via == _Via.copy) {
        await Clipboard.setData(ClipboardData(text: url));
      } else if (!await _open(via, text, clinic)) {
        await Clipboard.setData(ClipboardData(text: text));
        _notice = 'That app did not open. The message is copied instead.';
      }
      final now = DateTime.now();
      widget.onSent(now);
      _sentAt = now;
      if (via == _Via.copy) _notice = 'Link copied.';
    });
  }

  Future<bool> _open(_Via via, String text, String clinic) async {
    final body = Uri.encodeComponent(text);
    final String url;
    if (via == _Via.whatsapp) {
      // Without a number WhatsApp asks who to send it to.
      final to = WhatsAppTemplateService.normalizePhone(widget.patient.phone);
      url = 'https://wa.me/${to ?? ''}?text=$body';
    } else {
      final to = Uri.encodeComponent(widget.patient.email.trim());
      final subject = Uri.encodeComponent(
        clinic.isEmpty ? 'Your exercises' : 'Your exercises from $clinic',
      );
      url = 'mailto:$to?subject=$subject&body=$body';
    }
    try {
      return await launchUrl(
        Uri.parse(url),
        mode: LaunchMode.externalApplication,
      );
    } catch (_) {
      return false;
    }
  }

  Future<void> _stop() async {
    final sure = await showCruConfirm(
      context,
      title: "Turn off ${widget.patient.firstName}'s link?",
      message:
          'Every link sent to them stops working. Sending again makes a '
          'new one.',
      confirmLabel: 'Turn off',
      destructive: true,
    );
    if (!sure || !mounted) return;
    await _run(() async {
      await ref.read(careShareApiProvider).stop(widget.patient);
      widget.onSent(null);
      _sentAt = null;
      _notice = 'The link is off.';
    });
  }

  Future<void> _run(Future<void> Function() job) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _notice = null;
    });
    try {
      await job();
    } on CallableException catch (e) {
      _notice = switch (e.code) {
        'permission-denied' => 'You are not allowed to send patient records.',
        'not-found' =>
          'This patient has not reached the server yet. Try again in a minute.',
        _ => 'Could not send. Check your internet and try again.',
      };
    } catch (_) {
      _notice = 'Could not send. Check your internet and try again.';
    }
    if (mounted) setState(() => _busy = false);
  }

  CheckItem _item(Object item, String name, String detail) => CheckItem(
    label: name,
    detail: detail,
    checked: !_leaveOut.contains(item),
    onToggle: _busy
        ? null
        : () => setState(() {
            _notice = null;
            if (!_leaveOut.remove(item)) _leaveOut.add(item);
          }),
  );

  @override
  Widget build(BuildContext context) {
    final sent = _sentAt;
    return CruFormDialog(
      title: 'Send to ${widget.patient.firstName}',
      submitLabel: 'WhatsApp',
      cancelLabel: 'Close',
      busy: _busy,
      notice: _notice,
      footerHint: sent == null
          ? null
          : 'Sent ${DateFormat('d MMM, h:mm a').format(sent)}',
      onSubmit: () => _send(_Via.whatsapp),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          CheckListCard(
            items: [
              for (final e in _exercises) _item(e, e.name, e.doseText),
              for (final t in _treatments) _item(t, t.name, t.where),
            ],
          ),
          const SizedBox(height: CruSpace.s16),
          Wrap(
            spacing: CruSpace.s8,
            runSpacing: CruSpace.s8,
            children: [
              CruButton(
                label: 'Email',
                kind: CruButtonKind.inset,
                onPressed: _busy ? null : () => _send(_Via.email),
              ),
              CruButton(
                label: 'Copy link',
                kind: CruButtonKind.inset,
                onPressed: _busy ? null : () => _send(_Via.copy),
              ),
              if (sent != null)
                CruButton(
                  label: 'Turn off link',
                  kind: CruButtonKind.inset,
                  onPressed: _busy ? null : _stop,
                ),
            ],
          ),
        ],
      ),
    );
  }
}
