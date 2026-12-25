import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:doctor_management_app/features/dental/records/dental_records_repo.dart';
import 'package:doctor_management_app/features/patients/data/models/patient.dart';
import 'package:doctor_management_app/features/therapy/data/health_check.dart';
import 'package:doctor_management_app/features/therapy/domain/physio_extras_models.dart';
import 'package:doctor_management_app/features/therapy/presentation/widgets/place_picker.dart';
import 'package:doctor_management_app/features/therapy/presentation/widgets/physio_form.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

/// What is known about [patient]'s health.
HealthCheck watchHealthCheck(WidgetRef ref, Patient patient) {
  List<DentalRecord> of(String kind) =>
      ref
          .watch(patientRecordsProvider((patientId: patient.id, kind: kind)))
          .value ??
      const [];
  return HealthCheck.of(
    patient,
    health: of(RecKind.physioHealth),
    screening: of(RecKind.physioScreening),
  );
}

/// The same, once, waiting until it is loaded.
Future<HealthCheck> readHealthCheck(WidgetRef ref, Patient patient) async {
  Future<List<DentalRecord>> of(String kind) => ref.read(
    patientRecordsProvider((patientId: patient.id, kind: kind)).future,
  );
  return HealthCheck.of(
    patient,
    health: await of(RecKind.physioHealth),
    screening: await of(RecKind.physioScreening),
  );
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
  Patient patient,
) async {
  final h = await readHealthCheck(ref, patient);
  if (!context.mounted) return false;
  return await showPhysioForm<bool>(
        context,
        HealthCheckForm(patient: patient, check: h),
        tone: PhysioTone.health,
      ) ??
      false;
}

/// One part of the body a page: tap what the patient has, or none of it.
class HealthCheckForm extends ConsumerStatefulWidget {
  const HealthCheckForm({
    super.key,
    required this.patient,
    required this.check,
    this.groups = HealthGroup.values,
  });

  final Patient patient;
  final HealthCheck check;

  /// The parts to go through; the rest were asked before.
  final List<HealthGroup> groups;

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
    text: widget.check.record?.str('allergies') ?? '',
  );
  late bool _none = widget.check.record?.data['noAllergies'] == true;
  bool _saving = false;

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

  Map<String, dynamic> _data(DateTime confirmedAt) => HealthCheck.toData(
    answers: _answers,
    places: _places,
    medicines: _medicines.text.trim(),
    surgeries: _surgeries.text.trim(),
    allergies: _allergies.text.trim(),
    noAllergies: _none,
    confirmedAt: confirmedAt,
  );

  Future<void> _write(DateTime confirmedAt) async {
    final check = widget.check, id = widget.patient.id;
    final save = recordSaver(ref);
    // These three belong to the red flags.
    final flags = {
      ..._savedFlags,
      for (final h in check.items) ?h.flag: _answers[h.id]!,
    };
    final health = _data(confirmedAt), now = _now;
    final r = _record =
        _record?.copyWith(data: health) ??
        DentalRecord.create(id, RecKind.physioHealth, health);
    if (flags.entries.any(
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

  Future<void> _later() async {
    setState(() => _saving = true);
    try {
      await _keep();
      if (mounted) physioFormDone(context, true);
    } catch (_) {
      if (!mounted) return;
      setState(() => _saving = false);
      recToast(context, 'Could not save. Try again.');
    }
  }

  Future<void> _save() async {
    // In a talk every page can be passed; nothing is written for that.
    if (!_any && _record == null) return physioFormDone(context, false);
    setState(() => _saving = true);
    try {
      await _write(DateTime.now());
      if (mounted) physioFormDone(context, true);
    } catch (_) {
      if (!mounted) return;
      setState(() => _saving = false);
      recToast(context, 'Could not save. Try again.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    final talk = PhysioTalkScope.maybeOf(context) != null;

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
        skip: settled ? 'Not asked after all' : 'Skip for now',
        // In a talk one tap puts off the whole check, not page by page.
        onSkip: talk && !settled ? null : () => _unsettle(g),
        children: physioRows([
          for (final h in _in(g))
            Column(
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
                              Text(
                                'Where?',
                                style: CruType.text.tint(c.label2),
                              ),
                              const SizedBox(height: CruSpace.s8),
                              PlacePicker(
                                places: _places[h.id]!,
                                onChanged: (l) =>
                                    setState(() => _places[h.id] = l),
                              ),
                            ],
                          ),
                        )
                      : const SizedBox(width: double.infinity),
                ),
              ],
            ),
        ]),
      );
    }

    return PhysioSteps(
      saving: _saving,
      saveEarly: widget.check.started,
      onSave: _save,
      onLater: _later,
      steps: [
        for (final g in HealthGroup.values)
          if (widget.groups.contains(g)) page(g),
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
