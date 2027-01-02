import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:doctor_management_app/features/dental/domain/tooth_numbering.dart';
import 'package:doctor_management_app/features/radiology/data/tooth_marks.dart';
import 'package:doctor_management_app/features/radiology/data/radiology_models.dart';
import 'package:doctor_management_app/features/radiology/data/radiology_providers.dart';
import 'package:doctor_management_app/features/radiology/presentation/radiology_ui.dart';
import 'package:doctor_management_app/features/radiology/viewer/aim_pointer.dart';
import 'package:doctor_management_app/features/radiology/viewer/annotation_painter.dart';
import 'package:doctor_management_app/features/radiology/viewer/mark_motion.dart';
import 'package:doctor_management_app/features/radiology/viewer/viewer_icons.dart';
import 'package:doctor_management_app/features/radiology/viewer/viewer_pane.dart';
import 'package:doctor_management_app/features/radiology/viewer/viewer_prefs.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';
import 'package:doctor_management_app/features/voice/presentation/voice_hold.dart';

/// What the viewer screen does for its viewports: selection, saving
/// annotations, linking panes and loading dropped images.
abstract interface class RadViewportHost {
  RadViewerPrefs get prefs;
  RadRoiCache get roi;

  /// Makes [pane] the active one and takes keyboard focus.
  void activatePane(RadPane pane);
  void select(String? id);

  /// A finished drawing: saves it (after asking for a note, tooth or
  /// calibration length where the tool needs one).
  Future<void> commitDraft(RadPane pane, RadAnnotation draft, RadTool tool);

  /// Moving an annotation: [beginEdit] once, [updateAnnotation] on every
  /// move, [endEdit] when the pointer lifts (one undo step).
  void beginEdit();
  void updateAnnotation(RadPane pane, RadAnnotation a);
  void endEdit();

  /// The doctor zoomed or panned [pane] (linked panes follow).
  void viewChanged(RadPane pane);
  void dropImage(RadPane pane, RadImageDrag drag);

  /// Wheel scrolling: next / previous slice or frame, else image.
  void step(RadPane pane, int delta);

  /// Shows slice (of a stack) or frame (of a multi-frame file) [index].
  void setFrame(RadPane pane, int index);

  /// Locked: a one-finger swipe pages between slices and touches don't
  /// draw or edit. Unlocked: one finger uses the tool.
  bool get sliceLock;

  /// Upgrades [imageId] to full quality.
  void upgradeToFull(String imageId);
}

enum _Drag {
  none,
  pan,
  zoom,
  window,
  draw,
  angleArm,
  freehand,
  edit,
  pinch,
  slice,

  /// Cursor offset with a tool that puts down single points: letting go of
  /// Register places the point where the ring is.
  place,
}

/// Horizontal finger travel that turns one slice.
const _sliceSwipeStep = 24.0;

/// One dark image pane: the image through its window, annotations,
/// corner read-outs, the loupe and the frame slider. Left-drag uses the
/// active tool; right and middle drags follow the mouse preferences;
/// the wheel zooms at the cursor; double-click fits. On a touch screen one
/// finger uses the tool and two fingers pinch to zoom and drag to move,
/// whatever the tool.
class RadViewport extends StatefulWidget {
  const RadViewport({
    super.key,
    required this.pane,
    required this.host,
    required this.tool,
    required this.annotations,
    required this.selectedId,
    required this.mmPerPx,
    required this.canAnnotate,
    required this.active,
    required this.showActive,
    required this.loupe,
    this.aims = false,
    required this.title,
    this.marks = const [],
    this.selectedMark,
    this.showMarks = true,
    this.reading = false,
    this.numbering = ToothNumbering.fdi,
  });

  final RadPane pane;
  final RadViewportHost host;
  final RadTool tool;
  final List<RadAnnotation> annotations;
  final String? selectedId;
  final double? mmPerPx;

  /// False for an earlier study shown for comparison (read only).
  final bool canAnnotate;
  final bool active;

  /// Outline the active pane (only when there are several).
  final bool showActive;
  final bool loupe;

  /// Cursor offset: a dot and the ring above it are on the image, and
  /// Register draws at the ring.
  final bool aims;

  /// Top-left caption ("OPG · 1 of 3", "Earlier · 12 Mar 2025").
  final String title;
  final List<RadToothMark> marks;

  /// The mark picked in the side panel: drawn thicker, with its name.
  final String? selectedMark;
  final bool showMarks;

  /// The AI is reading the image in this pane.
  final bool reading;

  /// How the clinic numbers teeth, for the name on a box.
  final ToothNumbering numbering;

  @override
  State<RadViewport> createState() => _RadViewportState();
}

class _RadViewportState extends State<RadViewport>
    with TickerProviderStateMixin
    implements RadPen {
  // Loading: a newly opened image fades in from blurred to sharp over what
  // was there, and a soft light drifts over its frame until pixels arrive.
  static const _thumbIn = Duration(milliseconds: 250);
  static const _imageIn = Duration(milliseconds: 600);

  late final AnimationController _reveal =
      AnimationController(vsync: this, duration: _imageIn, value: 1)
        ..addStatusListener((s) {
          if (s == AnimationStatus.completed) widget.pane.endReveal();
        });
  late final AnimationController _sweep = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1600),
  );
  int _seenReveal = 0;

  late final RadMarkMotion _motion = RadMarkMotion(this);

  /// The cursor offset's sight and finger pad.
  late final RadAimMotion _aimMotion;

  /// Moving the view so the picked box is in the pane.
  late final AnimationController _glide;
  String _glideImage = '';
  Offset _panFrom = Offset.zero, _panTo = Offset.zero, _panSet = Offset.zero;
  double _scaleFrom = 1, _scaleTo = 1, _scaleSet = 1;
  late (int, bool, bool) _turned;

  (int, bool, bool) get _turn =>
      (widget.pane.quarterTurns, widget.pane.flipH, widget.pane.flipV);

  /// The image the marks are on: another one goes straight to rest.
  (String, String) get _scene => (widget.pane.studyId, widget.pane.imageId);

  @override
  void initState() {
    super.initState();
    _glide = AnimationController(vsync: this, duration: CruMotion.standard)
      ..addListener(_onGlide);
    _aimMotion = RadAimMotion(this);
    _turned = _turn;
    widget.pane.addListener(_onPane);
    widget.pane.pen = this;
    _seenReveal = widget.pane.revealGen;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _onPane();
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncMarks();
  }

  void _syncMarks() {
    _motion.update(
      [
        for (final m in widget.marks)
          if (m.finding.box != null && m.source != RadMarkSource.measured) m,
      ],
      scene: _scene,
      picked: widget.selectedMark,
      show: widget.showMarks,
      reading: widget.reading,
      still: CruMotion.of(context) == Duration.zero,
      order: radScreenOrder(widget.pane),
    );
  }

  /// [m]'s box as it lies in the pane now.
  Rect? _screenBox(RadToothMark m) {
    final b = m.finding.box, px = widget.pane.px;
    if (b == null || px == null) return null;
    return Rect.fromPoints(
      widget.pane.toScreen(b.left * px.width, b.top * px.height),
      widget.pane.toScreen(b.right * px.width, b.bottom * px.height),
    );
  }

  /// Brings the picked box into the pane when part of it is outside: centred,
  /// at the same zoom unless it cannot fit.
  void _showPicked() {
    final m = widget.marks
        .where((m) => m.id == widget.selectedMark)
        .firstOrNull;
    final box = m == null || !widget.showMarks ? null : _screenBox(m);
    final view = pane.viewport;
    if (box == null || view.isEmpty) return;
    if (box.left >= 0 &&
        box.top >= 0 &&
        box.right <= view.width &&
        box.bottom <= view.height) {
      return;
    }
    final room = (Offset.zero & view).deflate(CruSpace.s32);
    final k = math.min(
      1.0,
      math.min(room.width / box.width, room.height / box.height),
    );
    _glideImage = pane.imageId;
    _panFrom = _panSet = pane.pan;
    _scaleFrom = _scaleSet = pane.scale;
    _panTo = -(box.center - view.center(Offset.zero) - pane.pan) * k;
    _scaleTo = pane.scale * k;
    if (CruMotion.of(context) == Duration.zero) {
      // The pane can't be told while building.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _moveView(1);
      });
    } else {
      _glide.forward(from: 0);
    }
  }

  void _onGlide() {
    // The dentist took the view over (drag, wheel, Fit, another image).
    if (pane.pan != _panSet ||
        pane.scale != _scaleSet ||
        pane.imageId != _glideImage) {
      _glide.stop();
      return;
    }
    _moveView(CruMotion.curve.transform(_glide.value));
  }

  void _moveView(double t) {
    pane.pan = _panSet = Offset.lerp(_panFrom, _panTo, t)!;
    pane.scale = _scaleSet = ui.lerpDouble(_scaleFrom, _scaleTo, t)!;
    pane.touch();
    widget.host.viewChanged(pane);
  }

  @override
  void didUpdateWidget(RadViewport old) {
    super.didUpdateWidget(old);
    if (!identical(old.pane, widget.pane)) {
      old.pane.removeListener(_onPane);
      widget.pane.addListener(_onPane);
      if (old.pane.pen == this) old.pane.pen = null;
      widget.pane.pen = this;
      _seenReveal = widget.pane.revealGen;
      _reveal.value = 1;
    }
    final picked =
        widget.selectedMark != null &&
        widget.selectedMark != old.selectedMark &&
        widget.active &&
        _motion.scene == _scene;
    _syncMarks();
    if (picked) _showPicked();
    // Register listens to the pane, which can't be told while building.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      // Only here are the shapes sure to be the latest ones.
      if (_carrying && !_stillCarried) {
        _endEdit();
        pane.touch();
      }
      _syncPad();
    });
  }

  /// With the cursor offset on, the finger dot and the ring above it stay on
  /// screen whatever the tool, so the next touch can be aimed.
  void _syncPad() {
    if (!widget.aims || !widget.active || _mouse) return _hidePad();
    if (!_offsetMode) _dropPen();
    final v = pane.viewport;
    if (v.isEmpty || !pane.hasImage) return;
    if (_drag != _Drag.none && !_carrying) return;
    final gap = widget.host.prefs.cursorOffsetDistance;
    // The slider moves the dot; the ring stays on what it is pointing at.
    final moved = _touchPos == null ? 0.0 : gap - _padGap;
    _padGap = gap;
    final dot = _clampPad(
      (_touchPos ?? Offset(v.width / 2, (v.height + gap) / 2)) +
          Offset(0, moved),
    );
    final ring = _ring(dot);
    if (dot == _touchPos && ring == pane.cursor) return;
    _touchPos = dot;
    pane.cursor = ring;
    pane.touch();
  }

  void _dropPen() {
    if (_pen == null) return;
    _pen = null;
    _dropStroke();
    _drag = _Drag.none;
  }

  void _hidePad() {
    _dropPen();
    if (_carrying) _endEdit();
    if (_touchPos == null) return;
    _touchPos = null;
    pane.cursor = null;
    pane.touch();
  }

  Offset _clampPad(Offset t) {
    final v = pane.viewport;
    return Offset(t.dx.clamp(0.0, v.width), t.dy.clamp(0.0, v.height));
  }

  /// Where the tool works when the finger dot is at [dot].
  Offset _ring(Offset dot) =>
      _clampPad(dot - Offset(0, widget.host.prefs.cursorOffsetDistance));

  /// Where [e] acts: at the ring for an aiming touch, which carries the
  /// finger dot along, else right where it is.
  Offset _at(PointerEvent e) {
    _mouse = e.kind != PointerDeviceKind.touch;
    if (_mouse || !widget.aims) {
      _touchPos = null;
      _aiming = false;
      if (_carrying) _endEdit();
    }
    if (!_aiming) return e.localPosition;
    _padGap = widget.host.prefs.cursorOffsetDistance;
    _touchPos = e.localPosition + _grab;
    return _ring(_touchPos!);
  }

  @override
  void dispose() {
    widget.pane.removeListener(_onPane);
    if (widget.pane.pen == this) widget.pane.pen = null;
    _reveal.dispose();
    _sweep.dispose();
    _glide.dispose();
    _motion.dispose();
    _aimMotion.dispose();
    super.dispose();
  }

  void _onPane() {
    if (!mounted) return;
    final p = widget.pane;
    // The image has just come in: the ring comes with it.
    if (widget.aims && _touchPos == null && !_mouse && p.hasImage) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _syncPad();
      });
    }
    final reduced = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    _aimMotion.update(
      shown: _touchPos != null,
      lock: _carrying || onPoint,
      touch: _aiming && _touches.isNotEmpty,
      hold: held,
      still: reduced,
    );
    if (_turn != _turned) {
      _turned = _turn;
      _motion.rest();
    }
    if (p.revealGen != _seenReveal) {
      _seenReveal = p.revealGen;
      if (reduced) {
        _reveal.value = 1;
        p.endReveal();
      } else {
        // The blurred thumbnail comes in quickly; the image itself slowly.
        _reveal.duration = p.image == null ? _thumbIn : _imageIn;
        _reveal.forward(from: 0);
      }
    }
    final waiting =
        p.loading && p.image == null && p.error == null && p.imageId.isNotEmpty;
    if (waiting && !reduced) {
      if (!_sweep.isAnimating) _sweep.repeat();
    } else if (_sweep.isAnimating) {
      _sweep.stop();
    }
  }

  _Drag _drag = _Drag.none;
  Offset _downPos = Offset.zero;
  Offset _lastPos = Offset.zero;
  bool _moved = false;
  Duration? _lastClick;
  Offset _lastClickPos = Offset.zero;
  double _panZoomScale = 1;
  double _wheelAcc = 0;

  // Swipe paging (slice lock): finger travel not yet turned into a slice.
  double _sliceAccum = 0;

  // Touch: fingers on the screen, and the pinch they make.
  final Map<int, Offset> _touches = {};
  Offset _pinchFocal = Offset.zero;
  double _pinchDist = 0;

  /// The draft before the first finger touched, so a pinch can take back
  /// what that finger started drawing.
  RadAnnotation? _draftBeforeTouch;

  /// After a pinch the finger still down does nothing until it lifts, so
  /// lifting one finger first doesn't start a drawing.
  bool _ignoreUntilUp = false;

  // Editing an existing annotation.
  RadAnnotation? _editOrig;
  int _editHandle = -1;
  Offset _editStart = Offset.zero;

  /// The edit has changed something, so there is a step to undo.
  bool _editBegun = false;

  /// Register picked a point up with a tap: it moves with the ring until the
  /// next tap puts it down.
  bool _carrying = false;
  RadTool? _carryTool;

  /// The picked-up shape as it was last put on the image.
  RadAnnotation? _carried;

  /// A finger anywhere only aims the ring above it; Register, pressed with
  /// the other hand, is what touches the image there. With a tool that looks
  /// around (moving, zooming, picking a mark) only the dot itself aims, and
  /// a finger elsewhere uses the tool.
  bool get _offsetMode =>
      widget.aims && widget.tool.draws && widget.canAnnotate;

  /// The finger on the screen carries the dot.
  bool _aiming = false;

  /// The finger dot, while there is one; it stays when the finger lifts.
  Offset? _touchPos;

  /// From the finger to the dot: a finger put down on the dot takes it from
  /// where it is, so a drawing starts exactly at the ring.
  Offset _grab = Offset.zero;
  static const _grabReach = 28.0;

  /// The pointer holding Register down, while one does.
  int? _pen;

  /// The gap the dot was last placed with.
  double _padGap = 0;

  /// The last pointer was a mouse, which needs no offset.
  bool _mouse = false;

  RadPane get pane => widget.pane;

  RadAnnotation? get _selected {
    final id = widget.selectedId;
    if (id == null) return null;
    for (final a in widget.annotations) {
      if (a.id == id) return a;
    }
    return null;
  }

  RadPoint _imagePoint(Offset s) {
    final i = pane.toImage(s);
    return RadPoint(i.dx, i.dy);
  }

  void _startDrag(RadDragAction a) {
    _drag = switch (a) {
      RadDragAction.pan => _Drag.pan,
      RadDragAction.zoom => _Drag.zoom,
      RadDragAction.window => _Drag.window,
    };
    setState(() {});
  }

  // ───────────────────────────── Pointer ─────────────────────────────

  void _down(PointerDownEvent e) {
    if (e.kind == PointerDeviceKind.touch) {
      _touches[e.pointer] = e.localPosition;
      if (_touches.length == 2) return _startPinch();
      if (_touches.length > 2 || _ignoreUntilUp) return;
      if (_pen == null) _draftBeforeTouch = pane.draft;
    }
    widget.host.activatePane(pane);
    final isTouch = e.kind == PointerDeviceKind.touch;
    final dot = _touchPos;
    final onDot = dot != null && (dot - e.localPosition).distance <= _grabReach;
    _aiming = isTouch && widget.aims && (_offsetMode || onDot);
    if (isTouch && widget.host.sliceLock && pane.sliceCount > 1 && !_aiming) {
      _drag = _Drag.slice;
      _sliceAccum = 0;
      _downPos = _lastPos = e.localPosition;
      _moved = false;
      return;
    }
    // Mid-stroke, or with a point in hand, the dot is taken from anywhere,
    // or what is at the ring would jump.
    _grab = dot != null && (_pen != null || _carrying || onDot)
        ? dot - e.localPosition
        : Offset.zero;
    final pos = _at(e);
    if (_aiming) {
      if (!_offsetMode) {
        _downPos = e.localPosition;
        _moved = false;
      }
      return _aim(pos);
    }
    if (_touchPos == null) pane.cursor = pos;
    if (!pane.hasImage) return;
    _downPos = _lastPos = pos;
    _moved = false;

    final prefs = widget.host.prefs;
    if (e.buttons & kSecondaryMouseButton != 0) return _startDrag(prefs.right);
    if (e.buttons & kMiddleMouseButton != 0) return _startDrag(prefs.middle);
    if (e.buttons & kPrimaryMouseButton == 0) return;
    _press(pos, e.timeStamp);
  }

  /// The tool goes down at [pos].
  void _press(Offset pos, Duration time) {
    final pen = _pen != null;
    _downPos = _lastPos = pos;
    _moved = false;
    final isDouble =
        _lastClick != null &&
        time - _lastClick! < const Duration(milliseconds: 350) &&
        (pos - _lastClickPos).distance < (pen ? _penSlop : 6);
    _lastClick = isDouble ? null : time;
    _lastClickPos = pos;

    final draft = pane.draft;
    if (isDouble) {
      if (draft != null &&
          (draft.kind == RadAnnoKind.polygon ||
              draft.kind == RadAnnoKind.polyline)) {
        _finishPath(draft);
        return;
      }
      if (draft == null && !pen) {
        pane.fit();
        widget.host.viewChanged(pane);
        return;
      }
    }

    if (HardwareKeyboard.instance.logicalKeysPressed.contains(
      LogicalKeyboardKey.space,
    )) {
      return _startDrag(RadDragAction.pan);
    }

    if (pen && _carrying) {
      // Lifting Register puts the point down.
      if (!isDouble) return;
      // Twice on a point: it stays, and something new starts there.
      final at = _editOrig!.points[_editHandle];
      if (_editBegun) widget.host.updateAnnotation(pane, _editOrig!);
      _endEdit();
      widget.host.select(null);
      pos = _ringTo(at);
    } else if (pen && draft == null && !isDouble) {
      final hit = _pointAt(pos);
      if (hit != null) {
        final (a, i) = hit;
        widget.host.select(a.id);
        _beginEdit(a, i, _ringTo(a.points[i]));
        return;
      }
    }

    // The selected annotation's handles can be dragged with any tool.
    final sel = _selected;
    if (!pen && widget.canAnnotate && sel != null && draft == null) {
      final h = radHitHandle(sel, pos, pane.pointToScreen);
      if (h != null) return _beginEdit(sel, h, pos);
    }

    switch (widget.tool) {
      case RadTool.select:
        final hit = widget.canAnnotate
            ? radHitAnnotation(widget.annotations, pos, pane.pointToScreen)
            : null;
        if (hit != null) {
          widget.host.select(hit.id);
          _beginEdit(hit, -1, pos);
        } else {
          widget.host.select(null);
          _startDrag(RadDragAction.pan);
        }
      case RadTool.pan:
        _startDrag(RadDragAction.pan);
      case RadTool.zoom:
        _startDrag(RadDragAction.zoom);
      case RadTool.window:
        _startDrag(RadDragAction.window);
      default:
        if (!widget.canAnnotate) return _startDrag(RadDragAction.pan);
        if (pen && _placesPoint) {
          _drag = _Drag.place;
          if (draft != null) pane.draftHover = pos;
          return;
        }
        _drawDown(pos);
    }
  }

  // ───────────────────────────── Register ─────────────────────────────

  /// How far the aiming finger may drift while Register is tapped.
  static const _penSlop = 10.0;

  /// How near the ring has to be to a point to pick it up: the point is
  /// inside the ring, or just touching it.
  static const _pointReach = 14.0;

  /// How far the ring moves before a picked-up point comes along, so a
  /// resting finger doesn't nudge it.
  static const _carrySlop = 3.0;

  @override
  bool get held => _pen != null;

  @override
  bool get carrying => _carrying;

  @override
  bool get onPoint {
    final ring = pane.cursor;
    return _offsetMode &&
        !_carrying &&
        _touchPos != null &&
        ring != null &&
        _drag == _Drag.none &&
        pane.draft == null &&
        _pointAt(ring) != null;
  }

  /// The point of a drawn shape nearest [s], if the ring reaches it.
  (RadAnnotation, int)? _pointAt(Offset s) {
    (RadAnnotation, int)? best;
    var reach = _pointReach;
    for (final a in widget.annotations) {
      if (a.kind == RadAnnoKind.freehand) continue;
      for (var i = 0; i < a.points.length; i++) {
        final d = (pane.pointToScreen(a.points[i]) - s).distance;
        if (d > reach) continue;
        best = (a, i);
        reach = d;
      }
    }
    return best;
  }

  /// Puts the ring exactly on [p], the dot with it; where that is on screen.
  Offset _ringTo(RadPoint p) {
    final at = pane.pointToScreen(p);
    final shift = at - (pane.cursor ?? at);
    _touchPos = _touchPos! + shift;
    _grab += shift;
    _downPos = _lastPos = _lastClickPos = at;
    pane.cursor = at;
    return at;
  }

  /// The shape in hand is still there as it was left: not undone, deleted
  /// or changed elsewhere, and the tool is the same.
  bool get _stillCarried {
    final c = _carried;
    if (c == null || !_offsetMode || widget.tool != _carryTool) return false;
    final now = widget.annotations.where((a) => a.id == c.id).firstOrNull;
    if (now == null || now.points.length != c.points.length) return false;
    for (var i = 0; i < c.points.length; i++) {
      if (now.points[i].x != c.points[i].x ||
          now.points[i].y != c.points[i].y) {
        return false;
      }
    }
    return true;
  }

  /// Register goes down: the tool touches the image at the ring.
  @override
  void down(int pointer, Duration time) {
    final ring = pane.cursor;
    if (_pen != null ||
        !_offsetMode ||
        _touchPos == null ||
        ring == null ||
        (_drag != _Drag.none && !_carrying) ||
        !pane.hasImage) {
      return;
    }
    HapticFeedback.selectionClick();
    _pen = pointer;
    _draftBeforeTouch = pane.draft;
    _press(ring, time);
    pane.touch();
  }

  @override
  void up(int pointer) {
    if (_pen != pointer) return;
    _finish(pane.cursor ?? _lastPos);
    _pen = null;
    _draftBeforeTouch = pane.draft;
    _syncPad();
    pane.touch();
  }

  @override
  void cancel(int pointer) {
    if (_pen != pointer) return;
    _pen = null;
    _dropStroke();
    _drag = _Drag.none;
    pane.touch();
  }

  /// The finger moved the ring to [pos]. Nothing is touched there unless
  /// Register is held; a shape already begun stretches to it.
  void _aim(Offset pos) {
    if (_pen != null || _carrying) return _stroke(pos);
    pane.cursor = pos;
    _stretch(pos);
    pane.touch();
  }

  void _stretch(Offset pos) {
    final d = pane.draft;
    if (d == null) return;
    switch (d.kind) {
      case RadAnnoKind.length ||
          RadAnnoKind.rect ||
          RadAnnoKind.ellipse ||
          RadAnnoKind.arrow:
        pane.draft = d.copyWith(points: [d.points.first, _imagePoint(pos)]);
      default:
        pane.draftHover = pos;
    }
  }

  /// The next press puts down one point, rather than dragging a shape out.
  bool get _placesPoint => switch (widget.tool.kind) {
    RadAnnoKind.text ||
    RadAnnoKind.toothLabel ||
    RadAnnoKind.polygon ||
    RadAnnoKind.polyline => true,
    RadAnnoKind.freehand || null => false,
    _ => pane.draft != null,
  };

  void _beginEdit(RadAnnotation a, int handle, Offset pos) {
    _editOrig = _carried = a;
    _editBegun = false;
    _editHandle = handle;
    _editStart = pane.toImage(pos);
    _drag = _Drag.edit;
  }

  void _endEdit() {
    final begun = _editBegun;
    _editOrig = _carried = null;
    _editBegun = _carrying = false;
    if (_drag == _Drag.edit) _drag = _Drag.none;
    if (begun) widget.host.endEdit();
  }

  /// Moves the shape being edited, or its one point, to [pos].
  void _editTo(Offset pos) {
    final orig = _editOrig;
    if (orig == null) return;
    if (!_editBegun) {
      _editBegun = true;
      widget.host.beginEdit();
    }
    final now = pane.toImage(pos);
    final RadAnnotation next;
    if (_editHandle >= 0) {
      next = orig.copyWith(
        points: [
          for (var i = 0; i < orig.points.length; i++)
            i == _editHandle ? RadPoint(now.dx, now.dy) : orig.points[i],
        ],
      );
    } else {
      final dd = now - _editStart;
      next = orig.copyWith(
        points: [
          for (final p in orig.points) RadPoint(p.x + dd.dx, p.y + dd.dy),
        ],
      );
    }
    _carried = next;
    widget.host.updateAnnotation(pane, next);
  }

  void _drawDown(Offset pos) {
    final kind = widget.tool.kind!;
    final pt = _imagePoint(pos);
    final d = pane.draft;
    RadAnnotation fresh(List<RadPoint> pts) =>
        RadAnnotation(id: radId('ann_'), kind: kind, points: pts);

    switch (kind) {
      case RadAnnoKind.length:
      case RadAnnoKind.rect:
      case RadAnnoKind.ellipse:
      case RadAnnoKind.arrow:
        if (_pen != null && d != null) {
          // The second tap of Register ends it; on the same spot, drops it.
          pane.draft = null;
          if ((pane.pointToScreen(d.points.first) - pos).distance >= 3) {
            widget.host.commitDraft(
              pane,
              d.copyWith(points: [d.points.first, pt]),
              widget.tool,
            );
          }
        } else {
          pane.draft = fresh([pt, pt]);
          _drag = _Drag.draw;
        }
      case RadAnnoKind.angle:
      case RadAnnoKind.boneLevel:
        if (d == null) {
          pane.draft = fresh([pt, pt]);
          _drag = _Drag.angleArm;
        } else if ((pane.pointToScreen(d.points.last) - pos).distance >= 3) {
          final next = d.copyWith(points: [...d.points, pt]);
          if (next.points.length >= 3) {
            pane.draft = null;
            pane.draftHover = null;
            widget.host.commitDraft(pane, next, widget.tool);
          } else {
            pane.draft = next;
          }
        }
      case RadAnnoKind.polygon:
      case RadAnnoKind.polyline:
        if (d == null) {
          pane.draft = fresh([pt]);
        } else if (kind == RadAnnoKind.polygon &&
            d.points.length >= 3 &&
            (pane.pointToScreen(d.points.first) - pos).distance < 10) {
          _finishPath(d);
          return;
        } else if ((pane.pointToScreen(d.points.last) - pos).distance >= 3) {
          pane.draft = d.copyWith(points: [...d.points, pt]);
        }
      case RadAnnoKind.freehand:
        pane.draft = fresh([pt]);
        _drag = _Drag.freehand;
      case RadAnnoKind.text:
      case RadAnnoKind.toothLabel:
        widget.host.commitDraft(pane, fresh([pt]), widget.tool);
    }
    pane.touch();
  }

  void _finishPath(RadAnnotation d) {
    final min = d.kind == RadAnnoKind.polygon ? 3 : 2;
    pane.draft = null;
    pane.draftHover = null;
    pane.touch();
    if (d.points.length >= min) widget.host.commitDraft(pane, d, widget.tool);
  }

  void _move(PointerMoveEvent e) {
    if (e.kind == PointerDeviceKind.touch) {
      if (_touches.containsKey(e.pointer)) {
        _touches[e.pointer] = e.localPosition;
      }
      if (_drag == _Drag.pinch) return _pinchUpdate();
      if (_ignoreUntilUp) return;
    }
    if (_drag == _Drag.slice) {
      // Swipe right = next slice, left = previous. Never pans.
      _sliceAccum += e.localPosition.dx - _lastPos.dx;
      _lastPos = e.localPosition;
      if ((e.localPosition - _downPos).distance > 3) _moved = true;
      while (_sliceAccum.abs() >= _sliceSwipeStep) {
        widget.host.step(pane, _sliceAccum > 0 ? 1 : -1);
        _sliceAccum -= _sliceAccum.sign * _sliceSwipeStep;
      }
      return;
    }
    final pos = _at(e);
    if (_aiming) {
      if (!_offsetMode && (e.localPosition - _downPos).distance > 3) {
        _moved = true;
      }
      return _aim(pos);
    }
    _stroke(pos);
  }

  /// The tool moves to [pos], down or not.
  void _stroke(Offset pos) {
    final delta = pos - _lastPos;
    _lastPos = pos;
    // A finger that isn't aiming leaves the ring where it is.
    if (_aiming || _pen != null || _touchPos == null) pane.cursor = pos;
    if ((pos - _downPos).distance > (_pen != null ? _penSlop : 3)) {
      _moved = true;
    }
    final d = pane.draft;
    switch (_drag) {
      case _Drag.none:
        pane.touch();
      case _Drag.pinch:
      case _Drag.slice:
        // Handled above; a pinch or slice swipe never reaches the tools.
        break;
      case _Drag.place:
        if (d != null) pane.draftHover = pos;
        pane.touch();
      case _Drag.pan:
        pane.pan += delta;
        pane.touch();
        widget.host.viewChanged(pane);
      case _Drag.zoom:
        pane.zoomAt(_downPos, math.exp(-delta.dy / 150));
        widget.host.viewChanged(pane);
      case _Drag.window:
        final px = pane.px;
        if (px == null) return;
        final range = math.max((px.highPct - px.lowPct).abs(), 1e-3);
        // Right = more contrast (narrower window); up = brighter.
        pane.setWindow(
          pane.center + delta.dy * range / 400,
          pane.width * math.exp(-delta.dx / 250),
          interactive: true,
        );
      case _Drag.draw:
      case _Drag.angleArm:
        if (d != null) {
          pane.draft = d.copyWith(points: [d.points.first, _imagePoint(pos)]);
          pane.touch();
        }
      case _Drag.freehand:
        if (d != null &&
            (pane.pointToScreen(d.points.last) - pos).distance >= 2) {
          pane.draft = d.copyWith(points: [...d.points, _imagePoint(pos)]);
          pane.touch();
        }
      case _Drag.edit:
        if (_editBegun ||
            (pos - _downPos).distance > (_offsetMode ? _carrySlop : 0)) {
          _editTo(pos);
        }
        pane.touch();
    }
  }

  void _up(PointerUpEvent e) {
    if (e.kind == PointerDeviceKind.touch && _touchUp(e.pointer)) return;
    final pos = _at(e);
    if (_aiming) {
      _aim(pos);
      _aiming = false;
      // The point may be left in hand; what it has moved is saved.
      if (_carrying && _editBegun) widget.host.endEdit();
      if (!_offsetMode && !_moved && pane.hasImage) {
        // Only a tap: it is for what lies under the dot.
        _press(e.localPosition, e.timeStamp);
        _finish(e.localPosition);
      }
      _syncPad();
      return pane.touch();
    }
    _finish(pos);
    if (e.kind == PointerDeviceKind.touch) {
      // No finger, no loupe.
      if (_touchPos == null) pane.cursor = null;
      pane.touch();
      _syncPad();
    }
  }

  /// The tool lifts at [pos].
  void _finish(Offset pos) {
    final d = pane.draft;
    switch (_drag) {
      case _Drag.slice:
        _sliceAccum = 0;
      case _Drag.place:
        _drawDown(pos);
      case _Drag.draw:
        // Register tapped, not held: the next tap sets the other end.
        if (_pen != null && !_moved) break;
        pane.draft = null;
        pane.touch();
        if (_moved && d != null) widget.host.commitDraft(pane, d, widget.tool);
      case _Drag.angleArm:
        if (d != null && !_moved) {
          pane.draft = d.copyWith(points: [d.points.first]);
        }
        pane.draftHover = pos;
        pane.touch();
      case _Drag.freehand:
        pane.draft = null;
        pane.touch();
        if (d != null && d.points.length >= 2) {
          widget.host.commitDraft(pane, d, widget.tool);
        }
      case _Drag.edit:
        if (_pen != null && !_moved && !_carrying) {
          // Register only tapped: the point stays in hand.
          _carrying = true;
          _carryTool = widget.tool;
          return;
        }
        _endEdit();
        setState(() {});
      case _Drag.window:
        pane.requestRender(progressive: true);
      default:
        break;
    }
    if (_drag != _Drag.none) setState(() => _drag = _Drag.none);
  }

  // ───────────────────────────── Touch ─────────────────────────────

  /// A second finger: undo what the first one started, then pinch.
  void _startPinch() {
    _pen = null;
    if (!_carrying) _dropStroke();
    final pts = _touches.values.take(2).toList();
    _pinchFocal = (pts[0] + pts[1]) / 2;
    _pinchDist = (pts[0] - pts[1]).distance;
    _lastClick = null;
    if (_touchPos == null) pane.cursor = null;
    pane.touch();
    setState(() => _drag = _Drag.pinch);
  }

  /// Takes back what the stroke under way started.
  void _dropStroke() {
    switch (_drag) {
      case _Drag.draw:
      case _Drag.angleArm:
      case _Drag.freehand:
        pane.draft = _draftBeforeTouch;
        pane.draftHover = null;
      case _Drag.edit:
        _endEdit();
      case _Drag.window:
        pane.requestRender(progressive: true);
      default:
        // A tap that added a point to an area or path: take it back.
        if (widget.tool.draws) pane.draft = _draftBeforeTouch;
    }
  }

  void _pinchUpdate() {
    if (!pane.hasImage || _touches.length < 2) return;
    final pts = _touches.values.take(2).toList();
    final focal = (pts[0] + pts[1]) / 2;
    final dist = (pts[0] - pts[1]).distance;
    pane.pan += focal - _pinchFocal;
    if (_pinchDist > 0 && dist > 0) pane.zoomAt(focal, dist / _pinchDist);
    _pinchFocal = focal;
    _pinchDist = dist;
    if (_touchPos != null) {
      _stretch(_ring(_touchPos!));
      if (_carrying) _editTo(_ring(_touchPos!));
    }
    pane.touch();
    widget.host.viewChanged(pane);
  }

  /// A finger lifted. True when it was part of a pinch (or its tail) and
  /// so shouldn't finish a tool action.
  bool _touchUp(int pointer) {
    _touches.remove(pointer);
    if (_drag == _Drag.pinch) {
      if (_touches.length < 2) {
        _ignoreUntilUp = _touches.isNotEmpty;
        if (_carrying && _editBegun) widget.host.endEdit();
        setState(() => _drag = _carrying ? _Drag.edit : _Drag.none);
        pane.touch();
      }
      return true;
    }
    if (_ignoreUntilUp) {
      if (_touches.isEmpty) _ignoreUntilUp = false;
      return true;
    }
    return false;
  }

  void _hover(PointerHoverEvent e) {
    pane.cursor = _at(e);
    final d = pane.draft;
    if (d != null &&
        (d.kind == RadAnnoKind.angle ||
            d.kind == RadAnnoKind.boneLevel ||
            d.kind == RadAnnoKind.polygon ||
            d.kind == RadAnnoKind.polyline)) {
      pane.draftHover = e.localPosition;
    }
    pane.touch();
  }

  void _signal(PointerSignalEvent e) {
    if (e is! PointerScrollEvent) return;
    GestureBinding.instance.pointerSignalResolver.register(e, (ev) {
      final s = ev as PointerScrollEvent;
      if (!pane.hasImage) return;
      var action = widget.host.prefs.wheel;
      if (HardwareKeyboard.instance.isControlPressed) {
        action = action == RadWheelAction.zoom
            ? RadWheelAction.scroll
            : RadWheelAction.zoom;
      }
      if (action == RadWheelAction.zoom) {
        pane.zoomAt(s.localPosition, math.exp(-s.scrollDelta.dy / 300));
        widget.host.viewChanged(pane);
      } else {
        _wheelAcc += s.scrollDelta.dy;
        if (_wheelAcc.abs() >= 40) {
          widget.host.step(pane, _wheelAcc > 0 ? 1 : -1);
          _wheelAcc = 0;
        }
      }
    });
  }

  MouseCursor get _cursor {
    if (!pane.hasImage) return SystemMouseCursors.basic;
    return switch (_drag) {
      _Drag.pan => SystemMouseCursors.grabbing,
      _Drag.zoom => SystemMouseCursors.zoomIn,
      _Drag.window => SystemMouseCursors.allScroll,
      _Drag.edit => SystemMouseCursors.move,
      _ => switch (widget.tool) {
        RadTool.select => SystemMouseCursors.basic,
        RadTool.pan => SystemMouseCursors.grab,
        RadTool.zoom => SystemMouseCursors.zoomIn,
        RadTool.window => SystemMouseCursors.allScroll,
        _ =>
          widget.canAnnotate
              ? SystemMouseCursors.precise
              : SystemMouseCursors.grab,
      },
    };
  }

  // ───────────────────────────── Build ─────────────────────────────

  @override
  Widget build(BuildContext context) {
    return DragTarget<RadImageDrag>(
      onAcceptWithDetails: (d) => widget.host.dropImage(pane, d.data),
      builder: (context, candidates, _) => LayoutBuilder(
        builder: (context, box) {
          pane.viewport = box.biggest;
          if (widget.aims && widget.active && !_mouse && _touchPos == null) {
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (mounted) _syncPad();
            });
          }
          // The frame slider is a sibling of the pointer Listener, not inside it:
          // the Listener sees every pointer in its subtree and would pan / window
          // the image while the slider is dragged.
          return Stack(
            fit: StackFit.expand,
            children: [
              _imageArea(candidates),
              ListenableBuilder(
                listenable: pane,
                builder: (context, _) {
                  if (pane.imageId.isEmpty ||
                      pane.error != null ||
                      pane.px == null ||
                      pane.sliceCount <= 1) {
                    return const SizedBox.shrink();
                  }
                  return Positioned(
                    left: 0,
                    right: 0,
                    bottom: CruSpace.s10,
                    child: Center(
                      child: _FrameSlider(pane: pane, host: widget.host),
                    ),
                  );
                },
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _imageArea(List<RadImageDrag?> candidates) {
    final c = context.cru;
    return MouseRegion(
      cursor: _cursor,
      onExit: (_) {
        pane.cursor = null;
        pane.touch();
      },
      child: VoiceHoldOff(
        child: Listener(
          onPointerDown: _down,
          onPointerMove: _move,
          onPointerUp: _up,
          onPointerCancel: (e) {
            _touches.remove(e.pointer);
            if (_touches.isEmpty) _ignoreUntilUp = false;
            if (_pen == null && !_carrying) {
              setState(() => _drag = _Drag.none);
            }
            _syncPad();
          },
          onPointerHover: _hover,
          onPointerSignal: _signal,
          onPointerPanZoomStart: (_) => _panZoomScale = 1,
          onPointerPanZoomUpdate: (e) {
            if (!pane.hasImage) return;
            pane.pan += e.panDelta;
            pane.zoomAt(e.localPosition, e.scale / _panZoomScale);
            _panZoomScale = e.scale;
            widget.host.viewChanged(pane);
          },
          child: Stack(
            fit: StackFit.expand,
            children: [
              RepaintBoundary(
                child: CustomPaint(
                  painter: _ImagePainter(
                    pane,
                    loupe: widget.loupe,
                    reveal: _reveal,
                    sweep: _sweep,
                  ),
                ),
              ),
              RepaintBoundary(
                child: CustomPaint(painter: _ReadingPainter(pane, _motion)),
              ),
              RepaintBoundary(
                child: CustomPaint(
                  painter: _OverlayPainter(
                    pane,
                    annotations: widget.annotations,
                    selectedId: widget.selectedId,
                    mmPerPx: widget.mmPerPx,
                    roi: widget.host.roi,
                    calibrating: widget.tool == RadTool.calibrate,
                    motion: _motion,
                    marks: widget.marks,
                    selectedMark: widget.selectedMark,
                    showMarks: widget.showMarks,
                    numbering: widget.numbering,
                  ),
                ),
              ),
              if (widget.aims)
                RepaintBoundary(
                  child: CustomPaint(
                    painter: RadAimPainter(
                      moved: pane,
                      motion: _aimMotion,
                      pad: () => pane.hasImage ? _touchPos : null,
                      sight: () => pane.cursor,
                    ),
                  ),
                ),
              _Corners(pane: pane, title: widget.title, host: widget.host),
              if (candidates.isNotEmpty || (widget.active && widget.showActive))
                IgnorePointer(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      border: Border.all(
                        color: candidates.isNotEmpty
                            ? RadInk.overlay
                            : c.accent,
                        width: candidates.isNotEmpty ? 2 : 1.5,
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

// ───────────────────────────── Painters ─────────────────────────────

class _ImagePainter extends CustomPainter {
  _ImagePainter(
    this.pane, {
    required this.loupe,
    required this.reveal,
    required this.sweep,
  }) : super(repaint: Listenable.merge([pane, reveal, sweep]));

  final RadPane pane;
  final bool loupe;
  final Animation<double> reveal;
  final Animation<double> sweep;

  static const _loupeRadius = 90.0;
  static const _loupeZoom = 3.0;

  void _drawImage(Canvas canvas) {
    final img = pane.image ?? pane.placeholder;
    final w =
        (pane.px?.width ??
                (pane.nominalWidth > 0 ? pane.nominalWidth : img?.width))
            ?.toDouble();
    final h =
        (pane.px?.height ??
                (pane.nominalHeight > 0 ? pane.nominalHeight : img?.height))
            ?.toDouble();
    if (w == null || h == null || w <= 0 || h <= 0) return;
    if (img == null && !pane.loading) return;
    final dst = Rect.fromLTWH(0, 0, w, h);
    canvas.save();
    pane.applyTransform(canvas);
    final t = CruMotion.curve.transform(reveal.value.clamp(0.0, 1.0));
    // Blur in image pixels, so it looks the same at any zoom.
    final soft = ((w > h ? w : h) / 90).clamp(3.0, 40.0);
    final revealing = img != null && t < 1;
    final from = revealing ? pane.revealFrom : null;
    // Nothing yet, or a thumbnail coming in: the image's frame underneath.
    if (img == null || (revealing && from == null)) {
      canvas.drawRect(dst, Paint()..color = RadInk.loadingFrame);
    }
    // The thumbnail is always soft; the image sharpens as it fades in.
    if (from != null) {
      _fit(
        canvas,
        from,
        dst,
        blur: identical(from, pane.placeholder) ? soft : 0,
      );
    }
    if (img != null) {
      final thumb = identical(img, pane.placeholder);
      _fit(
        canvas,
        img,
        dst,
        blur: thumb ? soft : (revealing ? (1 - t) * soft : 0),
        opacity: revealing ? t : 1,
      );
    }
    if (pane.loading && pane.image == null) {
      // A soft band of light drifting down: loading, without a spinner.
      final y = (-0.4 + 1.8 * CruMotion.curve.transform(sweep.value)) * h;
      canvas.drawRect(
        dst,
        Paint()
          ..shader = ui.Gradient.linear(
            Offset(0, y - 0.3 * h),
            Offset(0, y + 0.3 * h),
            [
              RadInk.loadingGlow.withAlpha(0),
              RadInk.loadingGlow,
              RadInk.loadingGlow.withAlpha(0),
            ],
            const [0, 0.5, 1],
          ),
      );
    }
    canvas.restore();
  }

  void _fit(
    Canvas canvas,
    ui.Image img,
    Rect dst, {
    double blur = 0,
    double opacity = 1,
  }) => canvas.drawImageRect(
    img,
    Rect.fromLTWH(0, 0, img.width.toDouble(), img.height.toDouble()),
    dst,
    Paint()
      ..color = Color.fromRGBO(0, 0, 0, opacity)
      ..imageFilter = blur < 0.5
          ? null
          : ui.ImageFilter.blur(
              sigmaX: blur,
              sigmaY: blur,
              tileMode: TileMode.decal,
            )
      ..filterQuality = pane.zoom >= 2.5
          ? FilterQuality.none
          : FilterQuality.medium,
  );

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..color = RadInk.viewport);
    canvas.save();
    canvas.clipRect(Offset.zero & size);
    _drawImage(canvas);
    final at = pane.cursor;
    if (loupe && at != null && pane.image != null) {
      final circle = Rect.fromCircle(center: at, radius: _loupeRadius);
      canvas.save();
      canvas.clipPath(Path()..addOval(circle));
      canvas.drawRect(circle, Paint()..color = RadInk.viewport);
      canvas
        ..translate(at.dx, at.dy)
        ..scale(_loupeZoom)
        ..translate(-at.dx, -at.dy);
      _drawImage(canvas);
      canvas.restore();
      canvas.drawCircle(
        at,
        _loupeRadius,
        Paint()
          ..color = RadInk.loupeRing
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.5,
      );
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_ImagePainter old) =>
      old.pane != pane || old.loupe != loupe;
}

/// While the AI reads: a thin violet line gliding left to right over the
/// image as it lies on screen, with a faint band behind it. Not progress.
class _ReadingPainter extends CustomPainter {
  _ReadingPainter(this.pane, this.motion)
    : shown = motion.line > 0,
      super(repaint: Listenable.merge([pane, motion.lineMoved]));

  final RadPane pane;
  final RadMarkMotion motion;
  final bool shown;

  static const _width = 1.5;
  static const _band = 0.12; // of the image's width
  static const _bandInk = 0.12;
  static const _edge = 0.08; // of a pass, fading in and out

  @override
  void paint(Canvas canvas, Size size) {
    final strength = motion.line, px = pane.px;
    if (strength <= 0 || px == null || !pane.hasImage) return;
    final image = Rect.fromPoints(
      pane.toScreen(0, 0),
      pane.toScreen(px.width.toDouble(), px.height.toDouble()),
    );
    final t = Curves.easeInOut.transform(motion.sweep);
    final ink = strength * (math.min(t, 1 - t) / _edge).clamp(0.0, 1.0);
    if (ink <= 0) return;
    final x = image.left + image.width * t;
    final band = Rect.fromLTRB(
      x - image.width * _band,
      image.top,
      x,
      image.bottom,
    );
    canvas.save();
    canvas.clipRect(Offset.zero & size);
    canvas.clipRect(image);
    canvas.drawRect(
      band,
      Paint()
        ..shader = ui.Gradient.linear(band.topLeft, band.topRight, [
          RadInk.ai.withValues(alpha: 0),
          RadInk.ai.withValues(alpha: _bandInk * ink),
        ]),
    );
    canvas.drawRect(
      Rect.fromLTRB(x - _width / 2, image.top, x + _width / 2, image.bottom),
      Paint()..color = RadInk.ai.withValues(alpha: ink),
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(_ReadingPainter old) =>
      old.pane != pane || old.motion != motion || old.shown != shown;
}

class _OverlayPainter extends CustomPainter {
  _OverlayPainter(
    this.pane, {
    required this.annotations,
    required this.selectedId,
    required this.mmPerPx,
    required this.roi,
    required this.calibrating,
    required this.motion,
    this.marks = const [],
    this.selectedMark,
    this.showMarks = true,
    this.numbering = ToothNumbering.fdi,
  }) : super(repaint: Listenable.merge([pane, motion]));

  final RadPane pane;
  final List<RadAnnotation> annotations;
  final String? selectedId;
  final double? mmPerPx;
  final RadRoiCache roi;
  final bool calibrating;
  final RadMarkMotion motion;
  final List<RadToothMark> marks;

  /// The mark picked in the side panel: drawn thicker, with its name.
  final String? selectedMark;
  final bool showMarks;
  final ToothNumbering numbering;

  @override
  void paint(Canvas canvas, Size size) {
    if (!pane.hasImage) return;
    canvas.save();
    canvas.clipRect(Offset.zero & size);
    final painter = RadAnnotationPainter(
      toScreen: pane.pointToScreen,
      mmPerPx: mmPerPx,
      roi: roi,
      px: pane.px,
    );
    painter.paintAll(canvas, annotations, selectedId: selectedId);
    final d = pane.draft;
    if (d != null) {
      final rubber =
          d.kind == RadAnnoKind.angle ||
          d.kind == RadAnnoKind.boneLevel ||
          d.kind == RadAnnoKind.polygon ||
          d.kind == RadAnnoKind.polyline;
      painter.paint(
        canvas,
        d,
        draft: true,
        hover: rubber ? pane.draftHover : null,
        color: calibrating ? RadInk.calibrate : null,
      );
    }
    if (motion.items.isNotEmpty && pane.px != null) {
      _paintMarks(canvas, painter);
    }
    final mm = mmPerPx;
    if (mm != null && pane.zoom > 0) {
      radPaintScaleBar(canvas, size, mm / pane.zoom);
    }
    canvas.restore();
  }

  /// The boxes on this image: violet from the AI (dashed until accepted),
  /// measurement ink for the dentist's own, each as [motion] has it now.
  void _paintMarks(Canvas canvas, RadAnnotationPainter painter) {
    final px = pane.px;
    if (px == null) return;
    for (final item in motion.items) {
      final m = item.mark;
      final b = m.finding.box!;
      final look = motion.look(item);
      final opacity = look.opacity;
      if (opacity <= 0) continue;
      Offset at(double x, double y) =>
          pane.pointToScreen(RadPoint(x * px.width, y * px.height));
      var rect = Rect.fromPoints(at(b.left, b.top), at(b.right, b.bottom));
      if (look.scale != 1) {
        rect = Rect.fromCenter(
          center: rect.center,
          width: rect.width * look.scale,
          height: rect.height * look.scale,
        );
      }
      rect = rect.inflate(look.outset);
      final ink = m.source == RadMarkSource.ai ? RadInk.ai : RadInk.annotation;
      // Accepting closes the gaps: the dashes grow into one line.
      final line = radBoxLine(rect.shortestSide, look);
      final paint = Paint()
        ..color = opacity < 1 ? ink.withValues(alpha: opacity) : ink
        ..style = PaintingStyle.stroke
        ..strokeWidth = line.width;
      if (line.gap <= 0) {
        canvas.drawRect(rect, paint);
      } else {
        _drawDashedRect(canvas, rect, paint, line.dash, line.gap);
      }
      final name = look.pick * opacity;
      if (name > 0) {
        if (name < 1) {
          canvas.saveLayer(
            null,
            Paint()..color = Color.fromRGBO(0, 0, 0, name),
          );
        }
        painter.tag(canvas, rect.bottomLeft + const Offset(0, 4), [
          if (m.tooth.isEmpty)
            m.text
          else
            '${toothLabel(m.tooth, numbering)} · ${m.text}',
        ], ink);
        if (name < 1) canvas.restore();
      }
    }
  }

  void _drawDashedRect(
    Canvas canvas,
    Rect rect,
    Paint paint,
    double dashWidth,
    double dashSpace,
  ) {
    // A faded box is one path, so dashes don't darken where they meet.
    final faded = paint.color.a < 1 ? Path() : null;
    void drawLine(Offset p1, Offset p2) {
      final dx = p2.dx - p1.dx;
      final dy = p2.dy - p1.dy;
      final distance = math.sqrt(dx * dx + dy * dy);
      if (distance == 0) return;
      final u = Offset(dx / distance, dy / distance);
      var d = 0.0;
      while (d < distance) {
        final start = p1 + u * d;
        final end = p1 + u * math.min(d + dashWidth, distance);
        if (faded == null) {
          canvas.drawLine(start, end, paint);
        } else {
          faded
            ..moveTo(start.dx, start.dy)
            ..lineTo(end.dx, end.dy);
        }
        d += dashWidth + dashSpace;
      }
    }

    drawLine(rect.topLeft, rect.topRight);
    drawLine(rect.topRight, rect.bottomRight);
    drawLine(rect.bottomRight, rect.bottomLeft);
    drawLine(rect.bottomLeft, rect.topLeft);
    if (faded != null) canvas.drawPath(faded, paint);
  }

  @override
  bool shouldRepaint(_OverlayPainter old) =>
      old.pane != pane ||
      old.annotations != annotations ||
      old.selectedId != selectedId ||
      old.mmPerPx != mmPerPx ||
      old.calibrating != calibrating ||
      old.motion != motion ||
      old.marks != marks ||
      old.selectedMark != selectedMark ||
      old.showMarks != showMarks ||
      old.numbering != numbering;
}

// ───────────────────────────── Corners ─────────────────────────────

class _Corners extends StatelessWidget {
  const _Corners({required this.pane, required this.title, required this.host});

  final RadPane pane;
  final String title;
  final RadViewportHost host;

  static String _num(double v, double range) =>
      range < 20 ? v.toStringAsFixed(2) : v.toStringAsFixed(0);

  @override
  Widget build(BuildContext context) {
    final style = CruType.micro.tabular.copyWith(
      color: RadInk.overlay,
      shadows: const [],
    );
    return ListenableBuilder(
      listenable: pane,
      builder: (context, _) {
        final px = pane.px;
        if (pane.imageId.isEmpty) {
          return Center(
            child: Text(
              'Drag an image here',
              style: CruType.subhead.tint(RadInk.overlayQuiet),
            ),
          );
        }
        final error = pane.error;
        if (error != null) {
          final unsupported = error.toLowerCase().contains('not supported');
          return Center(
            child: Padding(
              padding: const EdgeInsets.all(CruSpace.s24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const CruIcon(
                    RadIcons.unlink,
                    size: 22,
                    color: RadInk.overlayQuiet,
                  ),
                  const SizedBox(height: CruSpace.s10),
                  Text(
                    unsupported
                        ? "This image format isn't supported yet"
                        : error,
                    textAlign: TextAlign.center,
                    style: CruType.callout.tint(RadInk.overlay),
                  ),
                  if (unsupported) ...[
                    const SizedBox(height: CruSpace.s4),
                    Text(
                      error,
                      textAlign: TextAlign.center,
                      style: CruType.caption.tint(RadInk.overlayQuiet),
                    ),
                  ],
                ],
              ),
            ),
          );
        }
        if (px == null) return const SizedBox.shrink();
        final range = (px.maxValue - px.minValue).abs();
        final probe = pane.cursor == null ? null : pane.probe(pane.cursor!);
        final rgb = probe?.rgb;
        final valueText = probe == null
            ? null
            : rgb != null
            ? 'x ${probe.x} · y ${probe.y} · RGB ${rgb[0]} ${rgb[1]} ${rgb[2]}'
            : 'x ${probe.x} · y ${probe.y} · ${_num(probe.value, range)}';
        return Stack(
          children: [
            Positioned(
              left: CruSpace.s12,
              top: CruSpace.s10,
              right: 140,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    title,
                    style: style,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  if (px.isPreview) ...[
                    const SizedBox(height: CruSpace.s6),
                    _PreviewPill(
                      upgrading: pane.upgrading,
                      onUpgrade: () => host.upgradeToFull(pane.imageId),
                    ),
                  ],
                ],
              ),
            ),
            Positioned(
              right: CruSpace.s12,
              top: CruSpace.s10,
              child: Text(
                'W ${_num(pane.width, range)} · L ${_num(pane.center, range)}'
                '${pane.invert ? ' · Inverted' : ''}',
                style: style,
              ),
            ),
            Positioned(
              left: CruSpace.s12,
              // Above the slice slider, where that reaches this corner.
              bottom: pane.sliceCount > 1 && pane.viewport.width < 700
                  ? CruSpace.s10 + CruSize.chip + CruSpace.s8
                  : CruSpace.s10,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (valueText != null) Text(valueText, style: style),
                  Text('Zoom ${(pane.zoom * 100).round()}%', style: style),
                ],
              ),
            ),
          ],
        );
      },
    );
  }
}

/// Frame slider for multi-frame 2D files.
class _FrameSlider extends StatelessWidget {
  const _FrameSlider({required this.pane, required this.host});

  final RadPane pane;
  final RadViewportHost host;

  @override
  Widget build(BuildContext context) {
    final n = pane.sliceCount;
    final i = pane.sliceIndex;
    return Container(
      width: 320,
      height: CruSize.chip,
      padding: const EdgeInsets.only(left: CruSpace.s12),
      decoration: const ShapeDecoration(
        color: RadInk.overlayFill,
        shape: StadiumBorder(),
      ),
      child: Row(
        children: [
          const CruIcon(
            RadViewerIcons.frames,
            size: 14,
            strokeWidth: 2,
            color: RadInk.overlay,
          ),
          const SizedBox(width: CruSpace.s6),
          Text(
            '${pane.stack != null ? 'Slice' : 'Frame'} ${i + 1} / $n',
            style: CruType.micro.tabular.tint(RadInk.overlay),
          ),
          Expanded(
            child: SliderTheme(
              data: SliderTheme.of(context).copyWith(
                trackHeight: 2,
                activeTrackColor: RadInk.overlay,
                inactiveTrackColor: RadInk.overlayQuiet,
                thumbColor: RadInk.overlay,
                overlayShape: SliderComponentShape.noOverlay,
                thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6),
              ),
              child: Slider(
                value: i.toDouble().clamp(0.0, (n - 1).toDouble()),
                min: 0,
                max: (n - 1).toDouble(),
                divisions: n > 1 ? n - 1 : null,
                onChanged: (v) => host.setFrame(pane, v.round()),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _PreviewPill extends StatelessWidget {
  const _PreviewPill({required this.upgrading, required this.onUpgrade});

  final bool upgrading;
  final VoidCallback onUpgrade;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    return Container(
      height: CruSize.pill,
      padding: const EdgeInsets.symmetric(horizontal: CruSpace.s10),
      decoration: const ShapeDecoration(
        color: RadInk.overlayFill,
        shape: StadiumBorder(side: BorderSide(color: RadInk.overlayBorder)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            'Preview',
            style: CruType.caption.w600.tabular.copyWith(color: RadInk.overlay),
          ),
          const SizedBox(width: CruSpace.s8),
          if (upgrading)
            const SizedBox(
              width: CruSpace.s12,
              height: CruSpace.s12,
              child: CircularProgressIndicator(
                strokeWidth: 1.5,
                valueColor: AlwaysStoppedAnimation<Color>(RadInk.overlay),
              ),
            )
          else
            CruPressable(
              onTap: onUpgrade,
              semanticLabel: 'Full quality',
              builder: (context, hovered) => Text(
                'Full quality',
                style: CruType.caption.w600.copyWith(
                  color: hovered ? c.accentText : c.accent,
                  decoration: hovered
                      ? TextDecoration.underline
                      : TextDecoration.none,
                ),
              ),
            ),
        ],
      ),
    );
  }
}
