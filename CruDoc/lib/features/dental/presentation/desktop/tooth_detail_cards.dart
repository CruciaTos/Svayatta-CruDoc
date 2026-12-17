part of 'tooth_detail_view.dart';

/// A card's title over its body. With [fill] the card takes the height it
/// is given and the body scrolls under the title.
class _CardBody extends StatelessWidget {
  const _CardBody({
    required this.fill,
    required this.title,
    required this.children,
  });

  final bool fill;
  final Widget title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final body = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: children,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        title,
        if (fill) Expanded(child: SingleChildScrollView(child: body)) else body,
      ],
    );
  }
}

// ================================================================= header

class _Header extends StatelessWidget {
  const _Header({
    required this.tooth,
    required this.numbering,
    required this.patientName,
    required this.state,
    required this.facts,
  });

  final String tooth;
  final ToothNumbering numbering;
  final String patientName;
  final ToothState state;
  final List<(String, String)> facts;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    final title = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          DentalChart.name(tooth),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: CruType.title2.tint(c.label),
        ),
        Text(
          'Tooth ${toothLabel(tooth, numbering)} · $patientName',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: CruType.subhead.tint(c.label2),
        ),
      ],
    );
    Widget fact(String label, String value) => ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 220),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(label, style: CruType.caption.tint(c.label3)),
          Text(
            value,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: CruType.subhead.w500.tint(c.label),
          ),
        ],
      ),
    );
    final close = CruIconButton(
      icon: CruIcons.close,
      size: CruSize.squareButton,
      iconSize: 18,
      semanticLabel: 'Close',
      tooltip: 'Close',
      onPressed: () => Navigator.of(context).maybePop(),
    );
    return CruCard(
      padding: const EdgeInsets.fromLTRB(20, 16, 12, 16),
      child: LayoutBuilder(
        builder: (context, box) {
          // Phones: badge, name and close on top, the facts under them.
          if (box.maxWidth < 560) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    ToothBadge(tooth: tooth, state: state),
                    const SizedBox(width: CruSpace.s12),
                    Expanded(child: title),
                    close,
                  ],
                ),
                const SizedBox(height: CruSpace.s12),
                Wrap(
                  spacing: CruSpace.s24,
                  runSpacing: CruSpace.s8,
                  children: [for (final (l, v) in facts) fact(l, v)],
                ),
              ],
            );
          }
          return Row(
            children: [
              ToothBadge(tooth: tooth, state: state),
              const SizedBox(width: CruSpace.s14),
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 320),
                child: title,
              ),
              const SizedBox(width: CruSpace.s24),
              Expanded(
                child: Wrap(
                  alignment: WrapAlignment.end,
                  spacing: CruSpace.s32,
                  runSpacing: CruSpace.s8,
                  children: [for (final (l, v) in facts) fact(l, v)],
                ),
              ),
              const SizedBox(width: CruSpace.s16),
              close,
            ],
          );
        },
      ),
    );
  }
}

class _Title extends StatelessWidget {
  const _Title(this.text, {this.trailing});

  final String text;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    return Row(
      children: [
        Expanded(
          child: Semantics(
            header: true,
            child: Text(text, style: CruType.headline.tint(c.label)),
          ),
        ),
        ?trailing,
      ],
    );
  }
}

// ================================================================= history

class _HistoryCard extends StatelessWidget {
  const _HistoryCard({
    required this.fill,
    required this.narrow,
    required this.allHistory,
    required this.history,
    required this.shown,
    required this.onLogProcedure,
    required this.onToggleAll,
  });

  final bool fill;
  final bool narrow;
  final bool allHistory;
  final List<(DateTime, String, String?, Widget?, VoidCallback?)> history;
  final List<(DateTime, String, String?, Widget?, VoidCallback?)> shown;
  final VoidCallback onLogProcedure;
  final VoidCallback onToggleAll;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    return CruCard(
      semanticLabel: 'History',
      padding: const EdgeInsets.fromLTRB(20, 18, 20, 12),
      child: _CardBody(
        fill: fill,
        title: _Title(
          'History',
          trailing: CruCapsuleButton(
            label: 'Log procedure',
            onPressed: onLogProcedure,
          ),
        ),
        children: [
          const SizedBox(height: CruSpace.s10),
          if (history.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: CruSpace.s8),
              child: Text(
                'Nothing recorded for this tooth yet.',
                style: CruType.subhead.tint(c.label2),
              ),
            )
          else if (narrow) ...[
            const CruSeparator(),
            for (final (date, title, note, pill, onTap) in shown)
              DentalListRow(
                semanticLabel: '$title, ${DentalFormat.date(date)}',
                onTap: onTap,
                minHeight: 52,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: CruType.text.tint(
                              onTap == null ? c.label : c.accentText,
                            ),
                          ),
                        ),
                        const SizedBox(width: CruSpace.s8),
                        pill ??
                            Text(
                              'Finding',
                              style: CruType.caption.tint(c.label3),
                            ),
                      ],
                    ),
                    const SizedBox(height: CruSpace.s2),
                    Text(
                      [
                        DentalFormat.date(date),
                        if (note != null && note.isNotEmpty) note,
                      ].join(' · '),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: CruType.subhead.tabular.tint(c.label2),
                    ),
                  ],
                ),
              ),
            if (!fill && history.length > 4)
              Padding(
                padding: const EdgeInsets.only(
                  left: CruSpace.s12,
                  top: CruSpace.s4,
                ),
                child: CruLink(
                  label: allHistory
                      ? 'Show fewer'
                      : 'Show all ${history.length}',
                  onPressed: onToggleAll,
                ),
              ),
          ] else ...[
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: CruSpace.s12),
              child: Row(
                children: [
                  SizedBox(
                    width: 96,
                    child: Text(
                      'Date',
                      style: CruType.groupLabel.tint(c.label3),
                    ),
                  ),
                  Expanded(
                    flex: 4,
                    child: Text(
                      'Entry',
                      style: CruType.groupLabel.tint(c.label3),
                    ),
                  ),
                  const SizedBox(width: CruSpace.s12),
                  Expanded(
                    flex: 4,
                    child: Text(
                      'Notes',
                      style: CruType.groupLabel.tint(c.label3),
                    ),
                  ),
                  SizedBox(
                    width: 92,
                    child: Text(
                      'Status',
                      textAlign: TextAlign.right,
                      style: CruType.groupLabel.tint(c.label3),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: CruSpace.s6),
            const CruSeparator(),
            for (final (date, title, note, pill, onTap) in shown)
              DentalListRow(
                semanticLabel: '$title, ${DentalFormat.date(date)}',
                onTap: onTap,
                minHeight: 44,
                child: Row(
                  children: [
                    SizedBox(
                      width: 96,
                      child: Text(
                        DentalFormat.date(date),
                        style: CruType.subhead.tabular.tint(c.label2),
                      ),
                    ),
                    Expanded(
                      flex: 4,
                      child: Text(
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: CruType.text.tint(
                          onTap == null ? c.label : c.accentText,
                        ),
                      ),
                    ),
                    const SizedBox(width: CruSpace.s12),
                    Expanded(
                      flex: 4,
                      child: Text(
                        note == null || note.isEmpty ? '—' : note,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: CruType.subhead.tint(c.label2),
                      ),
                    ),
                    SizedBox(
                      width: 92,
                      child: Align(
                        alignment: Alignment.centerRight,
                        child:
                            pill ??
                            Text(
                              'Finding',
                              style: CruType.caption.tint(c.label3),
                            ),
                      ),
                    ),
                  ],
                ),
              ),
            if (!fill && history.length > 4)
              Padding(
                padding: const EdgeInsets.only(
                  left: CruSpace.s12,
                  top: CruSpace.s4,
                ),
                child: CruLink(
                  label: allHistory
                      ? 'Show fewer'
                      : 'Show all ${history.length}',
                  onPressed: onToggleAll,
                ),
              ),
          ],
        ],
      ),
    );
  }
}

// ================================================================== tiles

/// What was found, or what was done, as big picture tiles; each shows
/// this tooth the way the chart will draw it.
class _FindingTiles extends StatelessWidget {
  const _FindingTiles({
    required this.tooth,
    required this.grid,
    required this.condition,
    required this.treatment,
    required this.onGrid,
    required this.onCondition,
    required this.onTreatment,
  });

  final String tooth;
  final _Grid grid;
  final ToothCondition? condition;
  final ToothTreatment? treatment;
  final ValueChanged<_Grid> onGrid;
  final ValueChanged<ToothCondition?> onCondition;
  final ValueChanged<ToothTreatment?> onTreatment;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    final spec = ToothSpec.of(tooth);
    final tiles = grid == _Grid.condition
        ? [
            for (final o in const [null, ...ToothCondition.values])
              _Tile(
                spec: spec,
                visual: _visual(tooth, o, null),
                label: o == null ? 'Healthy' : DentalChart.conditionLabel(o),
                selected: o == condition,
                onTap: () => onCondition(o),
              ),
          ]
        : [
            for (final o in const [null, ...ToothTreatment.values])
              _Tile(
                spec: spec,
                visual: _visual(tooth, null, o),
                label: o == null
                    ? 'Nothing done'
                    : DentalChart.treatmentLabel(o),
                selected: o == treatment,
                onTap: () => onTreatment(o),
              ),
          ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Semantics(
                header: true,
                child: Text(
                  grid == _Grid.condition ? 'What you see' : 'What was done',
                  style: CruType.headline.tint(c.label),
                ),
              ),
            ),
            CruSegmentedControl<_Grid>(
              semanticLabel: 'Finding',
              segments: const [
                CruSegment(_Grid.condition, 'Condition'),
                CruSegment(_Grid.treatment, 'Treatment'),
              ],
              selected: grid,
              onChanged: onGrid,
            ),
          ],
        ),
        const SizedBox(height: CruSpace.s12),
        LayoutBuilder(
          builder: (context, constraints) {
            const gap = CruSpace.s12;
            final cols = constraints.maxWidth >= 440 ? 4 : 3;
            final w = (constraints.maxWidth - gap * (cols - 1)) / cols;
            return Wrap(
              spacing: gap,
              runSpacing: gap,
              children: [for (final t in tiles) SizedBox(width: w, child: t)],
            );
          },
        ),
      ],
    );
  }
}

class _Tile extends StatelessWidget {
  const _Tile({
    required this.spec,
    required this.visual,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final ToothSpec spec;
  final ToothVisual visual;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    return Semantics(
      selected: selected,
      child: CruPressable(
        onTap: onTap,
        semanticLabel: label,
        builder: (context, hovered) => AnimatedContainer(
          duration: CruMotion.of(context, CruMotion.fast),
          curve: CruMotion.curve,
          height: 116,
          padding: const EdgeInsets.fromLTRB(8, 10, 8, 10),
          decoration: ShapeDecoration(
            color: selected
                ? c.accent
                : (hovered
                      ? Color.alphaBlend(c.hoverFill, c.surface)
                      : c.surface),
            shape: cruShape(
              CruRadius.largeTile,
              side: selected ? BorderSide.none : BorderSide(color: c.hairline),
            ),
            shadows: const [],
          ),
          child: Column(
            children: [
              Expanded(
                child: CachedPaint(
                  painter: _MiniTooth(spec: spec, visual: visual, colors: c),
                ),
              ),
              const SizedBox(height: CruSpace.s6),
              Text(
                label,
                maxLines: 2,
                textAlign: TextAlign.center,
                overflow: TextOverflow.ellipsis,
                style: CruType.subhead.w600.tint(
                  selected ? c.onAccent : c.label,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _MiniTooth extends CustomPainter {
  _MiniTooth({required this.spec, required this.visual, required this.colors});

  final ToothSpec spec;
  final ToothVisual visual;
  final CruColors colors;

  @override
  void paint(Canvas canvas, Size size) {
    const shown = 0.5;
    final len = spec.crown + spec.root * shown;
    final k = math.min((size.height - 4) / len, size.width * 0.46 / spec.md);
    canvas.save();
    canvas.translate(size.width / 2, (size.height - len * k) / 2);
    paintTooth(
      canvas,
      ToothShape(spec, k),
      visual,
      colors,
      look: const ToothLook(rootShown: shown, fadeRoots: true),
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(_MiniTooth old) =>
      old.spec != spec ||
      old.colors != colors ||
      old.visual.condition != visual.condition ||
      old.visual.treatment != visual.treatment;
}

// ============================================================ endo, perio

/// Endodontic test icons (24-unit viewBox).
abstract final class _TestIcons {
  static const cold = CruIconData.glyph(PhosphorIconsRegular.snowflake);
  static const heat = CruIconData.glyph(PhosphorIconsRegular.fire);
  static const bolt = CruIconData.glyph(PhosphorIconsRegular.lightning);
  static const tap = CruIconData.glyph(PhosphorIconsRegular.hammer);
  static const touch = CruIconData.glyph(PhosphorIconsRegular.handPointing);
}

class _EndoCard extends StatelessWidget {
  const _EndoCard({required this.record, required this.onOpen});

  final DentalRecord? record;
  final VoidCallback onOpen;

  static const _abnormal = {
    'No response',
    'Lingering',
    'Exaggerated',
    'Tender',
  };

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    final r = record;
    final raw = r?.data['tests'];
    final results = raw is Map ? raw : const {};
    final tests = [
      ('Cold', 'Cold', _TestIcons.cold, c.tealText),
      ('Heat', 'Heat', _TestIcons.heat, c.amberText),
      ('Percussion', 'Percussion', _TestIcons.tap, c.label2),
      ('EPT', 'Electric pulp test', _TestIcons.bolt, c.amberText),
      ('Palpation', 'Palpation', _TestIcons.touch, c.accentText),
    ];
    final diagnosis = r == null
        ? ''
        : [
            r.str('pulpal'),
            r.str('periapical'),
          ].where((s) => s.isNotEmpty).join(' · ');
    return CruCard(
      semanticLabel: 'Endodontic tests',
      padding: const EdgeInsets.fromLTRB(20, 18, 20, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _Title(
            'Endodontic tests',
            trailing: Text(
              r == null ? 'Not tested' : DentalFormat.date(r.recordedAt),
              style: CruType.caption.tabular.tint(c.label3),
            ),
          ),
          const SizedBox(height: CruSpace.s6),
          for (final (key, name, icon, tint) in tests)
            _TestRow(
              name: name,
              icon: icon,
              tint: tint,
              value: results[key]?.toString(),
              abnormal: _abnormal.contains(results[key]?.toString()),
              onTap: onOpen,
            ),
          const SizedBox(height: CruSpace.s6),
          Text(
            r == null
                ? 'No endo record for this tooth. Pick a test to start one.'
                : (diagnosis.isEmpty ? 'No diagnosis yet.' : diagnosis),
            style: CruType.caption.tint(r == null ? c.label3 : c.label2),
          ),
        ],
      ),
    );
  }
}

class _TestRow extends StatelessWidget {
  const _TestRow({
    required this.name,
    required this.icon,
    required this.tint,
    required this.value,
    required this.abnormal,
    required this.onTap,
  });

  final String name;
  final CruIconData icon;
  final Color tint;
  final String? value;
  final bool abnormal;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    return CruPressable(
      onTap: onTap,
      semanticLabel: '$name: ${value ?? 'not tested'}',
      scaleOnPress: false,
      builder: (context, hovered) => Container(
        height: 36,
        padding: const EdgeInsets.symmetric(horizontal: CruSpace.s6),
        decoration: ShapeDecoration(
          color: hovered ? c.hoverFill : c.surface.withValues(alpha: 0),
          shape: cruShape(CruRadius.control),
        ),
        child: Row(
          children: [
            CruIcon(icon, size: 16, color: tint),
            const SizedBox(width: CruSpace.s8),
            Expanded(
              child: Text(
                name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: CruType.subhead.tint(c.label),
              ),
            ),
            Text(
              value ?? '—',
              style: CruType.subhead.w500.tint(
                value == null ? c.label3 : (abnormal ? c.amberText : c.label2),
              ),
            ),
            const SizedBox(width: CruSpace.s4),
            CruIcon(CruIcons.chevronRight, size: 14, color: c.label3),
          ],
        ),
      ),
    );
  }
}

class _PerioCard extends StatelessWidget {
  const _PerioCard({
    required this.spec,
    required this.perio,
    required this.examAt,
    required this.onOpen,
  });

  final ToothSpec spec;
  final PerioTooth? perio;
  final DateTime? examAt;
  final VoidCallback onOpen;

  static const _roman = ['I', 'II', 'III', 'IV'];

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    final t = perio;
    final inner = spec.upper ? 'palatal' : 'lingual';
    String side(int i) =>
        i < 3 ? 'Buccal' : '${inner[0].toUpperCase()}${inner.substring(1)}';
    String site(int i) => switch (i % 3) {
      0 => 'Mesial',
      2 => 'Distal',
      _ => 'Mid',
    };

    // Rows and columns as the drawing on the left shows them.
    final mesialLeft = !spec.patientRight;
    List<int> row(List<int> s) => mesialLeft ? s : s.reversed.toList();
    final top = row(spec.upper ? [0, 1, 2] : [3, 4, 5]);
    final bottom = row(spec.upper ? [3, 4, 5] : [0, 1, 2]);
    Widget cells(List<int> sites) => Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(side(sites.first), style: CruType.groupLabel.tint(c.label3)),
        const SizedBox(height: CruSpace.s4),
        Row(
          children: [
            for (var j = 0; j < 3; j++) ...[
              if (j > 0) const SizedBox(width: CruSpace.s8),
              Expanded(
                child: _PerioCell(
                  site: site(sites[j]),
                  side: side(sites[j]),
                  pd: t!.pd[sites[j]],
                  rec: t.rec[sites[j]],
                  bleeding: t.bop[sites[j]],
                  onTap: onOpen,
                ),
              ),
            ],
          ],
        ),
      ],
    );
    final extra = t == null
        ? ''
        : [
            if (t.mobility != null) 'Mobility ${t.mobility}',
            if (t.furcation != null && t.furcation! >= 1 && t.furcation! <= 4)
              'Furcation ${_roman[t.furcation! - 1]}',
          ].join(' · ');
    return CruCard(
      semanticLabel: 'Periodontal',
      padding: const EdgeInsets.fromLTRB(20, 18, 20, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _Title(
            'Periodontal',
            trailing: Text(
              examAt == null ? 'No exam yet' : DentalFormat.date(examAt!),
              style: CruType.caption.tabular.tint(c.label3),
            ),
          ),
          const SizedBox(height: CruSpace.s10),
          if (t == null) ...[
            Text(
              spec.primary
                  ? 'Perio charting covers permanent teeth.'
                  : 'No perio readings for this tooth yet.',
              style: CruType.subhead.tint(c.label2),
            ),
            const SizedBox(height: CruSpace.s6),
            Align(
              alignment: Alignment.centerLeft,
              child: CruLink(label: 'Open perio chart', onPressed: onOpen),
            ),
          ] else ...[
            cells(top),
            const SizedBox(height: CruSpace.s10),
            cells(bottom),
            const SizedBox(height: CruSpace.s10),
            Row(
              children: [
                Expanded(
                  child: Text(
                    [
                      'Pocket | recession, mm',
                      if (extra.isNotEmpty) extra,
                    ].join(' · '),
                    style: CruType.caption.tint(c.label3),
                  ),
                ),
                CruLink(label: 'Open perio chart', onPressed: onOpen),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

class _PerioCell extends StatelessWidget {
  const _PerioCell({
    required this.site,
    required this.side,
    required this.pd,
    required this.rec,
    required this.bleeding,
    required this.onTap,
  });

  final String site;
  final String side;
  final int? pd;
  final int? rec;
  final bool bleeding;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    final depth = pd;
    final pdColor = depth == null
        ? c.label3
        : (depth >= 4 ? c.amberText : c.label);
    return CruPressable(
      onTap: onTap,
      semanticLabel:
          '$site $side: pocket ${pd ?? 'not probed'}, recession ${rec ?? 'not probed'}'
          '${bleeding ? ', bleeding' : ''}',
      scaleOnPress: false,
      builder: (context, hovered) => Container(
        padding: const EdgeInsets.fromLTRB(6, 8, 6, 7),
        decoration: ShapeDecoration(
          color: hovered ? Color.alphaBlend(c.hoverFill, c.surface) : c.surface,
          shape: cruShape(
            CruRadius.control,
            side: BorderSide(color: c.hairline),
          ),
          shadows: const [],
        ),
        child: Column(
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                if (bleeding) ...[
                  Container(
                    width: 6,
                    height: 6,
                    decoration: ShapeDecoration(
                      color: c.amber,
                      shape: const CircleBorder(),
                    ),
                  ),
                  const SizedBox(width: CruSpace.s4),
                ],
                Text(
                  '${pd ?? '–'}',
                  style: CruType.callout.w600.tabular.tint(pdColor),
                ),
                Container(
                  width: 1,
                  height: 14,
                  margin: const EdgeInsets.symmetric(horizontal: CruSpace.s6),
                  color: c.separator,
                ),
                Text(
                  '${rec ?? '–'}',
                  style: CruType.callout.tabular.tint(c.label2),
                ),
              ],
            ),
            const SizedBox(height: CruSpace.s2),
            Text(
              site,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: CruType.caption.tint(c.label3),
            ),
          ],
        ),
      ),
    );
  }
}
