import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import 'package:doctor_management_app/features/advisor/data/delay_messages.dart';
import 'package:doctor_management_app/features/advisor/domain/advisor_engine.dart';
import 'package:doctor_management_app/features/campaigns/data/providers/campaign_providers.dart';
import 'package:doctor_management_app/features/campaigns/presentation/connect_whatsapp_sheet.dart';
import 'package:doctor_management_app/features/dashboard/data/providers/doctor_identity_provider.dart';
import 'package:doctor_management_app/features/messaging/data/providers/clinic_gmail_providers.dart';
import 'package:doctor_management_app/features/messaging/data/providers/reminder_settings_providers.dart';
import 'package:doctor_management_app/features/patients/data/providers/patient_providers.dart';
import 'package:doctor_management_app/features/settings/presentation/settings_kit.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

/// Automatic reminders and recalls, inside Campaigns.
///
/// The server sends them (6 pm the day before, recalls at 10 am), so they go
/// out with every device off. Here the clinic chooses what is on, which
/// channel goes first, connects its Gmail and words the email. WhatsApp
/// wording is Meta-approved and fixed.
///
/// Used by the desktop and phone Campaigns screens; the caller supplies the
/// scrolling and the outer padding.
class RemindersPanel extends ConsumerWidget {
  const RemindersPanel({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    const gap = SizedBox(height: CruSpace.s16);
    return const Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _SwitchesCard(),
        gap,
        _ChannelsCard(),
        gap,
        _WordingCard(),
        gap,
        _ActivityCard(),
      ],
    );
  }
}

class _SwitchesCard extends ConsumerWidget {
  const _SwitchesCard();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return SettingsGroup(
      title: 'Sent by itself',
      children: [
        SettingsRow(
          icon: CruIcons.calendar,
          title: 'Appointment reminders',
          detail: 'At 6:00 pm the day before, and a catch-up at 8:00 am.',
          on: ref.watch(whatsAppRemindersEnabledProvider),
          onTap: () => setWhatsAppRemindersEnabled(
            !ref.read(whatsAppRemindersEnabledProvider),
          ),
        ),
        SettingsRow(
          icon: const CruIconData.glyph(PhosphorIconsRegular.bellRinging),
          title: 'Visit updates',
          detail:
              'When a visit is booked, moved or cancelled, and when you set '
              'off for a home visit. Mostly by email for now.',
          on: ref.watch(visitUpdatesEnabledProvider),
          onTap: () =>
              setVisitUpdatesEnabled(!ref.read(visitUpdatesEnabledProvider)),
        ),
        SettingsRow(
          icon: CruIcons.clock,
          title: 'Urgent patient delays',
          detail:
              'When an urgent patient makes someone over '
              '$kQuietDelayMinutes min late. Off: you choose who to message '
              'and send it yourself.',
          on: !(ref.watch(delayMessagesByHandProvider).value ?? false),
          onTap: () => setDelayMessagesByHand(
            !(ref.read(delayMessagesByHandProvider).value ?? false),
          ),
        ),
        SettingsRow(
          icon: const CruIconData.glyph(
            PhosphorIconsRegular.arrowsClockwise,
            subject: TileTone.messages,
          ),
          title: 'Recalls',
          detail:
              "At 10:00 am on the day a patient's recall is due, "
              'up to 200 a day.',
          on: ref.watch(recallsEnabledProvider),
          onTap: () => setRecallsEnabled(!ref.read(recallsEnabledProvider)),
        ),
        SettingsRow(
          icon: CruIcons.rupee,
          title: 'Payment receipts',
          detail: 'As soon as an invoice is fully paid. Email only for now.',
          on: ref.watch(receiptsEnabledProvider),
          onTap: () => setReceiptsEnabled(!ref.read(receiptsEnabledProvider)),
        ),
        SettingsRow(
          icon: CruIcons.rupee,
          title: 'Payment reminders',
          detail:
              'WhatsApp, 30 minutes after a visit that is still unpaid. Never '
              'between 9 pm and 8 am.',
          on: ref.watch(paymentRemindersEnabledProvider),
          onTap: () => setPaymentRemindersEnabled(
            !ref.read(paymentRemindersEnabledProvider),
          ),
        ),
      ],
    );
  }
}

class _ChannelsCard extends ConsumerStatefulWidget {
  const _ChannelsCard();

  @override
  ConsumerState<_ChannelsCard> createState() => _ChannelsCardState();
}

class _ChannelsCardState extends ConsumerState<_ChannelsCard> {
  bool _busy = false;
  String? _error;

  Future<void> _connect() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ref.read(clinicGmailLinkProvider).connect();
    } on ClinicGmailException catch (e) {
      if (mounted && !e.cancelled) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _disconnect() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ref.read(clinicGmailLinkProvider).disconnect();
    } on ClinicGmailException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    final order = ref.watch(reminderChannelOrderProvider);
    final gmail = ref.watch(clinicGmailStatusProvider).value;
    final whatsAppAsync = ref.watch(whatsAppConnectionProvider);
    final whatsApp = whatsAppAsync.value;
    final whatsAppReady = whatsApp?.canSend ?? false;

    final whatsAppLine = !whatsAppAsync.hasValue
        ? ''
        : whatsAppReady
        ? 'Sending from ${whatsApp?.displayPhoneNumber ?? whatsApp?.verifiedName ?? 'your number'}'
        : whatsApp?.needsReauth == true
        ? 'WhatsApp needs to be connected again'
        : whatsApp?.status == 'pending_register'
        ? 'WhatsApp setup incomplete'
        : 'Not connected';

    final gmailLine = gmail == null
        ? ''
        : gmail.connected
        ? 'Sending as ${gmail.address ?? 'your Gmail'}'
        : gmail.needsReconnect
        ? 'Gmail needs to be connected again'
        : 'Not connected';

    return SettingsCard(
      icon: CruIcons.send,
      tone: TileTone.story,
      title: 'Channels',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          CruSegmentedControl<ReminderChannel>(
            semanticLabel: 'Channel order',
            expand: true,
            segments: [
              CruSegment(order.first, '${order.first.label} first'),
              CruSegment(order.last, '${order.last.label} first'),
            ],
            selected: order.first,
            onChanged: (first) => setReminderChannelOrder([
              first,
              for (final ch in ReminderChannel.values)
                if (ch != first) ch,
            ]),
          ),
          const SizedBox(height: CruSpace.s20),
          _ChannelRow(
            icon: CruIcons.whatsapp,
            name: 'WhatsApp',
            status: whatsAppLine,
            waiting: whatsAppAsync.hasValue && !whatsAppReady,
            action: !whatsAppAsync.hasValue
                ? null
                : whatsAppReady
                ? CruButton(
                    label: 'Manage',
                    kind: CruButtonKind.inset,
                    onPressed: _busy
                        ? null
                        : () => ConnectWhatsAppSheet.show(context),
                  )
                : CruButton(
                    label: whatsApp?.needsReauth == true
                        ? 'Connect again'
                        : 'Connect',
                    semanticLabel: 'Connect WhatsApp',
                    kind: CruButtonKind.tinted,
                    onPressed: _busy
                        ? null
                        : () => ConnectWhatsAppSheet.show(context),
                  ),
          ),
          const SizedBox(height: CruSpace.s16),
          _ChannelRow(
            // An envelope, not the campaigns megaphone: this row is the
            // clinic's own mailbox, not an announcement.
            icon: const CruIconData.glyph(PhosphorIconsRegular.envelopeSimple),
            name: 'Email',
            status: gmailLine,
            waiting: gmail != null && !gmail.connected,
            action: gmail == null
                ? null
                : gmail.connected
                ? CruButton(
                    label: 'Disconnect',
                    kind: CruButtonKind.inset,
                    onPressed: _busy ? null : _disconnect,
                  )
                : CruButton(
                    label: gmail.needsReconnect ? 'Connect again' : 'Connect',
                    semanticLabel: 'Connect Gmail',
                    kind: CruButtonKind.tinted,
                    onPressed: _busy ? null : _connect,
                  ),
          ),
          if (_error != null) ...[
            const SizedBox(height: CruSpace.s12),
            Text(_error!, style: CruType.caption.tint(c.label2)),
          ],
        ],
      ),
    );
  }
}

class _ChannelRow extends StatelessWidget {
  const _ChannelRow({
    required this.icon,
    required this.name,
    required this.status,
    required this.waiting,
    this.action,
  });

  final CruIconData icon;
  final String name;
  final String status;
  final bool waiting;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    return Row(
      children: [
        ToneTile(icon: icon, tone: waiting ? TileTone.safety : TileTone.treat),
        const SizedBox(width: CruSpace.s12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(name, style: CruType.row.tint(c.label)),
              if (status.isNotEmpty)
                Text(
                  status,
                  style: CruType.caption.tint(waiting ? c.amberText : c.label2),
                ),
            ],
          ),
        ),
        if (action != null) ...[const SizedBox(width: CruSpace.s12), action!],
      ],
    );
  }
}

class _WordingCard extends ConsumerStatefulWidget {
  const _WordingCard();

  @override
  ConsumerState<_WordingCard> createState() => _WordingCardState();
}

/// Plain words for the tokens the server fills in. The token itself still
/// goes into the text; the button only has to be readable, because `{date}`
/// tells a clinic nothing about what it will become.
const Map<String, String> _variableLabels = {
  'patient': "Patient's name",
  'date': 'Date',
  'time': 'Time',
  'clinic': 'Clinic name',
  'doctor': "Doctor's name",
  'amount': 'Amount paid',
  'invoice': 'Invoice number',
};

class _WordingCardState extends ConsumerState<_WordingCard> {
  ReminderKind _kind = ReminderKind.reminder;
  late final _subject = TextEditingController();
  late final _body = TextEditingController();
  final _subjectFocus = FocusNode();
  final _bodyFocus = FocusNode();
  late TextEditingController _target = _body;
  bool _saving = false;

  /// Edits not yet saved, kept per message so switching between
  /// "Appointment reminder" and "Recall" does not throw them away.
  final _drafts = <ReminderKind, ({String subject, String body})>{};

  @override
  void initState() {
    super.initState();
    _load(ref.read(reminderEmailTemplateProvider(_kind)));
    _subjectFocus.addListener(() {
      if (_subjectFocus.hasFocus) _target = _subject;
    });
    _bodyFocus.addListener(() {
      if (_bodyFocus.hasFocus) _target = _body;
    });
    _subject.addListener(_changed);
    _body.addListener(_changed);
  }

  @override
  void dispose() {
    _subject.dispose();
    _body.dispose();
    _subjectFocus.dispose();
    _bodyFocus.dispose();
    super.dispose();
  }

  void _changed() => setState(() {});

  void _load(({String subject, String body}) t) {
    _subject.text = t.subject;
    _body.text = t.body;
  }

  bool _isDirty(({String subject, String body}) saved) =>
      _subject.text.trim() != saved.subject.trim() ||
      _body.text.trim() != saved.body.trim();

  void _insert(String variable) {
    final ctl = _target;
    final text = ctl.text;
    final sel = ctl.selection;
    final start = sel.isValid ? sel.start : text.length;
    final end = sel.isValid ? sel.end : text.length;
    final token = '{$variable}';
    ctl.value = TextEditingValue(
      text: text.replaceRange(start, end, token),
      selection: TextSelection.collapsed(offset: start + token.length),
    );
    (_target == _subject ? _subjectFocus : _bodyFocus).requestFocus();
  }

  Future<void> _save() async {
    setState(() => _saving = true);
    try {
      await saveReminderEmailTemplate(
        _kind,
        subject: _subject.text,
        body: _body.text,
      );
      _drafts.remove(_kind);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _reset() async {
    await resetReminderEmailTemplate(_kind);
    _drafts.remove(_kind);
    _load(kDefaultEmailTemplates[_kind]!);
  }

  /// Variables the clinic knows now are filled in; the rest stay in square
  /// brackets so the preview never invents a patient or a time.
  String _preview(
    String text, {
    required String clinic,
    required String doctor,
  }) {
    final known = <String, String>{
      'clinic': clinic.isEmpty ? '[clinic]' : clinic,
      'doctor': doctor.isEmpty ? '[doctor]' : doctor,
    };
    return text.replaceAllMapped(
      RegExp('\\{(patient|date|time|clinic|doctor|amount|invoice)\\}'),
      (m) => known[m[1]!] ?? '[${m[1]}]',
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    final saved = ref.watch(reminderEmailTemplateProvider(_kind));
    final identity = ref.watch(doctorIdentityProvider);
    final clinic = identity.clinicName ?? '';
    final doctor = identity.fullName ?? '';
    final dirty = _isDirty(saved);
    final isDefault = saved == kDefaultEmailTemplates[_kind] && !dirty;

    return SettingsCard(
      icon: const CruIconData.glyph(PhosphorIconsRegular.envelopeSimple),
      tone: TileTone.opinion,
      title: 'What the email says',
      description:
          'Only the email. WhatsApp wording is fixed by Meta and cannot '
          'be changed here.',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('Which message', style: CruType.subhead.tint(c.label2)),
          const SizedBox(height: CruSpace.s8),
          CruSegmentedControl<ReminderKind>(
            semanticLabel: 'Which message',
            expand: true,
            segments: [
              for (final k in ReminderKind.values) CruSegment(k, k.label),
            ],
            selected: _kind,
            onChanged: (k) => setState(() {
              // Keep what is typed but not saved, so the other message is
              // still here when they switch back.
              _drafts[_kind] = (subject: _subject.text, body: _body.text);
              _kind = k;
              _load(_drafts[k] ?? ref.read(reminderEmailTemplateProvider(k)));
            }),
          ),
          const SizedBox(height: CruSpace.s16),
          CruTextField(
            label: 'Subject',
            help: 'The line the patient sees in their inbox.',
            controller: _subject,
            focusNode: _subjectFocus,
          ),
          const SizedBox(height: CruSpace.s12),
          CruTextField(
            label: 'Message',
            controller: _body,
            focusNode: _bodyFocus,
            maxLines: 8,
          ),
          const SizedBox(height: CruSpace.s16),
          Text('Add a detail', style: CruType.subhead.tint(c.label2)),
          const SizedBox(height: CruSpace.s4),
          Text(
            'Tap one to drop it where the cursor is. Each patient gets '
            'their own details filled in when the email goes out.',
            style: CruType.caption.tint(c.label2),
          ),
          const SizedBox(height: CruSpace.s8),
          Wrap(
            spacing: CruSpace.s8,
            runSpacing: CruSpace.s8,
            children: [
              for (final v in variablesFor(_kind))
                CruCapsuleButton(
                  label: _variableLabels[v] ?? v,
                  semanticLabel: 'Add ${_variableLabels[v] ?? v}',
                  icon: CruIcons.plus,
                  onPressed: () => _insert(v),
                ),
            ],
          ),
          const SizedBox(height: CruSpace.s20),
          Text('What the patient gets', style: CruType.subhead.tint(c.label2)),
          const SizedBox(height: CruSpace.s8),
          Container(
            padding: const EdgeInsets.all(CruSpace.s12),
            decoration: BoxDecoration(
              color: c.inset,
              borderRadius: BorderRadius.circular(CruRadius.control),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  _preview(_subject.text, clinic: clinic, doctor: doctor),
                  style: CruType.row.tint(c.label),
                ),
                const SizedBox(height: CruSpace.s8),
                Text(
                  _preview(_body.text, clinic: clinic, doctor: doctor),
                  style: CruType.text.tint(c.label),
                ),
                const SizedBox(height: CruSpace.s12),
                Text(
                  _preview(footerFor(_kind), clinic: clinic, doctor: doctor),
                  style: CruType.caption.tint(c.label3),
                ),
              ],
            ),
          ),
          const SizedBox(height: CruSpace.s16),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              // Always here, so the row does not jump as it is edited.
              CruButton(
                label: 'Use default',
                kind: CruButtonKind.inset,
                onPressed: isDefault || _saving ? null : _reset,
              ),
              const SizedBox(width: CruSpace.s8),
              CruButton(
                label: 'Save wording',
                onPressed: dirty && !_saving ? _save : null,
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _ActivityCard extends ConsumerWidget {
  const _ActivityCard();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.cru;
    final log = ref.watch(reminderLogProvider).value;

    return SettingsCard(
      icon: CruIcons.clock,
      tone: TileTone.tests,
      title: 'Recent activity',
      child: log == null
          ? const SizedBox.shrink()
          : log.isEmpty
          ? Text(
              'Nothing sent yet. Reminders go out at 6:00 pm, recalls at '
              '10:00 am, and a receipt as soon as an invoice is paid.',
              style: CruType.text.tint(c.label2),
            )
          : Column(
              children: [
                for (var i = 0; i < log.length; i++) ...[
                  if (i > 0) const CruSeparator(),
                  _ActivityRow(entry: log[i]),
                ],
              ],
            ),
    );
  }
}

class _ActivityRow extends ConsumerWidget {
  const _ActivityRow({required this.entry});

  final ReminderLogEntry entry;

  static String _reason(String? r) => switch (r) {
    'no_channel' => 'No way to reach them',
    'opted_out' => 'Opted out',
    'no_patient_name' => 'No name on file',
    _ => '',
  };

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.cru;
    final pid = entry.patientId;
    final rawName = pid == null ? '' : ref.watch(patientNameByIdProvider(pid));
    final name = rawName.isEmpty ? null : rawName;
    final (label, bg, fg) = switch (entry.status) {
      'sent' => ('Sent', c.greenTint, c.greenText),
      'queued' => ('Queued', c.amberTint, c.amberText),
      'failed' => ('Failed', c.amberTint, c.amberText),
      'skipped' => ('Skipped', c.inset, c.label2),
      _ => ('Pending', c.inset, c.label2),
    };
    final detail = [
      entry.label,
      if (entry.channel != null) entry.channel!.label,
      if (entry.status == 'skipped') _reason(entry.reason),
      DateFormat('d MMM, h:mm a').format(entry.at),
    ].where((s) => s.isNotEmpty).join(' · ');

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: CruSpace.s12),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  name ?? entry.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: CruType.row.tint(c.label),
                ),
                Text(
                  detail,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: CruType.caption.tint(c.label2).tabular,
                ),
              ],
            ),
          ),
          const SizedBox(width: CruSpace.s12),
          CruPill(text: label, background: bg, foreground: fg),
        ],
      ),
    );
  }
}
