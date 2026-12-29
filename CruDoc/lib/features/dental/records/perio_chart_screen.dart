import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart' hide Dialog, showDialog;
import 'package:doctor_management_app/core/ui/pop_from_below.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';

import 'package:doctor_management_app/core/layout/device_layout.dart';
import 'package:doctor_management_app/core/utils/store_policy.dart';
import 'package:doctor_management_app/features/dashboard/data/providers/doctor_identity_provider.dart';
import 'package:doctor_management_app/features/dental/domain/dental_chart.dart';
import 'package:doctor_management_app/features/dental/domain/tooth_numbering.dart';
import 'package:doctor_management_app/features/dental/presentation/desktop/dental_ui.dart';
import 'package:doctor_management_app/features/dental/records/dental_records_repo.dart';
import 'package:doctor_management_app/features/dental/records/perio_staging.dart';
import 'package:doctor_management_app/features/dental/records/srp_dialog.dart';
import 'package:doctor_management_app/features/dental/records/perio_voice_parser.dart';
import 'package:doctor_management_app/features/patients/data/models/patient.dart';
import 'package:doctor_management_app/features/radiology/data/radiology_models.dart';
import 'package:doctor_management_app/features/radiology/data/radiology_providers.dart';
import 'package:doctor_management_app/features/radiology/data/tooth_marks.dart';
import 'package:doctor_management_app/features/voice/presentation/voice_dialog_hook.dart';
import 'package:doctor_management_app/features/voice/services/speech_engine.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

// Sites per tooth are stored in this order: MB, B, DB, ML, L, DL.

const _molars = {
  '16',
  '17',
  '18',
  '26',
  '27',
  '28',
  '36',
  '37',
  '38',
  '46',
  '47',
  '48',
};

/// One tooth's perio findings, six sites each (MB, B, DB, ML, L, DL).
class PerioTooth {
  PerioTooth()
    : pd = List<int?>.filled(6, null),
      rec = List<int?>.filled(6, null),
      bop = List<bool>.filled(6, false),
      sup = List<bool>.filled(6, false);

  final List<int?> pd;

  /// Recession in mm (gingival margin below the CEJ; negative when above).
  final List<int?> rec;
  final List<bool> bop;
  final List<bool> sup;

  /// Miller class 0–3.
  int? mobility;

  /// Glickman class 1–4.
  int? furcation;
  bool missing = false;

  /// Clinical attachment level = probing depth + recession.
  int? cal(int site) => pd[site] == null ? null : pd[site]! + (rec[site] ?? 0);

  Map<String, dynamic> toJson() => {
    'pd': pd,
    'rec': rec,
    'bop': bop,
    'sup': sup,
    'mob': mobility,
    'furc': furcation,
    'missing': missing,
  };

  static PerioTooth fromJson(Object? j) {
    final t = PerioTooth();
    if (j is! Map) return t;
    List<Object?> l(String k) => j[k] is List ? j[k] as List : const [];
    for (var i = 0; i < 6; i++) {
      final pd = l('pd'), rec = l('rec'), bop = l('bop'), sup = l('sup');
      if (i < pd.length) t.pd[i] = (pd[i] as num?)?.toInt();
      if (i < rec.length) t.rec[i] = (rec[i] as num?)?.toInt();
      if (i < bop.length) t.bop[i] = bop[i] == true;
      if (i < sup.length) t.sup[i] = sup[i] == true;
    }
    t.mobility = (j['mob'] as num?)?.toInt();
    t.furcation = (j['furc'] as num?)?.toInt();
    t.missing = j['missing'] == true;
    return t;
  }
}

/// The numbers a perio exam is judged by.
class PerioSummary {
  PerioSummary(Map<String, PerioTooth> teeth) {
    for (final t in teeth.values) {
      if (t.missing) continue;
      var any = false;
      for (var s = 0; s < 6; s++) {
        final pd = t.pd[s];
        if (pd == null) continue;
        any = true;
        sites++;
        pdSum += pd;
        calSum += t.cal(s)!;
        if (t.bop[s]) bleeding++;
        if (pd >= 4) deep4++;
        if (pd >= 6) deep6++;
      }
      if (any) teethCharted++;
    }
  }

  int teethCharted = 0;
  int sites = 0;
  int pdSum = 0;
  int calSum = 0;
  int bleeding = 0;
  int deep4 = 0;
  int deep6 = 0;

  double? get meanPd => sites == 0 ? null : pdSum / sites;
  double? get meanCal => sites == 0 ? null : calSum / sites;
  double? get bopPct => sites == 0 ? null : bleeding * 100 / sites;
}

Map<String, PerioTooth> _teethOf(DentalRecord r) {
  final raw = r.data['teeth'];
  final out = <String, PerioTooth>{};
  for (final t in [...DentalChart.adultUpper, ...DentalChart.adultLower]) {
    out[t] = PerioTooth.fromJson(raw is Map ? raw[t] : null);
  }
  return out;
}

/// Summary of a saved perio exam (for cards and lists).
PerioSummary perioSummaryOf(DentalRecord r) => PerioSummary(_teethOf(r));

/// Plaque surfaces per tooth (order M, D, B, L), from `data['plaque']`.
Map<String, List<bool>> _plaqueOf(DentalRecord r) {
  final raw = r.data['plaque'];
  final out = <String, List<bool>>{};
  for (final t in [...DentalChart.adultUpper, ...DentalChart.adultLower]) {
    final v = raw is Map ? raw[t] : null;
    out[t] = List<bool>.generate(
      4,
      (i) => v is List && i < v.length && v[i] == true,
    );
  }
  return out;
}

/// Plaque index (O'Leary): surfaces with plaque ÷ (present teeth × 4).
class PlaqueSummary {
  PlaqueSummary(Map<String, PerioTooth> teeth, Map<String, List<bool>> plaque) {
    for (final e in teeth.entries) {
      if (e.value.missing) continue;
      presentTeeth++;
      for (final on in plaque[e.key] ?? const [false, false, false, false]) {
        if (on) withPlaque++;
      }
    }
  }

  int presentTeeth = 0;
  int withPlaque = 0;

  double? get pct =>
      presentTeeth == 0 ? null : withPlaque * 100 / (presentTeeth * 4);
}

/// Summary of a saved plaque index (for cards, lists and the trend).
PlaqueSummary plaqueSummaryOf(DentalRecord r) =>
    PlaqueSummary(_teethOf(r), _plaqueOf(r));

/// Full-screen periodontal chart: six sites per tooth, keyboard entry,
/// automatic attachment levels, exam history with a trend, and print.
class PerioChartScreen extends ConsumerStatefulWidget {
  const PerioChartScreen({
    super.key,
    required this.patient,
    this.embedded = false,
  });

  final Patient patient;

  /// Inside Charting's Perio tab: no page header of its own, the status
  /// and buttons in the tab's toolbar, root planing beside the history.
  final bool embedded;

  @override
  ConsumerState<PerioChartScreen> createState() => _PerioChartScreenState();
}

enum _Field { pd, rec }

/// Which grid the chart card shows: probing depths or the plaque index.
enum _ChartMode { pockets, plaque }

const _plaqueSurfaceNames = ['Mesial', 'Distal', 'Buccal', 'Lingual'];

class _Cursor {
  const _Cursor(this.tooth, this.lingual, this.pos, this.field);
  final String tooth;
  final bool lingual;

  /// 0–2, left to right on screen.
  final int pos;
  final _Field field;
}

class _PerioChartScreenState extends ConsumerState<PerioChartScreen> {
  DentalRecord? _record;
  Map<String, PerioTooth> _teeth = {};
  Map<String, List<bool>> _plaque = {};
  _ChartMode _mode = _ChartMode.pockets;
  final _notes = TextEditingController();
  _Cursor? _cursor;

  /// On the selected site's cell, to keep it in view.
  final _cursorKey = GlobalKey();
  Timer? _debounce;
  bool _saved = true;
  final _focus = FocusNode();

  RecKey get _key => (patientId: widget.patient.id, kind: RecKind.perio);

  @override
  void deactivate() {
    if (!_saved && (_debounce?.isActive ?? false)) {
      _debounce?.cancel();
      _saveNow();
    }
    super.deactivate();
  }

  @override
  void dispose() {
    _debounce?.cancel();
    if (_voiceOn || VoiceBus.perioListening.value) _voiceCleanup();
    _notes.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _load(DentalRecord? r) {
    setState(() {
      _record = r;
      _teeth = r == null ? {} : _teethOf(r);
      _plaque = r == null ? {} : _plaqueOf(r);
      _notes.text = r?.str('notes') ?? '';
      _cursor = null;
      _saved = true;
    });
  }

  /// A new exam carries over missing teeth from the last one.
  void _newExam(List<DentalRecord> exams) {
    final teeth = <String, PerioTooth>{
      for (final t in [...DentalChart.adultUpper, ...DentalChart.adultLower])
        t: PerioTooth(),
    };
    if (exams.isNotEmpty) {
      final last = _teethOf(exams.first);
      for (final e in last.entries) {
        teeth[e.key]!.missing = e.value.missing;
      }
    }
    final r = DentalRecord.create(widget.patient.id, RecKind.perio, {
      'teeth': {},
    });
    setState(() {
      _record = r;
      _teeth = teeth;
      _plaque = {};
      _notes.clear();
      _cursor = _Cursor(
        DentalChart.adultUpper.firstWhere((t) => !teeth[t]!.missing),
        false,
        0,
        _Field.pd,
      );
      _saved = false;
    });
    _schedule();
    _focus.requestFocus();
  }

  void _schedule() {
    _saved = false;
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 800), _saveNow);
  }

  Future<void> _saveNow() async {
    final r = _record;
    if (r == null) return;
    final updated = r.copyWith(
      data: {
        'teeth': {for (final e in _teeth.entries) e.key: e.value.toJson()},
        'plaque': {
          for (final t in _teeth.keys)
            t: _plaque[t] ?? List<bool>.filled(4, false),
        },
        'notes': _notes.text.trim(),
      },
    );
    _record = updated;
    await saveDentalRecord(ref, updated);
    if (mounted) setState(() => _saved = true);
  }

  /// Opens the AAP/EFP staging panel for the loaded exam, saving it first
  /// so the diagnosis is computed from what's actually on the chart.
  Future<void> _openStaging() async {
    final r = _record;
    if (r == null) return;

    await _saveNow();

    final dxKey = (patientId: widget.patient.id, kind: RecKind.perioDx);
    final dxs = await ref.read(patientRecordsProvider(dxKey).future);

    DentalRecord? existing;
    for (final d in dxs) {
      if (d.data['examId'] == r.id) {
        existing = d;
        break;
      }
    }

    if (!mounted) return;

    await showDialog<void>(
      context: context,
      builder: (_) => DentalPanelDialog(
        title: 'Stage and grade',
        width: 1000,
        body: PerioStagingPanel(
          exam: r,
          existing: existing,
          patient: widget.patient,
          measured: radWorstBoneLoss(
            _studies,
            without: {
              for (final t in _teeth.entries)
                if (t.value.missing) t.key,
            },
          ),
          onSave: (dx) async {
            await saveDentalRecord(ref, dx);
            ref.invalidate(patientRecordsProvider(dxKey));
            if (mounted) Navigator.of(context).pop();
          },
        ),
      ),
    );
  }

  // ---------------------------------------------------------------- entry

  /// Site index for a screen position: patient's right (quadrants 1, 4)
  /// shows distal first.
  static int _site(String tooth, bool lingual, int pos) {
    final right = tooth.startsWith('1') || tooth.startsWith('4');
    final p = right ? 2 - pos : pos;
    return lingual ? 3 + p : p;
  }

  List<_Cursor> _order() {
    final out = <_Cursor>[];
    for (final arch in [DentalChart.adultUpper, DentalChart.adultLower]) {
      for (final lingual in [false, true]) {
        for (final field in _Field.values) {
          for (final t in arch) {
            if (_teeth[t]?.missing ?? true) continue;
            for (var p = 0; p < 3; p++) {
              out.add(_Cursor(t, lingual, p, field));
            }
          }
        }
      }
    }
    return out;
  }

  int _indexOf(List<_Cursor> order, _Cursor c) => order.indexWhere(
    (o) =>
        o.tooth == c.tooth &&
        o.lingual == c.lingual &&
        o.pos == c.pos &&
        o.field == c.field,
  );

  void _move(int delta) {
    final order = _order();
    if (order.isEmpty) return;
    final c = _cursor;
    final i = c == null ? -1 : _indexOf(order, c);
    setState(() => _cursor = order[(i + delta).clamp(0, order.length - 1)]);
  }

  void _set(int? v) {
    final c = _cursor;
    if (c == null) return;
    final t = _teeth[c.tooth]!;
    final s = _site(c.tooth, c.lingual, c.pos);
    setState(() => (c.field == _Field.pd ? t.pd : t.rec)[s] = v);
    _schedule();
  }

  void _toggle(String tooth, bool lingual, int pos, {required bool bleeding}) {
    final t = _teeth[tooth]!;
    final s = _site(tooth, lingual, pos);
    setState(() => bleeding ? t.bop[s] = !t.bop[s] : t.sup[s] = !t.sup[s]);
    _schedule();
  }

  void _togglePlaque(String tooth, int surface) {
    setState(() {
      final surfaces = _plaque.putIfAbsent(
        tooth,
        () => List<bool>.filled(4, false),
      );
      surfaces[surface] = !surfaces[surface];
    });
    _schedule();
  }

  // Shared by the keyboard and the on-screen pad.

  void _typeDigit(int digit) {
    if (_cursor == null) return;
    _set(digit);
    _move(1);
    _revealCursor();
  }

  /// Gingival margin above the CEJ: recession turns negative.
  void _negate() {
    final c = _cursor;
    if (c == null || c.field != _Field.rec) return;
    final t = _teeth[c.tooth]!;
    final s = _site(c.tooth, c.lingual, c.pos);
    final v = t.rec[s] ?? 0;
    setState(() => t.rec[s] = -v.abs());
    _schedule();
  }

  void _erase({required bool back}) {
    if (_cursor == null) return;
    _set(null);
    if (back) _move(-1);
    _revealCursor();
  }

  void _toggleAtCursor({required bool bleeding}) {
    final c = _cursor;
    if (c == null) return;
    _toggle(c.tooth, c.lingual, c.pos, bleeding: bleeding);
  }

  void _step(int delta) {
    _move(delta);
    _revealCursor();
  }

  /// Scrolls the chart (sideways and down) only as far as needed to keep
  /// the selected site in view as it moves.
  void _revealCursor() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final ctx = _cursorKey.currentContext;
      if (ctx == null || !ctx.mounted) return;
      ctx.findRenderObject()?.showOnScreen(
        duration: CruMotion.of(ctx, CruMotion.fast),
        curve: CruMotion.curve,
      );
    });
  }

  // ---------------------------------------------------------------- voice

  bool _voiceOn = false;
  String? _heard;
  String? _voiceMsg;
  StreamSubscription<VoiceTranscript>? _voiceSub;
  int _silentPieces = 0;

  /// The site last filled by voice: bleeding and recession go there.
  ({String tooth, bool lingual, int pos})? _lastFilled;
  final _undo =
      <
        ({
          String tooth,
          Map<String, dynamic> json,
          _Cursor? cursor,
          ({String tooth, bool lingual, int pos})? last,
        })
      >[];

  Future<void> _toggleVoice() async {
    if (_voiceOn) {
      _voiceCleanup();
      setState(() {
        _voiceOn = false;
        _voiceMsg = null;
      });
      return;
    }
    if (!voiceInputSupported || _record == null) return;
    final engine = SpeechEngine.instance;
    setState(() {
      _mode = _ChartMode.pockets;
      _voiceMsg = null;
      _heard = null;
      _cursor ??= _order().where((o) => o.field == _Field.pd).firstOrNull;
    });
    try {
      await engine.init();
      if (!engine.isReady) throw StateError('not ready');
      if (!mounted) return;
      _voiceSub = engine.transcripts.listen(_onTranscript);
      VoiceBus.perioListening.value = true;
      if (mounted) setState(() => _voiceOn = true);
      if (SpeechEngine.onPhone) {
        await engine.listenOnce();
      } else {
        await engine.startDictation(styled: false);
      }
    } catch (e) {
      _voiceCleanup();
      if (!mounted) return;
      setState(() {
        _voiceOn = false;
        _voiceMsg = e.toString().toLowerCase().contains('permission')
            ? 'Microphone permission is off. Allow it in settings. '
                  'The chart still works by hand.'
            : 'Voice is not ready: the speech model or server is not '
                  'available. The chart still works by hand.';
      });
    }
  }

  void _voiceCleanup() {
    _voiceSub?.cancel();
    _voiceSub = null;
    VoiceBus.perioListening.value = false;
    final engine = SpeechEngine.instance;
    if (SpeechEngine.onPhone) {
      unawaited(engine.stop());
    } else {
      unawaited(engine.stopDictation(keepLast: false));
    }
  }

  void _onTranscript(VoiceTranscript t) {
    if (!_voiceOn) return;
    // Windows dictates (sentence by sentence); phones listen piece by piece.
    if (SpeechEngine.onPhone == t.dictation) return;
    if (!t.isFinal) return;
    final text = t.text.trim();
    if (text.isNotEmpty) {
      _silentPieces = 0;
      setState(() => _heard = text);
      _apply(PerioVoiceParser.parse(text));
    } else {
      _silentPieces++;
    }
    if (SpeechEngine.onPhone && _voiceOn) {
      if (_silentPieces >= 5) {
        _silentPieces = 0;
        _toggleVoice().then((_) {
          if (mounted) {
            setState(
              () => _voiceMsg = 'No speech heard, so listening stopped.',
            );
          }
        });
        return;
      }
      Future<void>.delayed(const Duration(milliseconds: 300), () {
        if (mounted && _voiceOn) SpeechEngine.instance.listenOnce();
      });
    }
  }

  void _remember() {
    final c = _cursor;
    final key = c?.tooth ?? _lastFilled?.tooth;
    if (key == null || _teeth[key] == null) return;
    _undo.add((
      tooth: key,
      json: _teeth[key]!.toJson(),
      cursor: c,
      last: _lastFilled,
    ));
    if (_undo.length > 60) _undo.removeAt(0);
  }

  void _apply(List<PerioVoiceCommand> cmds) {
    for (final cmd in cmds) {
      if (!mounted || _record == null) return;
      final c = _cursor;
      final l =
          _lastFilled ??
          (c == null ? null : (tooth: c.tooth, lingual: c.lingual, pos: c.pos));
      switch (cmd) {
        case PerioStopListening():
          _toggleVoice();
          return;
        case PerioUndo():
          if (_undo.isEmpty) break;
          final u = _undo.removeLast();
          setState(() {
            _teeth[u.tooth] = PerioTooth.fromJson(u.json);
            _cursor = u.cursor;
            _lastFilled = u.last;
          });
          _schedule();
          _revealCursor();
        case PerioDepth(:final mm):
          if (c == null) break;
          _remember();
          _set(mm);
          if (c.field == _Field.pd) {
            _lastFilled = (tooth: c.tooth, lingual: c.lingual, pos: c.pos);
            final pd = _order().where((o) => o.field == _Field.pd).toList();
            final i = _indexOf(pd, c);
            if (i >= 0 && i + 1 < pd.length) {
              setState(() => _cursor = pd[i + 1]);
            } else {
              setState(() => _voiceMsg = 'Pocket depths are all filled.');
            }
          } else {
            _move(1);
          }
          _revealCursor();
          HapticFeedback.selectionClick();
        case PerioBleeding() || PerioSuppuration():
          final t = l == null ? null : _teeth[l.tooth];
          if (l == null || t == null) break;
          _remember();
          final s = _site(l.tooth, l.lingual, l.pos);
          setState(() {
            if (cmd is PerioBleeding) {
              t.bop[s] = true;
            } else {
              t.sup[s] = true;
            }
          });
          _schedule();
          HapticFeedback.selectionClick();
        case PerioRecession(:final mm):
          final t = l == null ? null : _teeth[l.tooth];
          if (l == null || t == null) break;
          _remember();
          setState(() => t.rec[_site(l.tooth, l.lingual, l.pos)] = mm);
          _schedule();
          HapticFeedback.selectionClick();
        case PerioSkip():
          _step(1);
        case PerioNextTooth() || PerioPreviousTooth():
          if (c == null) break;
          final order = _order();
          final i = _indexOf(order, c);
          if (i < 0) break;
          final j = i - c.pos + (cmd is PerioNextTooth ? 3 : -3);
          if (j >= 0 && j < order.length) {
            setState(() => _cursor = order[j]);
            _revealCursor();
          }
        case PerioGoToTooth(:final tooth):
          if (c == null || _teeth[tooth] == null) break;
          if (_teeth[tooth]!.missing) {
            setState(() => _voiceMsg = 'Tooth $tooth is marked missing.');
            break;
          }
          final hit = _order().where(
            (o) =>
                o.tooth == tooth &&
                o.pos == 0 &&
                o.lingual == c.lingual &&
                o.field == c.field,
          );
          if (hit.isNotEmpty) {
            setState(() => _cursor = hit.first);
            _revealCursor();
          }
        case PerioMissing():
          if (c == null) break;
          _remember();
          final order = _order();
          final i = _indexOf(order, c);
          final j = i - c.pos + 3;
          final next = j >= 0 && j < order.length
              ? order[j]
              : (i - c.pos - 3 >= 0 ? order[i - c.pos - 3] : null);
          setState(() {
            _teeth[c.tooth]!.missing = true;
            _cursor = next;
          });
          _schedule();
          _revealCursor();
      }
    }
  }

  KeyEventResult _onKey(FocusNode _, KeyEvent e) {
    if (e is! KeyDownEvent && e is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    if (_cursor == null) return KeyEventResult.ignored;
    final k = e.logicalKey;
    final digit = e.character != null ? int.tryParse(e.character!) : null;
    if (digit != null) {
      _typeDigit(digit);
      return KeyEventResult.handled;
    }
    if (e.character == '-') {
      _negate();
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.backspace || k == LogicalKeyboardKey.delete) {
      _erase(back: k == LogicalKeyboardKey.backspace);
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.keyB) {
      _toggleAtCursor(bleeding: true);
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.keyS) {
      _toggleAtCursor(bleeding: false);
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.arrowRight || k == LogicalKeyboardKey.tab) {
      _step(1);
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.arrowLeft) {
      _step(-1);
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  /// [chart] with the pad (if any) under it.
  static Widget _withPad(Widget chart, Widget? pad) => pad == null
      ? chart
      : Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(child: chart),
            pad,
          ],
        );

  /// Phones and tablets have no keyboard for the chart: they get the pad.
  bool get _touch =>
      defaultTargetPlatform == TargetPlatform.android ||
      defaultTargetPlatform == TargetPlatform.iOS;

  /// The number pad while a site is selected on a touch device; null
  /// otherwise.
  Widget? _pad() {
    final c = _cursor;
    if (!_touch || c == null || _record == null) return null;
    if (_mode != _ChartMode.pockets) return null;
    final upper = DentalChart.adultUpper.contains(c.tooth);
    final side = !c.lingual
        ? 'Buccal'
        : upper
        ? 'Palatal'
        : 'Lingual';
    return _PerioPad(
      site:
          '${c.tooth} · $side · '
          '${c.field == _Field.pd ? 'Pocket depth' : 'Recession'}',
      recession: c.field == _Field.rec,
      onDigit: _typeDigit,
      onNegate: _negate,
      onErase: () => _erase(back: true),
      onBleeding: () => _toggleAtCursor(bleeding: true),
      onSuppuration: () => _toggleAtCursor(bleeding: false),
      onPrevious: () => _step(-1),
      onNext: () => _step(1),
      onDone: () => setState(() => _cursor = null),
    );
  }

  Widget _voiceStrip(dynamic c) {
    final msg = _voiceMsg;
    final text = _voiceOn
        ? (_heard == null ? 'Listening' : 'Listening · heard "$_heard"')
        : msg!;
    return Row(
      children: [
        if (_voiceOn)
          Container(
            width: CruSpace.s8,
            height: CruSpace.s8,
            margin: const EdgeInsets.only(right: CruSpace.s8),
            decoration: BoxDecoration(color: c.accent, shape: BoxShape.circle),
          ),
        Expanded(
          child: Text(
            _voiceOn && msg != null ? '$text · $msg' : text,
            style: CruType.caption.tint(c.label2),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
        ),
      ],
    );
  }

  // ---------------------------------------------------------------- print

  Future<void> _print() async {
    final r = _record;
    if (r == null) return;
    await _saveNow();
    final identity = ref.read(doctorIdentityProvider);
    final sum = PerioSummary(_teeth);
    final plaqueSum = PlaqueSummary(_teeth, _plaque);

    String plaqueCell(String tooth) {
      final t = _teeth[tooth]!;
      if (t.missing) return '—';
      final v = _plaque[tooth] ?? List<bool>.filled(4, false);
      return [
        for (var i = 0; i < 4; i++) v[i] ? _plaqueSurfaceNames[i][0] : '·',
      ].join(' ');
    }

    String cell(PerioTooth t, List<int?> v, bool lingual, String tooth) {
      if (t.missing) return '—';
      return [
        for (var p = 0; p < 3; p++)
          v[_site(tooth, lingual, p)]?.toString() ?? '·',
      ].join(' ');
    }

    String calCell(PerioTooth t, bool lingual, String tooth) {
      if (t.missing) return '—';
      return [
        for (var p = 0; p < 3; p++)
          t.cal(_site(tooth, lingual, p))?.toString() ?? '·',
      ].join(' ');
    }

    String marks(PerioTooth t, bool lingual, String tooth) {
      if (t.missing) return '';
      return [
        for (var p = 0; p < 3; p++)
          '${t.bop[_site(tooth, lingual, p)] ? 'B' : ''}${t.sup[_site(tooth, lingual, p)] ? 'S' : ''}'
              .padRight(1, '·'),
      ].join(' ');
    }

    pw.Widget arch(List<String> teeth, String title) {
      final rows = <List<String>>[
        [
          'Buccal PD',
          for (final t in teeth) cell(_teeth[t]!, _teeth[t]!.pd, false, t),
        ],
        [
          'Buccal rec',
          for (final t in teeth) cell(_teeth[t]!, _teeth[t]!.rec, false, t),
        ],
        ['Buccal CAL', for (final t in teeth) calCell(_teeth[t]!, false, t)],
        ['Bleed / pus', for (final t in teeth) marks(_teeth[t]!, false, t)],
        [
          'Lingual PD',
          for (final t in teeth) cell(_teeth[t]!, _teeth[t]!.pd, true, t),
        ],
        [
          'Lingual rec',
          for (final t in teeth) cell(_teeth[t]!, _teeth[t]!.rec, true, t),
        ],
        ['Lingual CAL', for (final t in teeth) calCell(_teeth[t]!, true, t)],
        ['Bleed / pus', for (final t in teeth) marks(_teeth[t]!, true, t)],
        ['Mobility', for (final t in teeth) _roman(_teeth[t]!.mobility)],
        ['Furcation', for (final t in teeth) _roman(_teeth[t]!.furcation)],
        ['Plaque', for (final t in teeth) plaqueCell(t)],
        if (teeth.any((t) => _xrayBone.containsKey(t) && !_teeth[t]!.missing))
          [
            'X-ray bone (mm)',
            for (final t in teeth)
              if (_teeth[t]!.missing || _xrayBone[t] == null)
                ''
              else
                '${_xrayBone[t]!.mm.map((v) => v.toStringAsFixed(1)).join(' · ')}\n${DentalFormat.date(_xrayBone[t]!.date)}',
          ],
      ];
      return pw.Column(
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        children: [
          pw.Text(
            title,
            style: pw.TextStyle(fontWeight: pw.FontWeight.bold, fontSize: 9),
          ),
          pw.SizedBox(height: 4),
          pw.TableHelper.fromTextArray(
            headers: ['', ...teeth],
            data: rows,
            cellStyle: const pw.TextStyle(fontSize: 6.5),
            headerStyle: pw.TextStyle(
              fontSize: 7,
              fontWeight: pw.FontWeight.bold,
            ),
            cellAlignment: pw.Alignment.center,
            cellPadding: const pw.EdgeInsets.all(2),
          ),
        ],
      );
    }

    final doc = pw.Document();
    doc.addPage(
      pw.Page(
        pageFormat: PdfPageFormat.a4.landscape,
        margin: const pw.EdgeInsets.all(24),
        build: (_) => pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.start,
          children: [
            pw.Text(
              identity.clinicName ?? identity.fullName ?? 'Periodontal chart',
              style: pw.TextStyle(fontSize: 13, fontWeight: pw.FontWeight.bold),
            ),
            pw.Text(
              'Periodontal chart · ${widget.patient.fullName} · ${DentalFormat.date(r.recordedAt)}',
            ),
            pw.SizedBox(height: 6),
            pw.Text(
              'Mean PD ${sum.meanPd?.toStringAsFixed(1) ?? '-'} mm · mean CAL '
              '${sum.meanCal?.toStringAsFixed(1) ?? '-'} mm · bleeding '
              '${sum.bopPct?.toStringAsFixed(0) ?? '-'}% · sites ≥4 mm: ${sum.deep4} · ≥6 mm: ${sum.deep6}'
              ' · plaque ${plaqueSum.pct?.toStringAsFixed(1) ?? '-'}%',
              style: const pw.TextStyle(fontSize: 9),
            ),
            pw.SizedBox(height: 10),
            arch(DentalChart.adultUpper, 'Upper'),
            pw.SizedBox(height: 10),
            arch(DentalChart.adultLower, 'Lower'),
            if (_notes.text.trim().isNotEmpty) ...[
              pw.SizedBox(height: 8),
              pw.Text(
                'Notes: ${_notes.text.trim()}',
                style: const pw.TextStyle(fontSize: 8),
              ),
            ],
          ],
        ),
      ),
    );
    await Printing.layoutPdf(
      name: 'Perio chart ${widget.patient.fullName}',
      onLayout: (_) => doc.save(),
    );
  }

  static String _roman(int? v) => switch (v) {
    null => '',
    0 => '0',
    1 => 'I',
    2 => 'II',
    3 => 'III',
    4 => 'IV',
    _ => '$v',
  };

  // ---------------------------------------------------------------- build

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    _phone = !usesDesktopLayout(context);
    _studies = [
      for (final s in ref.watch(radStudiesProvider).value ?? <RadStudy>[])
        if (s.patientId.isNotEmpty && s.patientId == widget.patient.id) s,
    ];
    _xrayBone = radBoneLevels(_studies);
    final exams = ref.watch(patientRecordsProvider(_key)).value;
    if (_record == null &&
        exams != null &&
        exams.isNotEmpty &&
        _teeth.isEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _record == null) _load(exams.first);
      });
    }
    final sum = PerioSummary(_teeth);
    final plaqueSum = PlaqueSummary(_teeth, _plaque);

    final dxKey = (patientId: widget.patient.id, kind: RecKind.perioDx);
    final dxRecords =
        ref.watch(patientRecordsProvider(dxKey)).value ??
        const <DentalRecord>[];
    DentalRecord? dx;
    if (_record != null) {
      for (final d in dxRecords) {
        if (d.data['examId'] == _record!.id) {
          dx = d;
          break;
        }
      }
    }

    final status = _record == null
        ? 'No exam yet'
        : [
            'Exam ${DentalFormat.date(_record!.recordedAt)}',
            if (dx != null) perioDxSummary(dx),
            _saved ? 'saved' : 'saving…',
          ].join(' · ');
    final actions = <Widget>[
      if (_record != null && voiceInputSupported)
        CruButton(
          label: _voiceOn ? 'Stop voice' : 'Voice',
          icon: CruIcons.mic,
          kind: _voiceOn ? CruButtonKind.primary : CruButtonKind.secondary,
          onPressed: _toggleVoice,
        ),
      if (_record != null)
        CruButton(
          label: 'Stage and grade',
          icon: RecIcons.checklist,
          kind: CruButtonKind.secondary,
          onPressed: _openStaging,
        ),
      if (_record != null)
        CruButton(
          label: 'Print',
          icon: CruIcons.download,
          kind: CruButtonKind.secondary,
          onPressed: _print,
        ),
      CruButton(
        label: 'New exam',
        icon: CruIcons.plus,
        onPressed: exams == null ? null : () => _newExam(exams),
      ),
    ];

    Widget chart({required bool fill}) => CruCard(
      semanticLabel: 'Chart',
      padding: EdgeInsets.all(_phone ? CruSpace.s12 : CruSpace.s16),
      child: _record == null
          ? Padding(
              padding: const EdgeInsets.symmetric(vertical: CruSpace.s32),
              child: Center(
                child: DentalEmptyState(
                  icon: RecIcons.perio,
                  title: 'No perio exam yet',
                  body:
                      'Start an exam and type depths: each number moves to the '
                      'next site. B marks bleeding, S suppuration, minus makes '
                      'recession negative. Attachment levels work themselves out.',
                  actions: [
                    CruButton(
                      label: 'New exam',
                      icon: CruIcons.plus,
                      onPressed: exams == null ? null : () => _newExam(exams),
                    ),
                  ],
                ),
              ),
            )
          : Focus(
              focusNode: _focus,
              autofocus: !widget.embedded,
              onKeyEvent: _onKey,
              child: SingleChildScrollView(
                primary: false,
                physics: fill ? null : const NeverScrollableScrollPhysics(),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (_voiceOn || _voiceMsg != null) ...[
                      _voiceStrip(c),
                      const SizedBox(height: CruSpace.s12),
                    ],
                    Align(
                      alignment: Alignment.centerLeft,
                      child: CruSegmentedControl<_ChartMode>(
                        semanticLabel: 'Chart mode',
                        segments: const [
                          CruSegment(_ChartMode.pockets, 'Pockets'),
                          CruSegment(_ChartMode.plaque, 'Plaque'),
                        ],
                        selected: _mode,
                        onChanged: (m) => setState(() => _mode = m),
                      ),
                    ),
                    const SizedBox(height: CruSpace.s12),
                    _SummaryLine(sum: sum, plaque: plaqueSum),
                    const SizedBox(height: CruSpace.s12),
                    _grid(context),
                    const SizedBox(height: CruSpace.s16),
                    Text(
                      _mode == _ChartMode.pockets && _touch
                          ? 'Tap a site, then use the pad: a number fills it and moves '
                                'on · B bleeding · S suppuration · − recession above '
                                'the CEJ · tap a tooth number to mark it missing'
                          : _mode == _ChartMode.pockets
                          ? 'Type a number to fill the site and move on · B bleeding · '
                                'S suppuration · − recession above the CEJ · ⌫ clear · '
                                'tap a tooth number to mark it missing'
                          : 'Tap a surface to toggle plaque · '
                                'tap a tooth number to mark it missing',
                      style: CruType.caption.tint(c.label3),
                    ),
                    const SizedBox(height: CruSpace.s12),
                    CruTextField(
                      label: 'Notes',
                      optional: true,
                      controller: _notes,
                      maxLines: 2,
                      onChanged: (_) => _schedule(),
                    ),
                  ],
                ),
              ),
            ),
    );

    Widget history({required bool fill}) => _History(
      fill: fill,
      exams: exams ?? const [],
      selectedId: _record?.id,
      onSelect: (r) async {
        if (!_saved) await _saveNow();
        _load(r);
      },
      onDelete: (r) async {
        final ok = await confirmDental(
          context,
          title: 'Delete this exam?',
          body:
              'The ${DentalFormat.date(r.recordedAt)} perio chart will be removed.',
          action: 'Delete',
        );
        if (!ok) return;
        await deleteDentalRecord(ref, r, done: 'Perio exam deleted');
        if (_record?.id == r.id) _load(null);
      },
    );

    // Unsaved entries are saved on the way out (the screen still has its
    // providers then).
    void saveOnLeave(bool didPop, Object? _) {
      if (!_saved) {
        _debounce?.cancel();
        _saveNow();
      }
    }

    if (widget.embedded) {
      // Charting's Perio tab: status and buttons in the tab's toolbar,
      // root planing beside the history; one column on phones.
      return PopScope(
        onPopInvokedWithResult: saveOnLeave,
        child: LayoutBuilder(
          builder: (context, box) {
            final wide = box.maxWidth >= CruBreakpoint.detailsTwoColumn;
            final toolbar = DentalTabToolbar(status: status, actions: actions);
            final pad = _pad();
            if (!wide) {
              final page = SingleChildScrollView(
                padding: _phone
                    ? const EdgeInsets.symmetric(horizontal: CruSpace.s12)
                    : null,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    toolbar,
                    const SizedBox(height: CruSpace.cardGap),
                    chart(fill: false),
                    const SizedBox(height: CruSpace.cardGap),
                    SrpCourseCard(patient: widget.patient),
                    const SizedBox(height: CruSpace.cardGap),
                    history(fill: false),
                  ],
                ),
              );
              // The pad stays put under the page, like a keyboard.
              if (pad == null) return page;
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(child: page),
                  Padding(
                    padding: _phone
                        ? const EdgeInsets.symmetric(horizontal: CruSpace.s12)
                        : EdgeInsets.zero,
                    child: pad,
                  ),
                ],
              );
            }
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                toolbar,
                const SizedBox(height: CruSpace.cardGap),
                Expanded(
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Expanded(child: _withPad(chart(fill: true), pad)),
                      const SizedBox(width: CruSpace.cardGap),
                      SizedBox(
                        width: CruSize.rightColumn,
                        child: SingleChildScrollView(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              SrpCourseCard(patient: widget.patient),
                              const SizedBox(height: CruSpace.cardGap),
                              history(fill: false),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            );
          },
        ),
      );
    }

    return PopScope(
      onPopInvokedWithResult: saveOnLeave,
      child: Scaffold(
        backgroundColor: c.canvas,
        body: SafeArea(
          child: Padding(
            padding: CruSpace.mainPadding,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    CruIconButton(
                      icon: CruIcons.chevronLeft,
                      semanticLabel: 'Back',
                      tooltip: 'Back',
                      onPressed: () => Navigator.of(context).maybePop(),
                    ),
                    const SizedBox(width: CruSpace.s8),
                    Expanded(
                      child: DentalPageHeader(
                        title: 'Perio chart',
                        subtitle: '${widget.patient.fullName} · $status',
                        actions: actions,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: CruSpace.cardGap),
                Expanded(
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Expanded(child: _withPad(chart(fill: true), _pad())),
                      const SizedBox(width: CruSpace.cardGap),
                      SizedBox(width: 300, child: history(fill: true)),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// Set each build: phones get bigger cells and pinned row labels.
  bool _phone = false;

  double get _cellW => _phone ? 26.0 : 22.0;
  double get _labelW => _phone ? 76.0 : 92.0;

  /// The patient's X-rays.
  List<RadStudy> _studies = const [];

  /// Bone level by tooth as last measured on the patient's X-rays. Only shown:
  /// it is not probing depth, recession or attachment loss, and is never part
  /// of the exam.
  Map<String, ({DateTime date, List<double> mm})> _xrayBone = const {};

  /// One row of one arch: its label, height and cells.
  _GridRow _row(String label, double height, List<Widget> cells) => _GridRow(
    label,
    height,
    Row(mainAxisSize: MainAxisSize.min, children: cells),
  );

  Widget _xrayCell(BuildContext context, String t, double height) {
    final c = context.cru;
    final level = _teeth[t]!.missing ? null : _xrayBone[t];
    return SizedBox(
      width: _cellW * 3,
      height: height,
      child: level == null
          ? null
          : Tooltip(
              message:
                  'Bone level measured on an X-ray of '
                  '${DentalFormat.date(level.date)}',
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      level.mm.map((v) => v.toStringAsFixed(1)).join(' · '),
                      style: CruType.caption.w600.tabular.tint(c.label),
                    ),
                    Text(
                      DentalFormat.date(level.date),
                      style: CruType.micro.tabular.tint(c.label3),
                    ),
                  ],
                ),
              ),
            ),
    );
  }

  List<_GridRow> _archRows(
    BuildContext context,
    List<String> teeth,
    String title,
    String outer,
    String inner,
  ) {
    final c = context.cru;
    final gap = const SizedBox(width: CruSpace.s4);
    final valueH = _phone ? 36.0 : 26.0;
    final calH = _phone ? 26.0 : 20.0;
    final dotH = _phone ? 26.0 : 16.0;
    final toothH = _phone ? 46.0 : 44.0;
    final plaqueH = _phone ? 30.0 : 20.0;

    _GridRow valueRow(bool lingual, _Field field) => _row(
      '${lingual ? inner : outer} ${field == _Field.pd ? 'PD' : 'rec'}',
      valueH,
      [
        for (final t in teeth) ...[
          for (var p = 0; p < 3; p++) _valueCell(context, t, lingual, p, field),
          gap,
        ],
      ],
    );

    _GridRow calRow(bool lingual) =>
        _row('${lingual ? inner : outer} CAL', calH, [
          for (final t in teeth) ...[
            for (var p = 0; p < 3; p++)
              SizedBox(
                width: _cellW,
                height: calH,
                child: Center(
                  child: Text(
                    _teeth[t]!.missing
                        ? ''
                        : '${_teeth[t]!.cal(_site(t, lingual, p)) ?? ''}',
                    style: CruType.caption.tabular.tint(c.label3),
                  ),
                ),
              ),
            gap,
          ],
        ]);

    _GridRow dotsRow(bool lingual) => _row('Bleed · pus', dotH, [
      for (final t in teeth) ...[
        for (var p = 0; p < 3; p++) _dotCell(context, t, lingual, p),
        gap,
      ],
    ]);

    _GridRow toothRow() => _row(title, toothH, [
      for (final t in teeth) ...[_toothHeader(context, t), gap],
    ]);

    _GridRow plaqueRow() =>
        _row(_phone ? 'Plaque' : 'Plaque (M D B L)', plaqueH, [
          for (final t in teeth) ...[_plaqueCellGroup(context, t), gap],
        ]);

    // Its own row, and only on an arch that has something to say.
    final xrayH = _phone ? 38.0 : 36.0;
    _GridRow xrayRow() => _row('X-ray bone\n(mm)', xrayH, [
      for (final t in teeth) ...[_xrayCell(context, t, xrayH), gap],
    ]);
    final hasXray = teeth.any(
      (t) => _xrayBone.containsKey(t) && !_teeth[t]!.missing,
    );

    return _mode == _ChartMode.pockets
        ? [
            valueRow(false, _Field.pd),
            valueRow(false, _Field.rec),
            calRow(false),
            dotsRow(false),
            _GridRow.gap(CruSpace.s6),
            toothRow(),
            _GridRow.gap(CruSpace.s6),
            dotsRow(true),
            valueRow(true, _Field.pd),
            valueRow(true, _Field.rec),
            calRow(true),
            if (hasXray) ...[_GridRow.gap(CruSpace.s4), xrayRow()],
          ]
        : [toothRow(), _GridRow.gap(CruSpace.s6), plaqueRow()];
  }

  /// Both arches. On phones the labels stay put and only the teeth scroll
  /// sideways; elsewhere the whole grid scrolls.
  Widget _grid(BuildContext context) {
    final c = context.cru;
    final rows = [
      ..._archRows(
        context,
        DentalChart.adultUpper,
        'Upper',
        'Buccal',
        'Palatal',
      ),
      _GridRow.gap(CruSpace.s20),
      ..._archRows(
        context,
        DentalChart.adultLower,
        'Lower',
        'Buccal',
        'Lingual',
      ),
    ];
    Widget label(_GridRow r) => SizedBox(
      width: _labelW,
      height: r.height,
      child: r.label == null
          ? null
          : Align(
              alignment: Alignment.centerLeft,
              child: Text(
                r.label!,
                style: CruType.caption.w600.tint(c.label2),
                maxLines: r.label!.contains('\n') ? 2 : 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
    );
    if (!_phone) {
      return SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (final r in rows)
              r.cells == null
                  ? SizedBox(height: r.height)
                  : Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [label(r), r.cells!],
                    ),
          ],
        ),
      );
    }
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [for (final r in rows) label(r)],
        ),
        Expanded(
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final r in rows)
                  SizedBox(
                    height: r.height,
                    child: r.cells == null
                        ? null
                        : Align(
                            alignment: Alignment.centerLeft,
                            child: r.cells,
                          ),
                  ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _plaqueCellGroup(BuildContext context, String t) {
    final tooth = _teeth[t]!;
    return SizedBox(
      width: _cellW * 3,
      height: _phone ? 30 : 20,
      child: tooth.missing
          ? null
          : Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                for (var i = 0; i < 4; i++) _plaqueSquare(context, t, i),
              ],
            ),
    );
  }

  Widget _plaqueSquare(BuildContext context, String t, int i) {
    final c = context.cru;
    final on = _plaque[t]?[i] ?? false;
    return Tooltip(
      message: _plaqueSurfaceNames[i],
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => _togglePlaque(t, i),
        child: SizedBox(
          width: _phone ? _cellW * 3 / 4 : 10,
          height: _phone ? 30 : 10,
          child: Center(
            child: Container(
              width: _phone ? 12 : 8,
              height: _phone ? 12 : 8,
              decoration: ShapeDecoration(
                color: on ? c.label : c.inset,
                shape: cruShape(2),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _valueCell(
    BuildContext context,
    String t,
    bool lingual,
    int p,
    _Field field,
  ) {
    final c = context.cru;
    final tooth = _teeth[t]!;
    final s = _site(t, lingual, p);
    final v = (field == _Field.pd ? tooth.pd : tooth.rec)[s];
    final cur = _cursor;
    final selected =
        cur != null &&
        cur.tooth == t &&
        cur.lingual == lingual &&
        cur.pos == p &&
        cur.field == field;
    final deep = field == _Field.pd && v != null && v >= 4;
    return GestureDetector(
      onTap: tooth.missing
          ? null
          : () {
              setState(() => _cursor = _Cursor(t, lingual, p, field));
              _focus.requestFocus();
            },
      child: Container(
        key: selected ? _cursorKey : null,
        width: _cellW - 2,
        height: _phone ? 34 : 24,
        margin: const EdgeInsets.all(1),
        alignment: Alignment.center,
        decoration: ShapeDecoration(
          color: tooth.missing
              ? c.inset.withValues(alpha: 0.4)
              : selected
              ? c.accentTint
              : c.inset,
          shape: cruShape(
            4,
            side: selected ? BorderSide(color: c.accent) : BorderSide.none,
          ),
        ),
        child: Text(
          tooth.missing ? '' : (v?.toString() ?? ''),
          style:
              (deep && v >= 6
                      ? (_phone ? CruType.subhead.w600 : CruType.caption.w600)
                      : (_phone ? CruType.subhead : CruType.caption))
                  .tabular
                  .tint(deep ? c.amberText : c.label),
        ),
      ),
    );
  }

  Widget _dotCell(BuildContext context, String t, bool lingual, int p) {
    final c = context.cru;
    final tooth = _teeth[t]!;
    final s = _site(t, lingual, p);
    Widget dot(bool on, Color color, VoidCallback onTap, String tip) => Tooltip(
      message: tip,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: tooth.missing ? null : onTap,
        child: SizedBox(
          width: _phone ? _cellW / 2 : 10,
          height: _phone ? 26 : 10,
          child: Center(
            child: Container(
              width: _phone ? 10 : 8,
              height: _phone ? 10 : 8,
              decoration: ShapeDecoration(
                color: on ? color : c.inset,
                shape: const CircleBorder(),
              ),
            ),
          ),
        ),
      ),
    );
    return SizedBox(
      width: _cellW,
      height: _phone ? 26 : 16,
      child: tooth.missing
          ? null
          : Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                dot(
                  tooth.bop[s],
                  c.amber,
                  () => _toggle(t, lingual, p, bleeding: true),
                  'Bleeding',
                ),
                dot(
                  tooth.sup[s],
                  c.label,
                  () => _toggle(t, lingual, p, bleeding: false),
                  'Suppuration',
                ),
              ],
            ),
    );
  }

  Widget _toothHeader(BuildContext context, String t) {
    final c = context.cru;
    final tooth = _teeth[t]!;
    final numbering =
        ref.watch(toothNumberingProvider).value ?? ToothNumbering.fdi;
    Widget chip(String text, String tip, VoidCallback onTap) => Tooltip(
      message: tip,
      child: GestureDetector(
        onTap: onTap,
        child: Container(
          height: _phone ? 22 : 18,
          padding: EdgeInsets.symmetric(horizontal: _phone ? 5 : 4),
          decoration: ShapeDecoration(
            color: c.inset,
            shape: const StadiumBorder(),
          ),
          alignment: Alignment.center,
          child: Text(text, style: CruType.micro.tabular.tint(c.label2)),
        ),
      ),
    );
    return SizedBox(
      width: _cellW * 3,
      child: Column(
        children: [
          Tooltip(
            message: tooth.missing
                ? 'Missing · tap to restore'
                : 'Tap to mark missing',
            child: GestureDetector(
              onTap: () {
                setState(() {
                  tooth.missing = !tooth.missing;
                  if (_cursor?.tooth == t) _cursor = null;
                });
                _schedule();
              },
              child: Text(
                toothLabel(t, numbering),
                style: CruType.subhead.w600.tabular
                    .tint(tooth.missing ? c.label3 : c.label)
                    .copyWith(
                      decoration: tooth.missing
                          ? TextDecoration.lineThrough
                          : null,
                    ),
              ),
            ),
          ),
          if (!tooth.missing)
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                chip(
                  'M${_roman(tooth.mobility).isEmpty ? '–' : _roman(tooth.mobility)}',
                  'Mobility (Miller) · tap to change',
                  () {
                    setState(
                      () => tooth.mobility = tooth.mobility == null
                          ? 0
                          : tooth.mobility! >= 3
                          ? null
                          : tooth.mobility! + 1,
                    );
                    _schedule();
                  },
                ),
                if (_molars.contains(t)) ...[
                  const SizedBox(width: 2),
                  chip(
                    'F${_roman(tooth.furcation).isEmpty ? '–' : _roman(tooth.furcation)}',
                    'Furcation (Glickman) · tap to change',
                    () {
                      setState(
                        () => tooth.furcation = tooth.furcation == null
                            ? 1
                            : tooth.furcation! >= 4
                            ? null
                            : tooth.furcation! + 1,
                      );
                      _schedule();
                    },
                  ),
                ],
              ],
            ),
        ],
      ),
    );
  }
}

class _SummaryLine extends StatelessWidget {
  const _SummaryLine({required this.sum, required this.plaque});

  final PerioSummary sum;
  final PlaqueSummary plaque;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    return LayoutBuilder(
      builder: (context, box) {
        // Phones: four even columns instead of a ragged wrap.
        final grid = box.maxWidth < 600;
        Widget cell(String label, String value, {bool warn = false}) {
          final body = Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                label,
                style: CruType.caption.tint(c.label2),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              Text(
                value,
                style: CruType.headline.tabular.tint(
                  warn ? c.amberText : c.label,
                ),
              ),
            ],
          );
          return grid
              ? SizedBox(width: box.maxWidth / 4, child: body)
              : Padding(
                  padding: const EdgeInsets.only(right: CruSpace.s24),
                  child: body,
                );
        }

        return Wrap(
          runSpacing: grid ? CruSpace.s12 : 0,
          children: [
            cell('Teeth charted', '${sum.teethCharted}'),
            cell(
              'Mean PD',
              sum.meanPd == null ? '—' : '${sum.meanPd!.toStringAsFixed(1)} mm',
            ),
            cell(
              'Mean CAL',
              sum.meanCal == null
                  ? '—'
                  : '${sum.meanCal!.toStringAsFixed(1)} mm',
            ),
            cell(
              'Bleeding',
              sum.bopPct == null ? '—' : '${sum.bopPct!.toStringAsFixed(0)}%',
              warn: (sum.bopPct ?? 0) >= 10,
            ),
            cell('Sites ≥ 4 mm', '${sum.deep4}', warn: sum.deep4 > 0),
            cell('Sites ≥ 6 mm', '${sum.deep6}', warn: sum.deep6 > 0),
            cell(
              'Plaque',
              plaque.pct == null ? '—' : '${plaque.pct!.toStringAsFixed(1)}%',
            ),
          ],
        );
      },
    );
  }
}

/// One line of the chart grid: its label, height and cells (none for a gap).
class _GridRow {
  const _GridRow(this.label, this.height, this.cells);
  const _GridRow.gap(this.height) : label = null, cells = null;

  final String? label;
  final double height;
  final Widget? cells;
}

/// Past exams with a trend of mean depth, attachment and bleeding.
class _History extends StatelessWidget {
  const _History({
    required this.exams,
    required this.selectedId,
    required this.onSelect,
    required this.onDelete,
    this.fill = true,
  });

  /// Fills a bounded height (the exam list scrolls); otherwise it takes
  /// the height it needs.
  final bool fill;

  final List<DentalRecord> exams;
  final String? selectedId;
  final ValueChanged<DentalRecord> onSelect;
  final ValueChanged<DentalRecord> onDelete;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    final chrono = [...exams]
      ..sort((a, b) => a.recordedAt.compareTo(b.recordedAt));
    final sums = [for (final e in chrono) perioSummaryOf(e)];
    final plaqueSums = [for (final e in chrono) plaqueSummaryOf(e)];
    return CruCard(
      semanticLabel: 'Exams',
      padding: const EdgeInsets.all(CruSpace.s16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('Trend', style: CruType.headline.tint(c.label)),
          const SizedBox(height: CruSpace.s8),
          SizedBox(
            height: 120,
            child: chrono.length < 2
                ? Center(
                    child: Text(
                      'Two exams make a trend.',
                      style: CruType.caption.tint(c.label3),
                    ),
                  )
                : CustomPaint(painter: _TrendPainter(sums, plaqueSums, c)),
          ),
          const SizedBox(height: CruSpace.s6),
          Wrap(
            spacing: CruSpace.s12,
            children: [
              _Legend(color: c.label, text: 'Mean PD'),
              _Legend(color: c.label3, text: 'Mean CAL'),
              _Legend(color: c.amber, text: 'Bleeding %'),
              _Legend(color: c.label2, text: 'Plaque %'),
            ],
          ),
          const SizedBox(height: CruSpace.s16),
          Text('Exams', style: CruType.headline.tint(c.label)),
          const SizedBox(height: CruSpace.s4),
          _fill(
            fill,
            ListView(
              shrinkWrap: !fill,
              primary: false,
              physics: fill ? null : const NeverScrollableScrollPhysics(),
              children: [
                if (exams.isEmpty)
                  Text('None yet.', style: CruType.subhead.tint(c.label2)),
                for (final e in exams)
                  DentalListRow(
                    semanticLabel: DentalFormat.date(e.recordedAt),
                    onTap: () => onSelect(e),
                    minHeight: 48,
                    child: Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                DentalFormat.date(e.recordedAt),
                                style:
                                    (e.id == selectedId
                                            ? CruType.subhead.w600
                                            : CruType.subhead)
                                        .tabular
                                        .tint(c.label),
                              ),
                              Builder(
                                builder: (context) {
                                  final s = perioSummaryOf(e);
                                  final p = plaqueSummaryOf(e);
                                  final plaqueText = p.pct == null
                                      ? ''
                                      : ' · Plaque ${p.pct!.toStringAsFixed(1)}%';
                                  return Text(
                                    s.sites == 0
                                        ? 'Empty$plaqueText'
                                        : 'PD ${s.meanPd!.toStringAsFixed(1)} · BOP ${s.bopPct!.toStringAsFixed(0)}% · ≥4 mm ${s.deep4}$plaqueText',
                                    style: CruType.caption.tabular.tint(
                                      c.label2,
                                    ),
                                  );
                                },
                              ),
                            ],
                          ),
                        ),
                        CruIconButton(
                          icon: CruIcons.close,
                          size: CruSize.rowCapsule,
                          iconSize: 12,
                          semanticLabel: 'Delete exam',
                          tooltip: 'Delete exam',
                          onPressed: () => onDelete(e),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

Widget _fill(bool fill, Widget child) => fill ? Expanded(child: child) : child;

class _Legend extends StatelessWidget {
  const _Legend({required this.color, required this.text});
  final Color color;
  final String text;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Container(width: 10, height: 3, color: color),
      const SizedBox(width: CruSpace.s4),
      Text(text, style: CruType.caption.tint(context.cru.label2)),
    ],
  );
}

class _TrendPainter extends CustomPainter {
  _TrendPainter(this.sums, this.plaqueSums, this.c);

  final List<PerioSummary> sums;
  final List<PlaqueSummary> plaqueSums;
  final CruColors c;

  @override
  void paint(Canvas canvas, Size size) {
    final n = sums.length;
    double x(int i) => n == 1 ? size.width / 2 : i * size.width / (n - 1);
    // Bleeding % as bars (0–100).
    final bar = Paint()..color = c.amber.withValues(alpha: 0.35);
    for (var i = 0; i < n; i++) {
      final v = (sums[i].bopPct ?? 0) / 100;
      canvas.drawRect(
        Rect.fromLTWH(x(i) - 4, size.height * (1 - v), 8, size.height * v),
        bar,
      );
    }
    // Depth and attachment lines (0–max mm).
    final maxMm = math.max(
      6.0,
      sums.fold<double>(
            0,
            (m, s) => math.max(m, math.max(s.meanPd ?? 0, s.meanCal ?? 0)),
          ) +
          1,
    );
    void line(double? Function(PerioSummary) f, Color color) {
      final p = Paint()
        ..color = color
        ..strokeWidth = 2
        ..style = PaintingStyle.stroke;
      final path = Path();
      var started = false;
      for (var i = 0; i < n; i++) {
        final v = f(sums[i]);
        if (v == null) continue;
        final pt = Offset(x(i), size.height * (1 - v / maxMm));
        started ? path.lineTo(pt.dx, pt.dy) : path.moveTo(pt.dx, pt.dy);
        started = true;
        canvas.drawCircle(pt, 2.5, Paint()..color = color);
      }
      canvas.drawPath(path, p);
    }

    line((s) => s.meanCal, c.label3);
    line((s) => s.meanPd, c.label);

    // Plaque % (0–100), dashed.
    final plaquePaint = Paint()
      ..color = c.label2
      ..strokeWidth = 2
      ..style = PaintingStyle.stroke;
    Offset? prev;
    for (var i = 0; i < n; i++) {
      final pct = plaqueSums[i].pct;
      if (pct == null) {
        prev = null;
        continue;
      }
      final pt = Offset(x(i), size.height * (1 - pct / 100));
      if (prev != null) _dashedLine(canvas, prev, pt, plaquePaint);
      canvas.drawCircle(pt, 2.5, Paint()..color = c.label2);
      prev = pt;
    }
  }

  /// Draws a dashed segment between [a] and [b] (no built-in dashed stroke).
  void _dashedLine(Canvas canvas, Offset a, Offset b, Paint paint) {
    const dash = 4.0;
    const gap = 3.0;
    final total = (b - a).distance;
    if (total == 0) return;
    final dir = (b - a) / total;
    var drawn = 0.0;
    var draw = true;
    while (drawn < total) {
      final next = math.min(drawn + (draw ? dash : gap), total);
      if (draw) {
        canvas.drawLine(a + dir * drawn, a + dir * next, paint);
      }
      drawn = next;
      draw = !draw;
    }
  }

  @override
  bool shouldRepaint(_TrendPainter old) =>
      old.sums != sums || old.plaqueSums != plaqueSums;
}

/// The perio chart's number pad for touch devices, in place of the
/// keyboard: a digit fills the selected site and moves on; B and S mark
/// bleeding and suppuration; minus makes recession negative.
class _PerioPad extends StatelessWidget {
  const _PerioPad({
    required this.site,
    required this.recession,
    required this.onDigit,
    required this.onNegate,
    required this.onErase,
    required this.onBleeding,
    required this.onSuppuration,
    required this.onPrevious,
    required this.onNext,
    required this.onDone,
  });

  /// The selected site: "16 · Buccal · Pocket depth".
  final String site;

  /// Whether the site is a recession one (minus works there).
  final bool recession;
  final ValueChanged<int> onDigit;
  final VoidCallback onNegate;
  final VoidCallback onErase;
  final VoidCallback onBleeding;
  final VoidCallback onSuppuration;
  final VoidCallback onPrevious;
  final VoidCallback onNext;
  final VoidCallback onDone;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    Widget key(String label, VoidCallback? onTap, {String? semantic}) =>
        Expanded(
          child: Padding(
            padding: const EdgeInsets.all(CruSpace.s4 / 2),
            child: CruButton(
              label: label,
              kind: CruButtonKind.inset,
              expand: true,
              semanticLabel: semantic,
              onPressed: onTap,
            ),
          ),
        );
    Widget digit(int d) => key('$d', () => onDigit(d));

    return Padding(
      padding: const EdgeInsets.only(top: CruSpace.s8),
      child: CruCard(
        semanticLabel: 'Number pad',
        padding: const EdgeInsets.all(CruSpace.s8),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: CruSpace.s8,
                    ),
                    child: Text(
                      site,
                      style: CruType.caption.w600.tint(c.label2),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ),
                CruLink(label: 'Done', onPressed: onDone),
                const SizedBox(width: CruSpace.s8),
              ],
            ),
            const SizedBox(height: CruSpace.s4),
            Row(
              children: [
                for (final d in [1, 2, 3, 4, 5]) digit(d),
              ],
            ),
            Row(
              children: [
                for (final d in [6, 7, 8, 9, 0]) digit(d),
              ],
            ),
            Row(
              children: [
                key('‹', onPrevious, semantic: 'Previous site'),
                key('B', onBleeding, semantic: 'Bleeding'),
                key('S', onSuppuration, semantic: 'Suppuration'),
                key(
                  '−',
                  recession ? onNegate : null,
                  semantic: 'Recession above the CEJ',
                ),
                key('⌫', onErase, semantic: 'Clear and go back'),
                key('›', onNext, semantic: 'Next site'),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
