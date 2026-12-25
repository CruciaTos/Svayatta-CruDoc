import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:geolocator/geolocator.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart' show LatLng;

import 'package:doctor_management_app/core/providers/specialty_provider.dart';
import 'package:doctor_management_app/core/services/route_service.dart';
import 'package:doctor_management_app/core/services/trip_notice.dart';
import 'package:doctor_management_app/features/appointments/data/model/visits_model.dart';
import 'package:doctor_management_app/features/appointments/presentation/home_visit/visit_place.dart';
import 'package:doctor_management_app/features/dashboard/domain/dashboard_format.dart';
import 'package:doctor_management_app/features/queue/data/model/queue_entry_model.dart';
import 'package:doctor_management_app/features/queue/data/provider/queue_providers.dart';
import 'package:doctor_management_app/features/queue/domain/visit_stage.dart';

/// Whether the phone says where it is.
enum Here { finding, found, off, refused }

/// Distance as a road sign says it.
String farText(int meters) => meters < 950
    ? '${(meters / 50).ceil() * 50} m'
    : '${(meters / 1000).toStringAsFixed(1)} km';

int wholeMinutes(Duration d) => math.max(1, (d.inSeconds / 60).round());

/// The one drive under way.
final homeVisitDriveProvider = Provider<HomeVisitDrive>((ref) {
  final drive = HomeVisitDrive(ref);
  ref.onDispose(drive.dispose);
  return drive;
});

/// The drive to a home visit: where the phone is and what is left of the way.
/// It outlives the trip screen, so the card in the notification shade stays
/// right with Google Maps in front, and ends when the doctor arrives.
class HomeVisitDrive extends ChangeNotifier {
  HomeVisitDrive(this._ref) {
    TripNotice.listen(_onCard);
  }

  /// Off the road by more than this, the drive is asked for again.
  static const _offRoad = 120.0;

  /// Each ask is billed: never closer together than [_askGap], and for fresh
  /// traffic only every [_askAgain].
  static const _askGap = Duration(seconds: 30);
  static const _askAgain = Duration(minutes: 5);

  /// Closer than this, the way is behind.
  static const _there = 80.0;

  /// A drive nobody ended: the phone is not followed for ever.
  static const _longest = Duration(hours: 4);

  final Ref _ref;

  Visit? _visit;
  String _name = '';
  String? _mapsUrl;
  void Function()? _reopen;

  LatLng? home;
  bool looked = false;
  LatLng? me;
  double heading = 0;
  Here here = Here.finding;
  DriveRoute? route;
  bool noRoute = false;

  /// Counts the drives fetched, so the map frames each new one once.
  int routes = 0;

  /// Held by the app itself: a provider nobody looks at hears nothing.
  ProviderSubscription<AsyncValue<List<QueueEntry>>>? _queue;
  StreamSubscription<Position>? _moves;
  Timer? _tick;
  DateTime? _startedAt;
  DateTime? _askedAt;
  bool _asking = false;

  /// The trip screen that is up, if any.
  Object? _screen;
  bool get _open => _screen != null;
  bool _hadToken = false;
  bool _swiped = false;
  bool _arriving = false;
  int _whole = 0;
  VisitStage? _stage;

  bool get _driving =>
      _stage == VisitStage.booked || _stage == VisitStage.onTheWay;

  /// Out of the app only once really on the way.
  bool get _wanted =>
      _visit != null &&
      _driving &&
      (_open ||
          TripNotice.supported &&
              _stage == VisitStage.onTheWay &&
              !_swiped);

  DriveRoute? get left {
    final at = me;
    return !_driving || at == null ? route : route?.from(at).left;
  }

  /// Google Maps itself, for spoken turn-by-turn directions.
  String? get directionsUrl {
    final to = home;
    return to == null
        ? _mapsUrl
        : 'https://www.google.com/maps/dir/?api=1'
              '&destination=${to.latitude},${to.longitude}'
              '&travelmode=driving';
  }

  /// The trip screen is up. [reopen] puts it back when the card is tapped.
  void open(
    Object screen,
    Visit visit, {
    required String name,
    String? mapsUrl,
    required void Function() reopen,
  }) {
    if (_visit?.id != visit.id) _forget();
    _visit = visit;
    _name = name;
    _mapsUrl = mapsUrl;
    _reopen = reopen;
    _screen = screen;
    _swiped = false;
    _startedAt = DateTime.now();
    _queue ??= _ref.container.listen(todaysQueueProvider, (_, next) {
      final today = next.value;
      if (today != null) _onQueue(today);
    });
    final today = _queue!.read().value ?? const [];
    final token = _token(today);
    _hadToken = token != null;
    _stage = visitStageOf(visit, token);
    _tick ??= Timer.periodic(const Duration(seconds: 30), (_) => _onTick());
    unawaited(_findHome());
    unawaited(watch());
  }

  /// The trip screen is gone; the drive goes on if the doctor does.
  void close(Object screen) {
    if (!identical(_screen, screen)) return;
    _screen = null;
    if (!_wanted) _forget();
  }

  QueueEntry? _token(List<QueueEntry> today) => today
      .where((e) => !e.isDeleted && e.linkedVisitId == _visit?.id)
      .firstOrNull;

  void _onQueue(List<QueueEntry> today) {
    final visit = _visit;
    if (visit == null) return;
    final token = _token(today);
    // Signed out, another day, or taken off the list.
    if (token == null && _hadToken) return _forget();
    _hadToken = token != null;
    final before = _stage;
    _stage = visitStageOf(visit, token);
    if (_stage == before) return;
    if (_wanted) {
      if (_moves == null) unawaited(watch());
      _show();
    } else if (_open) {
      _rest();
    } else {
      _forget();
    }
  }

  void _onTick() {
    if (_startedAt case final at?
        when !_open && DateTime.now().difference(at) > _longest) {
      return _forget();
    }
    _changed();
  }

  void _changed() {
    notifyListeners();
    _show();
  }

  Future<void> _findHome() async {
    final visit = _visit;
    if (visit == null || home != null) return;
    final at = await _ref.read(visitPointProvider(visitPlaceOf(visit)).future);
    if (_visit?.id != visit.id) return;
    looked = true;
    home = at;
    _changed();
    _ask();
  }

  /// Starts hearing where the phone is, asking for leave if need be.
  Future<void> watch() async {
    final visit = _visit;
    bool gone() => _visit?.id != visit?.id || !_wanted;
    void say(Here now) {
      here = now;
      _changed();
    }

    if (visit == null || !_wanted) return;
    try {
      if (!await Geolocator.isLocationServiceEnabled()) {
        return gone() ? null : say(Here.off);
      }
      var p = await Geolocator.checkPermission();
      if (p == LocationPermission.denied && _open) {
        p = await Geolocator.requestPermission();
      }
      if (gone()) return;
      if (p != LocationPermission.always &&
          p != LocationPermission.whileInUse) {
        return say(Here.refused);
      }
      final old = _moves;
      _moves = null;
      await old?.cancel();
      if (gone() || _moves != null) return;
      _moves =
          Geolocator.getPositionStream(
            locationSettings: const LocationSettings(
              accuracy: LocationAccuracy.high,
              distanceFilter: 10,
            ),
          ).listen(
            _onMove,
            onError: (_) {
              if (me == null) say(Here.off);
            },
          );
      say(me == null ? Here.finding : Here.found);
    } catch (_) {
      if (!gone()) say(Here.off);
    }
  }

  void _onMove(Position p) {
    me = LatLng(p.latitude, p.longitude);
    here = Here.found;
    // A phone lying still has no heading worth turning the map for.
    if (p.speed > 1.5) heading = p.heading;
    _changed();
    _ask();
  }

  /// Asks for the way when it is needed.
  Future<void> _ask() async {
    final visit = _visit, from = me, to = home;
    if (visit == null || from == null || to == null) return;
    if (_asking || !_wanted) return;
    final since = _askedAt == null
        ? null
        : DateTime.now().difference(_askedAt!);
    final due =
        since == null ||
        since > _askGap &&
            (route == null ||
                since > _askAgain ||
                route!.from(from).offRoad > _offRoad);
    if (!due) return;
    _asking = true;
    _askedAt = DateTime.now();
    final r = await RouteService.drive(from, to);
    _asking = false;
    if (_visit?.id != visit.id) return;
    // A failed refresh keeps the way already known.
    route = r ?? route;
    noRoute = route == null;
    if (r != null) routes++;
    _changed();
  }

  /// What the card says now; null when there should be none.
  @visibleForTesting
  TripCard? card(DateTime now) {
    if (_visit == null || _stage != VisitStage.onTheWay || _swiped) return null;
    if (_moves == null) return null;
    final at = me, to = home, rest = left;
    if (at != null && to != null && metersBetween(at, to) < _there) {
      return TripCard(title: "You're there", text: _name, chip: 'There');
    }
    if (at == null || rest == null) {
      return TripCard(
        title: 'On the way to $_name',
        text: noRoute || looked && to == null
            ? 'No route to show'
            : 'Finding the way…',
        directions: directionsUrl,
      );
    }
    _whole = math.max(_whole, rest.meters);
    final minutes = DashFormat.minutes(wholeMinutes(rest.duration));
    return TripCard(
      title: '$minutes · ${farText(rest.meters)}',
      text: '$_name · there by ${DashFormat.time(now.add(rest.duration))}',
      chip: minutes,
      progress: _whole == 0 ? 0 : 100 - (100 * rest.meters / _whole).round(),
      directions: directionsUrl,
    );
  }

  void _show() {
    final c = card(DateTime.now());
    unawaited(c == null ? TripNotice.hide() : TripNotice.show(c));
  }

  void _onCard(String what) {
    switch (what) {
      case 'open':
        if (_visit != null && !_open) _reopen?.call();
      case 'dismissed':
        // Swiped away: nothing follows the phone behind the doctor's back.
        _swiped = true;
        if (!_open) _forget();
      case 'arrived':
        unawaited(_arrived());
    }
  }

  /// "I've arrived" on the card, with the app maybe out of sight.
  Future<void> _arrived() async {
    final visit = _visit;
    if (visit == null || _arriving || !_driving) return;
    _arriving = true;
    try {
      await _ref
          .read(queueRepositoryProvider)
          .moveVisitToStage(
            visit,
            VisitStage.waiting,
            allowConcurrent: _ref.read(isPhysiotherapyProvider),
          );
      if (_visit?.id == visit.id) {
        _stage = VisitStage.waiting;
        _open ? _rest() : _forget();
      }
    } catch (e) {
      // The card stays, so it can be tapped again.
      debugPrint('Arrived from the card failed: $e');
    } finally {
      _arriving = false;
    }
  }

  /// Stops following the phone, with the trip still on screen.
  void _rest() {
    unawaited(_moves?.cancel());
    _moves = null;
    _show();
  }

  void _forget() {
    unawaited(_moves?.cancel());
    _moves = null;
    _queue?.close();
    _queue = null;
    _tick?.cancel();
    _tick = null;
    _visit = null;
    _reopen = null;
    _stage = null;
    _hadToken = false;
    home = me = null;
    route = null;
    looked = noRoute = false;
    here = Here.finding;
    heading = 0;
    routes = _whole = 0;
    _askedAt = null;
    unawaited(TripNotice.hide());
  }

  @override
  void dispose() {
    _forget();
    super.dispose();
  }
}
