import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart' hide Dialog, showDialog;
import 'package:doctor_management_app/core/ui/pop_from_below.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:doctor_management_app/core/layout/device_layout.dart';
import 'package:doctor_management_app/features/dental/presentation/desktop/charting_screen.dart';
import 'package:uuid/uuid.dart';

import 'package:doctor_management_app/features/dental/data/models/dental_procedure_log_model.dart';
import 'package:doctor_management_app/features/dental/data/models/tooth_chart_entry_model.dart';
import 'package:doctor_management_app/features/dental/data/models/treatment_plan_line_item_model.dart';
import 'package:doctor_management_app/features/dental/domain/dental_chart.dart';
import 'package:doctor_management_app/features/dental/domain/tooth_numbering.dart';
import 'package:doctor_management_app/features/dental/presentation/desktop/chart/cached_paint.dart';
import 'package:doctor_management_app/features/dental/presentation/desktop/chart/finding_group.dart';
import 'package:doctor_management_app/features/dental/presentation/desktop/chart/tooth_anatomy.dart';
import 'package:doctor_management_app/features/dental/presentation/desktop/chart/tooth_chart_data.dart';
import 'package:doctor_management_app/features/appointments/data/model/visits_model.dart';
import 'package:doctor_management_app/features/dental/presentation/desktop/chart/tooth_pictures.dart';
import 'package:doctor_management_app/features/dental/presentation/desktop/chart/tooth_render.dart';
import 'package:doctor_management_app/features/dental/presentation/providers/chart_session_providers.dart';
import 'package:doctor_management_app/features/dental/presentation/desktop/dental_dialogs.dart';
import 'package:doctor_management_app/features/dental/presentation/desktop/dental_ui.dart';
import 'package:doctor_management_app/features/dental/presentation/desktop/tooth_detail_screen.dart';
import 'package:doctor_management_app/features/dental/presentation/providers/dental_desktop_providers.dart';
import 'package:doctor_management_app/features/dental/presentation/providers/dental_providers.dart';
import 'package:doctor_management_app/features/dental/records/dental_records_repo.dart';
import 'package:doctor_management_app/features/dental/records/endo_dialog.dart';
import 'package:doctor_management_app/features/dental/records/perio_chart_screen.dart';
import 'package:doctor_management_app/features/dental/records/tooth_images_strip.dart';
import 'package:doctor_management_app/features/patients/data/models/patient.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

part 'tooth_detail_art.dart';
part 'tooth_detail_cards.dart';

const _uuid = Uuid();

/// The page at its widest: three columns side by side.
const double _pageWidth = 1280;

/// Opens [tooth] full size (double-click on the chart).
Future<void> showToothDetail(
  BuildContext context, {
  required Patient patient,
  required String tooth,
}) => showDialog<void>(
  context: context,
  maxWidth: _pageWidth,
  // Phones: edge to edge (the view pads itself clear of the notch).
  useSafeArea: usesDesktopLayout(context),
  builder: (_) => ToothDetailView(patient: patient, tooth: tooth),
);

/// One tooth, full size. Left: every tooth's number (pick another) and
/// this tooth seen from the cheek, from above and from the tongue side,
/// with the gum line and pockets from the last perio exam; the surfaces
/// are picked on the top view. Middle: its history, then what was found
/// and what was done, as tiles. Right: the finding being recorded, the
/// endodontic tests and the six perio sites.
class ToothDetailView extends ConsumerStatefulWidget {
  const ToothDetailView({
    super.key,
    required this.patient,
    required this.tooth,
  });

  final Patient patient;
  final String tooth;

  @override
  ConsumerState<ToothDetailView> createState() => _ToothDetailViewState();
}

enum _Grid { condition, treatment }

/// [tooth] with [condition] and [treatment], as the chart shows it.
ToothVisual _visual(
  String tooth,
  ToothCondition? condition,
  ToothTreatment? treatment, [
  List<String> planned = const [],
]) {
  final now = DateTime.now();
  return ToothVisual(
    number: tooth,
    state: DentalChart.stateOf(
      ToothChartEntryModel(
        id: '',
        doctorId: '',
        patientId: '',
        toothNumber: tooth,
        condition: condition?.name,
        treatment: treatment?.name,
        recordedAt: now,
        createdAt: now,
        updatedAt: now,
      ),
    ),
    condition: condition,
    treatment: treatment,
    planned: planned,
  );
}

bool _anterior(ToothSpec s) =>
    s.kind != ToothKind.premolar && s.kind != ToothKind.molar;

DentalRecord? _newest(Iterable<DentalRecord> records) => records.isEmpty
    ? null
    : records.reduce((a, b) => a.recordedAt.isAfter(b.recordedAt) ? a : b);

/// This tooth's readings in a perio exam; null when it has none.
PerioTooth? _perioOf(DentalRecord exam, String tooth) {
  final raw = exam.data['teeth'];
  if (raw is! Map || raw[tooth] == null) return null;
  final t = PerioTooth.fromJson(raw[tooth]);
  if (t.missing) return null;
  final any =
      t.pd.any((v) => v != null) ||
      t.rec.any((v) => v != null) ||
      t.mobility != null ||
      t.furcation != null;
  return any ? t : null;
}

class _ToothDetailViewState extends ConsumerState<ToothDetailView> {
  late String _tooth = widget.tooth;

  /// The tooth the draft below was loaded for.
  String? _draftFor;
  ToothCondition? _condition;
  ToothTreatment? _treatment;
  final Set<ToothSurface> _surfaces = {};
  final _notes = TextEditingController();
  DateTime _date = DateTime.now();
  _Grid _grid = _Grid.condition;
  bool _dirty = false;
  bool _saving = false;
  bool _saved = false;
  bool _allHistory = false;
  String? _notice;
  String? _carryNote;

  /// Phones: the form's sections are pages you swipe between.
  final _pager = PageController();
  int _page = 0;

  Patient get p => widget.patient;

  @override
  void dispose() {
    _notes.dispose();
    _pager.dispose();
    super.dispose();
  }

  /// Start from what the chart shows for the tooth now.
  void _load(ToothChartEntryModel? latest) {
    _draftFor = _tooth;
    _condition = DentalChart.condition(latest?.condition);
    _treatment = DentalChart.treatment(latest?.treatment);
    _surfaces
      ..clear()
      ..addAll(DentalChart.surfaces(latest?.surface));
    _notes.clear();
    _date = DateTime.now();
    _dirty = false;
    _saved = false;
    _notice = null;
    _carryNote = null;
    _allHistory = false;
    _grid = _treatment != null && _condition == null
        ? _Grid.treatment
        : _Grid.condition;
  }

  void _edit(VoidCallback change) => setState(() {
    change();
    _dirty = true;
    _saved = false;
    _notice = null;
    _carryNote = null;
  });

  Future<bool> _discardOk() async {
    if (!_dirty) return true;
    return confirmDental(
      context,
      title: 'Discard this finding?',
      body: "What you picked for this tooth hasn't been saved.",
      action: 'Discard',
    );
  }

  Future<void> _switchTo(String tooth) async {
    if (tooth == _tooth) return;
    if (!await _discardOk() || !mounted) return;
    setState(() {
      _tooth = tooth;
      _draftFor = null;
    });
  }

  Future<void> _save() async {
    setState(() {
      _saving = true;
      _notice = null;
      _carryNote = null;
    });
    try {
      final visit = chartWriteVisit(ref, p.id);
      final timelineBefore = ref.read(chartTimelineProvider(p.id));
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
              patientId: p.id,
              toothNumber: _tooth,
              condition: _condition?.name,
              treatment: _treatment?.name,
              surface: DentalChart.storeSurfaces(_surfaces),
              procedureLogId: null,
              visitId: visit?.id,
              baseEntryId: chartBaseFor(ref, p.id, visit, _tooth),
              notes: _notes.text.trim(),
              recordedAt: visit?.scheduledStart ?? at,
              createdAt: now,
              updatedAt: now,
              syncStatus: 'pending',
            ),
          );
      refreshDentalPatient(ref, p.id);
      if (!mounted) return;
      final later = visit == null
          ? const <Visit>[]
          : timelineBefore.laterChanges(visit.id, _tooth);
      _carryNote = later.isEmpty
          ? null
          : 'Saved in the ${DentalFormat.shortDate(visit!.scheduledStart)} visit. '
                'The ${DentalFormat.shortDate(later.first.scheduledStart)} visit '
                'also changed this tooth, so from then on the chart keeps '
                'that change.';
      setState(() {
        _saving = false;
        _dirty = false;
        _saved = true;
        _notes.clear();
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _notice = "Couldn't save the finding. Try again.";
      });
    }
  }

  void _openPerio() => openCharting(context, p, tab: ChartingTab.perio);

  String _summary(ToothNumbering n) => [
    toothLabel(_tooth, n),
    if (_surfaces.isNotEmpty)
      [
        for (final s in ToothSurface.values)
          if (_surfaces.contains(s)) DentalChart.surfaceLabel(s),
      ].join(', '),
    _condition == null ? 'Healthy' : DentalChart.conditionLabel(_condition!),
    if (_treatment != null) '${DentalChart.treatmentLabel(_treatment!)} done',
  ].join(' · ');

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    final chart = ref.watch(patientToothChartProvider(p.id));
    final plan =
        ref.watch(patientTreatmentPlanProvider(p.id)).value ??
        const <TreatmentPlanLineItemModel>[];
    final logs =
        ref.watch(patientProcedureLogProvider(p.id)).value ??
        const <DentalProcedureLogModel>[];
    final numbering =
        ref.watch(toothNumberingProvider).value ?? ToothNumbering.fdi;
    final perioExams =
        ref
            .watch(
              patientRecordsProvider((patientId: p.id, kind: RecKind.perio)),
            )
            .value ??
        const <DentalRecord>[];
    final endoRecords =
        ref
            .watch(
              patientRecordsProvider((patientId: p.id, kind: RecKind.endo)),
            )
            .value ??
        const <DentalRecord>[];

    // The loaded session's view (Latest when none).
    final timeline = ref.watch(chartTimelineProvider(p.id));
    final session = watchChartSession(ref, p.id);
    final visible = timeline.visibleAt(session);
    final latest = timeline.latestAt(session);
    // The same chart the tooth was opened from, gum exam and root canals
    // included, so its colours match.
    final data = watchPatientChart(ref, p.id);
    if (_draftFor != _tooth && chart.hasValue) _load(latest[_tooth]);

    final spec = ToothSpec.of(_tooth);
    final onChart = data.of(_tooth);
    final draft = _visual(_tooth, _condition, _treatment, onChart.planned);
    final exam = _newest(perioExams);
    final perio = exam == null ? null : _perioOf(exam, _tooth);
    final endo = _newest(endoRecords.where((r) => r.str('tooth') == _tooth));
    final entry = latest[_tooth];
    final found = entry == null ? 'Healthy' : DentalChart.findingText(entry);

    final history = <(DateTime, String, String?, Widget?, VoidCallback?)>[
      for (final e in visible)
        if (e.toothNumber == _tooth && !e.isDeleted)
          (
            e.recordedAt,
            DentalChart.findingText(e),
            e.notes.trim().isEmpty ? null : e.notes.trim(),
            null,
            null,
          ),
      for (final l in logs)
        if (l.toothNumbers.contains(_tooth) && !l.isDeleted)
          (
            l.performedAt,
            l.procedureName,
            [
              l.materials ?? '',
              l.notes,
            ].map((s) => s.trim()).where((s) => s.isNotEmpty).join(' · '),
            procedureStatusPill(c, l.status),
            () => showProcedureLogDialog(context, patient: p, existing: l),
          ),
    ]..sort((a, b) => b.$1.compareTo(a.$1));
    final planned = [
      for (final i in plan)
        if (!i.isDeleted &&
            i.toothNumbers.map((t) => t.trim()).contains(_tooth))
          i,
    ]..sort((a, b) => a.sequence.compareTo(b.sequence));

    final header = _Header(
      tooth: _tooth,
      numbering: numbering,
      patientName: p.fullName,
      state: onChart.state,
      group: onChart.group(),
      facts: [
        (
          'On the chart',
          found == 'Healthy' && onChart.openRecords.isNotEmpty
              ? onChart.openRecords.join(' · ')
              : [found, ...onChart.openRecords].join(' · '),
        ),
        ('Recorded', entry == null ? '—' : DentalFormat.date(entry.recordedAt)),
        ('Planned', onChart.isPlanned ? onChart.planned.join(', ') : 'Nothing'),
      ],
    );

    final left = SizedBox(
      width: 284,
      child: CruCard(
        semanticLabel: 'Tooth ${toothLabel(_tooth, numbering)}',
        padding: const EdgeInsets.fromLTRB(10, 16, 16, 16),
        child: _ToothColumn(
          tooth: _tooth,
          data: data,
          draft: draft,
          surfaces: _surfaces,
          tone: _tone(c),
          perio: perio,
          numbering: numbering,
          onTooth: _switchTo,
          onSurface: (s) => _edit(
            () =>
                _surfaces.contains(s) ? _surfaces.remove(s) : _surfaces.add(s),
          ),
        ),
      ),
    );

    // Wide dialogs fit the screen height: History and Plan split what the
    // finding tiles leave, half each, and scroll inside. Matches the
    // three-column breakpoint below (dialog width minus its padding).
    final fill = popUpWidth(context, _pageWidth) - CruSpace.s16 * 2 >= 1060;
    final shown = _allHistory || fill ? history : history.take(4).toList();
    // Phones: each entry on two lines instead of a four-column table.
    final narrowHistory = MediaQuery.sizeOf(context).width < 600;
    final historyCard = _HistoryCard(
      fill: fill,
      narrow: narrowHistory,
      allHistory: _allHistory,
      history: history,
      shown: shown,
      onLogProcedure: () =>
          showProcedureLogDialog(context, patient: p, teeth: [_tooth]),
      onToggleAll: () => setState(() => _allHistory = !_allHistory),
    );

    final tiles = _FindingTiles(
      tooth: _tooth,
      grid: _grid,
      condition: _condition,
      treatment: _treatment,
      onGrid: (g) => setState(() => _grid = g),
      onCondition: (v) => _edit(() => _condition = v),
      onTreatment: (v) => _edit(() => _treatment = v),
    );

    final planCard = CruCard(
      semanticLabel: 'Plan for this tooth',
      padding: const EdgeInsets.fromLTRB(20, 18, 20, 16),
      child: _CardBody(
        fill: fill,
        title: _Title(
          'Plan for this tooth',
          trailing: CruCapsuleButton(
            label: 'Add to plan',
            onPressed: () =>
                showPlanItemDialog(context, patient: p, teeth: [_tooth]),
          ),
        ),
        children: [
          const SizedBox(height: CruSpace.s8),
          if (planned.isEmpty)
            Text(
              'Nothing planned for this tooth.',
              style: CruType.subhead.tint(c.label2),
            )
          else
            for (final i in planned)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: CruSpace.s6),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        i.procedureName.trim().isEmpty
                            ? 'Procedure'
                            : i.procedureName,
                        style: CruType.callout.tint(c.label),
                      ),
                    ),
                    const SizedBox(width: CruSpace.s8),
                    planStatusPill(c, i.status),
                  ],
                ),
              ),
        ],
      ),
    );

    final writeVisit = chartWriteVisit(ref, p.id);
    final record = CruCard(
      semanticLabel: 'Record finding',
      padding: const EdgeInsets.fromLTRB(20, 18, 20, 18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _Title('Record', trailing: toothStatePill(c, draft.state)),
          const SizedBox(height: CruSpace.s12),
          Container(
            padding: const EdgeInsets.all(CruSpace.s14),
            decoration: ShapeDecoration(
              color: c.inset,
              shape: cruShape(CruRadius.control),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  _summary(numbering),
                  style: CruType.callout.w500.tint(c.label),
                ),
                const SizedBox(height: CruSpace.s4),
                Text(
                  _dirty
                      ? 'Not saved yet'
                      : (_saved ? 'Saved to the chart' : 'As on the chart'),
                  style: CruType.caption.tint(
                    _dirty ? c.amberText : (_saved ? c.greenText : c.label3),
                  ),
                ),
                if (writeVisit != null &&
                    timeline.ownRows(writeVisit.id, _tooth).isNotEmpty) ...[
                  const SizedBox(height: CruSpace.s6),
                  CruLink(
                    label: "Undo this visit's change",
                    onPressed: () async {
                      final repo = ref.read(dentalRepositoryProvider);
                      for (final r in timeline.ownRows(writeVisit.id, _tooth)) {
                        await repo.deleteToothChartEntry(r.id);
                      }
                      refreshDentalPatient(ref, p.id);
                      if (mounted) setState(() => _draftFor = null);
                    },
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(height: CruSpace.s12),
          CruPickerField(
            label: 'Date',
            icon: CruIcons.calendar,
            value: writeVisit != null
                ? 'Visit · ${DentalFormat.shortDate(writeVisit.scheduledStart)}'
                : DentalFormat.date(_date),
            placeholder: 'Pick a date',
            trailing: writeVisit != null
                ? null
                : (DentalFormat.sameDay(_date, DateTime.now())
                      ? const CruInfoPill(text: 'Today')
                      : null),
            onTap: writeVisit != null
                ? () {}
                : () async {
                    final d = await pickDentalDate(
                      context,
                      initial: _date,
                      last: DateTime.now(),
                    );
                    if (d != null) _edit(() => _date = d);
                  },
          ),
          const SizedBox(height: CruSpace.s12),
          CruTextField(
            label: 'Notes',
            optional: true,
            controller: _notes,
            maxLines: 2,
            hint: 'Sensitive to cold, deep pocket distal…',
            textCapitalization: TextCapitalization.sentences,
            onChanged: (_) => _edit(() {}),
          ),
          if (_notice != null) ...[
            const SizedBox(height: CruSpace.s8),
            Text(_notice!, style: CruType.subhead.tint(c.redText)),
          ],
          if (_carryNote != null) ...[
            const SizedBox(height: CruSpace.s8),
            Text(_carryNote!, style: CruType.subhead.tint(c.amberText)),
          ],
          const SizedBox(height: CruSpace.s14),
          Row(
            children: [
              if (_dirty)
                CruLink(
                  label: 'Undo changes',
                  onPressed: () => setState(() => _draftFor = null),
                ),
              const Spacer(),
              CruButton(
                label: _saving ? 'Saving…' : 'Save finding',
                onPressed: _dirty && !_saving ? _save : null,
              ),
            ],
          ),
        ],
      ),
    );

    final endoCard = _EndoCard(
      record: endo,
      onOpen: () => showEndoDialog(context, p, existing: endo, tooth: _tooth),
    );
    final perioCard = _PerioCard(
      spec: spec,
      perio: perio,
      examAt: exam?.recordedAt,
      onOpen: _openPerio,
    );

    const gap = SizedBox(height: CruSpace.s16, width: CruSpace.s16);
    final middle = fill
        ? CustomScrollView(
            slivers: [
              SliverToBoxAdapter(child: tiles),
              const SliverToBoxAdapter(child: gap),
              // History and Plan share what the tiles leave. On a short
              // window they keep a readable height and the column scrolls.
              SliverLayoutBuilder(
                builder: (context, constraints) => SliverToBoxAdapter(
                  child: SizedBox(
                    height: math.max(
                      400,
                      constraints.viewportMainAxisExtent -
                          constraints.precedingScrollExtent,
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Expanded(child: historyCard),
                        gap,
                        Expanded(child: planCard),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          )
        : Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [tiles, gap, historyCard, gap, planCard],
          );
    final right = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        record,
        gap,
        endoCard,
        gap,
        perioCard,
        ToothImagesStrip(patient: p, tooth: int.tryParse(_tooth) ?? 0),
      ],
    );
    final body = LayoutBuilder(
      builder: (context, constraints) {
        final w = constraints.maxWidth;
        if (fill) {
          // Full height: the side columns scroll on their own.
          return Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SingleChildScrollView(child: left),
              gap,
              Expanded(child: middle),
              gap,
              SizedBox(width: 340, child: SingleChildScrollView(child: right)),
            ],
          );
        }
        if (w >= 720) {
          return Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              left,
              gap,
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [middle, gap, right],
                ),
              ),
            ],
          );
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Phones: the tooth column takes the full width.
            w < 600
                ? SizedBox(width: w, child: left.child)
                : Center(child: left),
            gap,
            middle,
            gap,
            right,
          ],
        );
      },
    );

    final size = MediaQuery.sizeOf(context);
    // Phones: the dialog fills the screen.
    final phone = !usesDesktopLayout(context);

    // Phones: header and section switch stay put; the sections slide
    // sideways instead of one long scroll down.
    Widget phonePages() {
      final inset = MediaQuery.paddingOf(context);
      Widget page(List<Widget> children) => SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(
          CruSpace.s12,
          CruSpace.s12,
          CruSpace.s12,
          inset.bottom + CruSpace.s16,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: children,
        ),
      );
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: EdgeInsets.fromLTRB(
              CruSpace.s12,
              inset.top + CruSpace.s8,
              CruSpace.s12,
              0,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                header,
                const SizedBox(height: CruSpace.s12),
                Center(
                  child: CruSegmentedControl<int>(
                    semanticLabel: 'Section',
                    segments: const [
                      CruSegment(0, 'Tooth'),
                      CruSegment(1, 'Finding'),
                      CruSegment(2, 'History'),
                      CruSegment(3, 'More'),
                    ],
                    selected: _page,
                    onChanged: (i) {
                      setState(() => _page = i);
                      _pager.animateToPage(
                        i,
                        duration: const Duration(milliseconds: 250),
                        curve: Curves.easeOutCubic,
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
          Expanded(
            child: PageView(
              controller: _pager,
              onPageChanged: (i) => setState(() => _page = i),
              children: [
                page([left.child!]),
                page([tiles, gap, record]),
                page([historyCard, gap, planCard]),
                page([
                  endoCard,
                  gap,
                  perioCard,
                  ToothImagesStrip(
                    patient: p,
                    tooth: int.tryParse(_tooth) ?? 0,
                  ),
                ]),
              ],
            ),
          ),
        ],
      );
    }

    return PopScope(
      canPop: !_dirty,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        if (await _discardOk() && context.mounted) Navigator.of(context).pop();
      },
      child: CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.enter, control: true): () {
            if (_dirty && !_saving) _save();
          },
        },
        child: Dialog(
          backgroundColor: c.canvas,
          surfaceTintColor: c.canvas.withValues(alpha: 0),
          insetPadding: phone
              ? EdgeInsets.zero
              : const EdgeInsets.all(CruSpace.s24),
          shape: phone
              ? const RoundedRectangleBorder()
              : cruShape(CruRadius.card, side: BorderSide(color: c.cardBorder)),
          clipBehavior: Clip.antiAlias,
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: phone ? size.width : _pageWidth,
              maxHeight: phone ? size.height : size.height - CruSpace.s24 * 2,
            ),
            child: phone && !fill
                ? phonePages()
                : fill
                ? Padding(
                    padding: const EdgeInsets.all(CruSpace.s16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        header,
                        gap,
                        Expanded(child: body),
                      ],
                    ),
                  )
                : SingleChildScrollView(
                    padding: phone
                        ? EdgeInsets.fromLTRB(
                            CruSpace.s12,
                            MediaQuery.paddingOf(context).top + CruSpace.s8,
                            CruSpace.s12,
                            MediaQuery.paddingOf(context).bottom + CruSpace.s16,
                          )
                        : const EdgeInsets.all(CruSpace.s16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [header, gap, body],
                    ),
                  ),
          ),
        ),
      ),
    );
  }

  /// What the picked surfaces are shaded in: decay amber, work done
  /// green, otherwise the accent.
  Color _tone(CruColors c) {
    if (_condition == ToothCondition.caries ||
        _condition == ToothCondition.fractured) {
      return c.amberText;
    }
    if (_treatment != null || _condition == ToothCondition.restored) {
      return c.greenText;
    }
    return c.accent;
  }
}
