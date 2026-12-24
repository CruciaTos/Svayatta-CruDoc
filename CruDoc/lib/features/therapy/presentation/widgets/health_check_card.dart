import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:doctor_management_app/core/clinic/clinic_permission.dart';
import 'package:doctor_management_app/core/clinic/clinic_session.dart';
import 'package:doctor_management_app/features/dental/presentation/desktop/dental_ui.dart';
import 'package:doctor_management_app/features/dental/records/dental_records_repo.dart';
import 'package:doctor_management_app/features/patients/data/models/patient.dart';
import 'package:doctor_management_app/features/therapy/data/health_check.dart';
import 'package:doctor_management_app/features/therapy/domain/physio_extras_models.dart';
import 'package:doctor_management_app/features/therapy/presentation/widgets/place_picker.dart';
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

/// The patient's health in a line or two, and the way into the check. On a
/// later day it only asks whether anything has changed.
class HealthCheckCard extends ConsumerWidget {
  const HealthCheckCard({super.key, required this.patient});

  final Patient patient;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.cru;
    final h = watchHealthCheck(ref, patient);
    final canEdit = ref.watch(clinicCanProvider(ClinicPermission.clinicalEdit));
    final found = h.present;
    final at = h.confirmedAt;
    final n = DateTime.now();
    final old =
        h.started &&
        at != null &&
        at.isBefore(DateTime(n.year, n.month, n.day));

    return CruCard(
      semanticLabel: 'Health check',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              CruIconTile(
                icon: CruIcons.fileText,
                tone: found.isEmpty ? CruTileTone.neutral : CruTileTone.amber,
              ),
              const SizedBox(width: CruSpace.s12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Health check',
                      style: CruType.headline.w600.tint(c.label),
                    ),
                    const SizedBox(height: CruSpace.s2),
                    Text(
                      !h.started
                          ? 'Not done yet'
                          : [
                              'Checked ${DentalFormat.date(at!)}',
                              if (h.unasked > 0) '${h.unasked} not asked',
                            ].join(' · '),
                      style: CruType.caption.tabular.tint(
                        h.started && h.unasked > 0 ? c.amberText : c.label2,
                      ),
                    ),
                  ],
                ),
              ),
              if (canEdit)
                CruCapsuleButton(
                  label: h.started ? 'Edit' : 'Start',
                  icon: h.started ? null : CruIcons.plus,
                  onPressed: () => showHealthCheck(context, ref, patient),
                ),
            ],
          ),
          if (found.isNotEmpty ||
              h.medicines.isNotEmpty ||
              h.surgeries.isNotEmpty) ...[
            const SizedBox(height: CruSpace.s12),
            for (final t in [
              if (found.isNotEmpty)
                [for (final i in found) h.line(i)].join(', '),
              if (h.medicines.isNotEmpty) 'Medicines: ${h.medicines}',
              if (h.surgeries.isNotEmpty) 'Operations: ${h.surgeries}',
            ])
              Text(t, style: CruType.callout.tint(c.label)),
          ] else if (h.started && h.unasked == 0) ...[
            const SizedBox(height: CruSpace.s12),
            Text('Nothing to report', style: CruType.callout.tint(c.label)),
          ],
          if (old && canEdit) ...[
            const SizedBox(height: CruSpace.s12),
            Row(
              children: [
                Expanded(
                  child: Text(
                    'Anything changed since?',
                    style: CruType.callout.tint(c.label2),
                  ),
                ),
                CruCapsuleButton(
                  label: 'No change',
                  onPressed: () => saveDentalRecord(
                    ref,
                    h.record!.copyWith(
                      data: {
                        ...h.record!.data,
                        'confirmedAt': DateTime.now().toIso8601String(),
                      },
                    ),
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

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
      ) ??
      false;
}

/// Tap what the patient has; one more tap settles the rest of a section.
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

  void _settle(HealthGroup g) => setState(() {
    final undo = _settled(g);
    for (final h in _in(g)) {
      if (_answers[h.id] == FlagAnswer.present) continue;
      _answers[h.id] = undo ? FlagAnswer.notAsked : FlagAnswer.absent;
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

    Widget section(HealthGroup g) {
      final any = _in(g).any((h) => _answers[h.id] == FlagAnswer.present);
      final settled = _settled(g);
      return Padding(
        padding: const EdgeInsets.only(bottom: CruSpace.s24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    g.label,
                    style: CruType.callout.w600.tint(c.label),
                  ),
                ),
                CruCapsuleButton(
                  label: any ? 'Nothing else' : 'Nothing to report',
                  icon: settled ? CruIcons.check : null,
                  semanticLabel: settled
                      ? '${g.label}: asked. Undo'
                      : '${g.label}: ${any ? 'nothing else' : 'nothing'} '
                            'to report',
                  onPressed: () => _settle(g),
                ),
              ],
            ),
            const SizedBox(height: CruSpace.s8),
            Wrap(
              spacing: CruSpace.s8,
              runSpacing: CruSpace.s8,
              children: [
                for (final h in _in(g))
                  DentalChoiceChip(
                    label: h.label,
                    selected: _answers[h.id] == FlagAnswer.present,
                    onTap: () => _tap(h),
                  ),
              ],
            ),
            for (final h in _in(g))
              if (h.placed && _answers[h.id] == FlagAnswer.present)
                Container(
                  margin: const EdgeInsets.only(top: CruSpace.s12),
                  padding: const EdgeInsets.all(CruSpace.s12),
                  decoration: BoxDecoration(
                    border: Border.all(color: c.cardBorder),
                    borderRadius: BorderRadius.circular(CruRadius.control),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '${h.label}: where?',
                        style: CruType.callout.tint(c.label2),
                      ),
                      const SizedBox(height: CruSpace.s8),
                      PlacePicker(
                        places: _places[h.id]!,
                        onChanged: (l) => setState(() => _places[h.id] = l),
                      ),
                    ],
                  ),
                ),
          ],
        ),
      );
    }

    return PhysioFormSheet(
      title: 'Health check',
      action: _saving ? 'Saving…' : 'Save',
      onAction: _saving ? null : _save,
      children: [
        for (final g in HealthGroup.values) section(g),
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
        const SizedBox(height: CruSpace.s16),
        CruTextField(
          label: 'Medicines',
          controller: _medicines,
          optional: true,
          textCapitalization: TextCapitalization.sentences,
        ),
        const SizedBox(height: CruSpace.s16),
        CruTextField(
          label: 'Operations and injuries',
          controller: _surgeries,
          optional: true,
          textCapitalization: TextCapitalization.sentences,
        ),
      ],
    );
  }
}
