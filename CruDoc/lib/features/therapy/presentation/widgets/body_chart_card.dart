import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:doctor_management_app/core/layout/device_layout.dart';
import 'package:doctor_management_app/features/dental/presentation/providers/dental_desktop_providers.dart';
import 'package:doctor_management_app/features/dental/records/dental_records_repo.dart';
import 'package:doctor_management_app/features/patients/data/models/patient.dart';
import 'package:doctor_management_app/features/patients/data/providers/patients_list_providers.dart';
import 'package:doctor_management_app/features/therapy/body/body_models.dart';
import 'package:doctor_management_app/features/therapy/body/body_view.dart';
import 'package:doctor_management_app/features/therapy/data/body_sessions.dart';
import 'package:doctor_management_app/features/therapy/presentation/body_studio_screen.dart';
import 'package:doctor_management_app/features/therapy/presentation/widgets/physio_form.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

/// Patient Details card for physiotherapists: the 3D body, with the findings
/// saved per patient (record kind `muscleChart`).
class BodyChartCard extends ConsumerStatefulWidget {
  const BodyChartCard({super.key, required this.patient});

  final Patient patient;

  @override
  ConsumerState<BodyChartCard> createState() => _BodyChartCardState();
}

class _BodyChartCardState extends ConsumerState<BodyChartCard> {
  final _body = BodyController();

  /// The live body moves to the full screen and back; it is never reloaded.
  final _viewKey = GlobalKey(), _boxKey = GlobalKey();
  bool _opening = false, _beside = false;
  Size? _page;
  Map<String, Object>? _mini;

  static const double _padTop = 12, _padBottom = 52;
  DentalRecord? _record;
  Timer? _saveTimer;
  bool _unsaved = false;

  BodyPart? _picked;
  bool _back = false;
  bool _seeThrough = false;

  /// The full screen is open. One 3D page at a time: the card's own body is
  /// closed until it comes back.
  bool _fullScreen = bodyStudioOpen.value;

  @override
  void initState() {
    super.initState();
    _body.onPick = _onPick;
    _body.onFaced = ({required back, required seeThrough}) {
      if (!mounted) return;
      _body.keep('look', seeThrough ? 'focus' : 'atlas');
      _body.keep('view', back ? 'back' : 'front');
      setState(() {
        _back = back;
        _seeThrough = seeThrough;
      });
    };
    bodyStudioOpen.addListener(_onFullScreen);
  }

  @override
  void dispose() {
    bodyStudioOpen.removeListener(_onFullScreen);
    _saveTimer?.cancel();
    if (_unsaved) unawaited(_save());
    _body.dispose();
    super.dispose();
  }

  List<BodyFinding> get _findings => [
    for (final f in (_record?.data['findings'] as List? ?? const []))
      BodyFinding.fromJson(Map<String, dynamic>.from(f as Map)),
  ];

  void _onPick(BodyPart? part) {
    if (!mounted) return;
    setState(() => _picked = part);
    if (part != null && !usesDesktopLayout(context)) _openSheet(part);
  }

  Future<void> _openSheet(BodyPart part) async {
    await showPhysioForm<void>(
      context,
      SafeArea(
        top: false,
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(
            CruSpace.s20,
            0,
            CruSpace.s20,
            CruSpace.s16,
          ),
          child: StatefulBuilder(
            builder: (ctx, rebuild) => _editor(part, (f) {
              _change(part.id, f);
              if (f == null) {
                Navigator.pop(ctx);
              } else {
                rebuild(() {});
              }
            }),
          ),
        ),
      ),
      // The body stays visible above the sheet.
      dim: false,
    );
    if (!mounted) return;
    setState(() => _picked = null);
    _body.call('clear');
    // Whatever opens next finds the finding stored.
    _saveTimer?.cancel();
    unawaited(_save());
  }

  Widget _editor(BodyPart part, ValueChanged<BodyFinding?> onChanged) =>
      _FindingEditor(
        name: part.name,
        part: part,
        finding: _findings.where((f) => f.id == part.id).firstOrNull,
        onChanged: onChanged,
      );

  /// Set, or with null remove, the finding on one part.
  void _change(String id, BodyFinding? next) {
    final all = _findings;
    final i = all.indexWhere((f) => f.id == id);
    if (next == null) {
      if (i >= 0) all.removeAt(i);
    } else if (i >= 0) {
      all[i] = next;
    } else {
      all.add(next);
    }
    final data = {
      'findings': [for (final f in all) f.toJson()],
    };
    setState(() {
      _record =
          _record?.copyWith(data: data) ??
          DentalRecord.create(widget.patient.id, RecKind.muscleChart, data);
    });
    _unsaved = true;
    _saveTimer?.cancel();
    _saveTimer = Timer(const Duration(milliseconds: 700), _save);
  }

  /// Saves the chart, and a copy of it in today's session.
  Future<void> _save() async {
    if (_record == null || !_unsaved) return;
    _unsaved = false;
    final list = [for (final f in _findings) f.toJson()];
    // Read before the first await: this also runs as the card goes away.
    final book = BodySessionBook(
      repo: ref.read(dentalRecordsRepoProvider),
      doctorId: ref.read(dentalDoctorIdProvider),
      patientId: widget.patient.id,
      clock: DateTime.now,
      visits:
          ref.read(patientSummaryProvider(widget.patient.id)).value?.visits ??
          const [],
      onError: (_) {
        if (mounted) recToast(context, 'Could not save. Try again.');
      },
    );
    await book.load();
    book.setFindings(book.today, list);
    await book.saved;
  }

  void _onFullScreen() => setState(() {
    _fullScreen = bodyStudioOpen.value;
    _picked = null;
    // What the full screen last showed is not always this chart.
    if (!_fullScreen) _sentFor = null;
  });

  /// The card itself grows into the full screen, with the same live body.
  Future<void> _openFullScreen() async {
    if (_opening || _fullScreen) return;
    _opening = true;
    try {
      _saveTimer?.cancel();
      final saved = _save();
      if (!_body.ready || _viewKey.currentContext == null) {
        await saved;
        if (mounted) await openBodyStudio(context, widget.patient);
        return;
      }
      final time = CruMotion.of(context, bodyGrowTime);
      await _body.grow(time);
      if (!mounted) return;
      await openBodyStudio(
        context,
        widget.patient,
        card: BodyCardHandover(
          body: _body,
          viewKey: _viewKey,
          boxKey: _boxKey,
          saved: saved,
          time: time,
          padTop: _padTop,
          padBottom: _padBottom,
          whole: _whole,
          beside: _beside,
          controls: (ctx) =>
              Stack(fit: StackFit.expand, children: _controls(ctx)),
        ),
      );
    } finally {
      _opening = false;
    }
  }

  /// On Windows the page is a picture that would stretch while its size
  /// changes, so it always has the full screen's size and the card shows a
  /// part of it. Elsewhere it is as big as the card until it grows.
  static bool get _whole => defaultTargetPlatform == TargetPlatform.windows;

  Widget _view(BuildContext context, bool desktop) {
    final view = BodyView(
      key: _viewKey,
      controller: _body,
      studio: true,
      inPage: !desktop,
    );
    return LayoutBuilder(
      builder: (context, box) {
        final page = _whole ? _page : null;
        final mini = <String, Object>{
          't': _padTop,
          'b': _padBottom,
          if (page != null) ...{
            'w': box.maxWidth / page.width,
            'h': box.maxHeight / page.height,
          },
        };
        if (!mapEquals(mini, _mini)) {
          _mini = mini;
          _body.call('mini', mini);
        }
        return ClipRect(
          child: OverflowBox(
            alignment: Alignment.topLeft,
            minWidth: page?.width,
            maxWidth: page?.width,
            minHeight: page?.height,
            maxHeight: page?.height,
            child: view,
          ),
        );
      },
    );
  }

  /// The full screen's size, read once the window is laid out.
  void _measurePage() {
    if (!_whole) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _fullScreen) return;
      final size = bodyStageRect(context)?.size;
      if (size != null && size != _page) setState(() => _page = size);
    });
  }

  void _select(BodyFinding f) {
    setState(
      () => _picked = BodyPart(id: f.id, name: bodyPartName(f.id), at: f.at),
    );
    _body.call('select', f.id);
    if (!usesDesktopLayout(context)) _openSheet(_picked!);
  }

  void _sync(List<BodyFinding> findings) {
    if (identical(_record, _sentFor)) return;
    _sentFor = _record;
    _body.call('findings', [for (final f in findings) f.toJson()]);
  }

  DentalRecord? _sentFor;

  /// The card's name and controls, over the body.
  List<Widget> _controls(BuildContext context) {
    final c = context.cru;
    final active = _findings.where((f) => f.status != 'resolved').length;
    return [
      Positioned(
        left: CruSpace.s16,
        top: CruSpace.s12,
        child: IgnorePointer(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Body chart', style: CruType.title2.tint(c.label)),
              if (active > 0)
                Text(
                  '$active active',
                  style: CruType.text.tabular.tint(c.label2),
                ),
            ],
          ),
        ),
      ),
      Positioned(
        right: CruSpace.s12,
        top: CruSpace.s12,
        child: PhysioRoundButton(
          icon: const CruIconData.glyph(PhosphorIconsRegular.cornersOut),
          label: '3D body, full screen',
          size: CruSize.actionButton,
          floating: true,
          onTap: _openFullScreen,
        ),
      ),
      Positioned(
        right: CruSpace.s12,
        bottom: CruSpace.s12,
        child: Row(
          children: [
            PhysioChip(
              label: 'See through',
              selected: _seeThrough,
              onTap: () {
                setState(() => _seeThrough = !_seeThrough);
                _body.call('look', _seeThrough ? 'focus' : 'atlas');
              },
            ),
            const SizedBox(width: CruSpace.s8),
            PhysioChip(
              label: 'Back',
              selected: _back,
              onTap: () {
                setState(() => _back = !_back);
                _body.call('view', _back ? 'back' : 'front');
              },
            ),
          ],
        ),
      ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    final desktop = usesDesktopLayout(context);
    _measurePage();
    final recordsAsync = ref.watch(
      patientRecordsProvider((
        patientId: widget.patient.id,
        kind: RecKind.muscleChart,
      )),
    );
    final records = [...?recordsAsync.value]
      ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    // The newest wins: the full screen, or another device, may have changed it.
    final newest = records.firstOrNull;
    if (newest != null &&
        (_record == null || newest.updatedAt.isAfter(_record!.updatedAt))) {
      _record = newest;
    }
    final findings = _findings;

    if (!_fullScreen) _sync(findings);

    final desktopEditor = desktop && _picked != null;

    // The body is the card: its name and controls float over it.
    final view = SizedBox(
      key: _boxKey,
      height: desktop ? 640 : 420,
      child: Stack(
        fit: StackFit.expand,
        children: [
          DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [Color.alphaBlend(c.accentTint, c.surface), c.surface],
              ),
            ),
            child: _fullScreen
                ? null
                : recordsAsync.isLoading && _record == null
                ? const Center(child: CircularProgressIndicator(strokeWidth: 2))
                : _whole && _page == null
                ? null
                : _view(context, desktop),
          ),
          if (!_fullScreen) ..._controls(context),
        ],
      ),
    );

    final rows = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (desktopEditor) ...[
          _editor(_picked!, (f) => _change(_picked!.id, f)),
          if (findings.isNotEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: CruSpace.s16),
              child: CruSeparator(),
            ),
        ],
        if (findings.isNotEmpty || !desktopEditor)
          _FindingList(findings: findings, onTap: _select),
      ],
    );
    final time = CruMotion.of(context);
    final side = time == Duration.zero
        ? rows
        : AnimatedSize(
            duration: time,
            curve: CruMotion.curve,
            alignment: Alignment.topCenter,
            child: rows,
          );

    return CruCard(
      semanticLabel: 'Body chart',
      padding: EdgeInsets.zero,
      child: ClipPath(
        clipper: ShapeBorderClipper(shape: cruShape(CruRadius.card)),
        child: LayoutBuilder(
          builder: (context, box) => (_beside = desktop && box.maxWidth >= 760)
              ? Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(child: view),
                    SizedBox(
                      width: 320,
                      child: Padding(
                        padding: const EdgeInsets.all(CruSpace.s20),
                        child: side,
                      ),
                    ),
                  ],
                )
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    view,
                    Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: CruSpace.s16,
                        vertical: CruSpace.s8,
                      ),
                      child: side,
                    ),
                  ],
                ),
        ),
      ),
    );
  }
}

String _statusLabel(String s) => switch (s) {
  'improving' => 'Improving',
  'resolved' => 'Resolved',
  _ => 'Affected',
};

class _FindingList extends StatelessWidget {
  const _FindingList({required this.findings, required this.onTap});

  final List<BodyFinding> findings;
  final ValueChanged<BodyFinding> onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    if (findings.isEmpty) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: CruSpace.s8),
        child: Text(
          'Tap where it hurts to record it.',
          style: CruType.text.tint(c.label2),
        ),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: physioRows([
        for (final f in findings)
          PhysioLinkRow(
            label: bodyPartName(f.id),
            line: f.condition.isEmpty && f.pain == 0
                ? null
                : [
                    if (f.condition.isNotEmpty) f.condition,
                    if (f.pain > 0)
                      f.condition.isEmpty
                          ? 'Pain ${f.pain} of 10'
                          : 'pain ${f.pain} of 10',
                  ].join(', '),
            value: _statusLabel(f.status),
            valueColor: switch (f.status) {
              'resolved' => c.greenText,
              'improving' => null,
              _ => c.amberText,
            },
            onTap: () => onTap(f),
          ),
      ]),
    );
  }
}

/// What is wrong with the tapped part. Every tap saves; there is nothing to
/// submit.
class _FindingEditor extends StatelessWidget {
  const _FindingEditor({
    required this.name,
    required this.part,
    required this.finding,
    required this.onChanged,
  });

  final String name;
  final BodyPart part;
  final BodyFinding? finding;
  final ValueChanged<BodyFinding?> onChanged;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    final f = finding;
    final base = f ?? BodyFinding(id: part.id, at: part.at);
    final issues = bodyIssues(part.id);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(name, style: CruType.title.tint(c.label)),
        const SizedBox(height: CruSpace.s12),
        Wrap(
          spacing: CruSpace.s8,
          runSpacing: CruSpace.s8,
          children: [
            for (final issue in [
              ...issues,
              // Words from an older record are kept and stay selected.
              if (base.condition.isNotEmpty && !issues.contains(base.condition))
                base.condition,
            ])
              PhysioChip(
                label: issue,
                selected: base.condition == issue,
                onTap: () => onChanged(
                  base.copyWith(
                    condition: base.condition == issue ? '' : issue,
                  ),
                ),
              ),
          ],
        ),
        const SizedBox(height: CruSpace.s24),
        PhysioPainBar(
          value: base.pain,
          onChanged: (v) => onChanged(base.copyWith(pain: v)),
        ),
        if (f != null) ...[
          const SizedBox(height: CruSpace.s24),
          CruSegmentedControl<String>(
            semanticLabel: 'Status',
            expand: true,
            segments: [
              for (final s in const ['affected', 'improving', 'resolved'])
                CruSegment(s, _statusLabel(s)),
            ],
            selected: f.status,
            onChanged: (s) => onChanged(f.copyWith(status: s)),
          ),
          const SizedBox(height: CruSpace.s24),
          Align(
            alignment: Alignment.centerLeft,
            child: CruLink(
              label: 'Remove finding',
              onPressed: () => onChanged(null),
            ),
          ),
        ],
      ],
    );
  }
}
