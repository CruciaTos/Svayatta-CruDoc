part of 'tooth_detail_view.dart';

// ============================================================ tooth column

/// The number rail and the tooth drawn three ways, with the surface
/// toggles under it.
class _ToothColumn extends StatelessWidget {
  const _ToothColumn({
    required this.tooth,
    required this.data,
    required this.draft,
    required this.surfaces,
    required this.tone,
    required this.perio,
    required this.numbering,
    required this.onTooth,
    required this.onSurface,
  });

  final String tooth;
  final ToothChartData data;
  final ToothVisual draft;
  final Set<ToothSurface> surfaces;
  final Color tone;
  final PerioTooth? perio;
  final ToothNumbering numbering;
  final ValueChanged<String> onTooth;
  final ValueChanged<ToothSurface> onSurface;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    final spec = ToothSpec.of(tooth);
    final (upper, lower) = ToothSpec.arches(child: spec.primary);
    int key(String t) {
      if (numbering == ToothNumbering.fdi) return int.parse(t);
      final l = toothLabel(t, numbering);
      return int.tryParse(l) ?? l.codeUnitAt(0);
    }

    final teeth = [...upper, ...lower]
      ..sort((a, b) => key(a).compareTo(key(b)));
    final options = [
      ToothSurface.mesial,
      ToothSurface.distal,
      _anterior(spec) ? ToothSurface.incisal : ToothSurface.occlusal,
      ToothSurface.buccal,
      ToothSurface.lingual,
      ToothSurface.cervical,
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Column(
              children: [
                for (var i = 0; i < teeth.length; i++) ...[
                  if (i > 0 && teeth[i][0] != teeth[i - 1][0])
                    Container(
                      width: 16,
                      height: 1,
                      margin: const EdgeInsets.symmetric(vertical: 4),
                      color: c.separator,
                    ),
                  _RailItem(
                    label: toothLabel(teeth[i], numbering),
                    state: data.of(teeth[i]).state,
                    selected: teeth[i] == tooth,
                    onTap: () => onTooth(teeth[i]),
                  ),
                ],
              ],
            ),
            const SizedBox(width: CruSpace.s8),
            Expanded(
              child: _ToothArt(
                spec: spec,
                visual: draft,
                surfaces: surfaces,
                tone: tone,
                perio: perio,
                onSurface: onSurface,
              ),
            ),
          ],
        ),
        const SizedBox(height: CruSpace.s12),
        Padding(
          padding: const EdgeInsets.only(left: CruSpace.s6),
          child: Text('Surfaces', style: CruType.groupLabel.tint(c.label3)),
        ),
        const SizedBox(height: CruSpace.s6),
        Padding(
          padding: const EdgeInsets.only(left: CruSpace.s6),
          child: DentalChipWrap<ToothSurface>(
            options: options,
            label: DentalChart.surfaceLetter,
            isSelected: surfaces.contains,
            onTap: onSurface,
          ),
        ),
      ],
    );
  }
}

class _RailItem extends StatelessWidget {
  const _RailItem({
    required this.label,
    required this.state,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final ToothState state;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    final fg = selected
        ? c.onAccent
        : switch (state) {
            ToothState.needsCare => c.amberText,
            ToothState.treated => c.greenText,
            ToothState.missing || ToothState.notErupted => c.label3,
            ToothState.healthy => c.label2,
          };
    return CruPressable(
      onTap: onTap,
      semanticLabel: 'Tooth $label',
      scaleOnPress: false,
      builder: (context, hovered) => Container(
        width: 36,
        height: 17,
        alignment: Alignment.center,
        decoration: ShapeDecoration(
          color: selected
              ? c.accent
              : (hovered ? c.hoverFill : c.surface.withValues(alpha: 0)),
          shape: const StadiumBorder(),
        ),
        child: Text(label, style: CruType.caption.w600.tabular.tint(fg)),
      ),
    );
  }
}

const double _artHeight = 572;

/// The drawings sit a little right of centre, clear of their captions.
const double _artShift = 14;

/// Where the three drawings sit, and the surface regions of the top view.
class _ArtGeometry {
  _ArtGeometry(this.width, this.spec) {
    const sideH = _artHeight * 0.39;
    top = Rect.fromLTWH(0, 0, width, sideH);
    occlusal = Rect.fromLTWH(0, sideH, width, _artHeight - sideH * 2);
    bottom = Rect.fromLTWH(0, _artHeight - sideH, width, sideH);
    k = math.min(
      (sideH - 20) / (spec.crown + spec.root),
      width * 0.52 / spec.md,
    );
    shape = ToothShape(spec, k);

    final ko = math.min(
      occlusal.height * 0.74 / spec.bl,
      width * 0.52 / spec.md,
    );
    final a = spec.md * ko / 2;
    final b = spec.bl * ko / 2;
    center = Offset(width / 2 + _artShift, occlusal.center.dy);
    final mx = spec.patientRight ? -1.0 : 1.0;
    final by = spec.upper ? 1.0 : -1.0;
    // Unit shape with the buccal side up and mesial left, placed so the
    // top side matches the view above it and mesial faces the midline.
    at = (double x, double y) => center + Offset(x * a * mx, y * b * by);
    final unit = switch (spec.kind) {
      ToothKind.centralIncisor || ToothKind.lateralIncisor => const [
        Offset(-1, -0.55),
        Offset(-0.55, -1),
        Offset(0.55, -1),
        Offset(1, -0.55),
        Offset(0.55, 0.35),
        Offset(0.18, 0.95),
        Offset(-0.18, 0.95),
        Offset(-0.55, 0.35),
      ],
      ToothKind.canine => const [
        Offset(-1, -0.25),
        Offset(-0.45, -0.95),
        Offset(0.45, -0.95),
        Offset(1, -0.25),
        Offset(0.55, 0.5),
        Offset(0, 1),
        Offset(-0.55, 0.5),
      ],
      ToothKind.premolar => _superellipse(2.4),
      ToothKind.molar => _superellipse(3.4),
    };
    outline = ToothShape.smoothClosed([for (final u in unit) at(u.dx, u.dy)]);
    inner = _anterior(spec)
        ? (Path()..addOval(
            Rect.fromCenter(
              center: at(0, spec.kind == ToothKind.canine ? -0.12 : -0.2),
              width: a * (spec.kind == ToothKind.canine ? 0.9 : 1.35),
              height: b * 0.34,
            ),
          ))
        : ToothShape.smoothClosed([
            for (final u in unit) at(u.dx * 0.5, u.dy * 0.46),
          ]);
    Path wedge(Offset p1, Offset p2) => Path()
      ..moveTo(center.dx, center.dy)
      ..lineTo(p1.dx, p1.dy)
      ..lineTo(p2.dx, p2.dy)
      ..close();
    // Through the box's corners, far enough out to cover the outline.
    Offset corner(double sx, double sy) => center + Offset(sx * a, sy * b) * 3;
    final tl = corner(-1, -1),
        tr = corner(1, -1),
        bl = corner(-1, 1),
        br = corner(1, 1);
    final ring = Path.combine(PathOperation.difference, outline, inner);
    Path region(Path w) => Path.combine(PathOperation.intersect, ring, w);
    final screenTop = region(wedge(tl, tr));
    final screenBottom = region(wedge(bl, br));
    final screenLeft = region(wedge(tl, bl));
    final screenRight = region(wedge(tr, br));
    final mesialLeft = !spec.patientRight;
    regions = {
      _anterior(spec) ? ToothSurface.incisal : ToothSurface.occlusal: inner,
      spec.upper ? ToothSurface.buccal : ToothSurface.lingual: screenTop,
      spec.upper ? ToothSurface.lingual : ToothSurface.buccal: screenBottom,
      mesialLeft ? ToothSurface.mesial : ToothSurface.distal: screenLeft,
      mesialLeft ? ToothSurface.distal : ToothSurface.mesial: screenRight,
    };
    dividers = [
      for (final p in [tl, tr, bl, br]) (center, p),
    ];
    ringPath = ring;
  }

  final double width;
  final ToothSpec spec;
  late final Rect top;
  late final Rect occlusal;
  late final Rect bottom;
  late final double k;
  late final ToothShape shape;
  late final Offset center;

  /// Unit coordinates (buccal up, mesial left) to screen.
  late final Offset Function(double x, double y) at;
  late final Path outline;
  late final Path inner;
  late final Path ringPath;
  late final Map<ToothSurface, Path> regions;
  late final List<(Offset, Offset)> dividers;

  static List<Offset> _superellipse(double n) => [
    for (var i = 0; i < 16; i++)
      () {
        final t = i / 16 * 2 * math.pi;
        final c = math.cos(t), s = math.sin(t);
        return Offset(
          c.sign * math.pow(c.abs(), 2 / n).toDouble(),
          s.sign * math.pow(s.abs(), 2 / n).toDouble(),
        );
      }(),
  ];

  ToothSurface? surfaceAt(Offset p) {
    if (!outline.contains(p)) return null;
    for (final e in regions.entries) {
      if (e.value.contains(p)) return e.key;
    }
    return null;
  }
}

class _ToothArt extends StatefulWidget {
  const _ToothArt({
    required this.spec,
    required this.visual,
    required this.surfaces,
    required this.tone,
    required this.perio,
    required this.onSurface,
  });

  final ToothSpec spec;
  final ToothVisual visual;
  final Set<ToothSurface> surfaces;
  final Color tone;
  final PerioTooth? perio;
  final ValueChanged<ToothSurface> onSurface;

  @override
  State<_ToothArt> createState() => _ToothArtState();
}

class _ToothArtState extends State<_ToothArt> {
  ToothSurface? _hover;
  _ArtGeometry? _geo;

  _ArtGeometry _geometry(double width) {
    final g = _geo;
    if (g != null && g.width == width && g.spec == widget.spec) return g;
    return _geo = _ArtGeometry(width, widget.spec);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    final spec = widget.spec;
    final captionStyle = CruType.caption.tint(c.label3);
    final inner = spec.upper ? 'Palatal' : 'Lingual';
    return LayoutBuilder(
      builder: (context, constraints) {
        final geo = _geometry(constraints.maxWidth);
        return SizedBox(
          height: _artHeight,
          child: Stack(
            children: [
              Positioned.fill(
                child: CachedPaint(
                  painter: _ArtPainter(
                    geo: geo,
                    visual: widget.visual,
                    // A copy: the caller's set changes in place.
                    surfaces: Set.of(widget.surfaces),
                    hover: _hover,
                    tone: widget.tone,
                    perio: widget.perio,
                    colors: c,
                  ),
                ),
              ),
              Positioned.fill(
                child: MouseRegion(
                  cursor: _hover == null
                      ? MouseCursor.defer
                      : SystemMouseCursors.click,
                  onHover: (e) {
                    final s = geo.surfaceAt(e.localPosition);
                    if (s != _hover) setState(() => _hover = s);
                  },
                  onExit: (_) => setState(() => _hover = null),
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTapUp: (d) {
                      final s = geo.surfaceAt(d.localPosition);
                      if (s != null) widget.onSurface(s);
                    },
                  ),
                ),
              ),
              Positioned(
                left: 0,
                top: 0,
                child: Text(spec.upper ? 'Buccal' : inner, style: captionStyle),
              ),
              Positioned(
                left: 0,
                top: geo.occlusal.top + 4,
                child: Text(
                  _anterior(spec) ? 'Incisal' : 'Occlusal',
                  style: captionStyle,
                ),
              ),
              Positioned(
                left: 0,
                bottom: 0,
                child: Text(spec.upper ? inner : 'Buccal', style: captionStyle),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _ArtPainter extends CustomPainter {
  _ArtPainter({
    required this.geo,
    required this.visual,
    required this.surfaces,
    required this.hover,
    required this.tone,
    required this.perio,
    required this.colors,
  });

  final _ArtGeometry geo;
  final ToothVisual visual;
  final Set<ToothSurface> surfaces;
  final ToothSurface? hover;
  final Color tone;
  final PerioTooth? perio;
  final CruColors colors;

  @override
  void paint(Canvas canvas, Size size) {
    final spec = geo.spec;
    final mx = spec.patientRight ? -1.0 : 1.0;
    // Upper tooth: cheek side above, palate below. Lower: tongue side
    // above, cheek below. Both with the crowns towards the middle.
    final topSites = spec.upper ? const [0, 1, 2] : const [3, 4, 5];
    final bottomSites = spec.upper ? const [3, 4, 5] : const [0, 1, 2];
    _side(
      canvas,
      geo.top,
      geo.top.bottom - 8,
      flipped: true,
      mx: mx,
      sites: topSites,
    );
    _side(
      canvas,
      geo.bottom,
      geo.bottom.top + 8,
      flipped: false,
      mx: mx,
      sites: bottomSites,
    );
    _occlusal(canvas);
  }

  /// The tooth side-on, biting edge at [edgeY], roots away from the middle.
  void _side(
    Canvas canvas,
    Rect zone,
    double edgeY, {
    required bool flipped,
    required double mx,
    required List<int> sites,
  }) {
    final c = colors;
    final k = geo.k;
    // Millimetre guides from the biting edge, every 2 mm.
    final guide = Paint()
      ..color = c.separator
      ..strokeWidth = 1;
    for (var mm = 2; mm * k < zone.height - 4; mm += 2) {
      final y = flipped ? edgeY - mm * k : edgeY + mm * k;
      for (var x = zone.left + 44; x < zone.right; x += 5) {
        canvas.drawLine(
          Offset(x, y),
          Offset(math.min(x + 2, zone.right), y),
          guide,
        );
      }
    }
    canvas.save();
    canvas.translate(zone.center.dx + _artShift, edgeY);
    canvas.scale(mx, flipped ? -1 : 1);
    paintTooth(
      canvas,
      geo.shape,
      visual,
      c,
      look: ToothLook(down: flipped ? -1 : 1),
    );
    final t = perio;
    if (t != null) _perio(canvas, t, sites);
    canvas.restore();
  }

  /// Gum margin (gumShade) and pocket depth (amber band) at the three sites
  /// of this side: mesial, middle, distal.
  void _perio(Canvas canvas, PerioTooth t, List<int> sites) {
    final c = colors;
    final s = geo.shape;
    final pd = [for (final i in sites) t.pd[i]];
    final rec = [for (final i in sites) t.rec[i]];
    if (pd.every((v) => v == null)) return;
    int at(List<int?> l, int i) =>
        l[i] ?? l[1] ?? l.whereType<int>().firstOrNull ?? 0;
    final xs = [-s.cw * 0.9, 0.0, s.cw * 0.9];
    final margin = [
      for (var i = 0; i < 3; i++) Offset(xs[i], s.ch + at(rec, i) * s.k),
    ];
    final pocket = [
      for (var i = 0; i < 3; i++) Offset(xs[i], margin[i].dy + at(pd, i) * s.k),
    ];
    List<Offset> spread(List<Offset> p) => [
      Offset(-s.mw - 10, p[0].dy),
      ...p,
      Offset(s.mw + 10, p[2].dy),
    ];
    final m = _spline(spread(margin));
    final pk = _spline(spread(pocket));
    canvas.drawPath(
      Path()..addPolygon([...m, ...pk.reversed], true),
      Paint()..color = c.amber.withValues(alpha: 0.28),
    );
    canvas.drawPath(
      Path()..addPolygon(pk, false),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.4
        ..color = c.amberText,
    );
    canvas.drawPath(
      Path()..addPolygon(m, false),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.8
        ..strokeCap = StrokeCap.round
        ..color = c.gumShade,
    );
    for (var i = 0; i < 3; i++) {
      if (t.bop[sites[i]]) {
        canvas.drawCircle(pocket[i], 3.2, Paint()..color = c.amber);
      }
      if (t.sup[sites[i]]) {
        canvas.drawCircle(
          pocket[i],
          5,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.4
            ..color = c.amberText,
        );
      }
    }
  }

  /// The biting surface from above, split into its five surfaces.
  void _occlusal(Canvas canvas) {
    final c = colors;
    final eve = c.isEvening;
    final o = geo.outline;
    final b = o.getBounds();
    canvas.drawPath(
      o.shift(const Offset(0, 3)),
      Paint()
        ..color = Colors.black.withValues(alpha: eve ? 0.4 : 0.13)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 5),
    );
    canvas.drawPath(
      o,
      Paint()
        ..shader = ui.Gradient.radial(
          geo.center + Offset(-b.width * 0.08, -b.height * 0.1),
          math.max(b.width, b.height) * 0.62,
          [c.enamel, c.enamel, c.enamelShade],
          [0, 0.5, 1],
        ),
    );
    canvas.save();
    canvas.clipPath(o);
    canvas.drawPath(
      o,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = b.width * 0.16
        ..color = c.enamelEdge.withValues(alpha: eve ? 0.5 : 0.35)
        ..maskFilter = MaskFilter.blur(BlurStyle.normal, b.width * 0.06),
    );
    final glow = Paint()
      ..color = Colors.white.withValues(alpha: eve ? 0.14 : 0.6)
      ..maskFilter = MaskFilter.blur(BlurStyle.normal, b.width * 0.07);
    final spec = geo.spec;
    final cusps = switch (spec.kind) {
      ToothKind.molar => const [
        Offset(-0.45, -0.45),
        Offset(0.45, -0.45),
        Offset(-0.45, 0.45),
        Offset(0.45, 0.45),
      ],
      ToothKind.premolar => const [Offset(0, -0.48), Offset(0, 0.5)],
      ToothKind.canine => const [Offset(0, -0.3)],
      _ => const <Offset>[],
    };
    for (final u in cusps) {
      canvas.drawCircle(geo.at(u.dx, u.dy), b.width * 0.13, glow);
    }
    final groove = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.3
      ..strokeCap = StrokeCap.round
      ..color = c.enamelEdge.withValues(alpha: 0.55)
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 0.6);
    Path line(List<Offset> u) =>
        Path()..addPolygon([for (final p in u) geo.at(p.dx, p.dy)], false);
    switch (spec.kind) {
      case ToothKind.molar:
        canvas.drawPath(
          line(const [
            Offset(-0.6, 0.02),
            Offset(-0.2, 0.1),
            Offset(0.15, -0.06),
            Offset(0.6, 0.02),
          ]),
          groove,
        );
        canvas.drawPath(
          line(const [Offset(-0.02, -0.04), Offset(0, -0.62)]),
          groove,
        );
        canvas.drawPath(
          line(const [Offset(0.08, 0.04), Offset(0.1, 0.62)]),
          groove,
        );
      case ToothKind.premolar:
        canvas.drawPath(
          line(const [
            Offset(-0.55, 0.02),
            Offset(0, -0.04),
            Offset(0.55, 0.02),
          ]),
          groove,
        );
      case ToothKind.centralIncisor || ToothKind.lateralIncisor:
        canvas.drawPath(
          line(const [Offset(-0.75, -0.25), Offset(0.75, -0.25)]),
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 2
            ..color = glow.color
            ..maskFilter = glow.maskFilter,
        );
      case ToothKind.canine:
        break;
    }
    canvas.restore();

    // Picked surfaces, then the hovered one.
    for (final e in geo.regions.entries) {
      if (surfaces.contains(e.key)) {
        canvas.drawPath(e.value, Paint()..color = tone.withValues(alpha: 0.34));
      }
    }
    final h = hover;
    if (h != null && geo.regions[h] != null) {
      canvas.drawPath(
        geo.regions[h]!,
        Paint()
          ..color = c.accent.withValues(
            alpha: surfaces.contains(h) ? 0.14 : 0.16,
          ),
      );
    }
    // Where the surfaces meet.
    final line2 = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1
      ..color = c.enamelEdge.withValues(alpha: 0.45);
    canvas.save();
    canvas.clipPath(geo.ringPath);
    for (final (a, z) in geo.dividers) {
      canvas.drawLine(a, z, line2);
    }
    canvas.restore();
    canvas.drawPath(geo.inner, line2);
    canvas.drawPath(
      o,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1
        ..color = c.enamelEdge.withValues(alpha: 0.65),
    );
  }

  /// Points along a smooth curve through [p] (Catmull-Rom).
  static List<Offset> _spline(List<Offset> p) {
    final out = <Offset>[];
    for (var i = 0; i < p.length - 1; i++) {
      final p0 = p[math.max(0, i - 1)];
      final p1 = p[i];
      final p2 = p[i + 1];
      final p3 = p[math.min(p.length - 1, i + 2)];
      for (var j = 0; j < 8; j++) {
        final t = j / 8;
        final t2 = t * t, t3 = t2 * t;
        out.add(
          (p1 * 2 +
                  (p2 - p0) * t +
                  (p0 * 2 - p1 * 5 + p2 * 4 - p3) * t2 +
                  (-p0 + p1 * 3 - p2 * 3 + p3) * t3) *
              0.5,
        );
      }
    }
    out.add(p.last);
    return out;
  }

  // The draft and the perio readings are rebuilt on every change, and
  // one tooth is cheap to paint.
  @override
  bool shouldRepaint(_ArtPainter old) =>
      old.geo != geo ||
      old.visual.state != visual.state ||
      old.visual.condition != visual.condition ||
      old.visual.treatment != visual.treatment ||
      !listEquals(old.visual.planned, visual.planned) ||
      !setEquals(old.surfaces, surfaces) ||
      old.hover != hover ||
      old.tone != tone ||
      !_samePerio(old.perio, perio) ||
      old.colors != colors;

  static bool _samePerio(PerioTooth? a, PerioTooth? b) =>
      identical(a, b) ||
      (a != null &&
          b != null &&
          listEquals(a.pd, b.pd) &&
          listEquals(a.rec, b.rec) &&
          listEquals(a.bop, b.bop) &&
          listEquals(a.sup, b.sup) &&
          a.furcation == b.furcation &&
          a.mobility == b.mobility);
}
