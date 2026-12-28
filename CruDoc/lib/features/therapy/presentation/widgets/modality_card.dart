import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:doctor_management_app/features/therapy/data/health_check.dart';
import 'package:doctor_management_app/core/ui/cru_route.dart';
import 'package:doctor_management_app/features/dental/presentation/desktop/dental_ui.dart';
import 'package:doctor_management_app/features/dental/records/dental_records_repo.dart';
import 'package:doctor_management_app/features/patients/data/models/patient.dart';
import 'package:doctor_management_app/features/therapy/data/modality_catalog.dart';
import 'package:doctor_management_app/features/therapy/data/session_machines.dart';
import 'package:doctor_management_app/features/therapy/data/treatment_safety.dart';
import 'package:doctor_management_app/features/therapy/domain/modality_models.dart';
import 'package:doctor_management_app/features/therapy/presentation/treatment_demo_screen.dart';
import 'package:doctor_management_app/features/therapy/presentation/widgets/health_check_card.dart';
import 'package:doctor_management_app/features/therapy/presentation/widgets/treatment_safety_view.dart';
import 'package:doctor_management_app/features/therapy/presentation/widgets/physio_form.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

/// Patient Details card: the electrotherapy and thermal treatments given,
/// grouped by the session they were given in.
///
/// Settings are shown, not hidden behind a tap. The whole reason this log
/// exists is that "had ultrasound" is not a record of treatment, so the card
/// would be pointless if it only said that.
class ModalityCard extends ConsumerWidget {
  const ModalityCard({super.key, required this.patient});

  final Patient patient;

  /// Sessions shown before the card stops growing. The rest are reached
  /// through the day rows above, which already carry the recent history.
  static const _maxDays = 3;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.cru;
    final recs = ref.watch(
      patientRecordsProvider((
        patientId: patient.id,
        kind: RecKind.physioModality,
      )),
    );
    final apps = modalityApplications(recs.value ?? const <DentalRecord>[]);
    final days = modalityDays(apps);
    final tally = modalityTallyLine(apps);
    final incomplete = [
      for (final a in apps)
        if (a.isIncomplete) a,
    ];

    return CruCard(
      padding: const EdgeInsets.all(CruSpace.s16),
      semanticLabel: 'Electrotherapy and modalities',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          PhysioCardHead(
            icon: const CruIconData.glyph(PhosphorIconsRegular.waveSine),
            title: 'Electrotherapy',
            line: apps.isEmpty
                ? 'TENS, IFT, ultrasound and the rest'
                : (incomplete.isNotEmpty
                      ? '${incomplete.length} logged without full settings'
                      : tally!),
            lineColor: incomplete.isNotEmpty ? c.amberText : null,
            actions: [
              CruCapsuleButton(
                label: 'Show',
                semanticLabel: 'Show the patient a treatment',
                onPressed: () =>
                    Navigator.of(context, rootNavigator: true).push(
                      CruPageRoute<void>(
                        builder: (_) => days.isEmpty
                            ? const TreatmentDemoScreen()
                            : TreatmentDemoScreen.forModality(
                                days.first.applications.first.modalityId,
                                days.first.applications.first.site,
                              ),
                      ),
                    ),
              ),
              CruCapsuleButton(
                label: apps.isEmpty ? 'Log' : '+ Log',
                icon: apps.isEmpty ? CruIcons.plus : null,
                onPressed: () => showModalitySheet(context, ref, patient),
              ),
            ],
          ),
          for (final day in days.take(_maxDays)) ...[
            const SizedBox(height: CruSpace.s12),
            Text(
              DentalFormat.date(day.day),
              style: CruType.groupLabel.tabular.tint(c.label3),
            ),
            for (final a in day.applications) ...[
              InkWell(
                borderRadius: BorderRadius.circular(CruRadius.control),
                onTap: () =>
                    showModalitySheet(context, ref, patient, existing: a),
                child: Padding(
                  padding: const EdgeInsets.only(top: CruSpace.s8),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              [
                                a.label,
                                if (a.site.trim().isNotEmpty) a.site.trim(),
                              ].join(' · '),
                              style: CruType.body.w600.tint(c.label),
                            ),
                            if (a.settingsLine.isNotEmpty)
                              Text(
                                a.settingsLine,
                                style: CruType.caption.tabular.tint(c.label2),
                              ),
                            if (a.note.trim().isNotEmpty)
                              Text(
                                a.note.trim(),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: CruType.caption.tint(c.label3),
                              ),
                          ],
                        ),
                      ),
                      const SizedBox(width: CruSpace.s12),
                      Text(
                        a.minutes == null ? '—' : '${a.minutes} min',
                        style: CruType.caption.tabular.tint(
                          a.minutes == null ? c.amberText : c.label2,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              LastSettingsButton(application: a, all: apps),
            ],
          ],
          if (days.length > _maxDays)
            Padding(
              padding: const EdgeInsets.only(top: CruSpace.s12),
              child: Text(
                '${days.length - _maxDays} earlier '
                'session${days.length - _maxDays == 1 ? '' : 's'} not shown',
                style: CruType.caption.tabular.tint(c.label3),
              ),
            ),
        ],
      ),
    );
  }
}

/// Offers the settings [application] had last time, while it has none. One
/// tap writes them down; nothing is ever filled in without it.
class LastSettingsButton extends ConsumerWidget {
  const LastSettingsButton({
    super.key,
    required this.application,
    required this.all,
  });

  final ModalityApplication application;
  final List<ModalityApplication> all;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final a = application;
    if (a.settingsLine.isNotEmpty || a.minutes != null) {
      return const SizedBox.shrink();
    }
    final last = lastSettings(
      all,
      modalityId: a.modalityId,
      site: a.site,
      except: a.id,
      before: a.givenAt,
    );
    if (last == null) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: CruSpace.s6),
      child: _LastTime(
        last: last,
        onTap: () => saveDentalRecord(
          ref,
          a.record.copyWith(
            data: {
              ...a.record.data,
              'params': last.params,
              'minutes': ?last.minutes,
            },
          ),
        ),
      ),
    );
  }
}

/// "Same as 16 Dec: 80 Hz · 200 µs · 20 min", as one button.
class _LastTime extends StatelessWidget {
  const _LastTime({required this.last, required this.onTap});

  final ModalityApplication last;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    return Material(
      color: c.inset,
      borderRadius: BorderRadius.circular(CruRadius.control),
      child: InkWell(
        borderRadius: BorderRadius.circular(CruRadius.control),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: CruSpace.s12,
            vertical: CruSpace.s10,
          ),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  '${DentalFormat.date(last.givenAt)}: ${settingsText(last)}',
                  style: CruType.caption.tabular.tint(c.label2),
                ),
              ),
              const SizedBox(width: CruSpace.s8),
              Text('Use', style: CruType.caption.w600.tint(c.accentText)),
            ],
          ),
        ),
      ),
    );
  }
}

/// Log an application, or open one to correct it.
Future<void> showModalitySheet(
  BuildContext context,
  WidgetRef ref,
  Patient patient, {
  ModalityApplication? existing,
}) => showCruSheet<void>(
  context: context,
  isScrollControlled: true,
  showDragHandle: true,
  builder: (_) => _ModalitySheet(patient: patient, existing: existing),
);

class _ModalitySheet extends ConsumerStatefulWidget {
  const _ModalitySheet({required this.patient, required this.existing});

  final Patient patient;
  final ModalityApplication? existing;

  @override
  ConsumerState<_ModalitySheet> createState() => _ModalitySheetState();
}

class _ModalitySheetState extends ConsumerState<_ModalitySheet> {
  late ModalityDef? _modality = widget.existing == null
      ? null
      : modalityById(widget.existing!.modalityId);
  late final TextEditingController _site = TextEditingController(
    text: widget.existing?.site ?? '',
  );
  late final TextEditingController _minutes = TextEditingController(
    text: widget.existing?.minutes?.toString() ?? '',
  );
  late final TextEditingController _note = TextEditingController(
    text: widget.existing?.note ?? '',
  );

  /// Why it is given although the health check speaks against it.
  late final TextEditingController _reason = TextEditingController(
    text: widget.existing?.record.str('reason') ?? '',
  );

  /// Typed values by parameter id. Choices and numbers both live here, since
  /// what is stored either way is the text the physio settled on.
  late final Map<String, String> _values = {...?widget.existing?.params};

  /// Controllers for the number fields, made as modalities are chosen and
  /// kept so switching back to a modality does not wipe what was typed.
  final Map<String, TextEditingController> _numberControllers = {};

  bool _saving = false;

  bool get _isNew => widget.existing == null;

  @override
  void dispose() {
    _site.dispose();
    _minutes.dispose();
    _note.dispose();
    _reason.dispose();
    for (final c in _numberControllers.values) {
      c.dispose();
    }
    super.dispose();
  }

  TextEditingController _controllerFor(ModalityParam p) =>
      _numberControllers.putIfAbsent(
        p.id,
        () => TextEditingController(text: _values[p.id] ?? '')
          ..addListener(() {
            final text = _numberControllers[p.id]!.text.trim();
            if (text.isEmpty) {
              _values.remove(p.id);
            } else {
              _values[p.id] = text;
            }
          }),
      );

  /// Last time's settings, until something has been set.
  ModalityApplication? _suggestion(ModalityDef m) {
    if (_values.isNotEmpty || _minutes.text.trim().isNotEmpty) return null;
    final recs = ref.watch(
      patientRecordsProvider((
        patientId: widget.patient.id,
        kind: RecKind.physioModality,
      )),
    );
    return lastSettings(
      modalityApplications(recs.value ?? const <DentalRecord>[]),
      modalityId: m.id,
      site: _site.text,
      except: widget.existing?.id,
      before: widget.existing?.givenAt,
    );
  }

  void _use(ModalityApplication last) => setState(() {
    _values.addAll(last.params);
    for (final p in last.def?.params ?? const <ModalityParam>[]) {
      if (!p.isChoice) _controllerFor(p).text = last.params[p.id] ?? '';
    }
    _minutes.text = last.minutes?.toString() ?? '';
    if (_site.text.trim().isEmpty) _site.text = last.site;
  });

  /// Asks what nobody asked yet and [m] needs to know.
  Future<TreatmentSafety> _ask(ModalityDef m) async {
    TreatmentSafety now(HealthCheck h) => machineSafety(h, m.id, _site.text);
    final safety = now(await readHealthCheck(ref, widget.patient));
    if (safety.unasked.isEmpty || !mounted) return safety;
    final asked = await askHealthFor(
      context,
      ref,
      widget.patient,
      about: m.name,
      ids: {for (final h in safety.unasked) h.id},
    );
    return asked && mounted
        ? now(await readHealthCheck(ref, widget.patient))
        : safety;
  }

  Future<void> _save() async {
    final m = _modality;
    if (m == null) return;
    if (_isNew) {
      final safety = await _ask(m);
      // The answers speak against it: the reason is asked for first.
      if (!mounted ||
          safety.level == SafetyLevel.avoid && _reason.text.trim().isEmpty) {
        return;
      }
    }
    setState(() => _saving = true);
    final data = ModalityApplication.toData(
      modalityId: m.id,
      site: _site.text.trim(),
      minutes: int.tryParse(_minutes.text.trim()),
      params: _values,
      note: _note.text.trim(),
    );
    final old = widget.existing;
    await saveDentalRecord(
      ref,
      old != null
          ? old.record.copyWith(
              data: {
                // Which session it belongs to stays with it.
                ...{...old.record.data}..remove('minutes'),
                ...data,
                'reason': _reason.text.trim(),
              },
            )
          : DentalRecord.create(widget.patient.id, RecKind.physioModality, {
              ...data,
              if (_reason.text.trim().isNotEmpty) 'reason': _reason.text.trim(),
            }),
    );
    if (mounted) Navigator.of(context).pop();
  }

  Future<void> _delete() async {
    final app = widget.existing;
    if (app == null) return;
    final ok = await confirmDental(
      context,
      title: 'Delete this application?',
      body:
          '${app.summaryLine} will be removed from the treatment log. '
          'A treatment that was given is normally corrected, not deleted.',
      action: 'Delete',
    );
    if (!ok || !mounted) return;
    setState(() => _saving = true);
    await deleteDentalRecord(ref, app.record, done: 'Treatment entry deleted');
    if (mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    final m = _modality;
    final safety = m == null
        ? null
        : machineSafety(
            watchHealthCheck(ref, widget.patient),
            m.id,
            _site.text,
          );
    // One from before the check, or before the patient's health changed, can
    // still be corrected.
    final needsReason =
        safety?.level == SafetyLevel.avoid &&
        _isNew &&
        _reason.text.trim().isEmpty;

    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(
          CruSpace.s16,
          0,
          CruSpace.s16,
          CruSpace.s16,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              _isNew ? 'Log a treatment' : 'Treatment given',
              style: CruType.headline.tint(c.label),
            ),
            if (m != null) ...[
              const SizedBox(height: CruSpace.s4),
              Text(m.name, style: CruType.caption.tint(c.label2)),
            ],
            const SizedBox(height: CruSpace.s16),
            Flexible(
              child: SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Wrap(
                      spacing: CruSpace.s8,
                      runSpacing: CruSpace.s8,
                      children: [
                        for (final d in kModalities)
                          DentalChoiceChip(
                            label: d.short,
                            selected: m?.id == d.id,
                            onTap: () => setState(() => _modality = d),
                          ),
                      ],
                    ),
                    if (m != null) ...[
                      const SizedBox(height: CruSpace.s16),
                      TreatmentSafetyBox(
                        safety: safety!,
                        onCheck: () => _ask(m),
                      ),
                      if (safety.level == SafetyLevel.avoid) ...[
                        const SizedBox(height: CruSpace.s12),
                        CruTextField(
                          label: 'Why are you giving it?',
                          controller: _reason,
                          maxLines: 2,
                          textCapitalization: TextCapitalization.sentences,
                          onChanged: (_) => setState(() {}),
                        ),
                      ],
                      const SizedBox(height: CruSpace.s8),
                      _Cautions(modality: m),
                      if (_suggestion(m) case final last?) ...[
                        const SizedBox(height: CruSpace.s16),
                        _LastTime(last: last, onTap: () => _use(last)),
                      ],
                      const SizedBox(height: CruSpace.s16),
                      CruTextField(
                        label: 'Site',
                        controller: _site,
                        hint: 'R knee, lower back, L shoulder',
                        // The place changes what is safe.
                        onChanged: (_) => setState(() {}),
                        textCapitalization: TextCapitalization.sentences,
                      ),
                      const SizedBox(height: CruSpace.s12),
                      for (final p in m.params) ...[
                        _ParamField(
                          param: p,
                          value: _values[p.id],
                          controller: p.isChoice ? null : _controllerFor(p),
                          onChoose: (v) => setState(() {
                            if (v == null) {
                              _values.remove(p.id);
                            } else {
                              _values[p.id] = v;
                            }
                          }),
                          onPreset: (v) => setState(() {
                            _values[p.id] = v;
                            _controllerFor(p).text = v;
                          }),
                        ),
                        const SizedBox(height: CruSpace.s12),
                      ],
                      _Minutes(
                        controller: _minutes,
                        presets: m.minutePresets,
                        onPreset: (v) => setState(() => _minutes.text = v),
                      ),
                      const SizedBox(height: CruSpace.s12),
                      CruTextField(
                        label: 'Note',
                        controller: _note,
                        hint: 'How the patient responded',
                        optional: true,
                        maxLines: 2,
                        textCapitalization: TextCapitalization.sentences,
                      ),
                    ],
                  ],
                ),
              ),
            ),
            const SizedBox(height: CruSpace.s16),
            CruButton(
              label: _saving
                  ? 'Saving…'
                  : needsReason
                  ? 'Write why first'
                  : (_isNew ? 'Log treatment' : 'Save changes'),
              expand: true,
              onPressed: _saving || m == null || needsReason ? null : _save,
            ),
            if (!_isNew) ...[
              const SizedBox(height: CruSpace.s8),
              CruCapsuleButton(
                label: 'Delete',
                onPressed: _saving ? null : _delete,
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// The contraindications for the chosen modality.
///
/// Amber, never red: red in CruDoc belongs to allergies and patient safety
/// alarms, and this is a list to read rather than a warning that something
/// is already wrong. Nothing here blocks logging — the physio decides, and
/// the app's job is to put the list in front of them while they do.
class _Cautions extends StatefulWidget {
  const _Cautions({required this.modality});

  final ModalityDef modality;

  @override
  State<_Cautions> createState() => _CautionsState();
}

class _CautionsState extends State<_Cautions> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    final list = widget.modality.cautions;
    if (list.isEmpty) return const SizedBox.shrink();

    return Container(
      padding: const EdgeInsets.all(CruSpace.s12),
      decoration: BoxDecoration(
        color: c.amberTint,
        borderRadius: BorderRadius.circular(CruRadius.control),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          InkWell(
            onTap: () => setState(() => _open = !_open),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    'Check before applying — ${list.length} '
                    'contraindication${list.length == 1 ? '' : 's'}',
                    style: CruType.caption.w600.tint(c.amberText),
                  ),
                ),
                Icon(
                  _open
                      ? PhosphorIconsRegular.caretUp
                      : PhosphorIconsRegular.caretDown,
                  size: 18,
                  color: c.amberText,
                ),
              ],
            ),
          ),
          if (_open)
            for (final x in list)
              Padding(
                padding: const EdgeInsets.only(top: CruSpace.s4),
                child: Text('· $x', style: CruType.caption.tint(c.amberText)),
              ),
        ],
      ),
    );
  }
}

/// One machine setting: chips for a choice, a number field with quick values
/// for everything else.
class _ParamField extends StatelessWidget {
  const _ParamField({
    required this.param,
    required this.value,
    required this.controller,
    required this.onChoose,
    required this.onPreset,
  });

  final ModalityParam param;
  final String? value;

  /// Null for a choice parameter, which has nothing to type into.
  final TextEditingController? controller;
  final ValueChanged<String?> onChoose;
  final ValueChanged<String> onPreset;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;

    if (param.isChoice) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(param.label, style: CruType.callout.tint(c.label)),
          if (param.help.isNotEmpty)
            Text(param.help, style: CruType.caption.tint(c.label3)),
          const SizedBox(height: CruSpace.s8),
          Wrap(
            spacing: CruSpace.s8,
            runSpacing: CruSpace.s8,
            children: [
              for (final option in param.presets)
                DentalChoiceChip(
                  label: option,
                  selected: value == option,
                  // Tapping the chosen setting again clears it, so a mis-tap
                  // can be undone without inventing a different setting.
                  onTap: () => onChoose(value == option ? null : option),
                ),
            ],
          ),
        ],
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        CruTextField(
          label: param.unit.isEmpty
              ? param.label
              : '${param.label} (${param.unit})',
          controller: controller!,
          hint: param.presets.isEmpty ? '' : param.presets.first,
          help: param.help.isEmpty ? null : param.help,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          inputFormatters: [
            FilteringTextInputFormatter.allow(RegExp(r'[0-9.]')),
          ],
          tabular: true,
        ),
        if (param.presets.isNotEmpty) ...[
          const SizedBox(height: CruSpace.s8),
          Wrap(
            spacing: CruSpace.s8,
            runSpacing: CruSpace.s8,
            children: [
              for (final p in param.presets)
                DentalChoiceChip(
                  label: param.unit.isEmpty ? p : '$p ${param.unit}',
                  selected: value == p,
                  tabular: true,
                  onTap: () => onPreset(p),
                ),
            ],
          ),
        ],
      ],
    );
  }
}

/// Treatment time, with the modality's usual times as shortcuts.
class _Minutes extends StatelessWidget {
  const _Minutes({
    required this.controller,
    required this.presets,
    required this.onPreset,
  });

  final TextEditingController controller;
  final List<String> presets;
  final ValueChanged<String> onPreset;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        CruTextField(
          label: 'Time (minutes)',
          controller: controller,
          keyboardType: TextInputType.number,
          inputFormatters: [FilteringTextInputFormatter.digitsOnly],
          tabular: true,
        ),
        const SizedBox(height: CruSpace.s8),
        Wrap(
          spacing: CruSpace.s8,
          runSpacing: CruSpace.s8,
          children: [
            for (final p in presets)
              DentalChoiceChip(
                label: '$p min',
                selected: controller.text.trim() == p,
                tabular: true,
                onTap: () => onPreset(p),
              ),
          ],
        ),
      ],
    );
  }
}
