import 'dart:async';
import 'dart:convert' show jsonEncode;

import 'package:flutter/foundation.dart' show listEquals, mapEquals;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:doctor_management_app/core/clinic/clinic_permission.dart';
import 'package:doctor_management_app/core/clinic/clinic_session.dart';
import 'package:doctor_management_app/core/screens/move_to_screen.dart';
import 'package:doctor_management_app/core/services/auth_providers.dart';
import 'package:doctor_management_app/core/ui/floating_round.dart';
import 'package:doctor_management_app/features/dashboard/data/providers/doctor_identity_provider.dart';
import 'package:doctor_management_app/features/dental/presentation/desktop/dental_ui.dart';
import 'package:doctor_management_app/features/radiology/data/radiology_models.dart';
import 'package:doctor_management_app/features/radiology/data/radiology_providers.dart';
import 'package:doctor_management_app/features/radiology/data/tooth_marks.dart';
import 'package:doctor_management_app/features/radiology/open_study.dart';
import 'package:doctor_management_app/features/radiology/presentation/radiology_ui.dart';
import 'package:doctor_management_app/features/radiology/presentation/reports/dictation.dart';
import 'package:doctor_management_app/features/radiology/presentation/reports/lesion_card.dart';
import 'package:doctor_management_app/features/radiology/presentation/reports/report_kit.dart';
import 'package:doctor_management_app/features/radiology/presentation/reports/report_share.dart';
import 'package:doctor_management_app/features/radiology/presentation/reports/report_workflow.dart';
import 'package:doctor_management_app/features/radiology/presentation/reports/study_context_panel.dart';
import 'package:doctor_management_app/features/radiology/presentation/reports/tooth_findings.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

enum _SaveState { saved, pending, saving, failed }

enum _SectionAction { up, down, remove }

/// Viewer-preference keys the editor owns (panel width and visibility).
const _prefWidth = 'report.leftWidth';
const _prefOpen = 'report.leftOpen';
const _minPanel = 240.0;
const _maxPanel = 460.0;

/// Below this width (phones) the study panel can't sit beside the report,
/// so it takes the whole screen when shown instead.
const _compactWidth = 760.0;

/// One heading of the report being written.
class _Section {
  _Section(RadReportSection s)
    : title = TextEditingController(text: s.title),
      body = TextEditingController(text: s.body);

  final String key = radId('sec_');
  final TextEditingController title;
  final TextEditingController body;
  final FocusNode titleFocus = FocusNode();
  final FocusNode focus = FocusNode();

  void dispose() {
    title.dispose();
    body.dispose();
    titleFocus.dispose();
    focus.dispose();
  }
}

/// Writing the report for one study: the study beside it (key images,
/// measurements, exposure), the report in the middle (template, sections,
/// teeth, lesions, ceph values, impression), autosaved as a draft, then
/// marked preliminary, signed and sent.
class RadReportEditorScreen extends ConsumerStatefulWidget {
  const RadReportEditorScreen({super.key, required this.studyId});

  final String studyId;

  @override
  ConsumerState<RadReportEditorScreen> createState() =>
      _RadReportEditorScreenState();
}

class _RadReportEditorScreenState extends ConsumerState<RadReportEditorScreen> {
  // Read in initState, while mounted: dispose() saves through it.
  late final RadiologyController _rad;

  /// The working copy; the text lives in the controllers until saved.
  RadReport? _report;

  /// Saved at least once (a new report isn't saved until it's touched).
  bool _persisted = false;

  /// updatedAt of the version held here, to spot changes made elsewhere
  /// (the viewer's "include in report").
  DateTime? _lastKnown;

  final _title = TextEditingController();
  final _technique = TextEditingController();
  final _impression = TextEditingController();
  final _recommendations = TextEditingController();
  final _impressionFocus = FocusNode();
  final _recommendationsFocus = FocusNode();
  final List<_Section> _sections = [];
  Map<String, String> _teeth = {};
  List<RadLesion> _lesions = [];
  List<String> _keyIds = [];
  List<String> _measureIds = [];
  Set<String> _knownKeys = {};

  /// Other X-rays of the visit whose findings are in this report.
  List<RadIncludedXray> _included = [];

  /// The lines written for findings, and the rows of included X-rays already
  /// put in (see [RadReport.written] and [RadReport.offeredRows]).
  Map<String, RadWritten> _written = {};
  Set<String> _offered = {};

  /// The copy last read from or written to the store.
  RadReport? _stored;

  /// Set when a newer copy arrived while there was unsaved typing here: nothing
  /// more is saved from this screen.
  String? _stale;

  /// May change clinical records; others can only look.
  bool _mayEdit = false;

  /// Counts reloads, so fields that hold their own text are built again.
  int _loads = 0;

  Timer? _timer;
  Future<void>? _inFlight;
  bool _dirty = false;
  _SaveState _state = _SaveState.saved;
  DateTime? _savedAt;

  /// The field the mic is on.
  String? _dictating;
  double _panelWidth = 300;
  bool _panelOpen = true;

  /// On a phone the panel replaces the report while shown; not saved.
  bool _compactPanel = false;
  bool _compact = false;
  bool _prefsRead = false;

  bool get _locked =>
      !_mayEdit || _stale != null || (_report?.isSigned ?? false);

  @override
  void initState() {
    super.initState();
    _rad = ref.read(radiologyProvider);
  }

  @override
  void dispose() {
    _timer?.cancel();
    if (_dirty && _report != null && !_locked) {
      // Leaving mid-edit: keep what was typed.
      unawaited(_rad.saveReport(_compose()));
    }
    for (final t in [_title, _technique, _impression, _recommendations]) {
      t.dispose();
    }
    _impressionFocus.dispose();
    _recommendationsFocus.dispose();
    for (final s in _sections) {
      s.dispose();
    }
    super.dispose();
  }

  // ───────────────────────────── Loading ─────────────────────────────

  static String _defaultTitle(RadStudy s) {
    final q = s.clinicalQuestion.trim();
    return q.isEmpty
        ? '${s.modality.label} report'
        : '${s.modality.label} report — $q';
  }

  static int? _age(RadStudy s) {
    final dob = s.patientDob;
    if (dob == null) return null;
    final now = DateTime.now();
    var y = now.year - dob.year;
    if (now.month < dob.month ||
        (now.month == dob.month && now.day < dob.day)) {
      y--;
    }
    return y;
  }

  /// Starts from the saved report, or a new one from the study type's
  /// first template (with every key image and measurement included).
  void _init(RadStudy s, RadReport? existing, List<RadTemplate> templates) {
    final RadReport r;
    if (existing != null) {
      r = existing;
      _persisted = true;
    } else {
      final now = DateTime.now();
      final t = templates.where((t) => t.modality == s.modality).firstOrNull;
      r = RadReport(
        id: radId('rep_'),
        studyId: s.id,
        patientId: s.patientId,
        templateId: t?.id ?? '',
        title: _defaultTitle(s),
        technique: t?.technique ?? '',
        sections: t == null || t.sections.isEmpty
            ? const [RadReportSection(title: 'Findings')]
            : t.sections,
        impression: t?.impression ?? '',
        keyImageIds: [for (final k in s.keyImages) k.id],
        measurementIds: [for (final m in radMeasurementRows(s)) m.id],
        createdAt: now,
        updatedAt: now,
      );
    }
    _load(r);
    _knownKeys = {for (final k in s.keyImages) k.id};
    // Key images marked since the report was last saved are for it.
    if (existing != null && !existing.isSigned) {
      final fresh = [
        for (final k in s.keyImages)
          if (k.createdAt.isAfter(existing.updatedAt) &&
              !_keyIds.contains(k.id))
            k.id,
      ];
      if (fresh.isNotEmpty) {
        _keyIds.addAll(fresh);
        _markDirty();
      }
    }
  }

  /// Puts [r] on screen.
  void _load(RadReport r) {
    _report = r;
    _stored = r;
    _lastKnown = r.updatedAt;
    _title.text = r.title;
    _technique.text = r.technique;
    _impression.text = r.impression;
    _recommendations.text = r.recommendations;
    _disposeLater(_sections);
    _sections
      ..clear()
      ..addAll(r.sections.map(_Section.new));
    _teeth = {...r.toothFindings};
    _lesions = [...r.lesions];
    _keyIds = [...r.keyImageIds];
    _measureIds = [...r.measurementIds];
    _included = [...r.included];
    _written = {...r.written};
    _offered = {...r.offeredRows};
    _dictating = null;
    _loads++;
  }

  /// A newer copy from somewhere else (another device, or the viewer ticking
  /// "include in report") is never silently written over.
  void _onNewer(RadReport next) {
    String rest(RadReport r) => jsonEncode(
      r.toJson()
        ..remove('updatedAt')
        ..remove('keyImageIds')
        ..remove('measurementIds'),
    );
    if (rest(next) == rest(_stored!)) {
      // Only what was ticked for the report.
      _stored = next;
      _lastKnown = next.updatedAt;
      _keyIds = [...next.keyImageIds];
      _measureIds = [...next.measurementIds];
    } else if (!_dirty) {
      _timer?.cancel();
      _persisted = true;
      _state = _SaveState.saved;
      _savedAt = next.updatedAt;
      _load(next);
    } else {
      _timer?.cancel();
      _dirty = false;
      _dictating = null;
      _lastKnown = next.updatedAt;
      _stale = next.isSigned && !_report!.isSigned
          ? 'Signed on another device. Your last changes are not saved. '
                'Open the report again.'
          : 'Changed on another device. Your last changes are not saved. '
                'Open the report again.';
      radToast(context, _stale!);
    }
  }

  // ───────────────────────────── Saving ─────────────────────────────

  RadReport _compose() => _report!.copyWith(
    title: _title.text.trim(),
    technique: _technique.text.trim(),
    sections: [
      for (final s in _sections)
        RadReportSection(title: s.title.text.trim(), body: s.body.text.trim()),
    ],
    impression: _impression.text.trim(),
    recommendations: _recommendations.text.trim(),
    toothFindings: {..._teeth},
    lesions: [..._lesions],
    keyImageIds: [..._keyIds],
    measurementIds: [..._measureIds],
    included: [..._included],
    written: {..._written},
    offeredRows: [..._offered],
  );

  /// Marks unsaved edits and restarts the autosave timer. Doesn't rebuild
  /// (safe to call while building).
  void _markDirty() {
    if (_locked) return;
    _dirty = true;
    _state = _SaveState.pending;
    _timer?.cancel();
    _timer = Timer(const Duration(milliseconds: 1200), _save);
  }

  /// A keystroke: rebuilds only when the save status line changes.
  void _changed() {
    final was = _state;
    _markDirty();
    if (was != _SaveState.pending && mounted) setState(() {});
  }

  /// Saves now, after any save still running (so an audited status change
  /// never races an autosave).
  Future<void> _save({String? audit}) {
    _timer?.cancel();
    final prev = _inFlight;
    Future<void> run() async {
      if (prev != null) await prev;
      await _write(audit);
    }

    final next = run();
    _inFlight = next;
    return next.whenComplete(() {
      if (identical(_inFlight, next)) _inFlight = null;
    });
  }

  Future<void> _write(String? audit) async {
    if (_report == null || !mounted || !_mayEdit || _stale != null) return;
    final r = _compose();
    _report = r;
    _lastKnown = r.updatedAt;
    _dirty = false;
    setState(() => _state = _SaveState.saving);
    try {
      await _rad.saveReport(
        r,
        auditAction: audit ?? (_persisted ? null : 'Started report'),
      );
      _stored = r;
      _persisted = true;
      _savedAt = DateTime.now();
      if (mounted) {
        setState(() => _state = _dirty ? _SaveState.pending : _SaveState.saved);
      }
    } catch (_) {
      _dirty = true;
      if (mounted) setState(() => _state = _SaveState.failed);
    }
  }

  Future<void> _leave() async {
    if (_dirty) await _save();
    if (mounted) Navigator.of(context).pop();
  }

  /// [_leave] for moving to another monitor: stays when the save failed.
  Future<bool> _leaveForScreen() async {
    await (_dirty ? _save() : _inFlight);
    if (!mounted || _dirty) return false;
    Navigator.of(context).pop();
    return true;
  }

  /// Controllers still attached to fields on screen are let go after the
  /// frame that removes them.
  void _disposeLater(Iterable<_Section> gone) {
    final list = gone.toList();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      for (final s in list) {
        s.dispose();
      }
    });
  }

  // ───────────────────────────── Workflow ─────────────────────────────

  String _me() {
    final s = ref.read(radSettingsProvider).value;
    if (s != null && s.signatureName.trim().isNotEmpty) {
      return s.signatureName.trim();
    }
    return ref.read(doctorIdentityProvider).fullName ?? '';
  }

  /// Moves the report on and keeps a copy of it in the history.
  Future<void> _setStatus(
    RadReportStatus status, {
    required String audit,
    required String by,
    DateTime? signedAt,
    String? signedBy,
    String? signedByUid,
    List<RadSignedRow>? signedRows,
  }) async {
    final now = DateTime.now();
    final base = _compose();
    setState(() {
      _report = base.copyWith(
        status: status,
        signedAt: signedAt,
        signedBy: signedBy,
        signedByUid: signedByUid,
        signedRows: signedRows,
        versions: [
          ...base.versions,
          RadReportVersion(
            at: now,
            status: status,
            snapshot: base.toPlainText(),
            by: by,
          ),
        ],
      );
      _dictating = null;
    });
    await _save(audit: audit);
  }

  Future<void> _markPreliminary() => _setStatus(
    RadReportStatus.preliminary,
    audit: 'Marked preliminary',
    by: _me(),
  );

  Future<void> _sign() async {
    if (_impression.text.trim().isEmpty) {
      radToast(context, 'Write the impression before signing.');
      _impressionFocus.requestFocus();
      return;
    }
    final sig = await showRadSignDialog(context);
    // It may have been signed or changed elsewhere while the dialog was open.
    if (sig == null || !mounted || _locked) return;
    final study = ref.read(radStudyProvider(widget.studyId)).value;
    final now = DateTime.now();
    await _setStatus(
      RadReportStatus.finalised,
      audit: 'Signed report',
      by: sig.signatureName,
      signedAt: now,
      signedBy: sig.signatureName,
      signedByUid: ref.read(authStateProvider).value?.uid ?? '',
      // What is measured now is what this signature stands for.
      signedRows: study == null
          ? null
          : [
              for (final m in radReportRows(study, _others(study)))
                if (_measureIds.contains(m.id))
                  (label: m.label, value: m.value),
            ],
    );
  }

  Future<void> _addendum() async {
    final text = await showRadAddendumDialog(context);
    if (text == null || !mounted || !_mayEdit || _stale != null) return;
    final by = _me();
    final now = DateTime.now();
    final r = _report!;
    final withText = r.copyWith(
      addenda: [
        ...r.addenda,
        RadAddendum(at: now, text: text, by: by),
      ],
    );
    setState(() {
      _report = withText.copyWith(
        versions: [
          ...withText.versions,
          RadReportVersion(
            at: now,
            status: withText.status,
            snapshot: withText.toPlainText(),
            by: by,
          ),
        ],
      );
    });
    await _save(audit: 'Added addendum');
    if (mounted && _report!.sharedAt != null) {
      radToast(
        context,
        'Addendum added. Send the report again so the referrer has it.',
      );
    }
  }

  Future<void> _share(RadStudy s, RadReferrer? referrer) async {
    if (_stale != null) {
      radToast(context, _stale!);
      return;
    }
    if (_dirty) await _save();
    if (!mounted) return;
    await showRadShareDialog(
      context,
      study: s,
      report: _compose(),
      referrer: referrer,
      onShared: (via) async {
        if (!mounted) return;
        setState(
          () => _report = _report!.copyWith(
            sharedAt: DateTime.now(),
            sharedVia: via,
          ),
        );
        await _save(audit: 'Sent by $via');
      },
    );
  }

  Future<void> _applyTemplate(RadTemplate t) async {
    final hasText =
        _technique.text.trim().isNotEmpty ||
        _impression.text.trim().isNotEmpty ||
        _sections.any((s) => s.body.text.trim().isNotEmpty);
    if (hasText) {
      final ok = await confirmDental(
        context,
        title: 'Switch to ${t.name}?',
        body:
            "Technique, sections and impression take the template's wording. The title, "
            'teeth, lesions and recommendations stay.',
        action: 'Switch',
      );
      if (!ok || !mounted) return;
    }
    setState(() {
      _report = _report!.copyWith(templateId: t.id);
      _technique.text = t.technique;
      _impression.text = t.impression;
      _disposeLater(_sections);
      _sections
        ..clear()
        ..addAll(
          (t.sections.isEmpty
                  ? const [RadReportSection(title: 'Findings')]
                  : t.sections)
              .map(_Section.new),
        );
      _dictating = null;
      _markDirty();
    });
  }

  void _addSection() {
    final s = _Section(const RadReportSection(title: ''));
    setState(() {
      _sections.add(s);
      _markDirty();
    });
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => s.titleFocus.requestFocus(),
    );
  }

  Future<void> _sectionAction(int i, _SectionAction a) async {
    switch (a) {
      case _SectionAction.up:
      case _SectionAction.down:
        final to = a == _SectionAction.up ? i - 1 : i + 1;
        if (to < 0 || to >= _sections.length) return;
        setState(() {
          _sections.insert(to, _sections.removeAt(i));
          _markDirty();
        });
      case _SectionAction.remove:
        final s = _sections[i];
        if (s.body.text.trim().isNotEmpty) {
          final ok = await confirmDental(
            context,
            title:
                'Remove ${s.title.text.trim().isEmpty ? 'this section' : s.title.text.trim()}?',
            body:
                'The section and what you wrote in it are taken out of the report.',
            action: 'Remove',
          );
          if (!ok || !mounted) return;
        }
        setState(() {
          _sections.remove(s);
          if (_dictating == s.key) _dictating = null;
          _markDirty();
        });
        _disposeLater([s]);
    }
  }

  void _toggleDictation(String id, FocusNode focus) {
    setState(() => _dictating = _dictating == id ? null : id);
    if (_dictating == id) focus.requestFocus();
  }

  /// Every study the reports are read from, for the X-rays of this visit.
  List<RadStudy> get _studies =>
      ref.read(radStudiesProvider).value ?? const <RadStudy>[];

  /// The other X-rays in the report that are still here, with their tags. One
  /// since moved to another patient is left out.
  List<({RadStudy study, String label})> _others(RadStudy study) => [
    for (final x in _included)
      for (final s in _studies)
        if (s.id == x.studyId && radSamePatient(study, s))
          (study: s, label: x.label),
  ];

  List<String> get _bodies => [for (final s in _sections) s.body.text];

  /// The report's lines brought up to date with what the images say now, and
  /// the bone levels of the other X-rays not put in yet.
  ({
    Map<String, String> teeth,
    List<String> bodies,
    List<String> general,
    Map<String, RadWritten> written,
    Set<String> bone,
  })
  _found(RadStudy study) {
    final others = _others(study);
    final up = radUpdateReport(
      [(study: study, label: ''), ...others],
      teeth: _teeth,
      bodies: _bodies,
      written: _written,
    );
    return (
      teeth: up.teeth,
      bodies: up.bodies,
      general: up.general,
      written: up.written,
      bone: {
        for (final o in others)
          for (final r in radBoneRows(o.study, o.label))
            if (!_offered.contains(r.id) && !_measureIds.contains(r.id)) r.id,
      },
    );
  }

  /// Whether pressing the button would take out or change something written.
  bool _rewrites(Map<String, String> teeth, List<String> bodies) =>
      !listEquals(bodies, _bodies) ||
      _teeth.entries.any((e) => !(teeth[e.key] ?? '').startsWith(e.value));

  bool _inReport(String line) => _sections.any(
    (s) => s.body.text.split('\n').any((l) => l.trim() == line.trim()),
  );

  /// Adds [lines] to the Findings section, leaving out what is there already.
  void _writeFindings(List<String> lines) {
    // Pressed twice: what is already written stays as it is.
    final fresh = [
      for (final g in lines)
        if (!_inReport(g)) g,
    ];
    if (fresh.isEmpty) return;
    var section = _sections
        .where((s) => s.title.text.trim().toLowerCase() == 'findings')
        .firstOrNull;
    if (section == null) {
      section = _Section(const RadReportSection(title: 'Findings'));
      _sections.add(section);
    }
    section.body.text = [
      section.body.text.trim(),
      ...fresh,
    ].where((e) => e.isNotEmpty).join('\n');
  }

  void _apply(
    Map<String, String> teeth,
    List<String> bodies,
    List<String> general,
    Map<String, RadWritten> written,
  ) {
    _teeth = teeth;
    for (var i = 0; i < bodies.length; i++) {
      if (_sections[i].body.text != bodies[i]) {
        _sections[i].body.text = bodies[i];
      }
    }
    _writeFindings(general);
    _written = written;
  }

  /// Brings what was marked, measured or accepted on the images into the
  /// report, and takes back its own lines that no longer hold.
  void _addFindings(RadStudy study) {
    final found = _found(study);
    final updated = _rewrites(found.teeth, found.bodies);
    setState(() {
      _apply(found.teeth, found.bodies, found.general, found.written);
      _measureIds = {..._measureIds, ...found.bone}.toList();
      _offered = {..._offered, ...found.bone};
      _markDirty();
    });
    if (mounted) {
      radToast(
        context,
        updated
            ? 'Report updated from the images'
            : 'Findings added to the report',
      );
    }
  }

  void _include(RadStudy study, RadStudy other, List<RadStudy> visit) {
    final label = radXrayLabel(
      other,
      [study, ...visit],
      taken: {for (final x in _included) x.label},
    );
    final more = radUpdateReport(
      [(study: other, label: label)],
      teeth: _teeth,
      bodies: _bodies,
      written: _written,
    );
    final rows = [for (final r in radBoneRows(other, label)) r.id];
    setState(() {
      _included = [..._included, (studyId: other.id, label: label)];
      _apply(more.teeth, more.bodies, more.general, more.written);
      _measureIds = {..._measureIds, ...rows}.toList();
      _offered = {..._offered, ...rows};
      _markDirty();
    });
  }

  Future<void> _exclude(RadIncludedXray x) async {
    final ok = await confirmDental(
      context,
      title: 'Take out ${x.label}?',
      body: 'Its findings and bone levels leave this report. The X-ray stays.',
      action: 'Take out',
    );
    if (!ok || !mounted || _locked) return;
    final theirs = {
      for (final s in _studies)
        if (s.id == x.studyId) ...radBoneRows(s, x.label).map((r) => r.id),
    };
    bool isTheirs(String key) => key.startsWith('${x.label}|');
    final wrote = [
      for (final e in _written.entries)
        if (isTheirs(e.key)) e.value.text,
    ];
    setState(() {
      _included = _included.where((e) => e.studyId != x.studyId).toList();
      _teeth = radWithoutXray(_teeth, x.label, wrote: wrote);
      for (final s in _sections) {
        if (s.body.text.contains(radFromTag(x.label))) {
          s.body.text = radWithoutXrayLines(s.body.text, x.label, wrote: wrote);
        }
      }
      _written = {..._written}..removeWhere((k, _) => isTheirs(k));
      _offered = _offered.difference(theirs);
      _measureIds = _measureIds.where((id) => !theirs.contains(id)).toList();
      _markDirty();
    });
  }

  /// Shown when the images hold something the report does not say yet, or no
  /// longer hold something it does.
  Widget? _findingsButton(RadStudy study) {
    final found = _found(study);
    final updates = _rewrites(found.teeth, found.bodies);
    if (!updates &&
        mapEquals(found.teeth, _teeth) &&
        found.general.isEmpty &&
        found.bone.isEmpty) {
      return null;
    }
    return CruCapsuleButton(
      label: updates
          ? 'Update findings from the images'
          : 'Add findings from the images',
      icon: CruIcons.plus,
      onPressed: () => _addFindings(study),
    );
  }

  /// The visit's other X-rays: which are in the report, and which can be.
  Widget? _xrayBlock(CruColors c, RadStudy study) {
    final visit = radSameVisit(study, _studies);
    final ids = {for (final x in _included) x.studyId};
    int count(RadStudy s) => radToothMarks(s).where((m) => m.confirmed).length;
    final offered = [
      for (final s in visit)
        if (!ids.contains(s.id) &&
            (count(s) > 0 || radBoneRows(s, '').isNotEmpty))
          s,
    ];
    if (_included.isEmpty && (_locked || offered.isEmpty)) return null;

    String when(RadStudy s) =>
        '${RadFormat.date(s.studyDate)}, ${RadFormat.time(s.studyDate)}';
    Widget row(
      String title,
      String detail,
      String? action,
      VoidCallback onTap, {
      Color? tint,
    }) => Padding(
      padding: const EdgeInsets.symmetric(vertical: CruSpace.s8),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: CruType.callout.tabular.tint(c.label)),
                Text(
                  detail,
                  style: CruType.caption.tabular.tint(tint ?? c.label2),
                ),
              ],
            ),
          ),
          if (action != null) ...[
            const SizedBox(width: CruSpace.s12),
            CruCapsuleButton(label: action, onPressed: onTap),
          ],
        ],
      ),
    );
    Widget included(RadIncludedXray x) {
      final s = _studies.where((s) => s.id == x.studyId).firstOrNull;
      final moved = s != null && !radSamePatient(study, s);
      return row(
        x.label,
        s == null
            ? 'This X-ray is no longer here'
            : moved
            ? 'This X-ray now belongs to another patient'
            : when(s),
        _locked ? null : 'Take out',
        () => _exclude(x),
        tint: moved ? c.amberText : null,
      );
    }

    String found(RadStudy s) {
      final n = count(s);
      return n == 0 ? 'Bone levels' : '$n ${n == 1 ? 'finding' : 'findings'}';
    }

    return RadBlock(
      title: const Text('X-rays in this report'),
      caption: _included.isEmpty
          ? null
          : 'Findings not marked "from" another X-ray are from this '
                '${study.extras['fmx'] is Map ? 'Full mouth' : study.modality.short}.',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final x in _included) included(x),
          if (!_locked)
            for (final s in offered)
              row(
                s.extras['fmx'] is Map ? 'Full mouth' : s.modality.label,
                '${when(s)} · ${found(s)}',
                'Include',
                () => _include(study, s, visit),
              ),
        ],
      ),
    );
  }

  void _togglePanel() {
    if (_compact) {
      setState(() => _compactPanel = !_compactPanel);
      return;
    }
    setState(() => _panelOpen = !_panelOpen);
    unawaited(_rad.saveViewerPrefs({_prefOpen: _panelOpen}));
  }

  // ───────────────────────────── Build ─────────────────────────────

  @override
  Widget build(BuildContext context) {
    // The same check the X-ray viewer makes before it lets anything change.
    _mayEdit = ref.watch(clinicCanProvider(ClinicPermission.clinicalEdit));
    final c = context.cru;
    final studyAsync = ref.watch(radStudyProvider(widget.studyId));
    final reportsAsync = ref.watch(radReportsProvider);
    final templatesAsync = ref.watch(radTemplatesProvider);
    final settingsAsync = ref.watch(radSettingsProvider);
    final phrases = ref.watch(radPhrasesProvider).value ?? const <RadPhrase>[];
    final referrers = ref.watch(radReferrerByIdProvider);
    ref.watch(radStudiesProvider);

    ref.listen<RadReport?>(radReportForStudyProvider(widget.studyId), (
      _,
      next,
    ) {
      final known = _lastKnown;
      if (next == null || _report == null || known == null) return;
      if (_stale != null || !next.updatedAt.isAfter(known)) return;
      if (_persisted && next.id != _report!.id) return;
      setState(() => _onNewer(next));
    });

    final study = studyAsync.value;
    if (_report == null) {
      final ready =
          studyAsync.hasValue &&
          reportsAsync.hasValue &&
          (templatesAsync.hasValue || templatesAsync.hasError);
      if (!ready) {
        return _shell(
          c,
          Text('Opening the report…', style: CruType.subhead.tint(c.label3)),
        );
      }
      if (study == null) {
        return _shell(
          c,
          DentalEmptyState(
            icon: RadIcons.report,
            title: "This study isn't here any more",
            body: 'It may have been deleted from the worklist.',
            actions: [
              CruButton(
                label: 'Back',
                onPressed: () => Navigator.of(context).pop(),
              ),
            ],
          ),
        );
      }
      _init(
        study,
        ref.read(radReportForStudyProvider(widget.studyId)),
        templatesAsync.value ?? const <RadTemplate>[],
      );
    }
    if (study == null) {
      return _shell(
        c,
        Text('Opening the report…', style: CruType.subhead.tint(c.label3)),
      );
    }

    final settings = settingsAsync.value ?? const RadSettings();
    if (!_prefsRead && settingsAsync.hasValue) {
      _prefsRead = true;
      final w = settings.viewer[_prefWidth];
      if (w is num) _panelWidth = w.toDouble().clamp(_minPanel, _maxPanel);
      _panelOpen = settings.viewer[_prefOpen] != false;
    }

    // Key images marked while the report is open go into it.
    final newKeys = [
      for (final k in study.keyImages)
        if (!_knownKeys.contains(k.id)) k.id,
    ];
    if (newKeys.isNotEmpty) {
      _knownKeys.addAll(newKeys);
      if (!_locked) {
        _keyIds = [..._keyIds, ...newKeys.where((id) => !_keyIds.contains(id))];
        _markDirty();
      }
    }

    final referrer = referrers[study.referrerId];
    // The included X-rays' bone levels can be ticked off too.
    final allRows = radReportRows(study, _others(study));
    final templates = templatesAsync.value ?? const <RadTemplate>[];
    final compact = MediaQuery.sizeOf(context).width < _compactWidth;
    _compact = compact;

    final panel = ColoredBox(
      color: c.surface,
      child: RadStudyContextPanel(
        study: study,
        referrer: referrer,
        rows: allRows,
        keyImageIds: _keyIds,
        measurementIds: _measureIds,
        readOnly: _locked,
        onToggleKeyImage: (id) => setState(() {
          _keyIds = _keyIds.contains(id)
              ? _keyIds.where((e) => e != id).toList()
              : [..._keyIds, id];
          _markDirty();
        }),
        onToggleMeasurement: (id) => setState(() {
          _measureIds = _measureIds.contains(id)
              ? _measureIds.where((e) => e != id).toList()
              : [..._measureIds, id];
          _markDirty();
        }),
        onIncludeAllMeasurements: () => setState(() {
          _measureIds = {..._measureIds, ...allRows.map((r) => r.id)}.toList();
          _markDirty();
        }),
        onOpenViewer: (imageId) =>
            openRadStudy(context, ref, study, imageId: imageId),
      ),
    );

    final page = compact ? CruSpace.s12 : CruSpace.s32;
    final report = Column(
      children: [
        Expanded(
          child: SingleChildScrollView(
            padding: EdgeInsets.fromLTRB(
              page,
              compact ? CruSpace.s12 : CruSpace.s24,
              page,
              page,
            ),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 880),
                child: _document(
                  c,
                  study,
                  referrer,
                  settings,
                  templates,
                  phrases,
                ),
              ),
            ),
          ),
        ),
        _footer(c),
      ],
    );

    return PopScope(
      canPop: !_dirty,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _leave();
      },
      child: CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.keyS, control: true): () {
            if (!_locked) _save();
          },
        },
        child: Focus(
          autofocus: true,
          child: Scaffold(
            backgroundColor: c.canvas,
            body: Column(
              children: [
                _topBar(c, study, referrer, compact),
                Expanded(
                  child: compact
                      // Phone: the panel and the report take turns.
                      ? (_compactPanel ? panel : report)
                      : Row(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            if (_panelOpen) ...[
                              SizedBox(width: _panelWidth, child: panel),
                              _Resizer(
                                onDrag: (dx) => setState(
                                  () => _panelWidth = (_panelWidth + dx).clamp(
                                    _minPanel,
                                    _maxPanel,
                                  ),
                                ),
                                onEnd: () => _rad.saveViewerPrefs({
                                  _prefWidth: _panelWidth,
                                }),
                              ),
                            ],
                            Expanded(child: report),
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

  /// Loading and missing-study frame: a back button and a message.
  Widget _shell(CruColors c, Widget child) => Scaffold(
    backgroundColor: c.canvas,
    body: Stack(
      children: [
        Center(child: child),
        Positioned(
          left: CruSpace.s16,
          top: CruSpace.s12 + MediaQuery.paddingOf(context).top,
          child: FloatingRound(
            icon: CruIcons.chevronLeft,
            label: 'Back',
            onTap: () => Navigator.of(context).pop(),
          ),
        ),
      ],
    ),
  );

  Widget _topBar(CruColors c, RadStudy s, RadReferrer? referrer, bool compact) {
    final panelShown = compact ? _compactPanel : _panelOpen;
    void critical() =>
        showRadCriticalDialog(context, studyId: s.id, referrer: referrer);
    // Clear the phone's status bar / camera cutout (zero on desktop).
    final inset = MediaQuery.paddingOf(context).top;
    final line = [
      if (cruIsPhone(context)) s.modality.short,
      RadFormat.patientLine(s, DateTime.now()),
      RadFormat.date(s.studyDate),
      if (referrer != null) 'from ${referrer.name}',
    ].where((e) => e.isNotEmpty).join(' · ');
    final studyId = s.id;
    final toScreen = [
      if (MoveToScreenButton.shownIn(context)) ...[
        MoveToScreenButton(
          id: 'report:$studyId',
          title: 'Report: ${s.patientName}',
          size: CruSize.control,
          page: (_) => RadReportEditorScreen(studyId: studyId),
          leave: _leaveForScreen,
        ),
        const SizedBox(width: CruSpace.s8),
      ],
    ];
    return Container(
      height: 64 + inset,
      padding: EdgeInsets.fromLTRB(
        compact ? CruSpace.s8 : CruSpace.s16,
        inset,
        compact ? CruSpace.s8 : CruSpace.s16,
        0,
      ),
      decoration: BoxDecoration(
        color: c.surface,
        border: Border(bottom: BorderSide(color: c.hairline)),
      ),
      child: Row(
        children: [
          if (cruIsPhone(context)) ...[
            FloatingRound(
              icon: CruIcons.chevronLeft,
              label: 'Back',
              onTap: _leave,
              size: CruSize.control,
            ),
            const SizedBox(width: CruSpace.s4),
          ] else
            CruIconButton(
              icon: CruIcons.chevronLeft,
              size: CruSize.control,
              semanticLabel: 'Back',
              tooltip: 'Back',
              onPressed: _leave,
            ),
          if (!compact) const SizedBox(width: CruSpace.s4),
          CruIconButton(
            icon: CruIcons.sidebar,
            size: CruSize.control,
            iconSize: 18,
            semanticLabel: panelShown ? 'Hide study panel' : 'Show study panel',
            tooltip: panelShown ? 'Hide study panel' : 'Show study panel',
            onPressed: _togglePanel,
          ),
          SizedBox(width: compact ? CruSpace.s4 : CruSpace.s12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        s.patientName.isEmpty
                            ? 'Unnamed patient'
                            : s.patientName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: CruType.headline.tint(c.label),
                      ),
                    ),
                    // The name needs the room on a phone.
                    if (!cruIsPhone(context)) ...[
                      const SizedBox(width: CruSpace.s8),
                      RadModalityBadge(s.modality),
                    ],
                  ],
                ),
                if (line.isNotEmpty)
                  Text(
                    line,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: CruType.caption.tabular.tint(c.label2),
                  ),
              ],
            ),
          ),
          if (compact) ...[
            // Save state moves to the footer; actions lose their labels.
            const SizedBox(width: CruSpace.s4),
            _CriticalButton(
              critical: s.critical,
              compact: true,
              onPressed: critical,
            ),
            CruIconButton(
              icon: RadIcons.history,
              size: CruSize.control,
              iconSize: 18,
              semanticLabel: 'History',
              tooltip: 'History',
              onPressed: () => showRadVersionHistory(context, _report!),
            ),
            ...toScreen,
            CruIconButton(
              icon: RadIcons.share,
              size: CruSize.control,
              iconSize: 18,
              semanticLabel: 'Share',
              tooltip: 'Share',
              onPressed: () => _share(s, referrer),
            ),
          ] else ...[
            const SizedBox(width: CruSpace.s12),
            _saveStatus(c),
            const SizedBox(width: CruSpace.s16),
            _CriticalButton(critical: s.critical, onPressed: critical),
            const SizedBox(width: CruSpace.s8),
            CruButton(
              label: 'History',
              icon: RadIcons.history,
              kind: CruButtonKind.secondary,
              onPressed: () => showRadVersionHistory(context, _report!),
            ),
            const SizedBox(width: CruSpace.s8),
            ...toScreen,
            // Same place in every state; the one filled action once signed.
            CruButton(
              label: 'Share',
              icon: RadIcons.share,
              kind: _locked ? CruButtonKind.primary : CruButtonKind.secondary,
              onPressed: () => _share(s, referrer),
            ),
          ],
        ],
      ),
    );
  }

  Widget _saveStatus(CruColors c) {
    if (_locked) return const SizedBox.shrink();
    return switch (_state) {
      _SaveState.failed => CruLink(
        label: "Couldn't save · Retry",
        color: c.amberText,
        onPressed: _save,
      ),
      _SaveState.saving => Text(
        'Saving…',
        style: CruType.caption.tint(c.label3),
      ),
      _SaveState.pending => Text(
        'Unsaved changes',
        style: CruType.caption.tint(c.label3),
      ),
      _SaveState.saved => Text(
        _persisted
            ? 'Saved ${RadFormat.time(_savedAt ?? _report!.updatedAt)}'
            : 'Saves as you type',
        style: CruType.caption.tabular.tint(c.label3),
      ),
    };
  }

  Widget _footer(CruColors c) {
    final r = _report!;
    final text =
        _stale ??
        switch (r.status) {
          RadReportStatus.finalised =>
            '${['Signed', if (r.signedBy.isNotEmpty) 'by ${r.signedBy}', if (r.signedAt != null) RadFormat.dateTime(r.signedAt!)].join(' ')}. Locked; an addendum adds to it.',
          _ when !_mayEdit => 'You can look at this report, but not change it.',
          RadReportStatus.draft => 'Saves as you type. Ctrl + S saves now.',
          RadReportStatus.preliminary =>
            'Preliminary: still editable. Sign it when final.',
        };
    if (_compact) return _compactFooter(c, r, text);
    return Container(
      height: 64,
      padding: const EdgeInsets.symmetric(horizontal: CruSpace.s24),
      decoration: BoxDecoration(
        color: c.surface,
        border: Border(top: BorderSide(color: c.hairline)),
      ),
      child: Row(
        children: [
          radReportStatusPill(c, r.status),
          const SizedBox(width: CruSpace.s10),
          if (_locked) ...[
            CruIcon(
              RadReportIcons.lock,
              size: 15,
              strokeWidth: 1.9,
              color: c.label3,
            ),
            const SizedBox(width: CruSpace.s6),
          ],
          Expanded(
            child: Text(
              text,
              maxLines: _stale == null ? 1 : 2,
              overflow: TextOverflow.ellipsis,
              style: CruType.subhead.tabular.tint(
                _stale == null ? c.label2 : c.amberText,
              ),
            ),
          ),
          const SizedBox(width: CruSpace.s12),
          if (!_locked && r.status == RadReportStatus.draft) ...[
            CruButton(
              label: 'Mark preliminary',
              kind: CruButtonKind.inset,
              onPressed: _markPreliminary,
            ),
            const SizedBox(width: CruSpace.s10),
          ],
          if (!_locked)
            CruButton(
              label: 'Sign & finalise',
              icon: RadIcons.signature,
              onPressed: _sign,
            )
          else if (r.isSigned && _mayEdit && _stale == null)
            CruButton(
              label: 'Add addendum',
              icon: RadReportIcons.addendum,
              kind: CruButtonKind.inset,
              onPressed: _addendum,
            ),
        ],
      ),
    );
  }

  /// Phone footer: status and save state on one line, the actions below
  /// sharing the width.
  Widget _compactFooter(CruColors c, RadReport r, String text) {
    final status = _locked
        ? Text(
            text,
            maxLines: _stale == null ? 2 : 3,
            overflow: TextOverflow.ellipsis,
            style: CruType.caption.tabular.tint(
              _stale == null ? c.label2 : c.amberText,
            ),
          )
        : _saveStatus(c);
    return Container(
      padding: const EdgeInsets.all(CruSpace.s12),
      decoration: BoxDecoration(
        color: c.surface,
        border: Border(top: BorderSide(color: c.hairline)),
      ),
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                radReportStatusPill(c, r.status),
                const SizedBox(width: CruSpace.s8),
                if (_locked) ...[
                  CruIcon(
                    RadReportIcons.lock,
                    size: 15,
                    strokeWidth: 1.9,
                    color: c.label3,
                  ),
                  const SizedBox(width: CruSpace.s6),
                ],
                Expanded(child: status),
              ],
            ),
            const SizedBox(height: CruSpace.s8),
            Row(
              children: [
                if (!_locked && r.status == RadReportStatus.draft) ...[
                  Expanded(
                    child: CruButton(
                      label: 'Preliminary',
                      semanticLabel: 'Mark preliminary',
                      kind: CruButtonKind.inset,
                      expand: true,
                      onPressed: _markPreliminary,
                    ),
                  ),
                  const SizedBox(width: CruSpace.s8),
                ],
                if (!_locked || (r.isSigned && _mayEdit && _stale == null))
                  Expanded(
                    child: _locked
                        ? CruButton(
                            label: 'Add addendum',
                            icon: RadReportIcons.addendum,
                            kind: CruButtonKind.inset,
                            expand: true,
                            onPressed: _addendum,
                          )
                        : CruButton(
                            label: 'Sign & finalise',
                            icon: RadIcons.signature,
                            expand: true,
                            onPressed: _sign,
                          ),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _document(
    CruColors c,
    RadStudy study,
    RadReferrer? referrer,
    RadSettings settings,
    List<RadTemplate> templates,
    List<RadPhrase> phrases,
  ) {
    final r = _report!;
    final locked = _locked;
    final age = _age(study);
    final xrays = _xrayBlock(c, study);
    final included =
        (r.isSigned ? r.signedRows : null) ??
        [
          for (final m in radReportRows(study, _others(study)))
            if (_measureIds.contains(m.id)) (label: m.label, value: m.value),
        ];
    final ceph = radCephTables(study);

    Widget mic(String id, FocusNode focus) => RadDictationButton(
      active: _dictating == id,
      onPressed: () => _toggleDictation(id, focus),
    );

    final blocks = <Widget>[
      if (!locked || r.technique.trim().isNotEmpty)
        RadBlock(
          title: const Text('Technique'),
          child: RadTextArea(
            controller: _technique,
            phrases: phrases,
            readOnly: locked,
            minLines: 1,
            hint:
                'Field of view, voxel size, exposure, reconstructions reviewed',
            onChanged: _changed,
          ),
        ),
      for (var i = 0; i < _sections.length; i++)
        if (!locked || _sections[i].body.text.trim().isNotEmpty)
          _sectionBlock(c, i, phrases, mic),
      if (!locked)
        Padding(
          padding: const EdgeInsets.only(bottom: CruSpace.s8),
          child: Align(
            alignment: Alignment.centerLeft,
            child: CruCapsuleButton(
              label: 'Add section',
              icon: CruIcons.plus,
              onPressed: _addSection,
            ),
          ),
        ),
      ?xrays,
      if (!locked || _teeth.isNotEmpty)
        RadBlock(
          title: const Text('Teeth'),
          trailing: [if (!locked) ?_findingsButton(study)],
          child: RadToothFindings(
            findings: _teeth,
            readOnly: locked,
            childDefault: age != null && age < 12,
            phrases: phrases,
            onChanged: (m) => setState(() {
              _teeth = m;
              _markDirty();
            }),
          ),
        ),
      if (!locked || _lesions.isNotEmpty)
        RadBlock(
          title: const Text('Lesions'),
          caption: _lesions.isEmpty && !locked
              ? 'Describe each lesion with the standard checklist: location, size, shape, '
                    'borders, internal structure and effects.'
              : null,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (var i = 0; i < _lesions.length; i++)
                Padding(
                  padding: const EdgeInsets.only(bottom: CruSpace.s12),
                  child: RadLesionCard(
                    key: ValueKey('${_lesions[i].id}/$_loads'),
                    index: i,
                    lesion: _lesions[i],
                    readOnly: locked,
                    phrases: phrases,
                    showAiDifferential: !locked && settings.ai('differential'),
                    onChanged: (l) {
                      final at = _lesions.indexWhere((e) => e.id == l.id);
                      if (at >= 0) _lesions[at] = l;
                      _changed();
                    },
                    onRemove: () => _removeLesion(_lesions[i]),
                  ),
                ),
              if (!locked)
                Align(
                  alignment: Alignment.centerLeft,
                  child: CruCapsuleButton(
                    label: 'Add lesion',
                    icon: CruIcons.plus,
                    onPressed: () => setState(() {
                      _lesions = [..._lesions, RadLesion(id: radId('les_'))];
                      _markDirty();
                    }),
                  ),
                ),
            ],
          ),
        ),
      if (included.isNotEmpty)
        RadBlock(
          title: const Text('Measurements'),
          caption: locked
              ? null
              : 'Choose which go in the report in the study panel.',
          child: Column(
            children: [
              for (var i = 0; i < included.length; i++) ...[
                if (i > 0) const CruSeparator(),
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: CruSpace.s8),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          included[i].label,
                          style: CruType.note.tint(c.label),
                        ),
                      ),
                      const SizedBox(width: CruSpace.s12),
                      Text(
                        included[i].value,
                        style: CruType.callout.tabular.tint(c.label),
                      ),
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),
      for (final t in ceph)
        RadBlock(
          title: Text(
            t.analysis.isEmpty
                ? 'Cephalometric analysis'
                : 'Cephalometric analysis · ${t.analysis}',
          ),
          caption:
              'From the ceph tracing. Amber: more than one standard deviation from the norm.',
          child: _CephTableView(t),
        ),
      RadBlock(
        title: const Text('Impression'),
        trailing: locked ? const [] : [mic('impression', _impressionFocus)],
        child: RadTextArea(
          controller: _impression,
          focusNode: _impressionFocus,
          phrases: phrases,
          readOnly: locked,
          style: CruType.note.w500,
          hint: 'The answer to the clinical question, in a sentence or two',
          onChanged: _changed,
          below: _dictating == 'impression' ? const RadDictationNote() : null,
        ),
      ),
      if (!locked || r.recommendations.trim().isNotEmpty)
        RadBlock(
          title: const Text('Recommendations'),
          trailing: locked
              ? const []
              : [mic('recommendations', _recommendationsFocus)],
          child: RadTextArea(
            controller: _recommendations,
            focusNode: _recommendationsFocus,
            phrases: phrases,
            readOnly: locked,
            minLines: 1,
            hint: 'Further imaging, referral or follow-up',
            onChanged: _changed,
            below: _dictating == 'recommendations'
                ? const RadDictationNote()
                : null,
          ),
        ),
      if (r.addenda.isNotEmpty)
        RadBlock(
          title: const Text('Addenda'),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final a in r.addenda)
                Padding(
                  padding: const EdgeInsets.only(bottom: CruSpace.s12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        [
                          RadFormat.dateTime(a.at),
                          if (a.by.isNotEmpty) a.by,
                        ].join(' · '),
                        style: CruType.caption.tabular.tint(c.label3),
                      ),
                      const SizedBox(height: CruSpace.s2),
                      SelectableText(a.text, style: CruType.note.tint(c.label)),
                    ],
                  ),
                ),
            ],
          ),
        ),
    ];

    return CruCard(
      semanticLabel: 'Report',
      padding: EdgeInsets.fromLTRB(
        _compact ? CruSpace.s16 : CruSpace.s32,
        _compact ? CruSpace.s16 : CruSpace.s24,
        _compact ? CruSpace.s16 : CruSpace.s32,
        CruSpace.s12,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (study.critical) ...[
            _criticalStrip(c, study, referrer),
            const SizedBox(height: CruSpace.s16),
          ],
          if (!locked) ...[
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Flexible(child: _templatePicker(c, study, templates)),
                const SizedBox(width: CruSpace.s12),
                if (settings.ai('draft'))
                  const RadAiPending(
                    label: 'Draft with AI',
                    explain:
                        'Writes a first draft from the images and your measurements '
                        'for you to edit.',
                  ),
              ],
            ),
            const SizedBox(height: CruSpace.s16),
          ],
          if (locked)
            SelectableText(
              r.title.isEmpty ? '${study.modality.label} report' : r.title,
              style: CruType.title.tint(c.label),
            )
          else
            TextField(
              controller: _title,
              style: CruType.title.tint(c.label),
              cursorColor: c.accent,
              textCapitalization: TextCapitalization.sentences,
              onChanged: (_) => _changed(),
              decoration: InputDecoration.collapsed(
                hintText: 'Report title',
                hintStyle: CruType.title.tint(c.label3),
              ),
            ),
          for (var i = 0; i < blocks.length; i++) ...[
            if (i > 0 && blocks[i] is RadBlock && blocks[i - 1] is RadBlock)
              const CruSeparator(),
            blocks[i],
          ],
        ],
      ),
    );
  }

  Future<void> _removeLesion(RadLesion l) async {
    final written = [
      l.location,
      l.sizeMm,
      l.shape,
      l.borders,
      l.internal,
      l.effects,
      l.notes,
    ].any((e) => e.trim().isNotEmpty);
    if (written) {
      final ok = await confirmDental(
        context,
        title: 'Remove this lesion?',
        body: 'Its description is taken out of the report.',
        action: 'Remove',
      );
      if (!ok || !mounted) return;
    }
    setState(() {
      _lesions = _lesions.where((e) => e.id != l.id).toList();
      _markDirty();
    });
  }

  Widget _sectionBlock(
    CruColors c,
    int i,
    List<RadPhrase> phrases,
    Widget Function(String id, FocusNode focus) mic,
  ) {
    final s = _sections[i];
    final locked = _locked;
    return RadBlock(
      key: ValueKey(s.key),
      title: locked
          ? Text(s.title.text.trim().isEmpty ? 'Findings' : s.title.text.trim())
          : TextField(
              controller: s.title,
              focusNode: s.titleFocus,
              style: CruType.headline.tint(c.label),
              cursorColor: c.accent,
              textCapitalization: TextCapitalization.sentences,
              onChanged: (_) => _changed(),
              decoration: InputDecoration.collapsed(
                hintText: 'Heading',
                hintStyle: CruType.headline.tint(c.label3),
              ),
            ),
      trailing: locked
          ? const []
          : [
              mic(s.key, s.focus),
              PopupMenuButton<_SectionAction>(
                tooltip: 'Section',
                onSelected: (a) => _sectionAction(i, a),
                color: c.surface,
                shape: cruShape(
                  CruRadius.control,
                  side: BorderSide(color: c.hairline),
                ),
                itemBuilder: (_) => [
                  radMenuItem(c, _SectionAction.up, 'Move up', enabled: i > 0),
                  radMenuItem(
                    c,
                    _SectionAction.down,
                    'Move down',
                    enabled: i < _sections.length - 1,
                  ),
                  radMenuItem(c, _SectionAction.remove, 'Remove section'),
                ],
                child: SizedBox(
                  width: CruSize.rowCapsule,
                  height: CruSize.rowCapsule,
                  child: Center(
                    child: CruIcon(CruIcons.more, size: 16, color: c.label3),
                  ),
                ),
              ),
            ],
      child: RadTextArea(
        controller: s.body,
        focusNode: s.focus,
        phrases: phrases,
        readOnly: locked,
        hint: 'What the scan shows. Type a shortcut like .sinus and a space.',
        onChanged: _changed,
        below: _dictating == s.key ? const RadDictationNote() : null,
      ),
    );
  }

  Widget _templatePicker(
    CruColors c,
    RadStudy study,
    List<RadTemplate> templates,
  ) {
    final current = templates
        .where((t) => t.id == _report!.templateId)
        .firstOrNull;
    final ordered = [
      ...templates.where((t) => t.modality == study.modality),
      ...templates.where((t) => t.modality != study.modality),
    ];
    return PopupMenuButton<RadTemplate>(
      tooltip: 'Template',
      enabled: ordered.isNotEmpty,
      onSelected: _applyTemplate,
      color: c.surface,
      shape: cruShape(CruRadius.control, side: BorderSide(color: c.hairline)),
      itemBuilder: (_) => [
        for (final t in ordered)
          radMenuItem(
            c,
            t,
            t.modality == study.modality
                ? t.name
                : '${t.name} · ${t.modality.short}',
          ),
      ],
      child: Container(
        height: CruSize.control,
        padding: const EdgeInsets.symmetric(horizontal: CruSpace.s12),
        decoration: ShapeDecoration(
          color: c.inset,
          shape: cruShape(CruRadius.control),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            CruIcon(
              RadIcons.template,
              size: 16,
              strokeWidth: 1.9,
              color: c.label3,
            ),
            const SizedBox(width: CruSpace.s8),
            Flexible(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 320),
                child: Text(
                  current?.name ?? 'No template',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: CruType.subhead.w500.tint(c.label),
                ),
              ),
            ),
            const SizedBox(width: CruSpace.s6),
            CruIcon(CruIcons.chevronDown, size: 14, color: c.label3),
          ],
        ),
      ),
    );
  }

  Widget _criticalStrip(CruColors c, RadStudy s, RadReferrer? referrer) {
    final told = s.criticalLog.isEmpty ? null : s.criticalLog.last;
    return Container(
      padding: const EdgeInsets.fromLTRB(
        CruSpace.s14,
        CruSpace.s10,
        CruSpace.s10,
        CruSpace.s10,
      ),
      decoration: ShapeDecoration(
        color: c.redTint,
        shape: cruShape(CruRadius.control),
      ),
      child: Row(
        children: [
          CruIcon(RadIcons.flag, size: 16, strokeWidth: 2, color: c.redText),
          const SizedBox(width: CruSpace.s10),
          Expanded(
            child: Text(
              told == null
                  ? 'Critical finding · the referrer has not been told yet'
                  : 'Critical finding · told ${RadFormat.dateTime(told.at)}'
                        '${told.contacted.isEmpty ? '' : ' (${told.contacted})'}',
              style: CruType.subhead.w600.tabular.tint(c.redText),
            ),
          ),
          CruCapsuleButton(
            label: told == null ? 'Tell the referrer' : 'Open',
            kind: CruCapsuleKind.surface,
            onPressed: () => showRadCriticalDialog(
              context,
              studyId: s.id,
              referrer: referrer,
            ),
          ),
        ],
      ),
    );
  }
}

/// Flag critical (quiet) or Critical (red: patient safety) in the top bar.
class _CriticalButton extends StatelessWidget {
  const _CriticalButton({
    required this.critical,
    required this.onPressed,
    this.compact = false,
  });

  final bool critical;
  final VoidCallback onPressed;

  /// Icon only (phones); stays red when critical.
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    final fg = critical ? c.redText : c.label;
    return CruPressable(
      onTap: onPressed,
      semanticLabel: critical ? 'Critical finding' : 'Flag a critical finding',
      tooltip: critical
          ? 'Critical finding: tell the referrer'
          : 'Flag a critical finding',
      builder: (context, hovered) {
        final fill = critical ? c.redTint : c.surface;
        return AnimatedContainer(
          duration: CruMotion.of(context, CruMotion.fast),
          curve: CruMotion.curve,
          height: CruSize.control,
          width: compact ? CruSize.control : null,
          padding: compact
              ? EdgeInsets.zero
              : const EdgeInsets.symmetric(horizontal: CruSpace.s14),
          decoration: ShapeDecoration(
            color: hovered ? cruHoverShade(fill, c) : fill,
            shape: cruShape(
              CruRadius.control,
              side: critical || compact
                  ? BorderSide.none
                  : BorderSide(color: c.hairline),
            ),
            shadows: const [],
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              CruIcon(
                RadIcons.flag,
                size: 16,
                strokeWidth: 1.9,
                color: critical ? c.redText : c.label2,
              ),
              if (!compact) ...[
                const SizedBox(width: CruSpace.s6),
                Text(
                  critical ? 'Critical' : 'Flag critical',
                  style: (critical ? CruType.text.w600 : CruType.text.w500)
                      .tint(fg),
                ),
              ],
            ],
          ),
        );
      },
    );
  }
}

/// The drag handle between the study panel and the report.
class _Resizer extends StatelessWidget {
  const _Resizer({required this.onDrag, required this.onEnd});

  final ValueChanged<double> onDrag;
  final VoidCallback onEnd;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    return MouseRegion(
      cursor: SystemMouseCursors.resizeColumn,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onHorizontalDragUpdate: (d) => onDrag(d.delta.dx),
        onHorizontalDragEnd: (_) => onEnd(),
        child: SizedBox(
          width: CruSpace.s6,
          child: Align(
            alignment: Alignment.centerLeft,
            child: SizedBox(width: 1, child: ColoredBox(color: c.hairline)),
          ),
        ),
      ),
    );
  }
}

/// Ceph values with their norms; values more than one SD out are amber.
class _CephTableView extends StatelessWidget {
  const _CephTableView(this.table);

  final RadCephTable table;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    const col = 110.0;
    Widget right(String text, TextStyle style) => SizedBox(
      width: col,
      child: Text(text, textAlign: TextAlign.right, style: style),
    );
    final head = CruType.caption.w500.tint(c.label3);
    return Column(
      children: [
        Row(
          children: [
            Expanded(child: Text('Measure', style: head)),
            right('Value', head),
            right('Norm', head),
          ],
        ),
        const SizedBox(height: CruSpace.s6),
        for (final row in table.rows) ...[
          const CruSeparator(),
          Padding(
            padding: const EdgeInsets.symmetric(vertical: CruSpace.s8),
            child: Row(
              children: [
                Expanded(
                  child: Text(row.name, style: CruType.subhead.tint(c.label)),
                ),
                right(
                  row.value,
                  CruType.subhead.w600.tabular.tint(
                    row.deviates ? c.amberText : c.label,
                  ),
                ),
                right(
                  row.norm.isEmpty ? '—' : row.norm,
                  CruType.subhead.tabular.tint(c.label2),
                ),
              ],
            ),
          ),
        ],
      ],
    );
  }
}
