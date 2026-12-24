import 'package:flutter/material.dart' hide Dialog, showDialog;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:doctor_management_app/core/clinic/clinic_doctors_provider.dart';
import 'package:doctor_management_app/core/clinic/clinic_permission.dart';
import 'package:doctor_management_app/core/clinic/clinic_session.dart';
import 'package:doctor_management_app/core/ui/adaptive_pickers.dart';
import 'package:doctor_management_app/core/ui/pop_from_below.dart';
import 'package:doctor_management_app/features/advisor/data/advisor_providers.dart';
import 'package:doctor_management_app/features/advisor/domain/working_hours.dart';
import 'package:doctor_management_app/features/appointments/data/model/visits_model.dart';
import 'package:doctor_management_app/features/dashboard/domain/dashboard_format.dart';
import 'package:doctor_management_app/features/settings/presentation/settings_kit.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

const _dayNames = [
  'Monday',
  'Tuesday',
  'Wednesday',
  'Thursday',
  'Friday',
  'Saturday',
  'Sunday',
];

/// Edits the clinic's working hours; read-only without the settings
/// permission.
Future<void> showHoursEditor(BuildContext context) => showDialog<void>(
  context: context,
  barrierDismissible: false,
  builder: (_) => const _HoursEditor(),
);

/// The Settings card that says where the hours stand and opens the editor.
class WorkingHoursSettingsSection extends ConsumerWidget {
  const WorkingHoursSettingsSection({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final hours = ref.watch(workingHoursProvider);
    final canEdit = ref.watch(clinicCanProvider(ClinicPermission.settings));
    final week = hours?.clinic ?? const {};
    String time(int minutes) =>
        DashFormat.time(DateTime(2000, 1, 1, 0, minutes));
    String span(List<HoursSpan>? day) => day == null || day.isEmpty
        ? 'Closed'
        : day.map((s) => '${time(s.start)} – ${time(s.end)}').join('\n');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SettingsCard(
          icon: CruIcons.clock,
          tone: TileTone.safety,
          title: 'When you see patients',
          description: hours == null
              ? null
              : hours.confirmed
              ? 'Used for suggestions and visit times.'
              : 'Guessed from past bookings. Check and save them.',
          trailing: CruButton(
            label: canEdit ? 'Edit' : 'View',
            kind: CruButtonKind.inset,
            onPressed: () => showHoursEditor(context),
          ),
        ),
        if (week.values.any((d) => d.isNotEmpty)) ...[
          const SizedBox(height: CruSpace.cardGap),
          SettingsGroup(
            children: [
              for (final (i, day) in _dayNames.indexed)
                SettingsRow(title: day, value: span(week[i + 1])),
            ],
          ),
        ],
      ],
    );
  }
}

class _HoursEditor extends ConsumerStatefulWidget {
  const _HoursEditor();

  @override
  ConsumerState<_HoursEditor> createState() => _HoursEditorState();
}

class _HoursEditorState extends ConsumerState<_HoursEditor> {
  /// What was loaded; null until it has.
  WorkingHours? _base;
  WeekHours _clinic = {};
  Map<String, WeekHours> _doctors = {};
  int _parallel = 1;

  /// '' edits the clinic's hours, else one doctor's.
  String _doctor = '';
  bool _dirty = false;
  bool _busy = false;
  String? _notice;

  static WeekHours _copy(WeekHours w) => {
    for (final e in w.entries) e.key: [...e.value],
  };

  void _load(WorkingHours h) {
    _base = h;
    _clinic = _copy(h.clinic);
    _doctors = {
      for (final e in h.doctors.entries)
        if (e.key.isNotEmpty) e.key: _copy(e.value),
    };
    _parallel = h.parallel;
  }

  WeekHours get _week =>
      _doctor.isEmpty ? _clinic : _doctors[_doctor] ?? _clinic;

  void _change(VoidCallback change) => setState(() {
    change();
    _dirty = true;
    _notice = null;
  });

  Future<void> _pick(int day, int index, {required bool start}) async {
    final span = _week[day]![index];
    final at = start ? span.start : span.end;
    final picked = await pickTime(
      context,
      initialTime: TimeOfDay(hour: at ~/ 60 % 24, minute: at % 60),
      helpText: start ? 'Opens' : 'Closes',
    );
    if (picked == null || !mounted) return;
    var minutes = picked.hour * 60 + picked.minute;
    if (!start && minutes == 0) minutes = 24 * 60;
    _change(() {
      _week[day]![index] = start
          ? HoursSpan(minutes, span.end)
          : HoursSpan(span.start, minutes);
    });
  }

  String? _problem() {
    for (final week in [_clinic, ..._doctors.values]) {
      for (final e in week.entries) {
        var last = -1;
        for (final s in [...e.value]..sort((a, b) => a.start - b.start)) {
          if (s.end <= s.start) {
            return '${_dayNames[e.key - 1]}: closing must be after opening.';
          }
          if (s.start < last) {
            return '${_dayNames[e.key - 1]}: the two sittings overlap.';
          }
          last = s.end;
        }
      }
    }
    return null;
  }

  Future<void> _save(String? ownerUid) async {
    final problem = _problem();
    if (problem != null) {
      setState(() => _notice = problem);
      return;
    }
    setState(() => _busy = true);
    // The owner's visits may carry no doctor id.
    final owner = _doctors[ownerUid];
    try {
      await saveWorkingHours(
        ProviderScope.containerOf(context, listen: false),
        _base!.copyWith(
          clinic: _clinic,
          doctors: {..._doctors, '': ?owner},
          parallel: _parallel,
          confirmed: true,
        ),
      );
      if (mounted) Navigator.of(context).pop();
    } catch (e) {
      debugPrint('working hours not saved: $e');
      if (!mounted) return;
      setState(() {
        _busy = false;
        _notice = "Couldn't save the hours. Try again.";
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    final hours = ref.watch(workingHoursProvider);
    final canEdit = ref.watch(clinicCanProvider(ClinicPermission.settings));
    final doctors = ref.watch(clinicDoctorsProvider).value ?? const [];
    if (_base == null && hours != null) _load(hours);
    final ownerUid = doctors.where((d) => d.isOwner).firstOrNull?.uid;
    final own = _doctor.isNotEmpty && _doctors.containsKey(_doctor);
    final editableWeek = canEdit && (_doctor.isEmpty || own);

    return CruFormDialog(
      title: 'Working hours',
      submitLabel: canEdit ? 'Save' : 'Close',
      busy: _busy,
      dirty: _dirty,
      notice: _notice,
      onSubmit: !canEdit
          ? () => Navigator.of(context).pop()
          : () {
              if (_base != null) _save(ownerUid);
            },
      body: _base == null
          ? const Padding(
              padding: EdgeInsets.all(CruSpace.s24),
              child: Center(child: CircularProgressIndicator(strokeWidth: 2)),
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (doctors.length > 1) ...[
                  CruDropdownField<String>(
                    label: 'Hours for',
                    value: _doctor,
                    items: ['', for (final d in doctors) d.uid],
                    itemLabel: (uid) => uid.isEmpty
                        ? 'Whole clinic'
                        : doctors
                                  .where((d) => d.uid == uid)
                                  .firstOrNull
                                  ?.name ??
                              'Doctor',
                    onChanged: (v) => setState(() => _doctor = v),
                  ),
                  if (_doctor.isNotEmpty)
                    CruSwitchRow(
                      title: 'Different from the clinic',
                      value: own,
                      onChanged: canEdit
                          ? (v) => _change(() {
                              v
                                  ? _doctors[_doctor] = _copy(_clinic)
                                  : _doctors.remove(_doctor);
                            })
                          : null,
                    ),
                  const SizedBox(height: CruSpace.s8),
                ],
                for (var day = 1; day <= 7; day++) ..._day(day, editableWeek),
                const SizedBox(height: CruSpace.s12),
                CruFieldFrame(
                  label: 'Patients at a time',
                  child: IgnorePointer(
                    ignoring: !canEdit,
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: CruSegmentedControl<int>(
                        semanticLabel: 'Patients at a time',
                        segments: [
                          for (var n = 1; n <= kMaxOverlappingVisits; n++)
                            CruSegment(n, '$n'),
                        ],
                        selected: _parallel,
                        onChanged: (v) => _change(() => _parallel = v),
                      ),
                    ),
                  ),
                ),
                if (!canEdit) ...[
                  const SizedBox(height: CruSpace.s12),
                  Text(
                    'Only people who manage clinic settings can change these.',
                    style: CruType.caption.tint(c.label2),
                  ),
                ],
              ],
            ),
    );
  }

  List<Widget> _day(int day, bool editable) {
    final c = context.cru;
    final spans = _week[day] ?? const <HoursSpan>[];
    Widget time(int minutes, String label, VoidCallback onTap) => CruPressable(
      onTap: editable ? onTap : null,
      semanticLabel: '${_dayNames[day - 1]} $label',
      builder: (context, hovered) => Container(
        height: CruSize.control,
        padding: const EdgeInsets.symmetric(horizontal: CruSpace.s12),
        decoration: ShapeDecoration(
          color: hovered ? cruHoverShade(c.inset, c) : c.inset,
          shape: cruShape(CruRadius.control),
        ),
        child: Center(
          widthFactor: 1,
          child: Text(
            DashFormat.time(DateTime(2000, 1, 1, 0, minutes)),
            style: CruType.text.tabular.tint(c.label),
          ),
        ),
      ),
    );
    return [
      CruSwitchRow(
        title: _dayNames[day - 1],
        value: spans.isNotEmpty,
        onChanged: editable
            ? (v) => _change(() {
                _week[day] = v ? [const HoursSpan(10 * 60, 19 * 60)] : [];
              })
            : null,
      ),
      for (var i = 0; i < spans.length; i++)
        Padding(
          padding: const EdgeInsets.only(bottom: CruSpace.s8),
          child: Wrap(
            spacing: CruSpace.s8,
            runSpacing: CruSpace.s8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              time(spans[i].start, 'opens', () => _pick(day, i, start: true)),
              Text('to', style: CruType.subhead.tint(c.label2)),
              time(spans[i].end, 'closes', () => _pick(day, i, start: false)),
              if (editable && i == 1)
                CruCapsuleButton(
                  label: 'Remove',
                  onPressed: () => _change(() => _week[day]!.removeAt(1)),
                ),
              if (editable && spans.length == 1 && spans[0].end < 23 * 60)
                CruCapsuleButton(
                  label: 'Add sitting',
                  onPressed: () => _change(() {
                    final from = spans[0].end + 60;
                    _week[day] = [
                      spans[0],
                      HoursSpan(from, (from + 3 * 60).clamp(0, 24 * 60)),
                    ];
                  }),
                ),
            ],
          ),
        ),
    ];
  }
}
