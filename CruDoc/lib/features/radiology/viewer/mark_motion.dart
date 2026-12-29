// The timing of findings coming, going and being picked. One small clock for
// the boxes on the X-ray and the cards beside it: it sees what changed by id
// and says how each mark looks right now. At rest it has no running ticker.

import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';
import 'package:flutter/scheduler.dart';

import 'package:doctor_management_app/features/radiology/data/tooth_marks.dart';
import 'package:doctor_management_app/features/radiology/viewer/viewer_pane.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

/// The hand-drawn box still being labelled in the dialog, not saved yet. It
/// is there at once, is never dimmed, and only fades when it goes.
const kDraftMarkId = 'draft_mark';

/// A box whose shorter side on screen is under this is drawn finer, so that
/// neighbours don't run into each other. It eases back to the full line over
/// [kSmallBoxEase] more, so zooming never makes it jump.
const kSmallBoxUnder = 24.0;
const kSmallBoxEase = 8.0;
const kSmallBoxStroke = 1.5;
const kSmallBoxDash = 3.0;
const kSmallBoxGap = 2.5;

/// The line round a box [side] logical pixels across its shorter way: its
/// width, and its dashes ([RadMarkLook.solid] 1 closes the gaps).
({double width, double dash, double gap}) radBoxLine(
  double side,
  RadMarkLook look,
) {
  final small = ((kSmallBoxUnder + kSmallBoxEase - side) / kSmallBoxEase).clamp(
    0.0,
    1.0,
  );
  double ease(double full, double fine) => full + (fine - full) * small;
  final gap = ease(4, kSmallBoxGap) * (1 - look.solid);
  return (
    width: ease(2, kSmallBoxStroke) + look.pick,
    dash: ease(10, kSmallBoxDash + kSmallBoxGap) - gap,
    gap: gap,
  );
}

/// Boxes, one after another: however many there are, all in by 700 ms.
Duration radBoxDelay(int rank, int count) => count < 2
    ? Duration.zero
    : Duration(microseconds: rank * math.min(80000, 450000 ~/ (count - 1)));

/// Cards: 40 ms apart, the sixth and later ones together.
Duration radCardDelay(int rank, int count) =>
    Duration(milliseconds: 40 * math.min(rank, 5));

String _byId(RadToothMark m) => m.id;

/// Left to right, then down, by where each box's middle is on screen in
/// [pane]. Marks with no box on its image come last.
Comparator<RadToothMark> radScreenOrder(RadPane pane) {
  Offset middle(RadToothMark m) {
    final box = m.finding.box, px = pane.px;
    if (box == null || px == null || m.imageId != pane.imageId) {
      return Offset.infinite;
    }
    return pane.toScreen(box.center.dx * px.width, box.center.dy * px.height);
  }

  return (a, b) {
    final p = middle(a), q = middle(b);
    final x = p.dx.compareTo(q.dx);
    return x != 0 ? x : p.dy.compareTo(q.dy);
  };
}

/// One number on its way from where it is to where it should be.
class _Move {
  _Move(double v) : _from = v, target = v;

  double _from;
  double target;
  double _start = 0;
  double _ms = 0;

  double at(double now) {
    if (_ms <= 0 || now >= _start + _ms) return target;
    final t = ((now - _start) / _ms).clamp(0.0, 1.0);
    return _from + (target - _from) * CruMotion.curve.transform(t);
  }

  bool moving(double now) => _ms > 0 && now < _start + _ms;

  /// Sets off from the value it has now, so a change of mind never jumps.
  void to(
    double v,
    double now,
    Duration time, [
    Duration wait = Duration.zero,
  ]) {
    if (v == target) return;
    _from = at(now);
    target = v;
    _start = now + wait.inMicroseconds / 1000;
    _ms = time.inMicroseconds / 1000;
  }

  void set(double v) {
    _from = target = v;
    _start = _ms = 0;
  }
}

/// One mark being shown, including one on its way out.
class RadMarkItem {
  RadMarkItem._(this.key, this.mark);

  final String key;

  /// As last seen: a mark that left the study is still drawn from this.
  RadToothMark mark;
  bool leaving = false;

  /// It was here under another key a moment ago (moved to another tooth).
  bool moved = false;

  final _appear = _Move(1), _gone = _Move(0), _solid = _Move(1);
  final _pick = _Move(0), _dim = _Move(0);

  bool get _draft => mark.id == kDraftMarkId;
  List<_Move> get _moves => [_appear, _gone, _solid, _pick, _dim];
}

/// What one mark looks like at a moment.
class RadMarkLook {
  const RadMarkLook({
    required this.appear,
    required this.gone,
    required this.shrink,
    required this.solid,
    required this.pick,
    required this.dim,
    required this.show,
    required this.started,
  });

  /// 0 as it arrives, 1 at rest.
  final double appear;

  /// 0 while it is there, 1 once it has left.
  final double gone;
  final double shrink;

  /// 0 dashed, 1 a solid line.
  final double solid;

  /// 1 when picked: a thicker line and its name.
  final double pick;

  /// 1 when another mark is picked.
  final double dim;

  /// The "Show on the image" switch.
  final double show;

  /// Its turn has come.
  final bool started;

  double get opacity => appear * (1 - gone) * (1 - 0.65 * dim) * show;

  /// How much larger than its box on every side, in screen pixels.
  double get outset => CruSpace.s6 * (1 - appear);
  double get scale => 1 - 0.04 * shrink;
}

/// Compares old and new marks and moves each from how it was to how it should
/// be. [update] never notifies (it is called while building); the ticker does.
class RadMarkMotion extends ChangeNotifier {
  RadMarkMotion(
    TickerProvider vsync, {
    this.delayOf = radBoxDelay,
    this.keyOf = _byId,
    this.lines = true,
  }) {
    _ticker = vsync.createTicker(_tick);
  }

  /// How long each new mark waits, by its turn among those arriving.
  final Duration Function(int rank, int count) delayOf;
  final String Function(RadToothMark m) keyOf;

  /// False for the cards: nothing in them shows a box's line, so it changes at
  /// once and accepting starts no clock.
  final bool lines;

  static const _arrive = CruMotion.standard;
  static const _leave = CruMotion.fast;
  static const _draftLeave = Duration(milliseconds: 150);

  /// One pass of the reading line.
  static const pass = Duration(milliseconds: 1800);

  late final Ticker _ticker;
  final _lineTick = ValueNotifier<double>(0);

  /// Fires as the reading line moves; this object's own listeners hear only of
  /// the marks, so the line passing over them does not repaint them.
  Listenable get lineMoved => _lineTick;

  /// Milliseconds on this clock; it only advances while something moves.
  double _now = 0;
  double _base = 0;

  List<RadMarkItem> _items = [];
  Object? _scene;
  final _show = _Move(1);
  final _line = _Move(0);
  bool _reading = false;
  double _readingFrom = 0;

  List<RadMarkItem> get items => _items;
  Object? get scene => _scene;
  bool get isActive => _ticker.isActive;

  /// How strongly the reading line shows (0 = not drawn).
  double get line => _line.at(_now);

  /// Where in its pass the reading line is, 0..1.
  double get sweep =>
      (_now - _readingFrom) % pass.inMilliseconds / pass.inMilliseconds;

  RadMarkLook look(RadMarkItem i) => RadMarkLook(
    appear: i._appear.at(_now),
    gone: i._gone.at(_now),
    shrink: i._draft ? 0 : i._gone.at(_now),
    solid: i._solid.at(_now),
    pick: i._pick.at(_now),
    dim: i._dim.at(_now),
    show: _show.at(_now),
    started: _now >= i._appear._start,
  );

  /// The marks as they should now be. A new [scene] (another image or study),
  /// the first call, and [still] (reduced motion, Low-end mode) go straight to
  /// rest. [order] is the turn new marks take.
  void update(
    List<RadToothMark> marks, {
    required Object scene,
    String? picked,
    bool show = true,
    bool reading = false,
    bool still = false,
    Comparator<RadToothMark>? order,
  }) {
    final snap = still || scene != _scene;
    _scene = scene;

    final old = {for (final i in _items) i.key: i};
    final next = <RadMarkItem>[];
    final fresh = <RadMarkItem>[];
    for (final m in marks) {
      var item = old.remove(keyOf(m));
      final solid = m.confirmed ? 1.0 : 0.0;
      if (item == null) {
        item = RadMarkItem._(keyOf(m), m).._solid.set(solid);
        if (!snap && !item._draft) {
          item._appear.set(0);
          fresh.add(item);
        }
      } else {
        item
          ..mark = m
          ..leaving = false
          .._gone.to(0, _now, _leave);
        lines ? item._solid.to(solid, _now, _arrive) : item._solid.set(solid);
      }
      next.add(item);
    }

    // What left keeps its place in the list while it goes.
    if (!snap) {
      var at = 0;
      for (final item in _items) {
        if (old.containsKey(item.key)) {
          if (!item.leaving) {
            item
              ..leaving = true
              .._gone.to(1, _now, item._draft ? _draftLeave : _leave);
          }
          next.insert(at++, item);
        } else {
          final i = next.indexOf(item);
          if (i >= 0) at = i + 1;
        }
      }
    }

    if (order != null) fresh.sort((a, b) => order(a.mark, b.mark));
    for (var i = 0; i < fresh.length; i++) {
      final item = fresh[i];
      item.moved = next.any((x) => x.leaving && x.mark.id == item.mark.id);
      item._appear.to(1, _now, _arrive, delayOf(i, fresh.length));
    }

    final here =
        picked != null && next.any((i) => !i.leaving && i.mark.id == picked);
    for (final item in next) {
      if (item.leaving) continue;
      final pick = here && item.mark.id == picked ? 1.0 : 0.0;
      final dim = here && item.mark.id != picked && !item._draft ? 1.0 : 0.0;
      item._pick.to(pick, _now, _leave);
      // One that arrives while another is picked comes in already quiet.
      if (fresh.contains(item)) {
        item._dim.set(dim);
      } else {
        item._dim.to(dim, _now, _leave);
      }
    }
    _items = next;

    _show.to(show ? 1 : 0, _now, _leave);
    final on = reading && !still;
    if (on && !_reading) {
      _readingFrom = _now;
      _line.set(1);
    } else if (!on && _reading) {
      _line.to(0, _now, _leave);
    }
    _reading = on;

    if (snap) {
      _settle();
    } else {
      _run();
    }
  }

  /// Everything straight to where it was going (the image was turned).
  void rest() => _settle();

  void _settle() {
    _items.removeWhere((i) => i.leaving);
    for (final i in _items) {
      for (final m in i._moves) {
        m.set(m.target);
      }
    }
    _show.set(_show.target);
    _line.set(_reading ? 1 : 0);
    _run();
  }

  bool get _busy =>
      _reading ||
      _line.moving(_now) ||
      _show.moving(_now) ||
      _items.any((i) => i.leaving || i._moves.any((m) => m.moving(_now)));

  void _run() {
    if (_busy) {
      if (!_ticker.isActive) _ticker.start();
    } else if (_ticker.isActive) {
      _stop();
    }
  }

  void _stop() {
    _base = _now;
    _ticker.stop();
  }

  void _tick(Duration elapsed) {
    final was = _now;
    _now = _base + elapsed.inMicroseconds / 1000;
    // Moving a frame ago, so this frame differs (the last one included).
    final line = _reading || _line.moving(was);
    final marks =
        _show.moving(was) ||
        _items.any((i) => i.leaving || i._moves.any((m) => m.moving(was)));
    _items.removeWhere((i) => i.leaving && !i._gone.moving(_now));
    if (!_busy) _stop();
    if (line) _lineTick.value = _now;
    if (marks) notifyListeners();
  }

  @override
  void dispose() {
    _ticker.dispose();
    _lineTick.dispose();
    super.dispose();
  }
}
