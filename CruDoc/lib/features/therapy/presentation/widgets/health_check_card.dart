import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:doctor_management_app/core/services/feature_switches.dart';
import 'package:doctor_management_app/features/dental/presentation/desktop/dental_ui.dart';
import 'package:doctor_management_app/features/dental/records/dental_records_repo.dart';
import 'package:doctor_management_app/features/patients/data/models/patient.dart';
import 'package:doctor_management_app/features/therapy/data/body_places.dart';
import 'package:doctor_management_app/features/therapy/data/health_check.dart';
import 'package:doctor_management_app/features/therapy/data/home_report_sync.dart';
import 'package:doctor_management_app/features/therapy/domain/physio_extras_models.dart';
import 'package:doctor_management_app/features/therapy/presentation/send_health_dialog.dart';
import 'package:doctor_management_app/features/therapy/presentation/widgets/place_picker.dart';
import 'package:doctor_management_app/features/therapy/presentation/widgets/physio_form.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

/// What is known about [patient]'s health, for a physio or a [dentist].
HealthCheck watchHealthCheck(
  WidgetRef ref,
  Patient patient, {
  bool dentist = false,
}) => HealthCheck.of(
  patient,
  (kind) =>
      ref
          .watch(patientRecordsProvider((patientId: patient.id, kind: kind)))
          .value ??
      const [],
  dentist: dentist,
);

/// The same, once, waiting until it is loaded.
Future<HealthCheck> readHealthCheck(
  WidgetRef ref,
  Patient patient, {
  bool dentist = false,
}) async {
  final all = {
    for (final kind in HealthCheck.kinds)
      kind: ref.read(
        patientRecordsProvider((patientId: patient.id, kind: kind)).future,
      ),
  };
  final read = {for (final e in all.entries) e.key: await e.value};
  return HealthCheck.of(patient, (kind) => read[kind]!, dentist: dentist);
}

/// Nothing has changed since the last check: only its date moves on.
Future<void> confirmHealthCheck(WidgetRef ref, HealthCheck h) =>
    saveDentalRecord(
      ref,
      h.record!.copyWith(
        data: {
          ...h.record!.data,
          'confirmedAt': DateTime.now().toIso8601String(),
        },
      ),
    );

/// Opens the check. True when it was saved.
Future<bool> showHealthCheck(
  BuildContext context,
  WidgetRef ref,
  Patient patient, {
  bool dentist = false,
}) async {
  var h = await readHealthCheck(ref, patient, dentist: dentist);
  if (h.form?.waiting ?? false) {
    // Sent to the patient: they may have filled it in a minute ago.
    try {
      await ref
          .read(homeReportSyncProvider)
          .pull(patientId: patient.id)
          .timeout(const Duration(seconds: 4));
      if (!context.mounted) return false;
      final key = (patientId: patient.id, kind: RecKind.healthForm);
      ref.invalidate(patientRecordsProvider(key));
      if (!context.mounted) return false;
      h = await readHealthCheck(ref, patient, dentist: dentist);
    } catch (_) {
      // Offline: asked here instead.
    }
  }
  if (!context.mounted) return false;
  return await showPhysioForm<bool>(
        context,
        HealthCheckForm(patient: patient, check: h),
        tone: PhysioTone.body,
      ) ??
      false;
}

/// "extraction", but "TENS".
String _midSentence(String s) =>
    s.length > 1 && s[1] != s[1].toLowerCase() ? s : lowerFirst(s);

/// Asks only the questions [ids], those [about] needs ("TENS"). True when
/// they were answered; closing it leaves them not asked.
Future<bool> askHealthFor(
  BuildContext context,
  WidgetRef ref,
  Patient patient, {
  required String about,
  required Set<String> ids,
  bool dentist = false,
}) async {
  final h = await readHealthCheck(ref, patient, dentist: dentist);
  if (!context.mounted) return false;
  return await showPhysioForm<bool>(
        context,
        HealthCheckForm(patient: patient, check: h, only: ids, about: about),
        tone: PhysioTone.body,
      ) ??
      false;
}

/// "Any health problems?" first. "No" is all it takes; "Yes" goes through one
/// part of the body a page: tap what the patient has, or none of it. With
/// [only], one page with the questions a treatment needs.
class HealthCheckForm extends ConsumerStatefulWidget {
  const HealthCheckForm({
    super.key,
    required this.patient,
    required this.check,
    this.only,
    this.about = '',
  });

  final Patient patient;
  final HealthCheck check;

  /// Just these questions, for [about].
  final Set<String>? only;
  final String about;

  @override
  ConsumerState<HealthCheckForm> createState() => _HealthCheckFormState();
}

class _HealthCheckFormState extends ConsumerState<HealthCheckForm> {
  late final _answers = {
    for (final h in widget.check.items) h.id: widget.check.answer(h.id),
  };
  late final _places = {
    for (final h in widget.check.items)
      if (h.placed) h.id: widget.check.placesOf(h.id),
  };
  late final _medicines = TextEditingController(text: widget.check.medicines);
  late final _surgeries = TextEditingController(text: widget.check.surgeries);
  late final _allergies = TextEditingController(
    text: switch (widget.check.record?.str('allergies') ?? '') {
      '' when widget.check.toReview => widget.check.form!.allergies,
      final own => own,
    },
  );
  late bool _none = widget.check.record?.data['noAllergies'] == true;
  bool _saving = false;

  /// The page before the list: any problems at all, or what the patient sent.
  /// A check from before there was one goes straight to its list.
  late bool _start =
      widget.check.toReview ||
      widget.check.problems == 'no' ||
      !widget.check.started;
  bool _said = false;
  late String _problems = widget.check.problems;
  late String _reviewed = widget.check.record?.str('reviewed') ?? '';

  /// What was saved last: a second save changes these, never adds another.
  late DentalRecord? _record = widget.check.record;
  late DentalRecord? _flagRecord = widget.check.screening.record;
  late Map<String, FlagAnswer> _savedFlags = widget.check.screening.answers;
  late String _saved = _now;

  /// The answers as they stand, to tell whether anything was changed. The
  /// red flags are saved apart from the rest, so they are added.
  String get _now => jsonEncode([
    _data(DateTime(2000)),
    for (final h in widget.check.items)
      if (h.flag != null) _answers[h.id]!.name,
  ]);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _saved;
    PhysioTalkScope.maybeOf(context)?.keep = _keep;
  }

  /// Halfway: what was answered is kept, but the check was not gone through,
  /// so the day it was last confirmed stays.
  Future<void> _keep() async {
    if (_now != _saved) {
      await _write(widget.check.confirmedAt ?? DateTime.now());
    }
  }

  /// Something was asked, or written down.
  bool get _any =>
      _problems.isNotEmpty ||
      _answers.values.any((a) => a != FlagAnswer.notAsked) ||
      _none ||
      [_medicines, _surgeries, _allergies].any((t) => t.text.trim().isNotEmpty);

  @override
  void dispose() {
    _medicines.dispose();
    _surgeries.dispose();
    _allergies.dispose();
    super.dispose();
  }

  Iterable<HealthItem> _in(HealthGroup g) =>
      widget.check.items.where((h) => h.group == g);

  bool _settled(HealthGroup g) =>
      _in(g).every((h) => _answers[h.id] != FlagAnswer.notAsked);

  void _tap(HealthItem h) => setState(() {
    final settled = _settled(h.group);
    _answers[h.id] = _answers[h.id] != FlagAnswer.present
        ? FlagAnswer.present
        // The rest of the section was answered, so this one is a "no".
        : settled
        ? FlagAnswer.absent
        : FlagAnswer.notAsked;
  });

  /// Everything left on this page was asked and is a no.
  void _settle(HealthGroup g) => setState(() {
    for (final h in _in(g)) {
      if (_answers[h.id] != FlagAnswer.present) {
        _answers[h.id] = FlagAnswer.absent;
      }
    }
  });

  void _unsettle(HealthGroup g) => setState(() {
    for (final h in _in(g)) {
      if (_answers[h.id] == FlagAnswer.absent) {
        _answers[h.id] = FlagAnswer.notAsked;
      }
    }
  });

  Map<String, dynamic> _data(DateTime confirmedAt) {
    final data = _asked(confirmedAt);
    // An answer to a question no longer asked stays on record.
    final old = widget.check.record?.data['answers'];
    if (old is Map) data['answers'] = {...old, ...data['answers'] as Map};
    return data;
  }

  Map<String, dynamic> _asked(DateTime confirmedAt) => HealthCheck.toData(
    answers: _answers,
    places: _places,
    medicines: _medicines.text.trim(),
    surgeries: _surgeries.text.trim(),
    allergies: _allergies.text.trim(),
    noAllergies: _none,
    confirmedAt: confirmedAt,
    problems: _problems,
    reviewed: _reviewed,
    all: widget.check.dentist,
  );

  Future<void> _write(DateTime confirmedAt) async {
    final check = widget.check, id = widget.patient.id;
    final save = recordSaver(ref);
    // These three belong to the red flags.
    final flags = {
      ..._savedFlags,
      for (final h in check.items) ?h.flag: _answers[h.id]!,
    };
    final kind = check.dentist ? RecKind.dentalHealth : RecKind.physioHealth;
    final health = _data(confirmedAt), now = _now;
    final r = _record =
        _record?.copyWith(data: health) ??
        DentalRecord.create(id, kind, health);
    if (!check.dentist &&
        flags.entries.any(
          (f) => f.value != (_savedFlags[f.key] ?? FlagAnswer.notAsked),
        )) {
      final data = PhysioScreening.toData(
        answers: flags,
        note: check.screening.note,
      );
      final f = _flagRecord =
          _flagRecord?.copyWith(data: data) ??
          DentalRecord.create(id, RecKind.physioScreening, data);
      await save(f);
      _savedFlags = flags;
    }
    await save(r);
    _saved = now;
  }

  Future<void> _finish(Future<void> Function() write) async {
    setState(() => _saving = true);
    try {
      await write();
      if (mounted) physioFormDone(context, true);
    } catch (_) {
      if (!mounted) return;
      setState(() => _saving = false);
      recToast(context, 'Could not save. Try again.');
    }
  }

  Future<void> _later() => _finish(_keep);

  Future<void> _save() async {
    // In a talk every page can be passed; nothing is written for that.
    if (!_any && _record == null || _start && !_said) {
      return physioFormDone(context, false);
    }
    await _finish(() => _write(DateTime.now()));
  }

  /// "No" on the first page. What is already known stays, and a treatment
  /// that needs a question still asks it.
  void _noProblems() {
    _problems = 'no';
    _said = true;
  }

  /// What the patient sent is right: what they left blank is now a "no".
  void _looksRight() {
    for (final e in widget.check.form!.answers.entries) {
      if (_answers[e.key] == FlagAnswer.notAsked) _answers[e.key] = e.value;
    }
    _problems = _answers.containsValue(FlagAnswer.present) ? 'yes' : 'no';
    _reviewed = widget.check.form!.record.str('at');
    _said = true;
  }

  /// On to the list, with what the patient sent filled in.
  void _toList() => setState(() {
    if (widget.check.toReview) _looksRight();
    _problems = 'yes';
    _start = false;
  });

  Widget _row(HealthItem h) {
    final c = context.cru;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        PhysioCheckRow(
          label: h.label,
          selected: _answers[h.id] == FlagAnswer.present,
          onTap: () => _tap(h),
        ),
        AnimatedSize(
          duration: CruMotion.of(context),
          curve: CruMotion.curve,
          alignment: Alignment.topCenter,
          child: h.placed && _answers[h.id] == FlagAnswer.present
              ? Padding(
                  padding: const EdgeInsets.only(
                    top: CruSpace.s4,
                    bottom: CruSpace.s16,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Where?', style: CruType.text.tint(c.label2)),
                      const SizedBox(height: CruSpace.s8),
                      PlacePicker(
                        places: _places[h.id]!,
                        onChanged: (l) => setState(() => _places[h.id] = l),
                      ),
                    ],
                  ),
                )
              : const SizedBox(width: double.infinity),
        ),
      ],
    );
  }

  /// Only what one treatment needs.
  Widget _short(Set<String> only) {
    final items = [
      for (final h in widget.check.items)
        if (only.contains(h.id)) h,
    ];
    final any = items.any((h) => _answers[h.id] == FlagAnswer.present);
    return PhysioFormSheet(
      title: 'Before ${_midSentence(widget.about)}',
      line: 'Tap what they have',
      action: _saving
          ? 'Saving…'
          : any
          ? 'Nothing else'
          : 'None of these',
      onAction: _saving
          ? null
          : () {
              for (final h in items) {
                if (_answers[h.id] != FlagAnswer.present) {
                  _answers[h.id] = FlagAnswer.absent;
                }
              }
              // The rest of the check is still to be asked.
              if (!widget.check.started) _problems = HealthCheck.part;
              _finish(() => _write(widget.check.confirmedAt ?? DateTime.now()));
            },
      children: physioRows([for (final h in items) _row(h)]),
    );
  }

  /// The page before the list.
  PhysioStep _first() {
    final check = widget.check, form = check.form;
    if (check.toReview) {
      final ticked = [
        for (final h in check.items)
          if (form!.answers[h.id] == FlagAnswer.present) h.label,
        if (form!.medicines.isNotEmpty) 'Medicines: ${form.medicines}',
        if (form.allergies.isNotEmpty) 'Allergies: ${form.allergies}',
      ];
      return PhysioStep(
        title: '${widget.patient.firstName} filled this in',
        line: DentalFormat.date(form.at!),
        next: 'Looks right',
        save: 'Looks right',
        onNext: _looksRight,
        skip: 'Skip for now',
        onSkip: () {},
        children: physioRows([
          for (final t in ticked.isEmpty ? const ['Nothing ticked'] : ticked)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: CruSpace.s16),
              child: Text(t, style: CruType.row.tint(context.cru.label)),
            ),
          PhysioLinkRow(label: 'Change something', onTap: _toList),
        ]),
      );
    }
    return PhysioStep(
      title: 'Any health problems?',
      line: check.dentist
          ? 'Heart, diabetes, blood thinners, pregnancy'
          : 'Heart, diabetes, an implant, an operation',
      next: 'No problems',
      save: 'No problems',
      onNext: _noProblems,
      skip: 'Skip for now',
      onSkip: () {},
      children: physioRows([
        PhysioLinkRow(label: 'Yes, go through the list', onTap: _toList),
        if (ref.watch(featureOnProvider(FeatureSwitch.homeReports)))
          PhysioLinkRow(
            label: 'Send it to the patient',
            line: (form?.waiting ?? false)
                ? 'Sent ${DentalFormat.date(form!.askedAt!)}, not back yet'
                : 'They fill it in on their phone',
            onTap: () => showSendHealth(context, widget.patient, check),
          ),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (widget.only case final only?) return _short(only);
    if (_start) {
      return PhysioSteps(
        key: const ValueKey('start'),
        saving: _saving,
        onSave: _save,
        steps: [_first()],
      );
    }

    PhysioStep page(HealthGroup g) {
      final any = _in(g).any((h) => _answers[h.id] == FlagAnswer.present);
      final settled = _settled(g);
      return PhysioStep(
        title: g.label,
        next: settled
            ? 'Next'
            : any
            ? 'Nothing else'
            : 'None of these',
        onNext: () => _settle(g),
        // Also takes back a "none of these" tapped by mistake.
        skip: 'Not asked after all',
        // Otherwise one tap leaves the rest: a treatment asks what it needs.
        onSkip: settled ? () => _unsettle(g) : null,
        children: physioRows([for (final h in _in(g)) _row(h)]),
      );
    }

    return PhysioSteps(
      key: const ValueKey('list'),
      saving: _saving,
      saveEarly: true,
      onSave: _save,
      onLater: _later,
      steps: [
        for (final g in HealthGroup.values)
          if (_in(g).isNotEmpty) page(g),
        // A dentist keeps these on the medical history form.
        if (!widget.check.dentist)
          PhysioStep(
            title: 'Last few things',
            children: [
              CruTextField(
                label: 'Allergies',
                controller: _allergies,
                textCapitalization: TextCapitalization.sentences,
                onChanged: (_) => setState(() => _none = false),
                trailing: CruCapsuleButton(
                  label: 'None',
                  icon: _none ? CruIcons.check : null,
                  onPressed: () => setState(() {
                    _none = !_none;
                    if (_none) _allergies.clear();
                  }),
                ),
              ),
              const SizedBox(height: CruSpace.s20),
              CruTextField(
                label: 'Medicines',
                controller: _medicines,
                optional: true,
                textCapitalization: TextCapitalization.sentences,
              ),
              const SizedBox(height: CruSpace.s20),
              CruTextField(
                label: 'Operations and injuries',
                controller: _surgeries,
                optional: true,
                textCapitalization: TextCapitalization.sentences,
              ),
            ],
          ),
      ],
    );
  }
}
