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
  });

  final Patient patient;
  final HealthCheck check;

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

  Future<void> _save() async {
    setState(() => _saving = true);
    final check = widget.check, id = widget.patient.id;
    try {
      // These three belong to the red flags.
      final flags = {...check.screening.answers};
      for (final h in check.items) {
        if (h.flag != null) flags[h.flag!] = _answers[h.id]!;
      }
      if (check.items.any(
        (h) => h.flag != null && check.answer(h.id) != _answers[h.id],
      )) {
        final data = PhysioScreening.toData(
          answers: flags,
          note: check.screening.note,
        );
        await saveDentalRecord(
          ref,
          check.screening.record?.copyWith(data: data) ??
              DentalRecord.create(id, RecKind.physioScreening, data),
        );
      }
      final data = HealthCheck.toData(
        answers: _answers,
        places: _places,
        medicines: _medicines.text.trim(),
        surgeries: _surgeries.text.trim(),
        allergies: _allergies.text.trim(),
        noAllergies: _none,
        confirmedAt: DateTime.now(),
      );
      await saveDentalRecord(
        ref,
        check.record?.copyWith(data: data) ??
            DentalRecord.create(id, RecKind.physioHealth, data),
      );
      if (mounted) Navigator.of(context).pop(true);
    } catch (_) {
      if (!mounted) return;
      setState(() => _saving = false);
      recToast(context, 'Could not save. Try again.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.cru;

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
        onSkip: () => _unsettle(g),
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
      steps: [
        for (final g in HealthGroup.values) page(g),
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
