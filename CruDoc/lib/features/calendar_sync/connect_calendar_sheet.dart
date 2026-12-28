import 'package:device_calendar/device_calendar.dart';
import 'package:flutter/material.dart' hide Dialog, showDialog;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:doctor_management_app/core/layout/device_layout.dart';
import 'package:doctor_management_app/core/ui/cru_route.dart';
import 'package:doctor_management_app/core/ui/pop_from_below.dart';
import 'package:doctor_management_app/features/calendar_sync/calendar_sync_providers.dart';
import 'package:doctor_management_app/features/calendar_sync/calendar_sync_service.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

/// Pick one of the phone's calendars (Google, iCloud, Outlook…) for
/// CruDoc's upcoming visits; when connected, the switch for patient names
/// and Disconnect.
class ConnectCalendarSheet extends ConsumerStatefulWidget {
  const ConnectCalendarSheet({super.key, required this.asDialog});

  final bool asDialog;

  static Future<void> show(BuildContext context) {
    if (usesDesktopLayout(context)) {
      return showDialog<void>(
        context: context,
        builder: (_) => Dialog(
          backgroundColor: Colors.transparent,
          insetPadding: const EdgeInsets.all(CruSpace.s24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 540, maxHeight: 720),
            child: const ConnectCalendarSheet(asDialog: true),
          ),
        ),
      );
    }
    return showCruSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (_) => const ConnectCalendarSheet(asDialog: false),
    );
  }

  @override
  ConsumerState<ConnectCalendarSheet> createState() =>
      _ConnectCalendarSheetState();
}

class _ConnectCalendarSheetState extends ConsumerState<ConnectCalendarSheet> {
  final _sync = CalendarSync.instance;

  /// Null while loading; empty when the phone has none to write to.
  List<Calendar>? _calendars;
  bool _denied = false;
  bool _picking = false;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    if (!ref.read(calendarSyncSettingsProvider).connected) _load();
  }

  Future<void> _load() async {
    setState(() {
      _picking = true;
      _calendars = null;
      _denied = false;
    });
    final allowed = await _sync.ensurePermission();
    if (!allowed) {
      if (mounted) setState(() => _denied = true);
      return;
    }
    final calendars = await _sync.writableCalendars();
    if (mounted) setState(() => _calendars = calendars);
  }

  Future<void> _connect(Calendar calendar) async {
    setState(() => _busy = true);
    await ref.read(calendarSyncSettingsProvider.notifier).connect(calendar);
    if (mounted) {
      setState(() {
        _busy = false;
        _picking = false;
      });
    }
  }

  Future<void> _disconnect() async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Disconnect calendar?'),
        content: const Text(
          'Upcoming CruDoc visits are removed from this calendar. '
          'Past ones stay.',
        ),
        actions: [
          CruButton(
            label: 'Cancel',
            kind: CruButtonKind.secondary,
            onPressed: () => Navigator.pop(ctx, false),
          ),
          CruButton(
            label: 'Disconnect',
            onPressed: () => Navigator.pop(ctx, true),
          ),
        ],
      ),
    );
    if (confirm != true || !mounted) return;
    setState(() => _busy = true);
    await ref.read(calendarSyncSettingsProvider.notifier).disconnect();
    if (mounted) setState(() => _busy = false);
    _load();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    final settings = ref.watch(calendarSyncSettingsProvider);
    final showPicker = _picking || !settings.connected;

    final shape = RoundedSuperellipseBorder(
      borderRadius: widget.asDialog
          ? BorderRadius.circular(CruRadius.card)
          : const BorderRadius.vertical(top: Radius.circular(CruRadius.card)),
    );

    final body = Material(
      color: c.surface,
      shape: shape,
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          CruSpace.s20,
          CruSpace.s20,
          CruSpace.s20,
          widget.asDialog ? CruSpace.s20 : CruSpace.s24,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _Header(
              connected: settings.connected,
              onClose: () => Navigator.of(context).pop(),
            ),
            const SizedBox(height: CruSpace.s16),
            Flexible(
              child: showPicker
                  ? _buildPicker(context, settings)
                  : _buildConnected(context, settings),
            ),
          ],
        ),
      ),
    );

    if (widget.asDialog) return body;
    return SafeArea(top: false, child: body);
  }

  Widget _buildConnected(BuildContext context, CalendarSyncSettings s) {
    final c = context.cru;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          padding: const EdgeInsets.all(CruSpace.s16),
          decoration: BoxDecoration(
            color: c.inset,
            borderRadius: BorderRadius.circular(CruRadius.card),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              CruPill(
                text: 'Connected',
                background: c.greenTint,
                foreground: c.greenText,
              ),
              const SizedBox(height: CruSpace.s12),
              Text(
                s.calendarName ?? 'Calendar',
                style: CruType.row.tint(c.label),
              ),
              if ((s.account ?? '').isNotEmpty) ...[
                const SizedBox(height: CruSpace.s4),
                Text(s.account!, style: CruType.caption.tint(c.label2)),
              ],
              const SizedBox(height: CruSpace.s4),
              Text(
                'New, moved and cancelled visits update here.',
                style: CruType.caption.tint(c.label2),
              ),
            ],
          ),
        ),
        const SizedBox(height: CruSpace.s12),
        InkWell(
          borderRadius: BorderRadius.circular(CruRadius.control),
          onTap: _busy
              ? null
              : () => ref
                    .read(calendarSyncSettingsProvider.notifier)
                    .setShowNames(!s.showNames),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: CruSpace.s12),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    'Show patient names',
                    style: CruType.row.tint(c.label),
                  ),
                ),
                CruSwitch(value: s.showNames),
              ],
            ),
          ),
        ),
        const SizedBox(height: CruSpace.s8),
        Row(
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            CruButton(
              label: 'Change calendar',
              kind: CruButtonKind.inset,
              onPressed: _busy ? null : _load,
            ),
            const SizedBox(width: CruSpace.s8),
            CruButton(
              label: 'Disconnect',
              kind: CruButtonKind.inset,
              onPressed: _busy ? null : _disconnect,
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildPicker(BuildContext context, CalendarSyncSettings s) {
    final c = context.cru;
    if (_denied) {
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            "Allow calendar access for CruDoc in your phone's Settings, "
            'then try again.',
            style: CruType.text.tint(c.label2),
          ),
          const SizedBox(height: CruSpace.s16),
          Align(
            alignment: Alignment.centerRight,
            child: CruButton(label: 'Try again', onPressed: _load),
          ),
        ],
      );
    }
    final calendars = _calendars;
    if (calendars == null) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: CruSpace.s24),
        child: Center(
          child: SizedBox.square(
            dimension: CruSpace.s20,
            child: CircularProgressIndicator(strokeWidth: 2, color: c.accent),
          ),
        ),
      );
    }
    if (calendars.isEmpty) {
      return Text(
        'No calendar on this phone can be written to. Add a Google or '
        'iCloud account in Settings, then try again.',
        style: CruType.text.tint(c.label2),
      );
    }

    final byAccount = <String, List<Calendar>>{};
    for (final cal in calendars) {
      final account = (cal.accountName ?? '').trim();
      byAccount.putIfAbsent(account.isEmpty ? 'On this phone' : account, () => []).add(cal);
    }

    return ListView(
      shrinkWrap: true,
      children: [
        Text(
          'Choose where your upcoming visits go.',
          style: CruType.text.tint(c.label2),
        ),
        for (final MapEntry(key: account, value: list) in byAccount.entries) ...[
          const SizedBox(height: CruSpace.s16),
          Text(account, style: CruType.caption.tint(c.label3)),
          const SizedBox(height: CruSpace.s4),
          for (final cal in list)
            InkWell(
              borderRadius: BorderRadius.circular(CruRadius.control),
              onTap: _busy ? null : () => _connect(cal),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: CruSpace.s12),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        cal.name ?? 'Calendar',
                        style: CruType.row.tint(c.label),
                      ),
                    ),
                    if (cal.id == s.calendarId)
                      CruIcon(CruIcons.check, size: 18, color: c.accent),
                  ],
                ),
              ),
            ),
        ],
      ],
    );
  }
}

class _Header extends StatelessWidget {
  const _Header({required this.connected, required this.onClose});

  final bool connected;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    return Row(
      children: [
        CruIconTile(
          icon: CruIcons.calendar,
          tone: connected ? CruTileTone.green : null,
        ),
        const SizedBox(width: CruSpace.s12),
        Expanded(
          child: Text('Calendar', style: CruType.headline.tint(c.label)),
        ),
        IconButton(
          tooltip: 'Close',
          icon: CruIcon(CruIcons.close, size: 18, color: c.label2),
          onPressed: onClose,
        ),
      ],
    );
  }
}
