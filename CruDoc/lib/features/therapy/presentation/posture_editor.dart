import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:doctor_management_app/features/therapy/data/posture/posture_detector.dart';
import 'package:doctor_management_app/features/therapy/domain/posture_models.dart';
import 'package:doctor_management_app/features/therapy/presentation/widgets/physio_form.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

/// How the editor was left.
sealed class PostureResult {
  const PostureResult();
}

class PostureSaved extends PostureResult {
  const PostureSaved(this.reading);
  final PostureReading reading;
}

class PostureRetake extends PostureResult {
  const PostureRetake();
}

/// The photo with the points found on it. Any point can be dragged; the
/// angles follow. A point drawn hollow is only a guess, and nothing is
/// measured from it until it has been put in place.
class PostureEditor extends StatefulWidget {
  const PostureEditor({
    super.key,
    required this.path,
    required this.view,
    required this.detector,
    this.saved,
  });

  final String path;
  final PostureView view;
  final PostureReading? saved;

  /// Null where there is none. The caller closes it.
  final PostureDetector? detector;

  @override
  State<PostureEditor> createState() => _PostureEditorState();
}

class _PostureEditorState extends State<PostureEditor> {
  PostureReading? _reading;
  String? _message;
  bool _failed = false;
  PosturePart? _held;

  /// From the finger to the point it took hold of, so it does not jump.
  Offset _grip = Offset.zero;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  /// The photo's size the way it is shown, so a turned phone photo has its
  /// width and height the right way round. Uses the very picture that
  /// [Image.file] shows, so a large photo is opened once.
  static Future<Size> _sizeOf(String path) {
    final size = Completer<Size>();
    final photo = FileImage(File(path)).resolve(ImageConfiguration.empty);
    late final ImageStreamListener listener;
    void done() => photo.removeListener(listener);
    listener = ImageStreamListener(
      (info, _) {
        if (!size.isCompleted) {
          size.complete(
            Size(info.image.width.toDouble(), info.image.height.toDouble()),
          );
        }
        info.dispose();
        done();
      },
      onError: (e, _) {
        if (!size.isCompleted) size.completeError(e);
        done();
      },
    );
    photo.addListener(listener);
    return size.future;
  }

  Future<void> _load() async {
    if (widget.saved != null) {
      _reading = widget.saved;
      return;
    }
    final detector = widget.detector;
    final size = _sizeOf(widget.path);
    // Both at once: a phone's photo takes a while to open.
    final looking = detector?.read(widget.path, widget.view, size);
    final double width, height;
    try {
      Size(:width, :height) = await size;
    } catch (e) {
      debugPrint('posture photo unreadable: $e');
      if (mounted) setState(() => _failed = true);
      return;
    }
    PostureReading? found;
    try {
      found = await looking;
    } catch (e) {
      debugPrint('posture detection failed: $e');
    }
    if (!mounted) return;
    setState(() {
      _reading = found ?? PostureReading.blank(widget.view, width, height);
      _message = found != null
          ? 'Check that each point is in its place, then save.'
          : detector == null
          ? 'Drag each point to its place on the body.'
          : 'No one was found on this photo. Drag the points into place, or '
                'take it again.';
    });
  }

  void _grab(Offset at, Size size) {
    final r = _reading;
    if (r == null) return;
    PosturePart? best;
    var near = 36.0;
    for (final part in r.view.parts) {
      final p = r.points[part];
      if (p == null) continue;
      final d = (Offset(p.x * size.width, p.y * size.height) - at).distance;
      if (d < near) {
        near = d;
        best = part;
      }
    }
    if (best == null) return;
    final p = r.points[best]!;
    HapticFeedback.selectionClick();
    setState(() {
      _held = best;
      _grip = Offset(p.x * size.width, p.y * size.height) - at;
    });
  }

  void _drag(Offset at, Size size) {
    final r = _reading, part = _held;
    if (r == null || part == null) return;
    final to = at + _grip;
    setState(() {
      _reading = r.copyWith(
        points: {
          ...r.points,
          part: r.points[part]!.moved(to.dx / size.width, to.dy / size.height),
        },
      );
    });
  }

  void _drop() {
    if (_held != null) setState(() => _held = null);
  }

  /// A tap says the point is right where it is.
  void _confirm(Offset at, Size size) {
    _grab(at, size);
    _drag(at, size);
    _drop();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    final r = _reading;
    final measures = r == null ? const <PostureMeasure>[] : postureMeasures(r);

    final photo = _failed
        ? Center(
            child: Text(
              "This photo couldn't be opened.",
              style: CruType.body.tint(c.label2),
            ),
          )
        : r == null
        ? Stack(
            fit: StackFit.expand,
            children: [
              Image.file(
                File(widget.path),
                fit: BoxFit.contain,
                errorBuilder: (_, _, _) => const SizedBox(),
              ),
              Center(
                child: DecoratedBox(
                  decoration: ShapeDecoration(
                    color: c.surface,
                    shape: const StadiumBorder(),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: CruSpace.s16,
                      vertical: CruSpace.s8,
                    ),
                    child: Text(
                      'Finding the points…',
                      style: CruType.body.tint(c.label),
                    ),
                  ),
                ),
              ),
            ],
          )
        : _photo(r);

    final panel = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: ListView(
            padding: const EdgeInsets.all(CruSpace.s16),
            children: [
              if (r != null) ..._panel(c, r, measures),
            ],
          ),
        ),
        SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(
              CruSpace.s16,
              CruSpace.s8,
              CruSpace.s16,
              CruSpace.s16,
            ),
            child: Row(
              children: [
                Expanded(
                  child: CruButton(
                    label: 'Retake',
                    kind: CruButtonKind.secondary,
                    large: true,
                    expand: true,
                    onPressed: () =>
                        Navigator.of(context).pop(const PostureRetake()),
                  ),
                ),
                const SizedBox(width: CruSpace.s12),
                Expanded(
                  child: CruButton(
                    label: 'Save',
                    large: true,
                    expand: true,
                    onPressed: r == null || measures.isEmpty
                        ? null
                        : () => Navigator.of(context).pop(PostureSaved(r)),
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );

    return Scaffold(
      backgroundColor: c.canvas,
      body: SafeArea(
        bottom: false,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(
                CruSpace.s16,
                CruSpace.s8,
                CruSpace.s16,
                CruSpace.s8,
              ),
              child: Row(
                children: [
                  PhysioRoundButton(
                    icon: CruIcons.chevronLeft,
                    label: 'Back',
                    size: CruSize.actionButton,
                    floating: true,
                    onTap: () => Navigator.of(context).maybePop(),
                  ),
                  const SizedBox(width: CruSpace.s12),
                  Expanded(
                    child: Semantics(
                      header: true,
                      child: Text(
                        widget.view.label,
                        style: CruType.title2.tint(c.label),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            Expanded(
              child: LayoutBuilder(
                builder: (context, box) => box.maxWidth >= 760
                    ? Row(
                        children: [
                          Expanded(flex: 3, child: photo),
                          Expanded(flex: 2, child: panel),
                        ],
                      )
                    : Column(
                        children: [
                          Expanded(flex: 3, child: photo),
                          Expanded(flex: 2, child: panel),
                        ],
                      ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  List<Widget> _panel(
    CruColors c,
    PostureReading r,
    List<PostureMeasure> measures,
  ) {
    final unsure = r.unsure;
    return [
      if (_message != null) ...[
        Text(_message!, style: CruType.body.tint(c.label)),
        const SizedBox(height: CruSpace.s12),
      ],
      if (unsure.isNotEmpty) ...[
        Text(
          'Still to place: ${[for (final p in unsure) p.label].join(', ')}',
          style: CruType.callout.tint(c.amberText),
        ),
        const SizedBox(height: CruSpace.s12),
      ],
      for (final (i, m) in measures.indexed) ...[
        if (i > 0) const CruSeparator(),
        Padding(
          padding: const EdgeInsets.symmetric(vertical: CruSpace.s10),
          child: MergeSemantics(
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(m.label, style: CruType.body.tint(c.label)),
                      Text(
                        m.noted ? '${m.text}, worth a look' : m.text,
                        style: CruType.callout.tint(
                          m.noted ? c.amberText : c.label2,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: CruSpace.s12),
                Text(m.value, style: CruType.headline.tabular.tint(c.label)),
              ],
            ),
          ),
        ),
      ],
      const SizedBox(height: CruSpace.s12),
      Row(
        children: [
          Expanded(
            child: Text('Camera tilt', style: CruType.body.tint(c.label)),
          ),
          Text(
            '${r.tilt.toStringAsFixed(1)}°',
            style: CruType.callout.tabular.tint(c.label2),
          ),
        ],
      ),
      Slider(
        value: r.tilt.clamp(-10.0, 10.0).toDouble(),
        min: -10,
        max: 10,
        divisions: 40,
        activeColor: c.accent,
        inactiveColor: c.track,
        semanticFormatterCallback: (v) => '${v.toStringAsFixed(1)} degrees',
        onChanged: (v) => setState(() => _reading = r.copyWith(tilt: v)),
      ),
      Text(
        'Move it until the dashed lines run along the floor and a door frame. '
        'A tilted phone makes level shoulders look uneven.',
        style: CruType.callout.tint(c.label2),
      ),
    ];
  }

  Widget _photo(PostureReading r) => LayoutBuilder(
    builder: (context, box) {
      final scale = math.min(
        box.maxWidth / r.width,
        box.maxHeight / r.height,
      );
      final size = Size(r.width * scale, r.height * scale);
      final held = _held == null ? null : r.points[_held!];
      final at = held == null
          ? null
          : Offset(held.x * size.width, held.y * size.height);
      const lens = 104.0;
      return Center(
        child: SizedBox.fromSize(
          size: size,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapUp: (d) => _confirm(d.localPosition, size),
            onPanDown: (d) => _grab(d.localPosition, size),
            onPanUpdate: (d) => _drag(d.localPosition, size),
            onPanEnd: (_) => _drop(),
            onPanCancel: _drop,
            child: Semantics(
              label:
                  '${widget.view.label} photo with ${r.points.length} points',
              child: Stack(
                clipBehavior: Clip.none,
                children: [
                  Positioned.fill(
                    child: Image.file(File(widget.path), fit: BoxFit.fill),
                  ),
                  Positioned.fill(
                    child: CustomPaint(
                      painter: _PosturePainter(
                        reading: r,
                        measures: postureMeasures(r),
                        held: _held,
                        colors: context.cru,
                        textScaler: MediaQuery.textScalerOf(
                          context,
                        ).clamp(maxScaleFactor: 1.3),
                      ),
                    ),
                  ),
                  // Under a finger the point cannot be seen, so it is shown
                  // larger in the corner away from it.
                  if (at != null)
                    Positioned(
                      left: at.dx > size.width / 2 ? CruSpace.s8 : null,
                      right: at.dx > size.width / 2 ? null : CruSpace.s8,
                      top: CruSpace.s8,
                      child: IgnorePointer(
                        child: RawMagnifier(
                          size: const Size.square(lens),
                          magnificationScale: 2,
                          focalPointOffset:
                              at -
                              Offset(
                                at.dx > size.width / 2
                                    ? CruSpace.s8 + lens / 2
                                    : size.width - CruSpace.s8 - lens / 2,
                                CruSpace.s8 + lens / 2,
                              ),
                          decoration: const MagnifierDecoration(
                            shape: CircleBorder(
                              side: BorderSide(
                                color: CruBrand.white,
                                width: 2,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      );
    },
  );
}

class _PosturePainter extends CustomPainter {
  _PosturePainter({
    required this.reading,
    required this.measures,
    required this.held,
    required this.colors,
    required this.textScaler,
  });

  final PostureReading reading;
  final List<PostureMeasure> measures;
  final PosturePart? held;
  final CruColors colors;
  final TextScaler textScaler;

  @override
  void paint(Canvas canvas, Size size) {
    final r = reading;
    Offset? at(PosturePart p) {
      final v = r.points[p];
      return v == null ? null : Offset(v.x * size.width, v.y * size.height);
    }

    bool sure(PosturePart p) => r.points[p]?.sure ?? false;

    // A dark edge under every line keeps it readable on any photo.
    void line(Offset a, Offset b, Color color, double width) {
      canvas.drawLine(
        a,
        b,
        Paint()
          ..color = CruBrand.ink900.withValues(alpha: 0.35 * color.a)
          ..strokeWidth = width + 1.5
          ..strokeCap = StrokeCap.round,
      );
      canvas.drawLine(
        a,
        b,
        Paint()
          ..color = color
          ..strokeWidth = width
          ..strokeCap = StrokeCap.round,
      );
    }

    void dashed(Offset a, Offset b) {
      final length = (b - a).distance;
      if (length == 0) return;
      final step = (b - a) / length;
      for (var d = 0.0; d < length; d += 8) {
        line(
          a + step * d,
          a + step * math.min(d + 4, length),
          CruBrand.white.withValues(alpha: 0.8),
          1,
        );
      }
    }

    // What is level and what is upright in the room, through the body.
    final turn = r.tilt * math.pi / 180;
    final level = Offset(math.cos(turn), math.sin(turn));
    final upright = Offset(math.sin(turn), -math.cos(turn));
    final middle = Offset(size.width / 2, size.height * 0.94);
    dashed(
      middle - level * (size.width / 2),
      middle + level * (size.width / 2),
    );
    final base = r.view.side
        ? at(PosturePart.ankle)
        : switch ((at(PosturePart.ankleL), at(PosturePart.ankleR))) {
            (final a?, final b?) => (a + b) / 2,
            _ => null,
          };
    if (base != null) dashed(base, base + upright * (size.height * 0.85));

    for (final (a, b) in r.view.bones) {
      final p = at(a), q = at(b);
      if (p == null || q == null) continue;
      final known = sure(a) && sure(b);
      line(
        p,
        q,
        CruBrand.white.withValues(alpha: known ? 0.9 : 0.35),
        known ? 2 : 1.5,
      );
    }

    // An angle is drawn on the body when it stands out, or while one of its
    // points is being moved. The rest stay in the list, so the photo is not
    // covered.
    final badges = <(PostureMeasure, Offset, double)>[];
    for (final m in measures) {
      if (!m.noted && !(held != null && m.parts.contains(held))) continue;
      final on = [for (final p in m.parts) ?at(p)];
      if (on.length != m.parts.length) continue;
      final color = m.noted ? colors.amber : CruBrand.white;
      final ahead = r.facing.toDouble();
      switch (m.kind) {
        case PostureMeasureKind.headTilt ||
            PostureMeasureKind.shoulders ||
            PostureMeasureKind.pelvis:
          final (a, b) = on.first.dx <= on.last.dx
              ? (on.first, on.last)
              : (on.last, on.first);
          final end = a + level * ((b - a).distance + 12);
          dashed(a, end);
          line(a, b, color, 3);
          badges.add((m, Offset(math.max(b.dx, end.dx), b.dy), 1));
        case PostureMeasureKind.trunkSide:
          final top = (on[0] + on[1]) / 2, foot = (on[2] + on[3]) / 2;
          dashed(foot, foot + upright * (top - foot).distance);
          line(foot, top, color, 3);
          badges.add((m, (foot + top) / 2, 1));
        case PostureMeasureKind.trunkFore:
          dashed(on[0], on[0] + upright * (on[1] - on[0]).distance);
          line(on[0], on[1], color, 3);
          badges.add((m, (on[0] + on[1]) / 2, -ahead));
        case PostureMeasureKind.headForward:
          final reach = (on[1] - on[0]).distance * 1.2;
          final end = on[0] + level * (ahead * reach);
          dashed(on[0], end);
          line(on[0], on[1], color, 3);
          final from = (end - on[0]).direction;
          // The short way round from level up to the ear.
          final sweep =
              ((on[1] - on[0]).direction - from + 3 * math.pi) %
                  (2 * math.pi) -
              math.pi;
          canvas.drawArc(
            Rect.fromCircle(center: on[0], radius: reach * 0.55),
            from,
            sweep,
            false,
            Paint()
              ..style = PaintingStyle.stroke
              ..strokeWidth = 2
              ..color = color,
          );
          badges.add((m, end, ahead));
        case PostureMeasureKind.kneeFront || PostureMeasureKind.kneeSide:
          dashed(on[0], on[2]);
          line(on[0], on[1], color, 3);
          line(on[1], on[2], color, 3);
          badges.add((
            m,
            on[1],
            r.view.side ? ahead : (on[1].dx < size.width / 2 ? -1 : 1),
          ));
      }
    }

    for (final part in r.view.parts) {
      final p = at(part);
      if (p == null) continue;
      final radius = part == held ? 8.0 : 5.0;
      canvas.drawCircle(
        p,
        radius + 1.5,
        Paint()..color = CruBrand.ink900.withValues(alpha: 0.4),
      );
      if (sure(part)) {
        canvas.drawCircle(p, radius, Paint()..color = CruBrand.white);
        canvas.drawCircle(p, radius - 2, Paint()..color = colors.accent);
      } else {
        canvas.drawCircle(
          p,
          radius,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 2.5
            ..color = colors.amber,
        );
      }
    }

    for (final (m, beside, way) in badges) {
      _badge(canvas, size, m, beside, way);
    }
  }

  /// The angle in a small pill, to the right of [beside] when [way] is 1 and
  /// to its left when -1.
  void _badge(
    Canvas canvas,
    Size size,
    PostureMeasure m,
    Offset beside,
    double way,
  ) {
    final text = TextPainter(
      text: TextSpan(
        text: m.value,
        style: CruType.caption.w600.tabular.tint(
          m.noted ? CruBrand.ink900 : CruBrand.white,
        ),
      ),
      textDirection: TextDirection.ltr,
      textScaler: textScaler,
    )..layout();
    final w = text.width + CruSpace.s8 * 2, h = text.height + CruSpace.s4;
    final x = way > 0
        ? beside.dx + CruSpace.s10
        : beside.dx - CruSpace.s10 - w;
    final box = Rect.fromLTWH(
      x.clamp(0.0, math.max(0.0, size.width - w)).toDouble(),
      (beside.dy - h / 2)
          .clamp(0.0, math.max(0.0, size.height - h))
          .toDouble(),
      w,
      h,
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(box, Radius.circular(h / 2)),
      Paint()
        ..color = m.noted
            ? colors.amber
            : CruBrand.ink900.withValues(alpha: 0.8),
    );
    text.paint(
      canvas,
      box.topLeft + const Offset(CruSpace.s8, CruSpace.s4 / 2),
    );
    text.dispose();
  }

  @override
  bool shouldRepaint(_PosturePainter old) =>
      old.reading != reading ||
      old.held != held ||
      old.colors != colors ||
      old.textScaler != textScaler;
}
