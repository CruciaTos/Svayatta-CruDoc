import 'package:flutter/material.dart' hide Dialog, showDialog;
import 'package:doctor_management_app/features/dental/presentation/procedure_health.dart';
import 'package:doctor_management_app/core/utils/app_notice.dart';
import 'package:doctor_management_app/core/services/row_undo.dart';
import 'package:doctor_management_app/core/ui/pop_from_below.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import 'package:doctor_management_app/features/dashboard/domain/dashboard_format.dart';
import 'package:doctor_management_app/features/dental/data/models/dental_procedure_catalog_model.dart';
import 'package:doctor_management_app/features/dental/data/models/dental_procedure_log_model.dart';
import 'package:doctor_management_app/features/dental/data/models/tooth_chart_entry_model.dart';
import 'package:doctor_management_app/features/dental/data/models/treatment_plan_line_item_model.dart';
import 'package:doctor_management_app/features/dental/domain/dental_chart.dart';
import 'package:doctor_management_app/features/dental/domain/tooth_numbering.dart';
import 'package:doctor_management_app/features/dental/presentation/desktop/chart/finding_group.dart';
import 'package:doctor_management_app/features/dental/presentation/desktop/chart/tooth_chart_data.dart';
import 'package:doctor_management_app/features/dental/presentation/desktop/dental_icons.dart';
import 'package:doctor_management_app/features/dental/presentation/desktop/dental_ui.dart';
import 'package:doctor_management_app/features/dental/presentation/providers/dental_desktop_providers.dart';
import 'package:doctor_management_app/features/dental/presentation/providers/chart_session_providers.dart';
import 'package:doctor_management_app/features/dental/presentation/providers/dental_providers.dart';
import 'package:doctor_management_app/features/patients/data/models/patient.dart';
import 'package:doctor_management_app/features/revenue/presentation/desktop_create_invoice_dialog.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

const _uuid = Uuid();

/// A tooth number in a 44 px tile, coloured by its state.
class ToothBadge extends ConsumerWidget {
  const ToothBadge({
    super.key,
    required this.tooth,
    required this.state,
    this.group,
  });

  final String tooth;
  final ToothState state;

  /// The kind of problem found: colours the badge as the chart does.
  final FindingGroup? group;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.cru;
    final colors = toothColors(c, state);
    final g = group == FindingGroup.treated ? null : group;
    final numbering =
        ref.watch(toothNumberingProvider).value ?? ToothNumbering.fdi;
    return Container(
      width: 44,
      height: 44,
      alignment: Alignment.center,
      decoration: ShapeDecoration(
        color:
            g?.color(c) ??
            (state == ToothState.healthy ? c.inset : colors.fill),
        shape: cruShape(CruRadius.iconTile),
      ),
      child: Text(
        toothLabel(tooth, numbering),
        style: CruType.callout.w600.tabular.tint(
          g?.onColor(c) ??
              (state == ToothState.healthy ? c.label : colors.text),
        ),
      ),
    );
  }
}

// ======================================================= record a finding

/// Records a finding on [tooth], starting from what's on the chart now.
/// [surfaces] (picked on the tooth) replace the latest finding's.
Future<bool> showToothFindingDialog(
  BuildContext context, {
  required Patient patient,
  required String tooth,
  ToothChartEntryModel? latest,
  Set<ToothSurface>? surfaces,
}) async {
  final saved = await showDialog<bool>(
    context: context,
    builder: (_) => _ToothFindingDialog(
      patient: patient,
      tooth: tooth,
      latest: latest,
      surfaces: surfaces,
    ),
  );
  return saved == true;
}

class _ToothFindingDialog extends ConsumerStatefulWidget {
  const _ToothFindingDialog({
    required this.patient,
    required this.tooth,
    required this.latest,
    this.surfaces,
  });

  final Patient patient;
  final String tooth;
  final ToothChartEntryModel? latest;
  final Set<ToothSurface>? surfaces;

  @override
  ConsumerState<_ToothFindingDialog> createState() =>
      _ToothFindingDialogState();
}

class _ToothFindingDialogState extends ConsumerState<_ToothFindingDialog> {
  ToothCondition? _condition;
  ToothTreatment? _treatment;
  final Set<ToothSurface> _surfaces = {};
  final _notes = TextEditingController();
  DateTime _date = DateTime.now();
  bool _saving = false;
  bool _dirty = false;
  String? _notice;

  @override
  void initState() {
    super.initState();
    // Start from what's on the chart now.
    final l = widget.latest;
    _condition = DentalChart.condition(l?.condition);
    _treatment = DentalChart.treatment(l?.treatment);
    _surfaces.addAll(widget.surfaces ?? DentalChart.surfaces(l?.surface));
  }

  @override
  void dispose() {
    _notes.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    setState(() {
      _saving = true;
      _notice = null;
    });
    try {
      final visit = chartWriteVisit(ref, widget.patient.id);
      final now = DateTime.now();
      final at = DateTime(
        _date.year,
        _date.month,
        _date.day,
        now.hour,
        now.minute,
        now.second,
      );
      await ref
          .read(dentalRepositoryProvider)
          .saveToothChartEntry(
            ToothChartEntryModel(
              id: _uuid.v4(),
              doctorId: ref.read(dentalDoctorIdProvider),
              patientId: widget.patient.id,
              toothNumber: widget.tooth,
              condition: _condition?.name,
              treatment: _treatment?.name,
              surface: DentalChart.storeSurfaces(_surfaces),
              procedureLogId: null,
              visitId: visit?.id,
              baseEntryId: chartBaseFor(
                ref,
                widget.patient.id,
                visit,
                widget.tooth,
              ),
              notes: _notes.text.trim(),
              recordedAt: visit?.scheduledStart ?? at,
              createdAt: now,
              updatedAt: now,
              syncStatus: 'pending',
            ),
          );
      refreshDentalPatient(ref, widget.patient.id);
      if (mounted) Navigator.of(context).pop(true);
    } catch (e) {
      setState(() {
        _saving = false;
        _notice = "Couldn't save the finding. Try again.";
      });
    }
  }

  void _edited() {
    if (!_dirty) setState(() => _dirty = true);
  }

  @override
  Widget build(BuildContext context) {
    final state = DentalChart.stateOf(
      ToothChartEntryModel(
        id: '',
        doctorId: '',
        patientId: '',
        toothNumber: widget.tooth,
        condition: _condition?.name,
        treatment: _treatment?.name,
        recordedAt: _date,
        createdAt: _date,
        updatedAt: _date,
      ),
    );
    final numbering =
        ref.watch(toothNumberingProvider).value ?? ToothNumbering.fdi;
    return CruFormDialog(
      title: 'Tooth ${toothLabel(widget.tooth, numbering)}',
      subtitle:
          '${DentalChart.name(widget.tooth)} · ${widget.patient.fullName}',
      leading: ToothBadge(
        tooth: widget.tooth,
        state: state,
        group: ToothVisual(
          number: widget.tooth,
          state: state,
          condition: _condition,
          treatment: _treatment,
        ).group(),
      ),
      submitLabel: 'Save finding',
      onSubmit: _save,
      busy: _saving,
      dirty: _dirty,
      notice: _notice,
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          CruFormSection(
            first: true,
            title: 'Finding',
            children: [
              CruFieldFrame(
                label: 'Condition',
                child: DentalChipWrap<ToothCondition?>(
                  options: const [null, ...ToothCondition.values],
                  label: (c) =>
                      c == null ? 'Healthy' : DentalChart.conditionLabel(c),
                  isSelected: (c) => c == _condition,
                  onTap: (c) {
                    setState(() => _condition = c);
                    _edited();
                  },
                ),
              ),
              CruFieldFrame(
                label: 'Treatment done',
                optional: true,
                child: DentalChipWrap<ToothTreatment?>(
                  options: const [null, ...ToothTreatment.perTooth],
                  label: (t) =>
                      t == null ? 'None' : DentalChart.treatmentLabel(t),
                  isSelected: (t) => t == _treatment,
                  onTap: (t) {
                    setState(() => _treatment = t);
                    _edited();
                  },
                ),
              ),
              CruFieldFrame(
                label: 'Surfaces',
                optional: true,
                child: DentalChipWrap<ToothSurface>(
                  options: ToothSurface.values,
                  label: (s) =>
                      '${DentalChart.surfaceLetter(s)} · ${DentalChart.surfaceLabel(s)}',
                  isSelected: _surfaces.contains,
                  onTap: (s) {
                    setState(
                      () => _surfaces.contains(s)
                          ? _surfaces.remove(s)
                          : _surfaces.add(s),
                    );
                    _edited();
                  },
                ),
              ),
            ],
          ),
          CruFormSection(
            children: [
              CruMoreFields(
                label: 'Date, notes',
                open:
                    _notes.text.isNotEmpty ||
                    !DentalFormat.sameDay(_date, DateTime.now()),
                children: [
                  CruPickerField(
                    label: 'Date',
                    icon: CruIcons.calendar,
                    value: DentalFormat.date(_date),
                    placeholder: 'Pick a date',
                    trailing: DentalFormat.sameDay(_date, DateTime.now())
                        ? const CruInfoPill(text: 'Today')
                        : null,
                    onTap: () async {
                      final d = await pickDentalDate(
                        context,
                        initial: _date,
                        last: DateTime.now(),
                      );
                      if (d != null) {
                        setState(() => _date = d);
                        _edited();
                      }
                    },
                  ),
                  CruTextField(
                    label: 'Notes',
                    optional: true,
                    controller: _notes,
                    maxLines: 3,
                    hint: 'Sensitive to cold, deep pocket distal…',
                    textCapitalization: TextCapitalization.sentences,
                    onChanged: (_) => _edited(),
                  ),
                ],
              ),
            ],
          ),
        ],
      ),
    );
  }
}

// =================================================== procedure picking

/// Catalog chips plus a name field: pick a procedure or type one.
class _ProcedurePicker extends ConsumerWidget {
  const _ProcedurePicker({
    required this.name,
    required this.selectedId,
    required this.onPick,
    required this.onTyped,
    required this.onSuggest,
  });

  final TextEditingController name;
  final String? selectedId;
  final ValueChanged<DentalProcedureCatalogModel> onPick;
  final VoidCallback onTyped;

  /// A name picked that isn't in the clinic's list: no fee, no catalog id.
  final ValueChanged<String> onSuggest;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final all = ref.watch(dentalProcedureListProvider).value;
    final catalog = (all ?? const [])
        .where((p) => p.isActive && !p.isDeleted)
        .toList();
    // Offered until the list has them; an archived one counts as having it.
    final ortho = <String, ToothTreatment>{
      if (all != null)
        for (final (label, t) in const [
          ('Braces', ToothTreatment.braces),
          ('Clear aligners', ToothTreatment.aligners),
        ])
          if (!all.any(
            (p) => DentalChart.treatmentForProcedure(p.code, p.name) == t,
          ))
            label: t,
    };
    final typed = selectedId == null
        ? DentalChart.treatmentForProcedure('', name.text)
        : null;
    final gum = <String, String>{
      if (all != null)
        for (final (label, type) in const [
          ('Deep Cleaning', 'deepClean'),
          ('Gum Graft', 'gumGraft'),
          ('Gum Flap Surgery', 'flapSurgery'),
        ])
          if (!all.any(
            (p) => DentalChart.gumTreatmentFor(p.code, p.name) == type,
          ))
            label: type,
    };
    final typedGum = selectedId == null
        ? DentalChart.gumTreatmentFor('', name.text)
        : null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (catalog.isNotEmpty)
          CruFieldFrame(
            label: 'From your procedures',
            child: DentalChipWrap<DentalProcedureCatalogModel>(
              options: catalog,
              label: (p) => p.name,
              isSelected: (p) => p.id == selectedId,
              onTap: onPick,
            ),
          ),
        if (ortho.isNotEmpty) ...[
          if (catalog.isNotEmpty) const SizedBox(height: CruSpace.s12),
          CruFieldFrame(
            label: 'Orthodontics',
            child: DentalChipWrap<String>(
              options: ortho.keys.toList(),
              label: (s) => s,
              isSelected: (s) => ortho[s] == typed,
              onTap: (s) => onSuggest(
                DentalChart.withOrthoJaw(
                  ortho[s] == ToothTreatment.aligners ? 'Clear Aligners' : s,
                  OrthoJaw.both,
                ),
              ),
            ),
          ),
        ],
        if (gum.isNotEmpty) ...[
          if (catalog.isNotEmpty || ortho.isNotEmpty)
            const SizedBox(height: CruSpace.s12),
          CruFieldFrame(
            label: 'Gum care',
            child: DentalChipWrap<String>(
              options: gum.keys.toList(),
              label: (s) => s,
              isSelected: (s) => gum[s] == typedGum,
              onTap: onSuggest,
            ),
          ),
        ],
        CruTextField(
          label: 'Procedure',
          controller: name,
          hint: 'Root canal treatment, composite filling…',
          textCapitalization: TextCapitalization.sentences,
          validator: (v) =>
              (v ?? '').trim().isEmpty ? 'Name the procedure.' : null,
          onChanged: (_) => onTyped(),
        ),
      ],
    );
  }
}

String? _validateTeeth(String? v, {required bool required}) {
  final text = (v ?? '').trim();
  if (text.isEmpty) return required ? 'Add the teeth, like 16, 17.' : null;
  final r = DentalChart.parseTeeth(text);
  if (r.invalid != null) return '"${r.invalid}" isn\'t a tooth number (FDI).';
  return null;
}

bool _isOrtho(String code, String name) =>
    DentalChart.treatmentForProcedure(code, name)?.isOrtho ?? false;

/// Braces and aligners go on a jaw, not on teeth: the choice is written into
/// the procedure's [name].
class _JawField extends StatelessWidget {
  const _JawField({required this.name, required this.onChanged, this.teethJaw});

  final TextEditingController name;

  /// Shown when the name states no jaw: where the item's teeth are.
  final OrthoJaw? teethJaw;
  final VoidCallback onChanged;

  @override
  Widget build(BuildContext context) => CruFieldFrame(
    label: 'Jaw',
    child: CruSegmentedControl<OrthoJaw>(
      semanticLabel: 'Jaw',
      expand: true,
      segments: [for (final j in OrthoJaw.values) CruSegment(j, j.label)],
      selected: DentalChart.orthoJawIn(name.text) ?? teethJaw ?? OrthoJaw.both,
      onChanged: (j) {
        name.text = DentalChart.withOrthoJaw(name.text, j);
        onChanged();
      },
    ),
  );
}

bool _isBraces(String code, String name) =>
    DentalChart.treatmentForProcedure(code, name) == ToothTreatment.braces;

/// Metal, ceramic or coloured, written into the procedure's [name].
class _BracesTypeField extends StatelessWidget {
  const _BracesTypeField({required this.name, required this.onChanged});

  final TextEditingController name;
  final VoidCallback onChanged;

  @override
  Widget build(BuildContext context) => CruFieldFrame(
    label: 'Type',
    child: CruSegmentedControl<BracesKind>(
      semanticLabel: 'Type',
      expand: true,
      segments: [for (final k in BracesKind.values) CruSegment(k, k.label)],
      selected: DentalChart.bracesKindIn(name.text) ?? BracesKind.metal,
      onChanged: (k) {
        name.text = DentalChart.withBracesKind(name.text, k);
        onChanged();
      },
    ),
  );
}

bool _isAligners(String code, String name) =>
    DentalChart.treatmentForProcedure(code, name) == ToothTreatment.aligners;

/// Plain or with buttons, written into the procedure's [name].
class _AlignerTypeField extends StatelessWidget {
  const _AlignerTypeField({required this.name, required this.onChanged});

  final TextEditingController name;
  final VoidCallback onChanged;

  @override
  Widget build(BuildContext context) => CruFieldFrame(
    label: 'Type',
    child: CruSegmentedControl<bool>(
      semanticLabel: 'Type',
      expand: true,
      segments: const [
        CruSegment(false, 'Clear'),
        CruSegment(true, 'With buttons'),
      ],
      selected: DentalChart.alignerButtonsIn(name.text),
      onChanged: (b) {
        name.text = DentalChart.withAlignerButtons(name.text, b);
        onChanged();
      },
    ),
  );
}

/// The jaw choice beside [other]; on a phone each takes its own line.
Widget _jawRow(BuildContext context, Widget jaw, Widget other) =>
    MediaQuery.sizeOf(context).shortestSide < kCruFormPhoneWidth
    ? Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          jaw,
          const SizedBox(height: CruSpace.s16),
          other,
        ],
      )
    : CruFieldRow(children: [jaw, other]);

/// The saved name always says which jaw: [teethJaw] when it states none.
String _orthoName(String name, OrthoJaw? teethJaw) =>
    DentalChart.orthoJawIn(name) == null
    ? DentalChart.withOrthoJaw(name, teethJaw ?? OrthoJaw.both)
    : name;

/// Whether braces or aligners saved as [saved] are still on the jaw they were
/// opened with ([opened], else [teethJaw]), so their teeth still hold.
bool _sameJaw(String saved, String opened, OrthoJaw? teethJaw) =>
    DentalChart.orthoJawIn(saved) ==
    (DentalChart.orthoJawIn(opened) ?? teethJaw ?? OrthoJaw.both);

// ======================================================= log a procedure

Future<bool> showProcedureLogDialog(
  BuildContext context, {
  required Patient patient,
  List<String> teeth = const [],
  DentalProcedureLogModel? existing,
}) async {
  final saved = await showDialog<bool>(
    context: context,
    builder: (_) =>
        _ProcedureLogDialog(patient: patient, teeth: teeth, existing: existing),
  );
  return saved == true;
}

class _ProcedureLogDialog extends ConsumerStatefulWidget {
  const _ProcedureLogDialog({
    required this.patient,
    required this.teeth,
    required this.existing,
  });

  final Patient patient;
  final List<String> teeth;
  final DentalProcedureLogModel? existing;

  @override
  ConsumerState<_ProcedureLogDialog> createState() =>
      _ProcedureLogDialogState();
}

class _ProcedureLogDialogState extends ConsumerState<_ProcedureLogDialog> {
  final _form = GlobalKey<FormState>();
  late final TextEditingController _name;
  late final TextEditingController _teeth;
  late final TextEditingController _materials;
  late final TextEditingController _notes;
  String? _catalogId;
  String _catalogCode = '';
  bool _needsTeeth = false;

  /// The teeth saved braces or aligners came with, and their jaw.
  List<String> _orthoTeeth = const [];
  OrthoJaw? _teethJaw;
  late DentalProcedureStatus _status;
  late DateTime _date;
  bool _saving = false;
  bool _dirty = false;
  bool _submitted = false;
  String? _notice;

  @override
  void initState() {
    super.initState();
    final e = widget.existing;
    _name = TextEditingController(text: e?.procedureName ?? '');
    _teeth = TextEditingController(
      text: (e?.toothNumbers ?? widget.teeth).join(', '),
    );
    _materials = TextEditingController(text: e?.materials ?? '');
    _notes = TextEditingController(text: e?.notes ?? '');
    _catalogId = e?.procedureCatalogId;
    _status = e == null
        ? DentalProcedureStatus.completed
        : DentalProcedureStatus.fromString(e.status);
    _date = e?.performedAt ?? DateTime.now();
    if (e != null && _isOrtho('', e.procedureName)) {
      _orthoTeeth = e.toothNumbers;
      _teethJaw = DentalChart.orthoJawOfTeeth(_orthoTeeth, e.notationSystem);
    }
  }

  @override
  void dispose() {
    _name.dispose();
    _teeth.dispose();
    _materials.dispose();
    _notes.dispose();
    super.dispose();
  }

  void _edited() {
    if (!_dirty) setState(() => _dirty = true);
  }

  Future<void> _save() async {
    setState(() => _submitted = true);
    if (!(_form.currentState?.validate() ?? false)) return;
    setState(() {
      _saving = true;
      _notice = null;
    });
    try {
      final repo = ref.read(dentalRepositoryProvider);
      final doctorId = ref.read(dentalDoctorIdProvider);
      final ortho = _isOrtho(_catalogCode, _name.text);
      final now = DateTime.now();
      final e = widget.existing;
      final name = ortho
          ? _orthoName(_name.text.trim(), _teethJaw)
          : _name.text.trim();
      final keep =
          ortho &&
          _orthoTeeth.isNotEmpty &&
          _sameJaw(name, e!.procedureName, _teethJaw);
      final teeth = !ortho
          ? DentalChart.parseTeeth(_teeth.text).teeth
          : keep
          ? _orthoTeeth
          : const <String>[];
      final log = DentalProcedureLogModel(
        id: e?.id ?? _uuid.v4(),
        doctorId: doctorId,
        patientId: widget.patient.id,
        visitId: e?.visitId ?? chartWriteVisit(ref, widget.patient.id)?.id,
        procedureCatalogId: _catalogId,
        procedureName: name,
        toothNumbers: teeth,
        notationSystem: keep ? e.notationSystem : 'fdi',
        status: _status.code,
        notes: _notes.text.trim(),
        materials: _materials.text.trim().isEmpty
            ? null
            : _materials.text.trim(),
        performedAt: _date,
        createdAt: e?.createdAt ?? now,
        updatedAt: now,
        syncStatus: 'pending',
      );
      await repo.saveProcedureLog(log);
      // A completed procedure shows on the tooth chart.
      final wasCompleted =
          e != null &&
          DentalProcedureStatus.fromString(e.status) ==
              DentalProcedureStatus.completed;
      final t = DentalChart.treatmentForProcedure(
        _catalogCode,
        log.procedureName,
      );
      if (_status == DentalProcedureStatus.completed &&
          !wasCompleted &&
          t != null &&
          !t.isOrtho) {
        for (final tooth in teeth) {
          await repo.saveToothChartEntry(
            ToothChartEntryModel(
              id: _uuid.v4(),
              doctorId: doctorId,
              patientId: widget.patient.id,
              toothNumber: tooth,
              treatment: t.name,
              condition: t == ToothTreatment.extraction
                  ? ToothCondition.missing.name
                  : null,
              procedureLogId: log.id,
              visitId: log.visitId,
              baseEntryId: chartBaseFor(
                ref,
                widget.patient.id,
                ref
                    .read(chartTimelineProvider(widget.patient.id))
                    .sessionOf(log.visitId),
                tooth,
              ),
              notes: log.procedureName,
              recordedAt: _date,
              createdAt: now,
              updatedAt: now,
              syncStatus: 'pending',
            ),
          );
        }
      }
      refreshDentalPatient(ref, widget.patient.id);
      if (mounted) Navigator.of(context).pop(true);
    } catch (_) {
      setState(() {
        _saving = false;
        _notice = "Couldn't save the procedure. Try again.";
      });
    }
  }

  Future<void> _delete() async {
    final e = widget.existing;
    if (e == null) return;
    final ok = await confirmDental(
      context,
      title: 'Remove this procedure?',
      body:
          '${e.procedureName} on ${DentalFormat.date(e.performedAt)} will '
          'be removed from ${widget.patient.firstName}\'s record.',
      action: 'Remove',
    );
    if (!ok || !mounted) return;
    final messenger = ScaffoldMessenger.maybeOf(context);
    final repo = ref.read(dentalRepositoryProvider);
    final undo = await RowUndo.record({
      'procedure_log_entries': ('id = ?', [e.id]),
    }, () => repo.deleteProcedureLog(e.id));
    AppNotices.undo(
      '${e.procedureName} removed',
      undo?.apply,
      messenger: messenger,
    );
    if (!mounted) return;
    refreshDentalPatient(ref, widget.patient.id);
    if (mounted) Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) {
    final t = DentalChart.treatmentForProcedure(_catalogCode, _name.text);
    return CruFormDialog(
      title: widget.existing == null ? 'Log procedure' : 'Procedure',
      subtitle: widget.patient.fullName,
      leading: const CruIconTile(icon: DentalIcons.tooth),
      submitLabel: widget.existing == null ? 'Log procedure' : 'Save changes',
      onSubmit: _save,
      busy: _saving,
      dirty: _dirty,
      notice: _notice,
      footerHint:
          _status == DentalProcedureStatus.completed && t != null && !t.isOrtho
          ? 'Completing it marks ${DentalChart.treatmentLabel(t).toLowerCase()} on the chart.'
          : null,
      body: Form(
        key: _form,
        autovalidateMode: _submitted
            ? AutovalidateMode.onUserInteraction
            : AutovalidateMode.disabled,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            CruFormSection(
              first: true,
              title: 'Procedure',
              children: [
                _ProcedurePicker(
                  name: _name,
                  selectedId: _catalogId,
                  onPick: (p) {
                    setState(() {
                      _catalogId = p.id;
                      _catalogCode = p.code;
                      _needsTeeth = p.requiresToothSelection;
                      _name.text = p.name;
                    });
                    _edited();
                  },
                  onTyped: () {
                    setState(() {
                      _catalogId = null;
                      _catalogCode = '';
                    });
                    _edited();
                  },
                  onSuggest: (n) {
                    setState(() {
                      _catalogId = null;
                      _catalogCode = '';
                      _needsTeeth = false;
                      _name.text = n;
                    });
                    _edited();
                  },
                ),
                ProcedureHealth(patient: widget.patient, procedure: _name.text),
                if (t?.isOrtho ?? false)
                  _jawRow(
                    context,
                    _JawField(
                      name: _name,
                      teethJaw: _teethJaw,
                      onChanged: () {
                        setState(() {});
                        _edited();
                      },
                    ),
                    CruPickerField(
                      label: 'Date',
                      icon: CruIcons.calendar,
                      value: DentalFormat.date(_date),
                      placeholder: 'Pick a date',
                      trailing: DentalFormat.sameDay(_date, DateTime.now())
                          ? const CruInfoPill(text: 'Today')
                          : null,
                      onTap: () async {
                        final d = await pickDentalDate(context, initial: _date);
                        if (d != null) {
                          setState(() => _date = d);
                          _edited();
                        }
                      },
                    ),
                  )
                else
                  CruFieldRow(
                    children: [
                      CruTextField(
                        label: 'Teeth',
                        optional: !_needsTeeth,
                        controller: _teeth,
                        hint: '16, 17',
                        tabular: true,
                        validator: (v) =>
                            _validateTeeth(v, required: _needsTeeth),
                        onChanged: (_) => _edited(),
                      ),
                      CruPickerField(
                        label: 'Date',
                        icon: CruIcons.calendar,
                        value: DentalFormat.date(_date),
                        placeholder: 'Pick a date',
                        trailing: DentalFormat.sameDay(_date, DateTime.now())
                            ? const CruInfoPill(text: 'Today')
                            : null,
                        onTap: () async {
                          final d = await pickDentalDate(
                            context,
                            initial: _date,
                          );
                          if (d != null) {
                            setState(() => _date = d);
                            _edited();
                          }
                        },
                      ),
                    ],
                  ),
                if (_isAligners(_catalogCode, _name.text))
                  _AlignerTypeField(
                    name: _name,
                    onChanged: () {
                      setState(() {});
                      _edited();
                    },
                  ),
                if (_isBraces(_catalogCode, _name.text))
                  _BracesTypeField(
                    name: _name,
                    onChanged: () {
                      setState(() {});
                      _edited();
                    },
                  ),
                CruFieldFrame(
                  label: 'Status',
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: CruSegmentedControl<DentalProcedureStatus>(
                      semanticLabel: 'Status',
                      segments: const [
                        CruSegment(DentalProcedureStatus.planned, 'Planned'),
                        CruSegment(
                          DentalProcedureStatus.inProgress,
                          'In progress',
                        ),
                        CruSegment(
                          DentalProcedureStatus.completed,
                          'Completed',
                        ),
                      ],
                      selected: _status,
                      onChanged: (s) {
                        setState(() => _status = s);
                        _edited();
                      },
                    ),
                  ),
                ),
              ],
            ),
            CruFormSection(
              children: [
                CruMoreFields(
                  label: 'Materials, notes',
                  open: _materials.text.isNotEmpty || _notes.text.isNotEmpty,
                  children: [
                    CruTextField(
                      label: 'Materials',
                      optional: true,
                      controller: _materials,
                      hint: 'Composite A2, 2 cartridges lignocaine…',
                      textCapitalization: TextCapitalization.sentences,
                      onChanged: (_) => _edited(),
                    ),
                    CruTextField(
                      label: 'Notes',
                      optional: true,
                      controller: _notes,
                      maxLines: 3,
                      hint: 'How it went, what to watch for',
                      textCapitalization: TextCapitalization.sentences,
                      onChanged: (_) => _edited(),
                    ),
                  ],
                ),
                if (widget.existing != null)
                  Align(
                    alignment: Alignment.centerLeft,
                    child: CruLink(
                      label: 'Remove this procedure',
                      onPressed: _delete,
                    ),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

// =========================================================== plan items

Future<bool> showPlanItemDialog(
  BuildContext context, {
  required Patient patient,
  List<String> teeth = const [],
  TreatmentPlanLineItemModel? existing,
}) async {
  final saved = await showDialog<bool>(
    context: context,
    builder: (_) =>
        _PlanItemDialog(patient: patient, teeth: teeth, existing: existing),
  );
  return saved == true;
}

class _PlanItemDialog extends ConsumerStatefulWidget {
  const _PlanItemDialog({
    required this.patient,
    required this.teeth,
    required this.existing,
  });

  final Patient patient;
  final List<String> teeth;
  final TreatmentPlanLineItemModel? existing;

  @override
  ConsumerState<_PlanItemDialog> createState() => _PlanItemDialogState();
}

class _PlanItemDialogState extends ConsumerState<_PlanItemDialog> {
  final _form = GlobalKey<FormState>();
  late final TextEditingController _name;
  late final TextEditingController _teeth;
  late final TextEditingController _price;
  String? _catalogId;
  DentalProcedureCatalogModel? _picked;

  /// The teeth saved braces or aligners came with, and their jaw.
  List<String> _orthoTeeth = const [];
  OrthoJaw? _teethJaw;
  late TreatmentPlanItemStatus _status;
  bool _saving = false;
  bool _dirty = false;
  bool _submitted = false;
  String? _notice;

  @override
  void initState() {
    super.initState();
    final e = widget.existing;
    _name = TextEditingController(text: e?.procedureName ?? '');
    _teeth = TextEditingController(
      text: (e?.toothNumbers ?? widget.teeth).join(', '),
    );
    _price = TextEditingController(
      text: e == null || e.estimatedPrice <= 0
          ? ''
          : e.estimatedPrice.round().toString(),
    );
    _catalogId = e?.procedureCatalogId;
    _status = e == null
        ? TreatmentPlanItemStatus.proposed
        : TreatmentPlanItemStatus.fromString(e.status);
    if (e != null && _isOrtho('', e.procedureName)) {
      _orthoTeeth = e.toothNumbers;
      _teethJaw = DentalChart.orthoJawOfTeeth(_orthoTeeth);
    }
  }

  @override
  void dispose() {
    _name.dispose();
    _teeth.dispose();
    _price.dispose();
    super.dispose();
  }

  void _edited() {
    if (!_dirty) setState(() => _dirty = true);
  }

  /// The catalog fee, per tooth when it's charged per tooth.
  void _suggestPrice() {
    final p = _picked;
    if (p == null || p.defaultPrice == null) return;
    final n = DentalChart.parseTeeth(_teeth.text).teeth.length;
    final perTooth = p.requiresToothSelection && !_isOrtho(p.code, p.name);
    final total = p.defaultPrice! * (perTooth && n > 1 ? n : 1);
    _price.text = total.round().toString();
  }

  Future<void> _save() async {
    setState(() => _submitted = true);
    if (!(_form.currentState?.validate() ?? false)) return;
    setState(() {
      _saving = true;
      _notice = null;
    });
    try {
      final repo = ref.read(dentalRepositoryProvider);
      final existingItems = await repo.getTreatmentPlanLineItems(
        widget.patient.id,
      );
      final planId =
          widget.existing?.treatmentPlanId ??
          (existingItems.isEmpty
              ? _uuid.v4()
              : existingItems.first.treatmentPlanId);
      final nextSeq = existingItems.isEmpty
          ? 1
          : existingItems
                    .map((i) => i.sequence)
                    .reduce((a, b) => a > b ? a : b) +
                1;
      final now = DateTime.now();
      final e = widget.existing;
      final ortho = _isOrtho(_picked?.code ?? '', _name.text);
      final name = ortho
          ? _orthoName(_name.text.trim(), _teethJaw)
          : _name.text.trim();
      final keep =
          ortho &&
          _orthoTeeth.isNotEmpty &&
          _sameJaw(name, e!.procedureName, _teethJaw);
      await repo.saveTreatmentPlanLineItem(
        TreatmentPlanLineItemModel(
          id: e?.id ?? _uuid.v4(),
          doctorId: ref.read(dentalDoctorIdProvider),
          patientId: widget.patient.id,
          treatmentPlanId: planId,
          procedureCatalogId: _catalogId,
          procedureName: name,
          toothNumbers: !ortho
              ? DentalChart.parseTeeth(_teeth.text).teeth
              : keep
              ? _orthoTeeth
              : const [],
          estimatedPrice: double.tryParse(_price.text.trim()) ?? 0,
          sequence: e?.sequence ?? nextSeq,
          status: _status.code,
          createdAt: e?.createdAt ?? now,
          updatedAt: now,
          syncStatus: 'pending',
        ),
      );
      refreshDentalPatient(ref, widget.patient.id);
      if (mounted) Navigator.of(context).pop(true);
    } catch (_) {
      setState(() {
        _saving = false;
        _notice = "Couldn't save the plan. Try again.";
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return CruFormDialog(
      title: widget.existing == null ? 'Add to treatment plan' : 'Plan item',
      subtitle: widget.patient.fullName,
      leading: const CruIconTile(icon: DentalIcons.plan),
      submitLabel: widget.existing == null ? 'Add to plan' : 'Save changes',
      onSubmit: _save,
      busy: _saving,
      dirty: _dirty,
      notice: _notice,
      body: Form(
        key: _form,
        autovalidateMode: _submitted
            ? AutovalidateMode.onUserInteraction
            : AutovalidateMode.disabled,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            CruFormSection(
              first: true,
              children: [
                _ProcedurePicker(
                  name: _name,
                  selectedId: _catalogId,
                  onPick: (p) {
                    setState(() {
                      _catalogId = p.id;
                      _picked = p;
                      _name.text = p.name;
                      _suggestPrice();
                    });
                    _edited();
                  },
                  onTyped: () {
                    setState(() {
                      _catalogId = null;
                      _picked = null;
                    });
                    _edited();
                  },
                  onSuggest: (n) {
                    setState(() {
                      // A fee filled from the list belongs to that entry.
                      if (_picked != null) _price.clear();
                      _catalogId = null;
                      _picked = null;
                      _name.text = n;
                    });
                    _edited();
                  },
                ),
                ProcedureHealth(patient: widget.patient, procedure: _name.text),
                if (_isOrtho(_picked?.code ?? '', _name.text))
                  _jawRow(
                    context,
                    _JawField(
                      name: _name,
                      teethJaw: _teethJaw,
                      onChanged: () {
                        setState(() {});
                        _edited();
                      },
                    ),
                    CruTextField(
                      label: 'Estimate',
                      optional: true,
                      controller: _price,
                      prefix: '₹',
                      hint: '0',
                      tabular: true,
                      keyboardType: TextInputType.number,
                      inputFormatters: [
                        FilteringTextInputFormatter.allow(RegExp(r'[0-9.]')),
                      ],
                      onChanged: (_) => _edited(),
                    ),
                  )
                else
                  CruFieldRow(
                    children: [
                      CruTextField(
                        label: 'Teeth',
                        optional: true,
                        controller: _teeth,
                        hint: '16, 17',
                        tabular: true,
                        validator: (v) => _validateTeeth(v, required: false),
                        onChanged: (_) {
                          setState(_suggestPrice);
                          _edited();
                        },
                      ),
                      CruTextField(
                        label: 'Estimate',
                        optional: true,
                        controller: _price,
                        prefix: '₹',
                        hint: '0',
                        tabular: true,
                        keyboardType: TextInputType.number,
                        inputFormatters: [
                          FilteringTextInputFormatter.allow(RegExp(r'[0-9.]')),
                        ],
                        onChanged: (_) => _edited(),
                      ),
                    ],
                  ),
                if (_isAligners(_picked?.code ?? '', _name.text))
                  _AlignerTypeField(
                    name: _name,
                    onChanged: () {
                      setState(() {});
                      _edited();
                    },
                  ),
                if (_isBraces(_picked?.code ?? '', _name.text))
                  _BracesTypeField(
                    name: _name,
                    onChanged: () {
                      setState(() {});
                      _edited();
                    },
                  ),
                CruFieldFrame(
                  label: 'Status',
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: CruSegmentedControl<TreatmentPlanItemStatus>(
                      semanticLabel: 'Status',
                      segments: [
                        const CruSegment(
                          TreatmentPlanItemStatus.proposed,
                          'Proposed',
                        ),
                        const CruSegment(
                          TreatmentPlanItemStatus.accepted,
                          'Accepted',
                        ),
                        if (widget.existing != null) ...const [
                          CruSegment(
                            TreatmentPlanItemStatus.declined,
                            'Declined',
                          ),
                          CruSegment(
                            TreatmentPlanItemStatus.invoiced,
                            'Invoiced',
                          ),
                        ],
                      ],
                      selected: _status,
                      onChanged: (s) {
                        setState(() => _status = s);
                        _edited();
                      },
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

// ======================================================= plan manager

Future<void> showTreatmentPlanDialog(
  BuildContext context, {
  required Patient patient,
}) => showDialog<void>(
  context: context,
  builder: (_) => _TreatmentPlanDialog(patient: patient),
);

/// Changes every one of [items] and says [done], with Undo.
Future<void> planChangeWithUndo(
  ScaffoldMessengerState? messenger,
  List<TreatmentPlanLineItemModel> items,
  Future<void> Function(String id) change,
  String done,
) async {
  final ids = [for (final i in items) i.id];
  final undo = await RowUndo.record(
    {
      'treatment_plan_line_items': (
        'id IN (${List.filled(ids.length, '?').join(',')})',
        ids,
      ),
    },
    () async {
      for (final id in ids) {
        await change(id);
      }
    },
  );
  AppNotices.undo(done, undo?.apply, messenger: messenger);
}

class _TreatmentPlanDialog extends ConsumerWidget {
  const _TreatmentPlanDialog({required this.patient});

  final Patient patient;

  Future<void> _setStatus(
    WidgetRef ref,
    TreatmentPlanLineItemModel i,
    TreatmentPlanItemStatus s,
  ) async {
    await ref
        .read(dentalRepositoryProvider)
        .updateTreatmentPlanLineItemStatus(i.id, s.code);
    refreshDentalPatient(ref, patient.id);
  }

  Future<void> _move(
    WidgetRef ref,
    List<TreatmentPlanLineItemModel> items,
    int from,
    int to,
  ) async {
    final repo = ref.read(dentalRepositoryProvider);
    final a = items[from], b = items[to];
    final now = DateTime.now();
    await repo.saveTreatmentPlanLineItem(
      a.copyWith(sequence: b.sequence, updatedAt: now),
    );
    await repo.saveTreatmentPlanLineItem(
      b.copyWith(sequence: a.sequence, updatedAt: now),
    );
    refreshDentalPatient(ref, patient.id);
  }

  Future<void> _invoice(
    BuildContext context,
    WidgetRef ref,
    List<TreatmentPlanLineItemModel> accepted,
  ) async {
    final numbering =
        ref.read(toothNumberingProvider).value ?? ToothNumbering.fdi;
    final names = accepted.map((i) => i.procedureName.trim()).join(', ');
    final lines = [
      for (final i in accepted)
        '${i.procedureName}'
            '${DentalChart.teethText(i.toothNumbers, numbering) == null ? '' : ' (${DentalChart.teethText(i.toothNumbers, numbering)})'}'
            ' · ${DashFormat.rupees(i.estimatedPrice)}',
    ].join('\n');
    final invoice = await showDesktopCreateInvoiceDialog(
      context,
      initialPatient: patient,
      initialTreatmentName: names,
      initialNotes: lines,
    );
    if (invoice == null) return;
    for (final i in accepted) {
      await ref
          .read(dentalRepositoryProvider)
          .updateTreatmentPlanLineItemStatus(
            i.id,
            TreatmentPlanItemStatus.invoiced.code,
          );
    }
    refreshDentalPatient(ref, patient.id);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.cru;
    final items = [
      ...(ref.watch(patientTreatmentPlanProvider(patient.id)).value ??
          const <TreatmentPlanLineItemModel>[]),
    ]..sort((a, b) => a.sequence.compareTo(b.sequence));
    double sum(TreatmentPlanItemStatus s) => items
        .where((i) => TreatmentPlanItemStatus.fromString(i.status) == s)
        .fold(0.0, (t, i) => t + i.estimatedPrice);
    final accepted = items
        .where(
          (i) =>
              TreatmentPlanItemStatus.fromString(i.status) ==
              TreatmentPlanItemStatus.accepted,
        )
        .toList();
    final proposed = items
        .where(
          (i) =>
              TreatmentPlanItemStatus.fromString(i.status) ==
              TreatmentPlanItemStatus.proposed,
        )
        .toList();

    return DentalPanelDialog(
      title: 'Treatment plan',
      subtitle: patient.fullName,
      leading: const CruIconTile(icon: DentalIcons.plan),
      body: items.isEmpty
          ? DentalEmptyState(
              icon: DentalIcons.plan,
              title: 'No treatment plan yet',
              body:
                  'Add the procedures you recommend, with teeth and fees. '
                  '${patient.firstName} can accept them one by one.',
              actions: [
                CruButton(
                  label: 'Add procedure',
                  icon: CruIcons.plus,
                  onPressed: () =>
                      showPlanItemDialog(context, patient: patient),
                ),
              ],
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (var i = 0; i < items.length; i++) ...[
                  if (i > 0) const CruSeparator(indent: 48),
                  _PlanRow(
                    index: i,
                    item: items[i],
                    onEdit: () => showPlanItemDialog(
                      context,
                      patient: patient,
                      existing: items[i],
                    ),
                    onAction: (a) async {
                      switch (a) {
                        case _PlanAction.accept:
                          await _setStatus(
                            ref,
                            items[i],
                            TreatmentPlanItemStatus.accepted,
                          );
                        case _PlanAction.propose:
                          await _setStatus(
                            ref,
                            items[i],
                            TreatmentPlanItemStatus.proposed,
                          );
                        case _PlanAction.decline:
                          await _setStatus(
                            ref,
                            items[i],
                            TreatmentPlanItemStatus.declined,
                          );
                        case _PlanAction.invoiced:
                          await _setStatus(
                            ref,
                            items[i],
                            TreatmentPlanItemStatus.invoiced,
                          );
                        case _PlanAction.up:
                          if (i > 0) await _move(ref, items, i, i - 1);
                        case _PlanAction.down:
                          if (i < items.length - 1) {
                            await _move(ref, items, i, i + 1);
                          }
                        case _PlanAction.edit:
                          await showPlanItemDialog(
                            context,
                            patient: patient,
                            existing: items[i],
                          );
                        case _PlanAction.remove:
                          final messenger = ScaffoldMessenger.maybeOf(context);
                          final ok = await confirmDental(
                            context,
                            title: 'Remove from the plan?',
                            body:
                                '${items[i].procedureName} will be taken off '
                                '${patient.firstName}\'s plan.',
                            action: 'Remove',
                          );
                          if (ok) {
                            final repo = ref.read(dentalRepositoryProvider);
                            await planChangeWithUndo(
                              messenger,
                              [items[i]],
                              repo.deleteTreatmentPlanLineItem,
                              '${items[i].procedureName} removed',
                            );
                            refreshDentalPatient(ref, patient.id);
                          }
                      }
                    },
                  ),
                ],
                const SizedBox(height: CruSpace.s12),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: CruSpace.s12),
                  child: Text(
                    [
                      if (sum(TreatmentPlanItemStatus.proposed) > 0)
                        '${DashFormat.rupees(sum(TreatmentPlanItemStatus.proposed))} proposed',
                      if (sum(TreatmentPlanItemStatus.accepted) > 0)
                        '${DashFormat.rupees(sum(TreatmentPlanItemStatus.accepted))} accepted',
                      if (sum(TreatmentPlanItemStatus.invoiced) > 0)
                        '${DashFormat.rupees(sum(TreatmentPlanItemStatus.invoiced))} invoiced',
                    ].join(' · '),
                    style: CruType.subhead.tabular.tint(c.label2),
                  ),
                ),
              ],
            ),
      footer: items.isEmpty
          ? null
          : Row(
              children: [
                CruButton(
                  label: 'Add procedure',
                  kind: CruButtonKind.secondary,
                  icon: CruIcons.plus,
                  onPressed: () =>
                      showPlanItemDialog(context, patient: patient),
                ),
                const Spacer(),
                if (proposed.isNotEmpty) ...[
                  CruButton(
                    label: 'Accept all proposed',
                    kind: CruButtonKind.inset,
                    onPressed: () async {
                      final repo = ref.read(dentalRepositoryProvider);
                      await planChangeWithUndo(
                        ScaffoldMessenger.maybeOf(context),
                        proposed,
                        (id) => repo.updateTreatmentPlanLineItemStatus(
                          id,
                          TreatmentPlanItemStatus.accepted.code,
                        ),
                        'Plan accepted',
                      );
                      refreshDentalPatient(ref, patient.id);
                    },
                  ),
                  const SizedBox(width: CruSpace.s10),
                ],
                CruButton(
                  label: accepted.isEmpty
                      ? 'Invoice accepted'
                      : 'Invoice ${DashFormat.rupees(sum(TreatmentPlanItemStatus.accepted))}',
                  onPressed: accepted.isEmpty
                      ? null
                      : () => _invoice(context, ref, accepted),
                ),
              ],
            ),
    );
  }
}

enum _PlanAction { accept, propose, decline, invoiced, up, down, edit, remove }

class _PlanRow extends ConsumerWidget {
  const _PlanRow({
    required this.index,
    required this.item,
    required this.onEdit,
    required this.onAction,
  });

  final int index;
  final TreatmentPlanLineItemModel item;
  final VoidCallback onEdit;
  final ValueChanged<_PlanAction> onAction;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.cru;
    final status = TreatmentPlanItemStatus.fromString(item.status);
    final declined = status == TreatmentPlanItemStatus.declined;
    final numbering =
        ref.watch(toothNumberingProvider).value ?? ToothNumbering.fdi;
    final teeth = DentalChart.teethText(item.toothNumbers, numbering);
    return DentalListRow(
      semanticLabel: '${item.procedureName}, ${status.label}',
      onTap: onEdit,
      child: Row(
        children: [
          Container(
            width: 24,
            height: 24,
            alignment: Alignment.center,
            decoration: ShapeDecoration(
              color: c.inset,
              shape: const CircleBorder(),
            ),
            child: Text(
              '${index + 1}',
              style: CruType.caption.w600.tabular.tint(c.label2),
            ),
          ),
          const SizedBox(width: CruSpace.s12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  item.procedureName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: CruType.callout
                      .tint(declined ? c.label3 : c.label)
                      .copyWith(
                        decoration: declined
                            ? TextDecoration.lineThrough
                            : null,
                      ),
                ),
                if (teeth != null)
                  Text(teeth, style: CruType.subhead.tabular.tint(c.label2)),
              ],
            ),
          ),
          const SizedBox(width: CruSpace.s12),
          Text(
            item.estimatedPrice > 0
                ? DashFormat.rupees(item.estimatedPrice)
                : '—',
            style: CruType.row.tabular.tint(declined ? c.label3 : c.label),
          ),
          const SizedBox(width: CruSpace.s12),
          planStatusPill(c, item.status),
          const SizedBox(width: CruSpace.s4),
          PopupMenuButton<_PlanAction>(
            tooltip: 'More',
            onSelected: onAction,
            color: c.surface,
            shape: cruShape(
              CruRadius.control,
              side: BorderSide(color: c.hairline),
            ),
            itemBuilder: (_) => [
              if (status != TreatmentPlanItemStatus.accepted)
                _item(c, _PlanAction.accept, 'Mark accepted'),
              if (status != TreatmentPlanItemStatus.proposed)
                _item(c, _PlanAction.propose, 'Mark proposed'),
              if (status != TreatmentPlanItemStatus.invoiced)
                _item(c, _PlanAction.invoiced, 'Mark invoiced'),
              if (status != TreatmentPlanItemStatus.declined)
                _item(c, _PlanAction.decline, 'Mark declined'),
              const PopupMenuDivider(),
              _item(c, _PlanAction.up, 'Move up'),
              _item(c, _PlanAction.down, 'Move down'),
              _item(c, _PlanAction.edit, 'Edit'),
              _item(c, _PlanAction.remove, 'Remove'),
            ],
            child: SizedBox(
              width: CruSize.squareButton,
              height: CruSize.squareButton,
              child: Center(
                child: CruIcon(CruIcons.more, size: 18, color: c.label2),
              ),
            ),
          ),
        ],
      ),
    );
  }

  static PopupMenuItem<_PlanAction> _item(
    CruColors c,
    _PlanAction a,
    String label,
  ) => PopupMenuItem(
    value: a,
    height: CruSize.control,
    child: Text(label, style: CruType.text.tint(c.label)),
  );
}
