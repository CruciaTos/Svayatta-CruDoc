import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import 'package:doctor_management_app/features/mobile/plant/ambient_clock.dart';

/// Something good happened, so the fish is glad: its eyes squeeze into
/// happy arcs and it zooms round the bowl, blowing bubbles.
///
/// The fish reads this from the [SmoothClock]; call [cheer] when a visit is
/// finished, money is collected, or anything else worth a flourish is done.
class FishCheer {
  FishCheer._();

  /// How long the zooming lasts, and how long the eyes stay happy.
  static const zoomFor = 2.8, gladFor = 3.8;

  /// How hard it swims at the height of the zoom, in route steps a second.
  static const _push = 4.5;

  static double? _start;

  /// Changes with every cheer, for anything that remembers the route.
  static int version = 0;

  /// The route the earlier cheers already covered.
  static double _base = 0;

  /// When the last cheer began, in clock seconds.
  static double? get start => _start;

  static void cheer() {
    final now = SmoothClock.instance.value;
    version++;
    final was = _start;
    if (was != null) _base += _advance(now - was);
    _start = now;
  }

  static double _advance(double e) {
    if (e <= 0) return 0;
    final s = math.min(1.0, e / zoomFor);
    return _push *
        zoomFor *
        (s / 2 - math.sin(2 * math.pi * s) / (4 * math.pi));
  }

  /// How far the zoom has carried the fish along its route by [t].
  static double advanceAt(double t) {
    final was = _start;
    return was == null ? 0 : _base + _advance(t - was);
  }

  /// How fast it is going over the usual pace, at [t].
  static double speedAt(double t) {
    final was = _start;
    if (was == null) return 0;
    final s = (t - was) / zoomFor;
    if (s <= 0 || s >= 1) return 0;
    final w = math.sin(math.pi * s);
    return _push * w * w;
  }

  /// 0 to 1: how glad it looks at [t]; the eyes close up quickly and open
  /// again slowly.
  static double joyAt(double t) {
    final was = _start;
    if (was == null) return 0;
    final e = t - was;
    if (e < 0 || e > gladFor) return 0;
    return math.min(1.0, math.min(e / 0.2, (gladFor - e) / 0.5));
  }
}

/// Cheers the fish whenever any of [counts] goes up: patients seen, money
/// collected. Shows [child] unchanged.
class CheerOnRise extends StatefulWidget {
  const CheerOnRise({super.key, required this.counts, required this.child});

  final List<num> counts;
  final Widget child;

  @override
  State<CheerOnRise> createState() => _CheerOnRiseState();
}

class _CheerOnRiseState extends State<CheerOnRise> {
  @override
  void didUpdateWidget(CheerOnRise old) {
    super.didUpdateWidget(old);
    final was = old.counts, now = widget.counts;
    if (was.length != now.length) return;
    for (var i = 0; i < now.length; i++) {
      if (now[i] > was[i]) {
        FishCheer.cheer();
        return;
      }
    }
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
