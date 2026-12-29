// A look at X-ray AI features that have no model yet, on made-up answers. It
// takes no patient or study, and nothing on it can be saved, sent or copied.

import 'dart:convert';

import 'package:flutter/material.dart';

import 'package:doctor_management_app/features/dental/domain/dental_chart.dart';
import 'package:doctor_management_app/features/radiology/ai_showcase/ai_results.dart';
import 'package:doctor_management_app/features/radiology/ai_showcase/ai_samples.dart';
import 'package:doctor_management_app/features/radiology/ai_showcase/showcase_pictures.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

const kAiShowcaseNote =
    'Sample. Not a real patient. This AI is not connected yet.';

enum _Section {
  teeth('Tooth numbers'),
  films('Small X-rays'),
  scan('3D scan, tooth by tooth'),
  talk('How the visit was explained');

  const _Section(this.label);
  final String label;
}

final _teeth = AiTeethResult.fromJson(jsonDecode(kSampleTeethJson));
final _films = AiFilmsResult.fromJson(jsonDecode(kSampleFilmsJson));
final _scan = AiScanReport.fromJson(jsonDecode(kSampleScanJson));
final _talk = AiTalkResult.fromJson(jsonDecode(kSampleTalkJson));

String _percent(double? v) =>
    v == null ? 'Not measured' : '${(v * 100).round()}%';

class AiShowcaseScreen extends StatefulWidget {
  const AiShowcaseScreen({super.key});

  @override
  State<AiShowcaseScreen> createState() => _AiShowcaseScreenState();
}

class _AiShowcaseScreenState extends State<AiShowcaseScreen> {
  _Section _section = _Section.teeth;
  String? _tooth;
  (int film, int finding)? _finding;
  String? _scanTooth;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    final phone = cruIsPhone(context);
    final content = SingleChildScrollView(
      key: ValueKey(_section),
      padding: const EdgeInsets.fromLTRB(
        CruSpace.s16,
        CruSpace.s4,
        CruSpace.s16,
        CruSpace.s24,
      ),
      child: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: BoxConstraints(
            // Two small films need not be large.
            maxWidth: _section == _Section.films ? 640 : 880,
          ),
          child: switch (_section) {
            _Section.teeth => _teethSection(c),
            _Section.films => _filmsSection(c),
            _Section.scan => _scanSection(c),
            _Section.talk => _talkSection(c),
          },
        ),
      ),
    );
    return Scaffold(
      backgroundColor: c.canvas,
      body: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.all(CruSpace.s8),
              child: Row(
                children: [
                  CruIconButton(
                    icon: CruIcons.chevronLeft,
                    semanticLabel: 'Back',
                    tooltip: 'Back',
                    onPressed: () => Navigator.of(context).maybePop(),
                  ),
                  const SizedBox(width: CruSpace.s4),
                  Expanded(
                    child: Text(
                      'What is coming',
                      style: CruType.headline.tint(c.label),
                    ),
                  ),
                ],
              ),
            ),
            // Outside the scrolling, so it is always in sight.
            const Padding(
              padding: EdgeInsets.fromLTRB(
                CruSpace.s16,
                0,
                CruSpace.s16,
                CruSpace.s12,
              ),
              child: _Note(),
            ),
            if (phone) ...[
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  CruSpace.s16,
                  0,
                  CruSpace.s16,
                  CruSpace.s12,
                ),
                child: Wrap(
                  spacing: CruSpace.s8,
                  runSpacing: CruSpace.s8,
                  children: [
                    for (final s in _Section.values) _pick(c, s, chip: true),
                  ],
                ),
              ),
              Expanded(child: content),
            ] else
              Expanded(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SizedBox(
                      width: CruSize.sidebar,
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(
                          CruSpace.s16,
                          CruSpace.s4,
                          0,
                          0,
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            for (final s in _Section.values)
                              _pick(c, s, chip: false),
                          ],
                        ),
                      ),
                    ),
                    Expanded(child: content),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }

  /// A chip on a phone, a row of the left list on a PC.
  Widget _pick(CruColors c, _Section s, {required bool chip}) {
    final on = s == _section;
    return Padding(
      padding: EdgeInsets.only(bottom: chip ? 0 : CruSpace.s4),
      child: Semantics(
        selected: on,
        button: true,
        child: CruPressable(
          onTap: () => setState(() => _section = s),
          semanticLabel: s.label,
          builder: (context, hovered) => AnimatedContainer(
            duration: CruMotion.of(context, CruMotion.fast),
            curve: CruMotion.curve,
            height: chip ? CruSize.chip : CruSize.control,
            padding: const EdgeInsets.symmetric(horizontal: CruSpace.s12),
            decoration: ShapeDecoration(
              color: on
                  ? c.label
                  : hovered
                  ? c.hoverFill
                  : chip
                  ? c.surface
                  : c.surface.withValues(alpha: 0),
              shape: chip ? const StadiumBorder() : cruShape(CruRadius.control),
            ),
            child: Row(
              mainAxisSize: chip ? MainAxisSize.min : MainAxisSize.max,
              children: [
                Flexible(
                  child: Text(
                    s.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: (on ? CruType.subhead.w600 : CruType.subhead.w500)
                        .tint(on ? c.surface : c.label),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  // ───────────────────────────── Tooth numbers ─────────────────────────────

  Widget _teethSection(CruColors c) {
    final picked = _teeth.teeth.where((t) => t.tooth == _tooth).firstOrNull;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        CruCard(
          padding: const EdgeInsets.all(CruSpace.s12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const _Sides(),
              const SizedBox(height: CruSpace.s8),
              AiSampleStamp(
                child: AspectRatio(
                  // Taller on a phone, so the two rows of numbers stay apart.
                  aspectRatio: cruIsPhone(context) ? 1.5 : 2,
                  child: LayoutBuilder(
                    builder: (context, box) => GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTapUp: (d) {
                        for (final t in _teeth.teeth) {
                          if (aiScaled(
                            t.box,
                            box.biggest,
                          ).contains(d.localPosition)) {
                            setState(() => _tooth = t.tooth);
                            return;
                          }
                        }
                      },
                      child: Stack(
                        children: [
                          Positioned.fill(
                            child: CustomPaint(
                              painter: AiToothChartPainter(
                                _teeth.teeth,
                                _tooth,
                                c,
                              ),
                            ),
                          ),
                          // For screen readers, and to find each tooth.
                          for (final t in _teeth.teeth)
                            Positioned.fromRect(
                              rect: aiScaled(t.box, box.biggest),
                              child: Semantics(
                                key: ValueKey('tooth ${t.tooth}'),
                                button: true,
                                selected: t.tooth == _tooth,
                                label: 'Tooth ${t.tooth}',
                                onTap: () => setState(() => _tooth = t.tooth),
                                child: const ColoredBox(
                                  color: Colors.transparent,
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: CruSpace.s12),
        CruCard(
          padding: const EdgeInsets.all(CruSpace.s16),
          child: picked == null
              ? Text('Tap a tooth.', style: CruType.text.tint(c.label2))
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Tooth ${picked.tooth}',
                      style: CruType.headline.tabular.tint(c.label),
                    ),
                    Text(
                      DentalChart.name(picked.tooth),
                      style: CruType.caption.tint(c.label2),
                    ),
                    const SizedBox(height: CruSpace.s8),
                    Text(
                      'AI confidence: ${_percent(picked.confidence)}',
                      style: CruType.text.tabular.tint(c.ai),
                    ),
                  ],
                ),
        ),
      ],
    );
  }

  // ───────────────────────────── Small X-rays ─────────────────────────────

  Widget _filmsSection(CruColors c) => LayoutBuilder(
    builder: (context, box) {
      final width = (box.maxWidth - CruSpace.s12) / 2;
      return Wrap(
        spacing: CruSpace.s12,
        runSpacing: CruSpace.s12,
        children: [
          for (final film in _films.films)
            SizedBox(width: width, child: _film(c, film)),
        ],
      );
    },
  );

  Widget _film(CruColors c, AiFilm film) {
    final picked = _finding?.$1 == film.image ? _finding?.$2 : null;
    void pick(int i) => setState(() => _finding = (film.image, i));
    return CruCard(
      padding: const EdgeInsets.all(CruSpace.s8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.all(CruSpace.s4),
            child: Text(
              'Film ${film.image + 1}',
              style: CruType.subhead.w600.tabular.tint(c.label),
            ),
          ),
          AiSampleStamp(
            child: AspectRatio(
              aspectRatio: 4 / 3,
              child: LayoutBuilder(
                builder: (context, box) => GestureDetector(
                  onTapUp: (d) {
                    // The rows below do the same for keys and screen readers.
                    final i = film.findings.indexWhere(
                      (f) =>
                          f.box != null &&
                          aiScaled(
                            f.box!,
                            box.biggest,
                          ).inflate(CruSpace.s8).contains(d.localPosition),
                    );
                    if (i >= 0) pick(i);
                  },
                  child: CustomPaint(
                    size: box.biggest,
                    painter: AiFilmPainter(film, picked, c),
                  ),
                ),
              ),
            ),
          ),
          if (film.findings.isEmpty)
            Padding(
              padding: const EdgeInsets.all(CruSpace.s8),
              child: Text(
                'Nothing marked on this one.',
                style: CruType.caption.tint(c.label2),
              ),
            ),
          for (var i = 0; i < film.findings.length; i++)
            _findingRow(c, film.findings[i], i == picked, () => pick(i)),
        ],
      ),
    );
  }

  Widget _findingRow(
    CruColors c,
    AiFilmFinding f,
    bool on,
    VoidCallback onTap,
  ) => Padding(
    padding: const EdgeInsets.only(top: CruSpace.s4),
    child: Semantics(
      selected: on,
      button: true,
      child: CruPressable(
        onTap: onTap,
        semanticLabel:
            '${f.finding.label}, tooth ${f.tooth}, '
            'confidence ${_percent(f.finding.confidence)}',
        scaleOnPress: false,
        builder: (context, hovered) => Container(
          padding: const EdgeInsets.all(CruSpace.s8),
          decoration: ShapeDecoration(
            color: on
                ? c.aiTint
                : hovered
                ? c.hoverFill
                : c.inset,
            shape: cruShape(CruRadius.control),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(f.finding.label, style: CruType.subhead.w600.tint(c.label)),
              Text(
                'Tooth ${f.tooth} · AI ${_percent(f.finding.confidence)}',
                style: CruType.caption.tabular.tint(c.label2),
              ),
            ],
          ),
        ),
      ),
    ),
  );

  // ───────────────────────────── 3D scan ─────────────────────────────

  Widget _scanSection(CruColors c) {
    final picked = _scanTooth;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        CruCard(
          padding: const EdgeInsets.all(CruSpace.s12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              AiSampleStamp(
                child: LayoutBuilder(
                  builder: (context, box) {
                    // Sixteen across only where each can still be tapped.
                    final whole = box.maxWidth >= 16 * CruSize.control;
                    final rows = [
                      for (final (name, arch) in const [
                        ('Upper', DentalChart.adultUpper),
                        ('Lower', DentalChart.adultLower),
                      ])
                        if (whole)
                          (null, arch)
                        else ...[
                          ("$name, patient's right", arch.sublist(0, 8)),
                          ("$name, patient's left", arch.sublist(8)),
                        ],
                    ];
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (whole) ...[
                          const _Sides(),
                          const SizedBox(height: CruSpace.s8),
                        ],
                        for (final (name, row) in rows) ...[
                          if (name != null)
                            Padding(
                              padding: const EdgeInsets.fromLTRB(
                                CruSpace.s2,
                                CruSpace.s4,
                                0,
                                CruSpace.s4,
                              ),
                              child: Text(
                                name,
                                style: CruType.caption.tint(c.label2),
                              ),
                            ),
                          Padding(
                            padding: const EdgeInsets.only(bottom: CruSpace.s4),
                            child: Row(
                              children: [
                                for (final t in row)
                                  Expanded(child: _cell(c, t)),
                              ],
                            ),
                          ),
                        ],
                      ],
                    );
                  },
                ),
              ),
              const SizedBox(height: CruSpace.s8),
              Text(
                'A violet dot: the AI marked something. A dash: missing.',
                style: CruType.caption.tint(c.label2),
              ),
            ],
          ),
        ),
        const SizedBox(height: CruSpace.s12),
        CruCard(
          padding: const EdgeInsets.all(CruSpace.s16),
          child: picked == null
              ? Text('Tap a tooth.', style: CruType.text.tint(c.label2))
              : _toothReport(c, picked, _scan.teeth[picked]),
        ),
      ],
    );
  }

  Widget _cell(CruColors c, String tooth) {
    final report = _scan.teeth[tooth];
    final on = tooth == _scanTooth;
    final missing = report?.missing ?? false;
    final marked = report?.findings.isNotEmpty ?? false;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: CruSpace.s2),
      child: Semantics(
        selected: on,
        button: true,
        child: CruPressable(
          key: ValueKey('scan $tooth'),
          onTap: () => setState(() => _scanTooth = tooth),
          semanticLabel:
              'Tooth $tooth'
              '${missing ? ', missing' : ''}'
              '${marked ? ', marked' : ''}',
          builder: (context, hovered) => Container(
            height: CruSize.actionButton,
            decoration: ShapeDecoration(
              color: on
                  ? c.aiTint
                  : hovered
                  ? c.hoverFill
                  : c.inset,
              shape: cruShape(
                CruRadius.segmentInner,
                side: on ? BorderSide(color: c.ai, width: 2) : BorderSide.none,
              ),
            ),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Text(
                  tooth,
                  style: CruType.caption.w600.tabular.tint(
                    missing ? c.label3 : c.label,
                  ),
                ),
                const SizedBox(height: CruSpace.s2),
                Container(
                  width: missing ? CruSpace.s12 : CruSize.smallDot,
                  height: missing ? CruSpace.s2 : CruSize.smallDot,
                  decoration: ShapeDecoration(
                    color: missing
                        ? c.label3
                        : marked
                        ? c.ai
                        : c.ai.withValues(alpha: 0),
                    shape: const StadiumBorder(),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _toothReport(CruColors c, String tooth, AiScanTooth? t) {
    Widget line(String name, String value) => Padding(
      padding: const EdgeInsets.only(top: CruSpace.s8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(child: Text(name, style: CruType.text.tint(c.label2))),
          const SizedBox(width: CruSpace.s12),
          Expanded(
            child: Text(
              value,
              textAlign: TextAlign.end,
              style: CruType.text.w600.tabular.tint(c.label),
            ),
          ),
        ],
      ),
    );
    final mm3 = t?.lesionMm3;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('Tooth $tooth', style: CruType.headline.tabular.tint(c.label)),
        Text(DentalChart.name(tooth), style: CruType.caption.tint(c.label2)),
        if (t?.missing ?? false)
          line('Tooth', 'Missing')
        else ...[
          line('Roots', '${t?.roots ?? 'Not measured'}'),
          line('Canals', '${t?.canals ?? 'Not measured'}'),
          line(
            'AI findings',
            t == null
                ? 'Not measured'
                : t.findings.isEmpty
                ? 'None marked'
                : [
                    for (final f in t.findings)
                      '${f.label} ${_percent(f.confidence)}',
                  ].join('\n'),
          ),
          line(
            'Size of root infection',
            mm3 == null
                ? 'Not measured'
                : '${mm3.toStringAsFixed(mm3 == mm3.roundToDouble() ? 0 : 1)} '
                      'mm³',
          ),
        ],
      ],
    );
  }

  // ───────────────────────────── The visit ─────────────────────────────

  Widget _talkSection(CruColors c) => CruCard(
    padding: const EdgeInsets.symmetric(horizontal: CruSpace.s16),
    child: Column(
      children: [
        for (final topic in AiTalkTopic.values) ...[
          if (topic.index > 0) const CruSeparator(),
          _topic(c, topic, _talk.points[topic]),
        ],
      ],
    ),
  );

  Widget _topic(CruColors c, AiTalkTopic topic, AiTalkPoint? p) => Padding(
    padding: const EdgeInsets.symmetric(vertical: CruSpace.s12),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(topic.label, style: CruType.callout.w600.tint(c.label)),
              if (p != null && p.quote.isNotEmpty) ...[
                const SizedBox(height: CruSpace.s4),
                Text('“${p.quote}”', style: CruType.text.tint(c.label2)),
              ],
            ],
          ),
        ),
        const SizedBox(width: CruSpace.s12),
        switch (p?.said) {
          true => CruPill(
            text: 'Heard',
            icon: CruIcons.check,
            background: c.greenTint,
            foreground: c.greenText,
          ),
          false => CruPill(
            text: 'Not heard',
            background: c.amberTint,
            foreground: c.amberText,
          ),
          null => CruPill(
            text: 'Not checked',
            background: c.inset,
            foreground: c.label2,
          ),
        },
      ],
    ),
  );
}

/// Amber, and with no way to close it.
class _Note extends StatelessWidget {
  const _Note();

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    return Container(
      padding: const EdgeInsets.all(CruSpace.s12),
      decoration: ShapeDecoration(
        color: c.amberTint,
        shape: cruShape(CruRadius.control),
      ),
      child: Row(
        children: [
          CruIcon(CruIcons.warning, size: 18, color: c.amberText),
          const SizedBox(width: CruSpace.s8),
          Expanded(
            child: Text(
              kAiShowcaseNote,
              style: CruType.subhead.w600.tint(c.amberText),
            ),
          ),
        ],
      ),
    );
  }
}

/// Which side of the patient each side of the picture is.
class _Sides extends StatelessWidget {
  const _Sides();

  @override
  Widget build(BuildContext context) {
    final style = CruType.caption.tint(context.cru.label2);
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Flexible(child: Text("Patient's right", style: style)),
        Flexible(child: Text("Patient's left", style: style)),
      ],
    );
  }
}
