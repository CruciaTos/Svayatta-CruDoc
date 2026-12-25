import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart' hide Dialog, showDialog;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import 'package:doctor_management_app/core/clinic/clinic_doctors_provider.dart';
import 'package:doctor_management_app/core/layout/device_layout.dart';
import 'package:doctor_management_app/core/ui/adaptive_pickers.dart';
import 'package:doctor_management_app/core/ui/cru_route.dart';
import 'package:doctor_management_app/core/ui/pop_from_below.dart';
import 'package:doctor_management_app/features/advisor/data/advisor_providers.dart';
import 'package:doctor_management_app/features/advisor/domain/advisor_engine.dart';
import 'package:doctor_management_app/features/advisor/domain/advisor_models.dart';
import 'package:doctor_management_app/features/advisor/domain/working_hours.dart';
import 'package:doctor_management_app/features/advisor/presentation/advice_sheet.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

enum _Kind { early, late, leave }

/// Records that a doctor will not be there and offers new times for what
/// is booked then. A dialog on the PC, a bottom sheet on the phone.
Future<void> showAwaySheet(BuildContext context) async {
  final c = context.cru;
  final root = Navigator.of(context, rootNavigator: true).context;
  final Advice? advice;
  if (usesDesktopLayout(context)) {
    advice = await showDialog<Advice>(
      context: context,
      builder: (_) => Dialog(
        backgroundColor: c.surface,
        surfaceTintColor: c.surface.withValues(alpha: 0),
        shape: cruShape(CruRadius.card, side: BorderSide(color: c.cardBorder)),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: CruSize.formDialog),
          child: const _AwayBody(),
        ),
      ),
    );
  } else {
    advice = await showCruSheet<Advice>(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: c.surface,
      shape: const RoundedSuperellipseBorder(
        borderRadius: BorderRadius.vertical(
          top: Radius.circular(CruRadius.card),
        ),
      ),
      builder: (_) => const SafeArea(top: false, child: _AwayBody()),
    );
  }
  if (advice != null && root.mounted) {
    await showAdviceSheet(root, advice, dismissible: false);
  }
}

/// Now, rounded up to the next quarter hour.
DateTime _nextQuarter(DateTime now) => DateTime(
  now.year,
  now.month,
  now.day,
  now.hour,
  (now.minute + 14) ~/ 15 * 15,
);

class _AwayBody extends ConsumerStatefulWidget {
  const _AwayBody();

  @override
  ConsumerState<_AwayBody> createState() => _AwayBodyState();
}

class _AwayBodyState extends ConsumerState<_AwayBody> {
  /// Null until picked: me.
  String? _doctorUid;
  _Kind _kind = _Kind.early;
  late TimeOfDay _time = TimeOfDay.fromDateTime(_nextQuarter(DateTime.now()));
  late DateTime _first = DateUtils.dateOnly(DateTime.now());
  late DateTime _last = _first;
  bool _busy = false;
  String? _error;

  /// The stretch as it will be saved.
  ({DateTime from, DateTime to}) _span() {
    final today = DateUtils.dateOnly(DateTime.now());
    final at = DateTime(
      today.year,
      today.month,
      today.day,
      _time.hour,
      _time.minute,
    );
    final tomorrow = DateTime(today.year, today.month, today.day + 1);
    return switch (_kind) {
      _Kind.early => (from: at, to: tomorrow),
      _Kind.late => (from: today, to: at),
      _Kind.leave => (
        from: _first,
        to: DateTime(_last.year, _last.month, _last.day + 1),
      ),
    };
  }

  /// What would move. Visits already behind us are left alone.
  LeavePlan? _plan(AdvisorSnapshot? snapshot, String doctor) {
    if (snapshot == null) return null;
    final (:from, :to) = _span();
    final now = DateTime.now();
    final start = from.isAfter(now) ? from : now;
    if (!to.isAfter(start)) return null;
    return planLeave(snapshot, doctorUid: doctor, from: start, to: to);
  }

  Future<void> _pickTime() async {
    final picked = await pickTime(context, initialTime: _time);
    if (picked != null && mounted) setState(() => _time = picked);
  }

  Future<void> _pickDates() async {
    final today = DateUtils.dateOnly(DateTime.now());
    final picked = await showDateRangePicker(
      context: context,
      initialDateRange: DateTimeRange(start: _first, end: _last),
      firstDate: today,
      lastDate: DateTime(today.year + 1, today.month, today.day),
      helpText: 'On leave',
    );
    if (picked == null || !mounted) return;
    setState(() {
      _first = DateUtils.dateOnly(picked.start);
      _last = DateUtils.dateOnly(picked.end);
    });
  }

  Future<void> _save(List<Away> away) async {
    final hours = ref.read(workingHoursProvider);
    if (hours == null) return;
    final now = DateTime.now();
    await saveWorkingHours(
      ProviderScope.containerOf(context, listen: false),
      hours.copyWith(
        away: [
          for (final a in away)
            if (a.to.isAfter(now)) a,
        ],
      ),
    );
  }

  Future<void> _confirm(String doctor) async {
    final hours = ref.read(workingHoursProvider);
    final snapshot = ref.read(advisorSnapshotProvider);
    if (hours == null || snapshot == null) return;
    final (:from, :to) = _span();
    // Before saving, so the plan is worked out against today's hours.
    final plan = _plan(snapshot, doctor);
    if (plan == null) {
      setState(() => _error = 'Pick a time later than now.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    final navigator = Navigator.of(context);
    try {
      await _save([...hours.away, Away(doctor, from, to)]);
    } catch (e) {
      debugPrint('away not saved: $e');
      if (mounted) {
        setState(() {
          _busy = false;
          _error = "Couldn't save. Try again.";
        });
      }
      return;
    }
    if (!mounted) return;
    final rows = [...plan.moves, ...plan.unplaced];
    navigator.pop(
      rows.isEmpty
          ? null
          : Advice(
              id: 'leave:$doctor,${from.millisecondsSinceEpoch}',
              kind: AdviceKind.congestion,
              urgency: AdviceUrgency.now,
              title: 'Visits to move',
              reason: _summary(plan),
              rows: rows,
            ),
    );
  }

  Future<void> _remove(Away entry) async {
    final hours = ref.read(workingHoursProvider);
    if (hours == null) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await _save([
        for (final a in hours.away)
          if (a != entry) a,
      ]);
    } catch (e) {
      debugPrint('away not removed: $e');
      if (mounted) setState(() => _error = "Couldn't remove it. Try again.");
    }
    if (mounted) setState(() => _busy = false);
  }

  static String _summary(LeavePlan plan) {
    final moved = plan.moves.length;
    final left = plan.unplaced.length;
    if (moved + left == 0) return 'No visits are affected.';
    return '$moved to move, $left not placed.';
  }

  static String _when(Away a) {
    final day = DateFormat('d MMM');
    final time = DateFormat('h:mm a');
    bool midnight(DateTime t) => t == DateUtils.dateOnly(t);
    if (midnight(a.from) && midnight(a.to)) {
      final last = DateTime(a.to.year, a.to.month, a.to.day - 1);
      return DateUtils.isSameDay(a.from, last)
          ? day.format(a.from)
          : '${day.format(a.from)} to ${day.format(last)}';
    }
    if (midnight(a.from)) {
      return '${day.format(a.from)}, until ${time.format(a.to)}';
    }
    return '${day.format(a.from)}, from ${time.format(a.from)}';
  }

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    final doctors = ref.watch(clinicDoctorsProvider).value ?? const [];
    final snapshot = ref.watch(advisorSnapshotProvider);
    final hours = ref.watch(workingHoursProvider);

    String? me;
    try {
      me = FirebaseAuth.instance.currentUser?.uid;
    } catch (_) {}
    final picked =
        _doctorUid ??
        (doctors.any((d) => d.uid == me) ? me : doctors.firstOrNull?.uid) ??
        me ??
        '';
    final doctor = advisorDoctorUid(picked);
    String name(String uid) =>
        doctors
            .where((d) => advisorDoctorUid(d.uid) == uid)
            .firstOrNull
            ?.name ??
        'Doctor';

    final now = DateTime.now();
    final away = [
      for (final a in hours?.away ?? const <Away>[])
        if (a.to.isAfter(now)) a,
    ]..sort((a, b) => a.from.compareTo(b.from));
    final plan = _plan(snapshot, doctor);
    final date = DateFormat('d MMM');

    return Padding(
      padding: const EdgeInsets.all(CruSpace.s20),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('Change of plans', style: CruType.title2.tint(c.label)),
            const SizedBox(height: CruSpace.s16),
            if (doctors.length > 1) ...[
              CruDropdownField<String>(
                label: 'Doctor',
                icon: CruIcons.user,
                value: picked,
                items: [for (final d in doctors) d.uid],
                itemLabel: (uid) => name(advisorDoctorUid(uid)),
                onChanged: (v) => setState(() => _doctorUid = v),
              ),
              const SizedBox(height: CruSpace.s16),
            ],
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: CruSegmentedControl<_Kind>(
                semanticLabel: 'Kind of absence',
                segments: const [
                  CruSegment(_Kind.early, 'Leaving early'),
                  CruSegment(_Kind.late, 'Coming late'),
                  CruSegment(_Kind.leave, 'On leave'),
                ],
                selected: _kind,
                onChanged: (v) => setState(() {
                  _kind = v;
                  _error = null;
                }),
              ),
            ),
            const SizedBox(height: CruSpace.s16),
            if (_kind == _Kind.leave)
              CruPickerField(
                label: 'Dates',
                icon: CruIcons.calendar,
                value: _first == _last
                    ? date.format(_first)
                    : '${date.format(_first)} to ${date.format(_last)}',
                placeholder: 'Pick dates',
                onTap: _pickDates,
              )
            else
              CruPickerField(
                label: _kind == _Kind.early
                    ? 'Leaving today at'
                    : 'Coming today at',
                icon: CruIcons.clock,
                value: _time.format(context),
                placeholder: 'Pick a time',
                onTap: _pickTime,
              ),
            const SizedBox(height: CruSpace.s12),
            if (plan != null)
              Text(_summary(plan), style: CruType.text.tabular.tint(c.label2)),
            if (_error != null) ...[
              const SizedBox(height: CruSpace.s8),
              Text(_error!, style: CruType.subhead.tint(c.amberText)),
            ],
            const SizedBox(height: CruSpace.s16),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                CruButton(
                  label: 'Cancel',
                  kind: CruButtonKind.secondary,
                  onPressed: _busy ? null : () => Navigator.of(context).pop(),
                ),
                const SizedBox(width: CruSpace.s10),
                CruButton(
                  label: _busy ? 'Saving…' : 'Confirm',
                  onPressed: _busy || snapshot == null
                      ? null
                      : () => _confirm(doctor),
                ),
              ],
            ),
            if (away.isNotEmpty) ...[
              const SizedBox(height: CruSpace.s16),
              const CruSeparator(),
              for (final a in away)
                Padding(
                  padding: const EdgeInsets.only(top: CruSpace.s12),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          doctors.length > 1
                              ? '${name(a.doctorUid)} · ${_when(a)}'
                              : _when(a),
                          style: CruType.text.tabular.tint(c.label),
                        ),
                      ),
                      const SizedBox(width: CruSpace.s12),
                      CruCapsuleButton(
                        label: 'Remove',
                        onPressed: _busy ? null : () => _remove(a),
                      ),
                    ],
                  ),
                ),
            ],
          ],
        ),
      ),
    );
  }
}
