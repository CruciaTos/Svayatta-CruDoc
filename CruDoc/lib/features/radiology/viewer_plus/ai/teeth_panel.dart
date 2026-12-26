import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:uuid/uuid.dart';

import 'package:doctor_management_app/core/services/ai_consent.dart';
import 'package:doctor_management_app/core/utils/app_notice.dart';
import 'package:doctor_management_app/features/dental/data/repositories/dental_repository.dart';
import 'package:doctor_management_app/features/dental/data/models/tooth_chart_entry_model.dart';
import 'package:doctor_management_app/features/dental/domain/dental_chart.dart';
import 'package:doctor_management_app/features/dental/domain/tooth_numbering.dart';
import 'package:doctor_management_app/features/dental/presentation/desktop/dental_ui.dart'
    show DentalChoiceChip, DentalFormat;
import 'package:doctor_management_app/features/dental/presentation/providers/chart_session_providers.dart';
import 'package:doctor_management_app/features/dental/presentation/providers/dental_desktop_providers.dart';
import 'package:doctor_management_app/features/dental/presentation/providers/dental_providers.dart';
import 'package:doctor_management_app/features/dental/records/dental_records_repo.dart';
import 'package:doctor_management_app/features/radiology/ai/rad_ai.dart';
import 'package:doctor_management_app/features/radiology/ai/xray_ai_server.dart';
import 'package:doctor_management_app/features/radiology/ai/xray_send.dart';
import 'package:doctor_management_app/features/radiology/data/radiology_models.dart';
import 'package:doctor_management_app/features/radiology/data/radiology_providers.dart';
import 'package:doctor_management_app/features/radiology/data/tooth_marks.dart';
import 'package:doctor_management_app/features/radiology/presentation/radiology_ui.dart';
import 'package:doctor_management_app/features/radiology/viewer/finding_dialog.dart';
import 'package:doctor_management_app/features/radiology/viewer/mark_motion.dart';
import 'package:doctor_management_app/features/radiology/viewer/side_panel.dart';
import 'package:doctor_management_app/features/radiology/viewer/viewer_export.dart';
import 'package:doctor_management_app/features/radiology/viewer/viewer_icons.dart';
import 'package:doctor_management_app/features/radiology/viewer/viewer_pane.dart';
import 'package:doctor_management_app/features/radiology/viewer_plus/ai/ai_panels.dart';
import 'package:doctor_management_app/features/radiology/viewer_plus/ai/tooth_strip.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

/// The area being looked at, in the list and on the image; null shows all.
/// Forgotten when the viewer closes.
final radAreaProvider = StateProvider.autoDispose<RadArea?>((ref) => null);

/// What was found on each tooth of the study: marked by hand, measured, or
/// suggested by the AI for the dentist to accept.
class RadTeethPanel extends ConsumerStatefulWidget {
  const RadTeethPanel({
    super.key,
    required this.host,
    required this.study,
    required this.pane,
    this.readOnly = false,
  });

  final RadSidePanelHost host;
  final RadStudy study;
  final RadPane pane;

  /// An earlier study, shown to compare.
  final bool readOnly;

  @override
  ConsumerState<RadTeethPanel> createState() => _RadTeethPanelState();
}

class _RadTeethPanelState extends ConsumerState<RadTeethPanel>
    with TickerProviderStateMixin {
  bool _running = false;

  /// Cards and strip arrive in the order the boxes do. A card moved to
  /// another tooth folds away under the old one and opens under the new.
  late final RadMarkMotion _motion;

  @override
  void initState() {
    super.initState();
    _motion = RadMarkMotion(
      this,
      delayOf: radCardDelay,
      keyOf: (m) => '${m.tooth}/${m.id}',
      lines: false,
    );
  }

  @override
  void dispose() {
    _motion.dispose();
    super.dispose();
  }

  /// Being written to the chart, so a second tap can't write it twice.
  final Set<String> _charting = {};

  /// Only this tooth's findings, picked on the strip.
  String? _only;

  // ───────────────────────────── AI reading ─────────────────────────────

  Future<void> _read() async {
    final p = widget.pane;
    if (!p.hasImage) return;
    setState(() => _running = true);
    // Kept: the panel can be closed while the answer is still on its way, so
    // the viewer says how it ended.
    final host = widget.host;
    final ai = ref.read(radAiProviderProvider);
    final image = (studyId: p.studyId, imageId: p.imageId);
    final modality = widget.study.modality == RadModality.other
        ? 'Dental X-Ray'
        : widget.study.modality.label;
    var sent = false;
    try {
      // The whole image, turned as shown but not zoomed: the AI's boxes are
      // parts of it, and the marks are drawn on the whole image.
      final turns = p.quarterTurns, flipH = p.flipH, flipV = p.flipV;
      final view = await _asShown(p);
      if (view == null) {
        throw const XrayNotSent('This image could not be read.');
      }
      final ui.Image? toSend;
      try {
        if (!mounted) return;
        toSend = await prepareXrayToSend(
          context,
          ref,
          patientId: widget.study.patientId,
          image: view,
        );
      } finally {
        view.dispose();
      }
      if (toSend == null) return;
      // What our own server looks for, to say so when it finds nothing.
      final looked = RadAiKind.inWords(
        mounted
            ? ref.read(xrayAiStatusProvider).value?.kinds ?? const []
            : const [],
      );
      // The dentist has said yes: the viewer shows it being read.
      sent = true;
      host.setAiReading(image);
      final png = await radEncodePng(toSend);
      toSend.dispose();
      if (png == null) throw const XrayNotSent('This image could not be read.');

      final findings = [
        for (final f in await ai.secondRead(png, modality: modality))
          f.box == null
              ? f
              : f.copyWith(
                  box: boxOnImage(
                    f.box!,
                    quarterTurns: turns,
                    flipH: flipH,
                    flipV: flipV,
                  ),
                ),
      ];
      final id = const Uuid().v4();
      final at = DateTime.now().millisecondsSinceEpoch;
      // Counted as the panel will show them: not the very unsure ones, and
      // not what the dentist has already.
      var suggestions = 0, again = 0;
      await host.changeStudy(
        (s) {
          // Made again if the save has to be tried again: never added twice.
          final reads = [
            for (final r in s.aiReads)
              if (r['id'] != id) r,
          ];
          final marked = radMarkRepeats(
            s.copyWith(aiReads: reads),
            image.imageId,
            findings,
          );
          final sure = marked.where((f) => f.confidence >= kShowSuggestionFrom);
          again = sure.where((f) => f.status == kRepeatStatus).length;
          suggestions = sure.length - again;
          return s.copyWith(
            aiReads: [
              ...reads,
              {
                'id': id,
                'imageId': image.imageId,
                'at': at,
                'model': ai.model,
                'findings': [for (final f in marked) f.toJson()],
              },
            ],
          );
        },
        audit: 'Ran AI second read',
        detail: '${findings.length} findings from ${ai.model}',
      );
      host.aiReadEnded(
        image,
        suggestions: suggestions,
        message: suggestions > 0
            ? '$suggestions ${suggestions == 1 ? 'suggestion' : 'suggestions'} '
                  'to check'
            : again > 0
            ? 'No new suggestions to check.'
            : looked.isEmpty
            ? 'The AI found nothing to point out. Check the image yourself.'
            : 'Nothing found. Looked for $looked only.',
      );
    } catch (e) {
      host.aiReadEnded(
        image,
        failed: true,
        message: e is AiConsentRequired || e is XrayNotSent
            ? '$e'
            : e is FormatException
            ? "The AI's answer couldn't be read, so this X-ray was not "
                  'checked. Try again.'
            : "Couldn't reach the AI. This X-ray was not checked.",
      );
    } finally {
      if (sent) host.setAiReading(null);
      if (mounted) setState(() => _running = false);
    }
  }

  /// The whole image at its own size, turned and flipped as on screen.
  Future<ui.Image?> _asShown(RadPane p) async {
    final full = await p.renderFull();
    if (full == null) return null;
    if (p.quarterTurns % 4 == 0 && !p.flipH && !p.flipV) return full;
    final w = full.width.toDouble(), h = full.height.toDouble();
    final sideways = p.quarterTurns.isOdd;
    final rec = ui.PictureRecorder();
    Canvas(rec)
      ..translate(sideways ? h / 2 : w / 2, sideways ? w / 2 : h / 2)
      ..rotate(p.quarterTurns % 4 * math.pi / 2)
      ..scale(p.flipH ? -1 : 1, p.flipV ? -1 : 1)
      ..drawImage(full, Offset(-w / 2, -h / 2), Paint());
    final picture = rec.endRecording();
    try {
      return await picture.toImage(
        sideways ? full.height : full.width,
        sideways ? full.width : full.height,
      );
    } finally {
      picture.dispose();
      full.dispose();
    }
  }

  // ───────────────────────────── Changes ─────────────────────────────

  Future<void> _change(
    RadToothMark m,
    RadAiFinding? Function(RadAiFinding f) change,
    String audit,
  ) => widget.host.changeStudy(
    (s) => radChangeFinding(s, m.id, change),
    audit: audit,
    detail: '${m.tooth.isEmpty ? '' : 'Tooth ${m.tooth}: '}${m.text}',
  );

  /// The tooth chart row that says what [m] says.
  ToothChartEntryModel _chartRow(RadToothMark m) {
    final f = m.finding;
    final patientId = widget.study.patientId;
    final visit = chartWriteVisit(ref, patientId);
    final now = DateTime.now();
    final chart = radChartFor(f.kind);
    final surfaces = [
      for (final ch in f.surface.toUpperCase().split('')) ?kRadSurfaces[ch],
    ];
    return ToothChartEntryModel(
      id: const Uuid().v4(),
      doctorId: ref.read(dentalDoctorIdProvider),
      patientId: patientId,
      toothNumber: f.tooth,
      condition: chart.condition?.name,
      treatment: chart.treatment?.name,
      surface: surfaces.isEmpty ? null : surfaces.join(','),
      visitId: visit?.id,
      baseEntryId: chartBaseFor(ref, patientId, visit, f.tooth),
      notes: m.source == RadMarkSource.ai
          ? 'AI (reviewed): ${m.text}'
          : 'From the X-ray: ${m.text}',
      recordedAt: visit?.scheduledStart ?? now,
      createdAt: now,
      updatedAt: now,
      syncStatus: 'pending',
    );
  }

  /// The repository tells the chart of its own writes, so a panel that has
  /// gone need not.
  void _refreshChart() {
    if (mounted) refreshDentalPatient(ref, widget.study.patientId);
  }

  /// Writes the finding to the patient's tooth chart. Gives the entry's id.
  Future<String> _writeChart(RadToothMark m) async {
    final row = _chartRow(m);
    await ref.read(dentalRepositoryProvider).saveToothChartEntry(row);
    _refreshChart();
    return row.id;
  }

  /// The chart row a finding made, if the chart still has it.
  Future<ToothChartEntryModel?> _chartEntry(
    DentalRepository repo,
    RadAiFinding f,
  ) async => f.chartId.isEmpty
      ? null
      : (await repo.getToothChartForPatient(
          widget.study.patientId,
        )).where((e) => e.id == f.chartId).firstOrNull;

  /// Puts a corrected finding in the chart in place of the old one, and gives
  /// the entry's id: '' when it is not in the chart any more.
  Future<String> _rechart(RadToothMark old, RadToothMark next) async {
    final repo = ref.read(dentalRepositoryProvider);
    if (!_canChart(next)) {
      final messenger = ScaffoldMessenger.maybeOf(context);
      await repo.deleteToothChartEntry(old.finding.chartId);
      _refreshChart();
      messenger?.showIsland(
        const SnackBar(
          content: Text(
            'The tooth chart has no place for this, so it was taken off it.',
          ),
        ),
      );
      return '';
    }
    // Made first: nothing may be read from the panel once it has gone.
    final row = _chartRow(next);
    final had = await _chartEntry(repo, old.finding);
    // Taken off the chart since: it is not put back.
    if (had == null) return '';
    final sameTooth = had.toothNumber == row.toothNumber;
    await repo.saveToothChartEntry(
      sameTooth
          ? had.copyWith(
              condition: row.condition,
              clearCondition: row.condition == null,
              treatment: row.treatment,
              clearTreatment: row.treatment == null,
              surface: row.surface,
              clearSurface: row.surface == null,
              notes: row.notes,
              syncStatus: 'pending',
            )
          : row,
    );
    if (!sameTooth) await repo.deleteToothChartEntry(had.id);
    _refreshChart();
    return sameTooth ? had.id : row.id;
  }

  /// Accepts an AI suggestion; one with a tooth goes to the chart too. With no
  /// tooth number the dentist picks it first; closing that changes nothing.
  Future<void> _accept(RadToothMark m) => _once(m, () async {
    final asked = m.tooth.isEmpty;
    var mark = m;
    if (asked) {
      final next = await askRadFinding(context, m.finding);
      if (next == null || !mounted) return;
      mark = RadToothMark(imageId: m.imageId, source: m.source, finding: next);
    }
    final chart = _canChart(mark) && mark.finding.chartId.isEmpty
        ? await _writeChart(mark)
        : mark.finding.chartId;
    await _change(
      mark,
      (f) => (asked ? mark.finding : f).copyWith(
        status: 'accepted',
        chartId: chart,
      ),
      'Accepted AI finding',
    );
  });

  Future<void> _addToChart(RadToothMark m) => _once(m, () async {
    final chart = await _writeChart(m);
    await _change(m, (f) => f.copyWith(chartId: chart), 'Added to the chart');
  });

  /// Turns a suggestion down, or takes a hand mark away; what it put in the
  /// chart goes with it. The message can put both back.
  Future<void> _remove(RadToothMark m) => _once(m, () async {
    // Kept: the panel can be gone when Undo is tapped.
    final host = widget.host;
    final repo = ref.read(dentalRepositoryProvider);
    final messenger = ScaffoldMessenger.maybeOf(context);
    final entry = await _chartEntry(repo, m.finding);
    if (m.finding.chartId.isNotEmpty) {
      await repo.deleteToothChartEntry(m.finding.chartId);
      _refreshChart();
    }
    final ai = m.source == RadMarkSource.ai;
    await _change(
      m,
      ai ? (f) => f.copyWith(status: 'rejected', chartId: '') : (_) => null,
      ai ? 'Rejected AI finding' : 'Removed a finding',
    );
    messenger
      ?..hideCurrentSnackBar()
      ..showIsland(
        SnackBar(
          content: Text(ai ? 'Suggestion rejected' : 'Finding removed'),
          behavior: SnackBarBehavior.floating,
          persist: false,
          action: SnackBarAction(
            label: 'Undo',
            onPressed: () => unawaited(_putBack(host, repo, m, entry)),
          ),
        ),
      );
  });

  static Future<void> _putBack(
    RadSidePanelHost host,
    DentalRepository repo,
    RadToothMark m,
    ToothChartEntryModel? entry,
  ) async {
    if (entry != null) {
      await repo.saveToothChartEntry(
        entry.copyWith(isDeleted: false, syncStatus: 'pending'),
      );
    }
    await host.changeStudy(
      (s) => m.source == RadMarkSource.ai
          ? radChangeFinding(s, m.id, (_) => m.finding)
          : radWithHandMark(s, m.imageId, m.finding),
      audit: 'Put a finding back',
      detail: '${m.tooth.isEmpty ? '' : 'Tooth ${m.tooth}: '}${m.text}',
    );
  }

  Future<void> _edit(RadToothMark m) async {
    final next = await askRadFinding(context, m.finding);
    if (next == null || !mounted) return;
    // Saved with nothing changed: nothing to do.
    if (jsonEncode(next.toJson()) == jsonEncode(m.finding.toJson())) return;
    await _once(m, () async {
      final chart = m.finding.chartId.isEmpty
          ? ''
          : await _rechart(
              m,
              RadToothMark(imageId: m.imageId, source: m.source, finding: next),
            );
      await _change(
        m,
        (f) => next.copyWith(
          status: m.waiting ? 'edited' : f.status,
          chartId: chart,
        ),
        'Edited a finding',
      );
    });
  }

  Future<void> _once(RadToothMark m, Future<void> Function() work) async {
    if (!_charting.add(m.id)) return;
    try {
      await work();
    } catch (_) {
      if (mounted) radToast(context, "Couldn't save that. Try again.");
    } finally {
      _charting.remove(m.id);
      if (mounted) setState(() {});
    }
  }

  bool _canChart(RadToothMark m) =>
      widget.study.patientId.isNotEmpty && radCanChart(m.finding);

  // ───────────────────────────── Layout ─────────────────────────────

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    final numbering =
        ref.watch(toothNumberingProvider).value ?? ToothNumbering.fdi;
    final all = radToothMarks(widget.study).where(radShowsMark).toList();
    final areas = radAreasIn(all);
    final area = radActiveArea(all, ref.watch(radAreaProvider));
    final marks = radInArea(all, area);
    _motion.update(
      marks,
      scene: widget.study.id,
      still: CruMotion.of(context) == Duration.zero,
      order: radScreenOrder(widget.pane),
    );
    return ListenableBuilder(
      listenable: _motion,
      builder: (context, _) => _list(c, numbering, marks, areas, area),
    );
  }

  Widget _list(
    CruColors c,
    ToothNumbering numbering,
    List<RadToothMark> marks,
    Set<RadArea> areas,
    RadArea? area,
  ) {
    // Includes cards still folding away.
    final items = _motion.items;
    final only = items.any((i) => i.mark.tooth == _only) ? _only : null;
    final teeth = <String, List<RadMarkItem>>{};
    for (final i in items) {
      if (only != null && i.mark.tooth != only) continue;
      final t = DentalChart.isValid(i.mark.tooth) ? i.mark.tooth : '';
      (teeth[t] ??= []).add(i);
    }
    return ListView(
      padding: const EdgeInsets.all(CruSpace.s12),
      children: [
        RadToothStrip(
          key: ValueKey(widget.study.id),
          // A tooth takes its colour when its card's turn comes.
          marks: [
            for (final i in items)
              if (!i.leaving && _motion.look(i).started) i.mark,
          ],
          selected: only,
          numbering: numbering,
          onSelect: (t) => _pickTooth(t, only, marks),
        ),
        if (!widget.readOnly) ...[
          const SizedBox(height: CruSpace.s12),
          CruButton(
            label: 'Mark a finding',
            icon: RadViewerIcons.finding,
            kind: CruButtonKind.secondary,
            expand: true,
            onPressed: widget.host.startMarking,
          ),
          const SizedBox(height: CruSpace.s8),
          ..._ai(c),
        ],
        if (items.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: CruSpace.s16),
            child: Text(
              widget.readOnly
                  ? 'No findings on this study.'
                  : 'Nothing marked yet.',
              style: CruType.text.tint(c.label2),
            ),
          )
        else ...[
          _group(
            const ValueKey('show'),
            items,
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Only worth picking between two or more.
                if (areas.length >= 2) ...[
                  const SizedBox(height: CruSpace.s12),
                  Wrap(
                    spacing: CruSpace.s8,
                    runSpacing: CruSpace.s8,
                    children: [
                      for (final a in [null, ...RadArea.values])
                        if (a == null || areas.contains(a))
                          DentalChoiceChip(
                            label: a?.label ?? 'All',
                            selected: a == area,
                            onTap: () =>
                                ref.read(radAreaProvider.notifier).state = a,
                          ),
                    ],
                  ),
                ],
                const SizedBox(height: CruSpace.s8),
                CruSwitchRow(
                  title: 'Show on the image',
                  value: ref.watch(radShowMarksProvider),
                  onChanged: (v) =>
                      ref.read(radShowMarksProvider.notifier).state = v,
                ),
                const SizedBox(height: CruSpace.s8),
              ],
            ),
          ),
          Column(
            key: const ValueKey('cards'),
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final e in teeth.entries) _card(e.key, e.value, numbering),
            ],
          ),
        ],
      ],
    );
  }

  /// Something that comes and goes with [items] as a whole.
  Widget _group(Key key, List<RadMarkItem> items, Widget child) {
    final looks = [for (final i in items) _motion.look(i)];
    return _Arrive(
      key: key,
      appear: looks.map((l) => l.appear).reduce(math.max),
      gone: looks.map((l) => l.gone).reduce(math.min),
      unfold: items.every((i) => i.moved),
      child: child,
    );
  }

  /// One tooth's card. A new one comes in as a whole; rows added to it after
  /// its first come in on their own turn.
  Widget _card(
    String tooth,
    List<RadMarkItem> items,
    ToothNumbering numbering,
  ) {
    final looks = [for (final i in items) _motion.look(i)];
    final appear = looks.map((l) => l.appear).reduce(math.max);
    final gone = looks.map((l) => l.gone).reduce(math.min);
    return _group(
      ValueKey(tooth),
      items,
      Padding(
        padding: const EdgeInsets.only(bottom: CruSpace.s8),
        child: _ToothCard(
          tooth: tooth,
          numbering: numbering,
          rows: [
            for (var i = 0; i < items.length; i++)
              _Arrive(
                key: ValueKey(items[i].key),
                appear: appear <= 0 ? 0 : looks[i].appear / appear,
                gone: gone >= 1 ? 0 : (looks[i].gone - gone) / (1 - gone),
                unfold: items[i].moved,
                child: Padding(
                  padding: const EdgeInsets.only(top: CruSpace.s8),
                  child: IgnorePointer(
                    ignoring: items[i].leaving,
                    child: _row(items[i]),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  /// Picking a tooth on the strip lists its cards and picks its box on this
  /// image; tapping it again lets both go.
  void _pickTooth(String tooth, String? only, List<RadToothMark> marks) {
    final on = tooth != only;
    setState(() => _only = on ? tooth : null);
    final picked = widget.host.selectedMark;
    final here = [
      for (final m in marks)
        if (m.tooth == tooth &&
            m.imageId == widget.pane.imageId &&
            m.finding.box != null &&
            m.source != RadMarkSource.measured)
          m,
    ];
    final held = here.where((m) => m.id == picked).firstOrNull;
    final next = on ? (held == null ? here.firstOrNull : null) : held;
    if (next != null) widget.host.openMark(next, stay: true);
  }

  List<Widget> _ai(CruColors c) {
    final on = ref.watch(radSettingsProvider).value?.ai('secondRead') ?? false;
    if (!on) {
      return [
        Text(
          'The AI check is off. Turn it on in Settings, AI assistance.',
          style: CruType.caption.tint(c.label2),
        ),
        const SizedBox(height: CruSpace.s8),
      ];
    }
    final connected = ref.watch(radAiProviderProvider).connected;
    final reading = _running || widget.host.aiReading != null;
    // Our own server says what it can do; null when there is none.
    final own = ref.watch(xrayAiStatusProvider).value;
    final notReady = own != null && own.findings == null;
    final reads = own?.findings?.modalities ?? const [];
    final otherXray =
        reads.isNotEmpty && !reads.contains(widget.study.modality.short);
    final note = widget.host.aiNote(widget.study.id, widget.pane.imageId);
    Widget line(String text, {Color? color, double top = CruSpace.s6}) =>
        Padding(
          padding: EdgeInsets.only(top: top),
          child: Text(text, style: CruType.caption.tint(color ?? c.label2)),
        );
    return [
      RadAiActionButton(
        label: reading ? 'Reading the X-ray…' : 'Check with AI',
        onPressed: connected && !notReady && !otherXray && !reading
            ? _read
            : null,
        busy: reading,
        expand: true,
      ),
      if (!connected)
        line('The X-ray AI is not connected yet.')
      else if (notReady)
        line("The X-ray AI is not ready, or can't be reached.")
      else if (otherXray)
        line('${const XrayAiException(422, code: 'modality')}')
      else if (own?.findings?.unproven ?? false)
        line('This is a test model. Check every suggestion.'),
      if (connected && widget.study.patientId.isNotEmpty)
        _ConsentLine(patientId: widget.study.patientId),
      if (note != null)
        line(
          note.text,
          color: note.failed ? c.amberText : null,
          top: CruSpace.s8,
        ),
    ];
  }

  Widget _row(RadMarkItem item) {
    final m = item.mark;
    final busy = item.leaving || _charting.contains(m.id);
    final measured = m.source == RadMarkSource.measured;
    return _FindingRow(
      mark: m,
      selected: widget.host.selectedMark == m.id,
      // A measured level is drawn by the measuring tools themselves.
      onOpen: measured && m.imageId == widget.pane.imageId
          ? null
          : () => widget.host.openMark(m),
      actions: widget.readOnly || measured
          ? const []
          : [
              if (m.waiting) ...[
                CruCapsuleButton(
                  label: 'Accept',
                  icon: CruIcons.check,
                  onPressed: busy ? null : () => _accept(m),
                ),
                CruCapsuleButton(
                  label: 'Reject',
                  icon: CruIcons.close,
                  onPressed: busy ? null : () => _remove(m),
                ),
              ] else if (m.finding.chartId.isNotEmpty)
                const _InChart()
              else if (_canChart(m))
                CruCapsuleButton(
                  label: 'Add to chart',
                  icon: CruIcons.plus,
                  onPressed: busy ? null : () => _addToChart(m),
                ),
            ],
      onEdit: widget.readOnly || measured
          ? null
          : () {
              if (!_charting.contains(m.id)) _edit(m);
            },
      onRemove: widget.readOnly || measured || m.waiting
          ? null
          : () => _remove(m),
    );
  }
}

class _InChart extends StatelessWidget {
  const _InChart();

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    return CruPill(
      text: 'In the chart',
      icon: CruIcons.check,
      background: c.greenTint,
      foreground: c.greenText,
    );
  }
}

/// One tooth: its number and name, and each finding on it.
class _ToothCard extends StatelessWidget {
  const _ToothCard({
    required this.tooth,
    required this.numbering,
    required this.rows,
  });

  final String tooth;
  final ToothNumbering numbering;
  final List<Widget> rows;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    final name = tooth.isEmpty ? 'No tooth picked' : DentalChart.name(tooth);
    return Container(
      padding: const EdgeInsets.all(CruSpace.s12),
      decoration: ShapeDecoration(
        color: c.inset,
        shape: cruShape(CruRadius.control),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              if (tooth.isNotEmpty) ...[
                Text(
                  toothLabel(tooth, numbering),
                  style: CruType.headline.tabular.tint(c.label),
                ),
                const SizedBox(width: CruSpace.s8),
              ],
              Expanded(
                child: Text(
                  '${name[0].toUpperCase()}${name.substring(1)}',
                  overflow: TextOverflow.ellipsis,
                  style: CruType.caption.tint(c.label2),
                ),
              ),
            ],
          ),
          ...rows,
        ],
      ),
    );
  }
}

class _FindingRow extends StatelessWidget {
  const _FindingRow({
    required this.mark,
    required this.selected,
    required this.onOpen,
    required this.actions,
    required this.onEdit,
    required this.onRemove,
  });

  final RadToothMark mark;
  final bool selected;
  final VoidCallback? onOpen;
  final List<Widget> actions;
  final VoidCallback? onEdit;
  final VoidCallback? onRemove;

  Widget _sure(CruColors c) {
    final sure = mark.finding.confidence;
    return CruPill(
      icon: CruIcons.sparkle,
      text: mark.waiting && sure < kLikelyFrom
          ? 'Look closely ${(sure * 100).round()}%'
          : 'AI ${(sure * 100).round()}%',
      background: c.aiTint,
      foreground: c.ai,
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    final ai = mark.source == RadMarkSource.ai;
    final dot = switch (mark.finding.kind.group) {
      _ when mark.waiting => c.ai,
      RadToothGroup.problem => c.amber,
      RadToothGroup.treated => c.green,
      RadToothGroup.missing => c.label3,
    };
    return Container(
      padding: const EdgeInsets.fromLTRB(
        CruSpace.s12,
        CruSpace.s8,
        CruSpace.s4,
        CruSpace.s8,
      ),
      decoration: ShapeDecoration(
        color: c.surface,
        shape: cruShape(
          CruRadius.iconTile,
          side: BorderSide(color: selected ? c.label : c.cardBorder),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Semantics(
                  selected: selected,
                  child: CruPressable(
                    onTap: onOpen,
                    scaleOnPress: false,
                    semanticLabel: '${mark.text}, show on the image',
                    builder: (context, hovered) => Row(
                      children: [
                        AnimatedContainer(
                          duration: CruMotion.of(context),
                          curve: CruMotion.curve,
                          width: CruSize.statusDot,
                          height: CruSize.statusDot,
                          decoration: ShapeDecoration(
                            color: dot,
                            shape: const CircleBorder(),
                          ),
                        ),
                        const SizedBox(width: CruSpace.s8),
                        Expanded(
                          child: Text(
                            mark.text,
                            style: CruType.callout.tabular.tint(c.label),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              if (onEdit != null)
                CruIconButton(
                  icon: CruIcons.pen,
                  size: CruSize.capsule,
                  iconSize: 16,
                  semanticLabel: 'Edit ${mark.text}',
                  tooltip: 'Edit',
                  onPressed: onEdit,
                ),
              if (onRemove != null)
                CruIconButton(
                  icon: CruIcons.close,
                  size: CruSize.capsule,
                  iconSize: 16,
                  semanticLabel: 'Remove ${mark.text}',
                  tooltip: 'Remove',
                  onPressed: onRemove,
                ),
            ],
          ),
          _Swap(
            child: Column(
              key: ValueKey((mark.waiting, mark.finding.chartId.isNotEmpty)),
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (ai || actions.isNotEmpty) ...[
                  const SizedBox(height: CruSpace.s8),
                  // Accept and Reject stay side by side, under how sure the
                  // AI is.
                  if (ai && mark.waiting) ...[
                    Align(alignment: Alignment.centerLeft, child: _sure(c)),
                    const SizedBox(height: CruSpace.s8),
                  ],
                  Wrap(
                    spacing: CruSpace.s8,
                    runSpacing: CruSpace.s8,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [if (ai && !mark.waiting) _sure(c), ...actions],
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Cross-fades to a new [child] (a new key) while the height changes with it.
class _Swap extends StatelessWidget {
  const _Swap({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final time = CruMotion.of(context);
    // AnimatedSize can't take a zero time.
    if (time == Duration.zero) return child;
    return ClipRect(
      child: AnimatedSize(
        duration: time,
        curve: CruMotion.curve,
        alignment: Alignment.topLeft,
        child: AnimatedSwitcher(
          duration: time,
          switchInCurve: CruMotion.curve,
          switchOutCurve: CruMotion.curve,
          // The one going out doesn't hold the height open.
          // Not clipped here, or a shorter one cuts off what is fading out;
          // the ClipRect above holds it to the moving height.
          layoutBuilder: (current, previous) => Stack(
            clipBehavior: Clip.none,
            children: [
              for (final p in previous)
                Positioned(
                  left: 0,
                  right: 0,
                  top: 0,
                  child: IgnorePointer(child: p),
                ),
              ?current,
            ],
          ),
          child: child,
        ),
      ),
    );
  }
}

/// Fades in and rises 8 px as it arrives; fades and folds away as it goes.
/// [unfold] opens its height too (it moved here, so the rest makes room).
class _Arrive extends StatelessWidget {
  const _Arrive({
    super.key,
    required this.appear,
    required this.gone,
    required this.unfold,
    required this.child,
  });

  final double appear, gone;
  final bool unfold;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final shown = appear.clamp(0.0, 1.0);
    final left = (1 - gone).clamp(0.0, 1.0);
    final height = left * (unfold ? shown : 1);
    return ClipRect(
      clipBehavior: height < 1 ? Clip.hardEdge : Clip.none,
      child: Align(
        alignment: Alignment.topCenter,
        heightFactor: height,
        child: Opacity(
          opacity: shown * left,
          child: Transform.translate(
            offset: Offset(0, unfold ? 0 : CruSpace.s8 * (1 - shown)),
            child: child,
          ),
        ),
      ),
    );
  }
}

/// What the patient said about the AI, and a way to change it.
class _ConsentLine extends ConsumerWidget {
  const _ConsentLine({required this.patientId});

  final String patientId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final consent = XrayAiConsent.of(
      ref
          .watch(
            patientRecordsProvider((
              patientId: patientId,
              kind: RecKind.aiConsent,
            )),
          )
          .value,
    );
    if (consent == null) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: CruSpace.s10),
      child: Row(
        children: [
          Expanded(
            child: Text(
              '${consent.guardian.isEmpty ? 'The patient' : consent.guardian} '
              '${consent.agreed ? 'agreed' : 'said no'} on '
              '${DentalFormat.date(consent.at)}',
              style: CruType.caption.tint(context.cru.label2),
            ),
          ),
          CruLink(
            label: 'Ask again',
            onPressed: () => askXrayAiConsent(context, patientId),
          ),
        ],
      ),
    );
  }
}
