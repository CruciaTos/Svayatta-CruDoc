import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:doctor_management_app/core/layout/device_layout.dart';
import 'package:doctor_management_app/features/dental/presentation/desktop/dental_ui.dart';
import 'package:doctor_management_app/features/dental/presentation/providers/dental_desktop_providers.dart';
import 'package:doctor_management_app/features/dental/records/dental_records_repo.dart';
import 'package:doctor_management_app/features/patients/data/models/patient.dart';
import 'package:doctor_management_app/features/patients/data/providers/patients_list_providers.dart';
import 'package:doctor_management_app/features/radiology/presentation/radiology_ui.dart';
import 'package:doctor_management_app/features/therapy/body/body_models.dart';
import 'package:doctor_management_app/features/therapy/body/body_view.dart';
import 'package:doctor_management_app/features/therapy/data/body_sessions.dart';
import 'package:doctor_management_app/features/therapy/presentation/body_studio_screen.dart';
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
  DentalRecord? _record;
  Timer? _saveTimer;
  bool _unsaved = false;

  BodyPart? _picked;
  bool _back = false;
  bool _seeThrough = false;

  /// The full screen is open. One 3D page at a time: the card's own body is
  /// closed until it comes back.
  bool _fullScreen = false;

  @override
  void initState() {
    super.initState();
    _body.onPick = _onPick;
  }

  @override
  void dispose() {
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
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      backgroundColor: context.cru.surface,
      // The body stays visible above the sheet.
      barrierColor: Colors.transparent,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(
            CruSpace.s16,
            0,
            CruSpace.s16,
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
    );
    if (!mounted) return;
    setState(() => _picked = null);
    _body.call('clear');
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

  Future<void> _openFullScreen() async {
    _saveTimer?.cancel();
    setState(() {
      _fullScreen = true;
      _picked = null;
    });
    await _save();
    if (!mounted) return;
    await openBodyStudio(context, widget.patient);
    if (mounted) setState(() => _fullScreen = false);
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

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    final desktop = usesDesktopLayout(context);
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

    _sync(findings);

    final controls = Wrap(
      spacing: CruSpace.s8,
      runSpacing: CruSpace.s8,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        DentalChoiceChip(
          label: 'See through',
          selected: _seeThrough,
          onTap: () {
            setState(() => _seeThrough = !_seeThrough);
            _body.call('look', _seeThrough ? 'focus' : 'atlas');
          },
        ),
        DentalChoiceChip(
          label: 'Back',
          selected: _back,
          onTap: () {
            setState(() => _back = !_back);
            _body.call('view', _back ? 'back' : 'front');
          },
        ),
      ],
    );

    final view = SizedBox(
      height: desktop ? 640 : 460,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(CruRadius.control),
        child: _fullScreen
            ? ColoredBox(color: c.inset)
            : recordsAsync.isLoading && _record == null
            ? const Center(child: CircularProgressIndicator(strokeWidth: 2))
            : BodyView(controller: _body, inPage: !desktop),
      ),
    );

    final list = _FindingList(
      findings: findings,
      selected: _picked?.id,
      onTap: _select,
    );

    final side = _picked == null || !desktop
        ? list
        : Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _editor(_picked!, (f) => _change(_picked!.id, f)),
              if (findings.isNotEmpty) ...[
                const SizedBox(height: CruSpace.s16),
                const CruSeparator(),
                const SizedBox(height: CruSpace.s8),
                list,
              ],
            ],
          );

    return CruCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const CruIconTile(
                icon: CruIconData.glyph(PhosphorIconsRegular.person),
                tone: CruTileTone.neutral,
              ),
              const SizedBox(width: CruSpace.s12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Body chart',
                      style: CruType.headline.w600.tint(c.label),
                    ),
                    if (findings.isNotEmpty) ...[
                      const SizedBox(height: CruSpace.s2),
                      Text(
                        '${findings.where((f) => f.status != 'resolved').length} active'
                        ' · ${findings.length} recorded',
                        style: CruType.caption.tabular.tint(c.label2),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: CruSpace.s8),
              CruSquareButton(
                icon: RadIcons.cube,
                secondary: true,
                semanticLabel: '3D body, full screen',
                tooltip: '3D',
                onPressed: _openFullScreen,
              ),
            ],
          ),
          const SizedBox(height: CruSpace.s12),
          LayoutBuilder(
            builder: (context, box) {
              if (desktop && box.maxWidth >= 760) {
                return Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          controls,
                          const SizedBox(height: CruSpace.s12),
                          view,
                        ],
                      ),
                    ),
                    const SizedBox(width: CruSpace.s20),
                    SizedBox(width: 280, child: side),
                  ],
                );
              }
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  controls,
                  const SizedBox(height: CruSpace.s12),
                  view,
                  const SizedBox(height: CruSpace.s12),
                  side,
                ],
              );
            },
          ),
        ],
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
  const _FindingList({
    required this.findings,
    required this.selected,
    required this.onTap,
  });

  final List<BodyFinding> findings;
  final String? selected;
  final ValueChanged<BodyFinding> onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    if (findings.isEmpty) {
      return Text(
        'Tap a muscle, bone, ligament or nerve to record what is wrong.',
        style: CruType.text.tint(c.label2),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final f in findings)
          InkWell(
            borderRadius: BorderRadius.circular(CruRadius.control),
            onTap: () => onTap(f),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: CruSpace.s8),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          bodyPartName(f.id),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: CruType.text.w600.tint(c.label),
                        ),
                        if (f.condition.isNotEmpty || f.pain > 0)
                          Text(
                            [
                              if (f.condition.isNotEmpty) f.condition,
                              if (f.pain > 0) 'Pain ${f.pain}/10',
                            ].join(' · '),
                            style: CruType.caption.tabular.tint(c.label2),
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(width: CruSpace.s12),
                  Text(
                    _statusLabel(f.status),
                    style: CruType.caption.tint(
                      f.status == 'resolved'
                          ? c.greenText
                          : f.status == 'improving'
                          ? c.label2
                          : c.amberText,
                    ),
                  ),
                ],
              ),
            ),
          ),
      ],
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
        Text(name, style: CruType.headline.w600.tint(c.label)),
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
              DentalChoiceChip(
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
        const SizedBox(height: CruSpace.s16),
        Text('Pain', style: CruType.caption.tint(c.label2)),
        const SizedBox(height: CruSpace.s8),
        Row(
          children: [
            for (var i = 1; i <= 10; i++)
              Expanded(
                child: CruPressable(
                  semanticLabel: 'Pain $i of 10',
                  onTap: () =>
                      onChanged(base.copyWith(pain: base.pain == i ? 0 : i)),
                  builder: (context, _) {
                    final on = base.pain == i;
                    return Container(
                      height: CruSize.squareButton,
                      margin: EdgeInsets.only(left: i == 1 ? 0 : CruSpace.s2),
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: on ? c.label : c.inset,
                        borderRadius: BorderRadius.circular(
                          CruRadius.segmentInner,
                        ),
                      ),
                      child: Text(
                        '$i',
                        style: CruType.caption.tabular.w600.tint(
                          on ? c.surface : c.label2,
                        ),
                      ),
                    );
                  },
                ),
              ),
          ],
        ),
        if (f != null) ...[
          const SizedBox(height: CruSpace.s16),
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
          const SizedBox(height: CruSpace.s16),
          Align(
            alignment: Alignment.centerLeft,
            child: CruCapsuleButton(
              label: 'Remove',
              onPressed: () => onChanged(null),
            ),
          ),
        ],
      ],
    );
  }
}
