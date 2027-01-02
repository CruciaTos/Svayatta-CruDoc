import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart';

import 'package:doctor_management_app/features/mobile/plant/fish_cheer.dart';
import 'package:doctor_management_app/features/mobile/plant/fish_clips.dart';

/// What the director needs to know of the fish's route round the bowl.
abstract interface class FishRoute {
  /// How many strokes of its tail the fish's pace has earned by [t]: it
  /// beats faster as it surges. One beat is [FishClips.beatSpan].
  double steady(double t);

  /// Which way the route runs sideways at [t]: 1 right, -1 left.
  double heading(double t);

  /// How far along the route the fish is at [t], in the route's own steps.
  double progress(double t);

  /// How far across the bowl from its middle the route is at [t].
  double across(double t);
}

enum _Part { swim, hold, clip }

/// Decides what the fish is doing, so that it is always a whole run of
/// pictures that starts and ends on the home pose A, and any two runs meet
/// there with a plain cut.
///
/// It swims beat after beat. When something is due (a turn, a dash, a
/// reaction, an idle trick) the beat it is on is quickened or stretched so
/// that it ends exactly when the thing is due, and the thing begins from the
/// home pose. When that is over it is back on the home pose and goes on
/// swimming.
///
/// Feed it the time with [advance], once a frame, before drawing.
class FishDirector {
  FishDirector._();

  static final instance = FishDirector._();

  /// What the phone does for a [FishFeel]; swap it for a no-op to silence it.
  static void Function(FishFeel feel) buzz = _buzz;

  static void _buzz(FishFeel feel) {
    final done = switch (feel) {
      FishFeel.tick => HapticFeedback.selectionClick(),
      FishFeel.soft => HapticFeedback.lightImpact(),
      FishFeel.firm => HapticFeedback.mediumImpact(),
      FishFeel.thud => HapticFeedback.heavyImpact(),
    };
    unawaited(done.catchError((_) {}));
  }

  /// A thing that is due this soon is started now.
  static const _slack = 0.4;

  /// A dash every so many seconds along the route, the first after [_first].
  static const _dashEvery = 23.0, _first = 17.0;

  /// A dash carries the fish this far along its route; it is not made unless
  /// there is that much room, and room for the turn after it.
  static const _dashReach = 6.8;

  _Part _part = _Part.swim;
  FishReel _reel = FishReel.cruise;
  FishMove _move = FishMove.none;

  /// What the phone does through the reaction that is playing, and how many
  /// of those moments are done.
  List<FishCue> _cues = const [];
  var _cueAt = 0;
  final _random = math.Random(7);

  /// The next idle trick: when (route seconds) and which.
  double _nextTrick = 8;
  FishReel _trick = FishReel.wiggle;
  var _live = false;

  /// The run's start and end, and how far into it the first picture is (a
  /// quickened beat begins part way round), as the clock and the swim's count
  /// see them.
  double _a = 0, _b = 0, _from = 0, _countA = 0, _countB = 1;

  /// Which way the fish faces: 1 right, -1 left.
  double _facing = 1;
  var _hurried = false;
  var _sinceBlink = 0;
  double _nextDash = _first;

  /// What to draw now: the run, how far through it (0 to 1), and whether to
  /// mirror it (the fish faces left).
  FishReel get reel => _reel;
  FishMove get move => _part == _Part.clip ? _move : FishMove.none;
  double get p => _p;
  bool get flip => _facing < 0;

  /// 1 right, -1 left: which way the fish faces at the start of the run
  /// ([flip] is the same). In a turn the pose's own faces carry it round.
  double get facing => _facing;

  double _p = 0;

  /// Where across the bowl the fish last was.
  double _x = 0;

  void _reset(double t, FishRoute route) {
    _live = true;
    _facing = route.heading(t);
    _hurried = false;
    _cues = const [];
    _cueAt = 0;
    _sinceBlink = 0;
    _nextDash = FishCheer.routeTime(t) + _first;
    _nextTrick = FishCheer.routeTime(t) + 8 + _random.nextDouble() * 4;
    _trick = _pickTrick();
    _beat(t, route, null);
  }

  /// Moves the fish on to the time [t] (seconds), starting and ending runs as
  /// they come due.
  void advance(double t, FishRoute route) {
    if (_live && t < _a - 0.5) FishCheer.reset();
    if (!_live || t < _a - 0.5 || t - _b > 8) _reset(t, route);
    _x = route.across(t);
    final waiting = FishCheer.pending;
    if (_part == _Part.swim && !_hurried && waiting != null) {
      _quicken(waiting, t, route);
    } else if (_part == _Part.clip && !_hurried && waiting?.visit != null) {
      _wrapUp(t);
    }
    for (var guard = 0; t >= _b && guard < 40; guard++) {
      _next(_b, route);
    }
    _show(t, route);
    _feel(t);
  }

  /// Buzzes the phone for each moment of the reaction that has just come.
  void _feel(double t) {
    if (_part != _Part.clip || _cueAt >= _cues.length) return;
    final into = t - _a;
    FishFeel? strongest;
    while (_cueAt < _cues.length && _cues[_cueAt].at <= into) {
      final cue = _cues[_cueAt++];
      // One we have run well past (a stalled frame) is not worth a buzz now.
      if (into - cue.at > 0.25) continue;
      if (strongest == null || cue.feel.index > strongest.index) {
        strongest = cue.feel;
      }
    }
    if (strongest != null) buzz(strongest);
  }

  void _show(double t, FishRoute route) {
    switch (_part) {
      case _Part.swim:
        final into =
            (route.steady(t) - _countA) / math.max(_countB - _countA, 1e-6);
        _p = (_from + (1 - _from) * into).clamp(0.0, 1.0).toDouble();
      case _Part.hold:
        _p = 0;
      case _Part.clip:
        _p = (_from + (1 - _from) * (t - _a) / (_b - _a))
            .clamp(0.0, 1.0)
            .toDouble();
    }
  }

  FishReel _pickTrick() => _random.nextBool() ? FishReel.wiggle : FishReel.look;

  /// The run that is baked ahead of time because it is on its way or on now
  /// (null if none): a reaction waiting, the one playing, or an idle trick
  /// due soon.
  FishReel? get ahead {
    final waiting = FishCheer.pending;
    if (waiting != null) {
      return FishClips.reelFor(waiting.moveFrom(_x, _facing));
    }
    if (_part == _Part.clip && FishClips.onDemand(_reel)) return _reel;
    final soon = FishCheer.routeTime(_a) + 6 > _nextTrick;
    return soon ? _trick : null;
  }

  /// A reaction is waiting and the fish is part way through a beat: it
  /// finishes that beat faster, to get to the home pose sooner.
  void _quicken(FishPlan plan, double t, FishRoute route) {
    _show(t, route);
    _hurried = true;
    if (_p > 0.9) return;
    _from = _p;
    _a = t;
    _countA = route.steady(t);
    _b = _after(t, (1 - _p) * FishClips.beatSpan / plan.hurry, route);
    _countB = route.steady(_b);
  }

  /// A finger is waiting and the fish is at some whim of its own, or coming
  /// out of a turn: it hurries through the rest of it.
  void _wrapUp(double t) {
    final whim = _reel == FishReel.wiggle || _reel == FishReel.look;
    if (_cues.isNotEmpty || !(whim || (_reel == FishReel.turn && _p > 0.55))) {
      return;
    }
    _hurried = true;
    var left = (_b - t) / 2.4;
    if (whim) {
      // The route needs its time to get going again.
      left = math.max(left, math.max(FishCheer.settle, 1 - (t - _a)));
    }
    if (t + left >= _b) return;
    _from = _p;
    _a = t;
    _b = t + left;
    if (whim) FishCheer.endHold(_b);
  }

  /// When the swim's count has gone up by [count] from [t].
  double _after(double t, double count, FishRoute route) {
    final from = route.steady(t);
    var lo = t, hi = t + count / 0.4 + 0.2;
    for (var i = 0; i < 28; i++) {
      final mid = (lo + hi) / 2;
      if (route.steady(mid) - from < count) {
        lo = mid;
      } else {
        hi = mid;
      }
    }
    return (lo + hi) / 2;
  }

  /// When the route next turns back on itself, from [t] on; a turn that is
  /// overdue is reported as at once.
  double? _reversal(double t, FishRoute route) {
    for (var k = 0; k <= 70; k++) {
      if (route.heading(t + k / 10) != _facing) return t + (k - 0.5) / 10;
    }
    return null;
  }

  /// The run that ended at [t] is over: say what comes next.
  void _next(double t, FishRoute route) {
    if (_part == _Part.clip && _reel == FishReel.turn) _facing = -_facing;

    final reversal = _reversal(t, route);
    final turnAt = reversal == null ? null : reversal + FishClips.turnFrom;
    // A finger comes even before a turn, which can wait until after.
    if (turnAt != null &&
        turnAt - t <= _slack &&
        (FishCheer.pending?.visit == null || turnAt < t)) {
      return _clip(FishReel.turn, t);
    }
    final plan = FishCheer.take();
    if (plan != null) {
      final move = plan.moveFrom(route.across(t), _facing);
      return _clip(FishClips.reelFor(move), t, plan: plan, move: move);
    }

    final here = FishCheer.routeTime(t);
    double? dashAt = _nextDash - here + t;
    if (reversal != null &&
        reversal > dashAt &&
        route.progress(reversal) - route.progress(dashAt) < _dashReach) {
      // The wall is too close to dash first; dash after the turn.
      _nextDash = here + (reversal - t) + 1.6;
      dashAt = null;
    }
    if (dashAt != null && dashAt - t <= _slack) {
      FishCheer.dart(here);
      _nextDash = here + _dashEvery;
      return _clip(FishReel.dart, t);
    }

    // An idle trick, when its time has come: the fish stops where it is.
    final trickAt = _nextTrick - here + t;
    if (trickAt - t <= _slack) {
      final trick = _trick;
      _nextTrick = here + 11 + _random.nextDouble() * 7;
      _trick = _pickTrick();
      return _clip(trick, t);
    }

    final due = [?turnAt, ?dashAt, trickAt];
    _beat(t, route, due.reduce(math.min));
  }

  void _clip(FishReel reel, double t, {FishPlan? plan, FishMove? move}) {
    _part = _Part.clip;
    _reel = reel;
    _move =
        move ??
        switch (reel) {
          FishReel.wiggle => FishMove.rock,
          FishReel.look => FishMove.nod,
          _ => FishMove.none,
        };
    _a = t;
    _from = 0;
    _b = t + FishClips.length(reel);
    _hurried = false;
    // Only what somebody made happen is felt, not the fish's own whims.
    _cues = plan == null ? const [] : FishClips.cues(_move, gold: plan.gold);
    _cueAt = 0;
    // The route holds still through everything that is not a swim, a turn or
    // a dart: the fish does its trick where it is.
    if (FishClips.onDemand(reel)) {
      FishCheer.hold(
        t,
        FishClips.length(reel),
        plan: plan,
        move: _move,
        facing: _facing,
      );
    }
  }

  /// A beat of swimming from [t], timed to end when the next thing is due at
  /// [due] (null if nothing is): a whole number of beats fit exactly, each
  /// a little quicker or slower than usual; and if less than a beat is left
  /// it glides, straight, until then.
  void _beat(double t, FishRoute route, double? due) {
    final natural = _after(t, FishClips.beatSpan, route) - t;
    var length = natural;
    var part = _Part.swim;
    if (due != null && due - t <= 1.9 * natural) {
      final left = due - t;
      final beats = (left / natural).round();
      if (left < 0.45) {
        part = _Part.hold;
        length = left;
      } else {
        // One quick beat rather than a fish that hangs there stiff.
        length = left / math.max(1, beats);
      }
    }
    _part = part;
    _a = t;
    _b = t + length;
    _from = 0;
    _hurried = false;
    _countA = route.steady(_a);
    _countB = route.steady(_b);
    _reel = FishReel.cruise;
    if (part == _Part.swim && ++_sinceBlink >= 3) {
      _reel = FishReel.blink;
      _sinceBlink = 0;
    }
  }
}
