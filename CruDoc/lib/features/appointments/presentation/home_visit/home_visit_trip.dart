import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:geolocator/geolocator.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

import 'package:doctor_management_app/core/services/maps_key.dart';
import 'package:doctor_management_app/core/services/route_service.dart';
import 'package:doctor_management_app/features/appointments/data/model/visits_model.dart';
import 'package:doctor_management_app/features/appointments/presentation/home_visit/visit_map_backdrop.dart';
import 'package:doctor_management_app/features/appointments/presentation/home_visit/visit_place.dart';
import 'package:doctor_management_app/features/appointments/presentation/widgets/visit_stage_control.dart';
import 'package:doctor_management_app/features/dashboard/domain/dashboard_format.dart';
import 'package:doctor_management_app/features/mobile/mobile_ink.dart';
import 'package:doctor_management_app/features/mobile/mobile_kit.dart';
import 'package:doctor_management_app/features/patients/data/models/patient.dart';
import 'package:doctor_management_app/features/patients/presentation/patient_actions.dart';
import 'package:doctor_management_app/features/queue/data/model/queue_entry_model.dart';
import 'package:doctor_management_app/features/queue/data/provider/queue_providers.dart';
import 'package:doctor_management_app/features/queue/domain/visit_stage.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';
import 'package:doctor_management_app/shared/widgets/morph_tag.dart';

const _group = 'trip';

/// Longer than the app's usual motion: a card growing to the whole screen,
/// as a music player does, reads as one thing only if the eye can follow it.
const _grow = Duration(milliseconds: 420);

/// How soft the edge is where the map melts into the green.
const _melt = 72.0;

final _cards = <String, GlobalKey<_HomeVisitCardState>>{};

/// The green card of a home visit, whichever stage it is at. The trip grows
/// out of it and goes back into it, even if its face changed meanwhile.
class HomeVisitCard extends ConsumerStatefulWidget {
  HomeVisitCard({required this.visit, required this.face})
    : super(key: _cards.putIfAbsent(visit.id, GlobalKey.new));

  final Visit visit;

  /// Draws the card with this map behind it, or none.
  final Widget Function(BuildContext context, Widget? map) face;

  @override
  ConsumerState<HomeVisitCard> createState() => _HomeVisitCardState();
}

class _HomeVisitCardState extends ConsumerState<HomeVisitCard> {
  final _tags = MorphRegistry();

  /// The card's map as a picture, for its copy while it grows.
  Uint8List? _picture;

  /// The card as it looks now, without a second live map.
  Widget copy(BuildContext context) => widget.face(
    context,
    _picture == null
        ? null
        : Image.memory(_picture!, fit: BoxFit.cover, gaplessPlayback: true),
  );

  @override
  Widget build(BuildContext context) {
    // A PC's picture needs the key, which can arrive after the card.
    ref.watch(mapsKeyProvider);
    final point = ref
        .watch(visitPointProvider(visitPlaceOf(widget.visit)))
        .value;
    return MorphScope(
      side: MorphSide.source,
      group: _group,
      registry: _tags,
      child: Builder(
        builder: (context) => widget.face(
          context,
          point == null || !canDrawVisitMap
              ? null
              : VisitMapBackdrop(
                  point: point,
                  onPicture: (png) => _picture = png,
                ),
        ),
      ),
    );
  }
}

/// Opens the drive to a home visit: its [HomeVisitCard] grows into the full
/// screen, and goes back into itself on back or a swipe down.
Future<void> openHomeVisitTrip(
  BuildContext context, {
  required Visit visit,
  required String name,
  Patient? patient,
  String? mapsUrl,
}) {
  final theme = Theme.of(context);
  return Navigator.of(context, rootNavigator: true).push(
    PageRouteBuilder<void>(
      transitionDuration: CruMotion.of(context, _grow),
      reverseTransitionDuration: CruMotion.of(context, _grow),
      pageBuilder: (_, animation, _) => Theme(
        data: theme,
        child: _GrowingTrip(
          animation: animation,
          visit: visit,
          name: name,
          patient: patient,
          mapsUrl: mapsUrl,
        ),
      ),
    ),
  );
}

/// How far the card has grown, for the parts of the trip inside it.
class _Grown extends InheritedWidget {
  const _Grown({
    required this.t,
    required this.box,
    required this.settled,
    required this.hidden,
    required super.child,
  });

  final double t;

  /// The green box now. The trip is laid out for the full screen; its panel
  /// stays at the bottom of this.
  final Size box;
  final bool settled;
  final Set<String> hidden;

  static _Grown of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_Grown>()!;

  @override
  bool updateShouldNotify(_Grown old) =>
      t != old.t ||
      box != old.box ||
      settled != old.settled ||
      hidden != old.hidden;
}

/// The card's box growing to the whole screen. The stage, the name and the
/// button travel from the card to the panel; a swipe down carries the screen
/// with the finger and, let go, sends it back into the card.
class _GrowingTrip extends StatefulWidget {
  const _GrowingTrip({
    required this.animation,
    required this.visit,
    required this.name,
    required this.patient,
    required this.mapsUrl,
  });

  final Animation<double> animation;
  final Visit visit;
  final String name;
  final Patient? patient;
  final String? mapsUrl;

  @override
  State<_GrowingTrip> createState() => _GrowingTripState();
}

class _GrowingTripState extends State<_GrowingTrip>
    with SingleTickerProviderStateMixin {
  final _panel = GlobalKey();
  late final _t = CurvedAnimation(
    parent: widget.animation,
    curve: CruMotion.curve,
    reverseCurve: CruMotion.curve.flipped,
  );

  /// How far down the finger has carried the screen.
  late final _drag = AnimationController.unbounded(vsync: this);
  Rect? _from;
  Widget Function(BuildContext)? _copy;
  List<MorphFlight> _flights = const [];

  _HomeVisitCardState? get _card => _cards[widget.visit.id]?.currentState;

  @override
  void initState() {
    super.initState();
    _findCard();
    widget.animation.addStatusListener(_onStatus);
    WidgetsBinding.instance.addPostFrameCallback((_) => _measure());
  }

  @override
  void dispose() {
    widget.animation.removeStatusListener(_onStatus);
    _t.dispose();
    _drag.dispose();
    super.dispose();
  }

  /// Going back: the card may have moved, or changed with the visit.
  void _onStatus(AnimationStatus s) {
    if (!mounted || s != AnimationStatus.reverse) return;
    _drag.stop();
    _findCard();
    _measure();
  }

  void _findCard() {
    final card = _card;
    final box = card?.context.findRenderObject();
    if (card == null || box is! RenderBox || !box.hasSize || !box.attached) {
      return;
    }
    _from = box.localToGlobal(Offset.zero) & box.size;
    _copy = card.copy;
  }

  void _measure() {
    if (!mounted) return;
    final card = _card;
    final source = card?.context.findRenderObject();
    final panel = _panel.currentContext?.findRenderObject();
    final from = _from;
    final screen = MediaQuery.sizeOf(context);
    setState(() {
      _flights =
          card != null &&
              source is RenderBox &&
              source.attached &&
              panel is RenderBox &&
              panel.hasSize &&
              from != null
          ? pairMorphFlights(
              captureMorphTags(
                registry: card._tags,
                side: MorphSide.source,
                group: _group,
                root: source,
                origin: from.topLeft,
              ),
              captureMorphTags(
                registry: card._tags,
                side: MorphSide.destination,
                group: _group,
                root: panel,
                // Where the panel ends up: the bottom of the full screen.
                origin: Offset(
                  0,
                  screen.height - panel.size.height + _drag.value,
                ),
              ),
              // Dragged down, the button may be past the edge: still pair it.
              Offset.zero & Size(screen.width, screen.height * 2),
            )
          : const [];
    });
  }

  /// Home is drawn behind the screen only while the screen is moving.
  void _showBehind(bool show) =>
      ModalRoute.of(context)?.overlayEntries.firstOrNull?.opaque = !show;

  void _onDrag(DragUpdateDetails d) {
    if (!widget.animation.isCompleted) return;
    _showBehind(true);
    _drag.value = math.max(0, _drag.value + d.delta.dy);
  }

  void _onDragEnd(DragEndDetails d) {
    if (!widget.animation.isCompleted) return;
    if (_drag.value > 120 || d.velocity.pixelsPerSecond.dy > 700) {
      Navigator.of(context).pop();
      return;
    }
    _drag
        .animateTo(
          0,
          duration: CruMotion.of(context, CruMotion.standard),
          curve: CruMotion.curve,
        )
        .then((_) {
          if (mounted && widget.animation.isCompleted) _showBehind(false);
        });
  }

  @override
  Widget build(BuildContext context) {
    final screen = MediaQuery.sizeOf(context);
    return AnimatedBuilder(
      animation: Listenable.merge([_t, _drag]),
      child: HomeVisitTripScreen(
        visit: widget.visit,
        name: widget.name,
        patient: widget.patient,
        mapsUrl: widget.mapsUrl,
        panelKey: _panel,
        registry: _card?._tags,
        onDrag: _onDrag,
        onDragEnd: _onDragEnd,
      ),
      builder: (context, page) {
        final t = _t.value;
        // A new route is first laid out once unseen, as if already open.
        final settled =
            widget.animation.isCompleted &&
            !(ModalRoute.of(context)?.offstage ?? false);
        final area = Offset(0, _drag.value) & screen;
        final start =
            _from ??
            Rect.fromLTWH(0, screen.height, screen.width, screen.height / 3);
        final rect = Rect.lerp(start, area, t)!;
        final still = settled && _drag.value == 0;
        final flying = settled ? const <MorphFlight>[] : _flights;
        final look = 1 - const Interval(0, 0.22).transform(t);
        // Square only at rest: the screen's own corners take over.
        final shape = cruShape(
          still
              ? 0
              : CruRadius.card * (1 - const Interval(0.9, 1).transform(t)) +
                    (settled ? CruRadius.card : 0),
        );
        return Stack(
          children: [
            // Always here, so the screen below keeps its place in the tree
            // (and its state) when a swipe starts.
            Positioned.fill(
              child: IgnorePointer(
                child: ColoredBox(
                  color: Colors.black.withValues(
                    alpha: still
                        ? 0
                        : 0.4 *
                              t *
                              (1 - _drag.value / screen.height).clamp(0.0, 1.0),
                  ),
                ),
              ),
            ),
            Positioned.fromRect(
              rect: rect,
              child: ClipPath(
                clipper: ShapeBorderClipper(shape: shape),
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    IgnorePointer(
                      ignoring: !settled,
                      child: OverflowBox(
                        alignment: Alignment.topLeft,
                        minWidth: screen.width,
                        maxWidth: screen.width,
                        minHeight: screen.height,
                        maxHeight: screen.height,
                        child: _Grown(
                          t: t,
                          box: rect.size,
                          settled: settled,
                          hidden: {for (final f in flying) f.id},
                          child: page!,
                        ),
                      ),
                    ),
                    if (look > 0 && _copy != null)
                      IgnorePointer(
                        child: ExcludeSemantics(
                          child: Opacity(
                            opacity: look,
                            child: OverflowBox(
                              alignment: Alignment.topLeft,
                              minWidth: start.width,
                              maxWidth: start.width,
                              minHeight: start.height,
                              maxHeight: start.height,
                              child: MorphScope(
                                side: MorphSide.source,
                                group: _group,
                                registry: null,
                                hidden: {for (final f in flying) f.id},
                                child: Material(
                                  type: MaterialType.transparency,
                                  child: Builder(builder: _copy!),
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
            if (flying.isNotEmpty)
              Positioned.fill(
                child: IgnorePointer(
                  child: Material(
                    type: MaterialType.transparency,
                    child: MorphFlights(t: t, flights: flying),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}

/// The card's green, over the whole box: solid under the panel, melting into
/// the map above it. [map] is how much of the map shows.
class _Green extends StatelessWidget {
  const _Green({required this.panel, required this.map, required this.top});

  final double panel, map, top;

  @override
  Widget build(BuildContext context) {
    final box = _Grown.of(context).box;
    final edge = (box.height - panel).clamp(0.0, box.height);
    final cover = Colors.white.withValues(alpha: 1 - map);
    double at(double y) => (y / box.height).clamp(0.0, 1.0);
    return Positioned(
      left: 0,
      top: 0,
      width: box.width,
      height: box.height,
      child: IgnorePointer(
        child: ShaderMask(
          blendMode: BlendMode.dstIn,
          shaderCallback: (rect) => LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            // Green at the top too, behind the clock and the handle.
            stops: [
              0,
              math.min(at(top + _melt), at(edge - _melt)),
              at(edge - _melt),
              at(edge),
            ],
            colors: [
              Colors.white.withValues(alpha: 1 - map * 0.25),
              cover,
              cover,
              Colors.white,
            ],
          ).createShader(rect),
          // One wash over the whole box, as on the card.
          child: const DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: VisitInk.gradient,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

enum _Here { finding, found, off, refused }

/// The way to a home visit: the road there from where the phone is, how long
/// is left, then arriving and starting the treatment. Opening it for a booked
/// visit sets off.
class HomeVisitTripScreen extends ConsumerStatefulWidget {
  const HomeVisitTripScreen({
    super.key,
    required this.visit,
    required this.name,
    this.patient,
    this.mapsUrl,
    required this.panelKey,
    required this.registry,
    required this.onDrag,
    required this.onDragEnd,
  });

  final GlobalKey panelKey;
  final MorphRegistry? registry;
  final GestureDragUpdateCallback onDrag;
  final GestureDragEndCallback onDragEnd;
  final Visit visit;
  final String name;
  final Patient? patient;
  final String? mapsUrl;

  @override
  ConsumerState<HomeVisitTripScreen> createState() =>
      _HomeVisitTripScreenState();
}

class _HomeVisitTripScreenState extends ConsumerState<HomeVisitTripScreen> {
  /// Off the road by more than this, the drive is asked for again.
  static const _offRoad = 120.0;

  /// Each ask is billed: never closer together than [_askGap], and for fresh
  /// traffic only every [_askAgain].
  static const _askGap = Duration(seconds: 30);
  static const _askAgain = Duration(minutes: 5);

  double _panelHeight = 260;

  /// The map is drawn, so the green can melt off it.
  bool _mapReady = false;

  /// The map and the location wait for the card to finish growing: making a
  /// map stalls the screen for a moment, and asking for location covers it.
  bool _mapWanted = false;
  GoogleMapController? _map;
  StreamSubscription<Position>? _moves;
  Timer? _minute;

  LatLng? _home;
  bool _looked = false;
  LatLng? _me;
  double _heading = 0;
  _Here _here = _Here.finding;
  DriveRoute? _route;
  bool _asking = false;
  bool _noRoute = false;
  DateTime? _askedAt;

  /// The map keeps the phone in the middle, turned the way it drives.
  bool _follow = false;
  bool _framed = false;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _minute = Timer.periodic(const Duration(seconds: 30), (_) {
      if (mounted) setState(() {});
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (_stage(ref.read(todaysQueueProvider).value) == VisitStage.booked) {
        unawaited(_move(VisitStage.onTheWay));
      }
    });
  }

  @override
  void dispose() {
    _minute?.cancel();
    unawaited(_moves?.cancel());
    super.dispose();
  }

  QueueEntry? _token(List<QueueEntry>? today) => today
      ?.where((e) => !e.isDeleted && e.linkedVisitId == widget.visit.id)
      .firstOrNull;

  VisitStage _stage(List<QueueEntry>? today) =>
      visitStageOf(widget.visit, _token(today));

  Future<bool> _move(VisitStage stage) async {
    if (_busy) return false;
    setState(() => _busy = true);
    final moved = await changeVisitStage(
      context,
      ref,
      visit: widget.visit,
      stage: stage,
    );
    if (mounted) setState(() => _busy = false);
    return moved;
  }

  Future<void> _treat() async {
    if (await _move(VisitStage.inConsultation) && mounted) {
      Navigator.of(context).pop();
    }
  }

  Future<void> _findHome() async {
    final at = await ref.read(
      visitPointProvider(visitPlaceOf(widget.visit)).future,
    );
    if (!mounted) return;
    setState(() {
      _looked = true;
      _home = at;
    });
    if (at == null) return;
    _update();
  }

  Future<void> _watchHere() async {
    try {
      if (!await Geolocator.isLocationServiceEnabled()) {
        if (mounted) setState(() => _here = _Here.off);
        return;
      }
      var p = await Geolocator.checkPermission();
      if (p == LocationPermission.denied) {
        p = await Geolocator.requestPermission();
      }
      if (!mounted) return;
      if (p != LocationPermission.always &&
          p != LocationPermission.whileInUse) {
        setState(() => _here = _Here.refused);
        return;
      }
      setState(() => _here = _Here.finding);
      await _moves?.cancel();
      if (!mounted) return;
      _moves =
          Geolocator.getPositionStream(
            locationSettings: const LocationSettings(
              accuracy: LocationAccuracy.high,
              distanceFilter: 10,
            ),
          ).listen(
            _onMove,
            onError: (_) {
              if (mounted && _me == null) setState(() => _here = _Here.off);
            },
          );
    } catch (_) {
      if (mounted) setState(() => _here = _Here.off);
    }
  }

  Future<void> _turnOnLocation() async {
    final refused = _here == _Here.refused;
    await (refused
        ? Geolocator.openAppSettings()
        : Geolocator.openLocationSettings());
    // Back from Settings.
    if (!mounted) return;
    late final AppLifecycleListener back;
    back = AppLifecycleListener(
      onResume: () {
        back.dispose();
        if (mounted) unawaited(_watchHere());
      },
    );
  }

  void _onMove(Position p) {
    if (!mounted) return;
    setState(() {
      _me = LatLng(p.latitude, p.longitude);
      _here = _Here.found;
      // A phone lying still has no heading worth turning the map for.
      if (p.speed > 1.5) _heading = p.heading;
    });
    _update();
  }

  /// Asks for the drive when it is needed, and keeps the camera right.
  void _update() {
    final me = _me, home = _home;
    if (me == null || home == null) return;
    final since = _askedAt == null
        ? null
        : DateTime.now().difference(_askedAt!);
    final due =
        since == null ||
        since > _askGap &&
            (_route == null ||
                since > _askAgain ||
                _route!.from(me).offRoad > _offRoad);
    if (due && !_asking && _driving) unawaited(_ask(me, home));
    _aim();
  }

  bool get _driving {
    final s = _stage(ref.read(todaysQueueProvider).value);
    return s == VisitStage.booked || s == VisitStage.onTheWay;
  }

  Future<void> _ask(LatLng me, LatLng home) async {
    _asking = true;
    _askedAt = DateTime.now();
    final r = await RouteService.drive(me, home);
    _asking = false;
    if (!mounted) return;
    setState(() {
      // A failed refresh keeps the road already drawn.
      _route = r ?? _route;
      _noRoute = _route == null;
      if (r != null && !_follow) _framed = false;
    });
    _aim();
  }

  void _aim() {
    final map = _map, home = _home;
    if (map == null || home == null) return;
    final me = _me;
    if (_follow && me != null) {
      unawaited(
        map.animateCamera(
          CameraUpdate.newCameraPosition(
            CameraPosition(target: me, zoom: 17, tilt: 45, bearing: _heading),
          ),
        ),
      );
      return;
    }
    if (_framed) return;
    _framed = true;
    final points = [home, ?me, ...?_route?.points];
    if (points.length == 1) {
      unawaited(map.animateCamera(CameraUpdate.newLatLngZoom(home, 15)));
      return;
    }
    final lats = [for (final p in points) p.latitude];
    final lngs = [for (final p in points) p.longitude];
    unawaited(
      map.animateCamera(
        CameraUpdate.newLatLngBounds(
          LatLngBounds(
            southwest: LatLng(lats.reduce(math.min), lngs.reduce(math.min)),
            northeast: LatLng(lats.reduce(math.max), lngs.reduce(math.max)),
          ),
          56,
        ),
      ),
    );
  }

  /// Google Maps itself, for spoken turn-by-turn directions.
  Future<void> _directions() async {
    final home = _home;
    final url = home != null
        ? 'https://www.google.com/maps/dir/?api=1'
              '&destination=${home.latitude},${home.longitude}'
              '&travelmode=driving'
        : widget.mapsUrl;
    final opened =
        url != null &&
        await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
    if (!opened && mounted) mobileSay(context, 'Could not open Google Maps.');
  }

  void _onMap(GoogleMapController map) {
    _map = map;
    _aim();
    // Its first streets take a moment after it says it is there.
    Future<void>.delayed(const Duration(milliseconds: 350), () {
      if (mounted) setState(() => _mapReady = true);
    });
  }

  void _measurePanel() {
    final h = widget.panelKey.currentContext?.size?.height;
    if (h == null || (h - _panelHeight).abs() < 1) return;
    setState(() => _panelHeight = h);
    _framed = false;
    _aim();
  }

  static String _far(int meters) => meters < 950
      ? '${(meters / 50).ceil() * 50} m'
      : '${(meters / 1000).toStringAsFixed(1)} km';

  static int _minutes(Duration d) => math.max(1, (d.inSeconds / 60).round());

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    final today = ref.watch(todaysQueueProvider).value;
    ref.listen(todaysQueueProvider, (_, next) {
      final s = _stage(next.value);
      if ((s == VisitStage.cancelled || s == VisitStage.missed) &&
          (ModalRoute.of(context)?.isCurrent ?? false)) {
        Navigator.of(context).pop();
      }
    });
    final token = _token(today);
    final stage = _stage(today);
    final driving = stage == VisitStage.booked || stage == VisitStage.onTheWay;
    final me = _me;
    final left = !driving
        ? null
        : me == null
        ? _route
        : _route?.from(me).left;
    final top = MediaQuery.paddingOf(context).top;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _measurePanel();
    });
    final grown = _Grown.of(context);
    if (grown.settled && !_mapWanted) {
      _mapWanted = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        unawaited(_findHome());
        unawaited(_watchHere());
      });
    }
    final screen = MediaQuery.sizeOf(context);
    final live = liveMaps;
    final shown = (live ? _mapReady : canDrawVisitMap) && _home != null && _mapWanted;
    return Material(
      type: MaterialType.transparency,
      child: Stack(
        children: [
          if (_home case final home? when _mapWanted)
            Positioned.fill(
              child: !live
                  ? ColoredBox(
                      color: VisitInk.gradient.first,
                      child: VisitMapBackdrop(point: home),
                    )
                  // A finger on the map takes it over from following.
                  : Listener(
                      onPointerDown: (_) {
                        if (_follow) setState(() => _follow = false);
                      },
                      child: GoogleMap(
                        initialCameraPosition: CameraPosition(
                          target: home,
                          zoom: 15,
                        ),
                        onMapCreated: _onMap,
                        style: c.isEvening ? mapEveningStyle : null,
                        padding: EdgeInsets.only(
                          top: top + _melt / 2,
                          bottom: _panelHeight + _melt / 2,
                        ),
                        markers: {visitMarker(home)},
                        polylines: {
                          if (left != null)
                            Polyline(
                              polylineId: const PolylineId('drive'),
                              points: left.points,
                              color: c.accent,
                              width: 6,
                              startCap: Cap.roundCap,
                              endCap: Cap.roundCap,
                              jointType: JointType.round,
                            ),
                        },
                        myLocationEnabled: _here == _Here.found,
                        myLocationButtonEnabled: false,
                        trafficEnabled: driving,
                        zoomControlsEnabled: false,
                        mapToolbarEnabled: false,
                        compassEnabled: false,
                      ),
                    ),
            ),
          TweenAnimationBuilder<double>(
            tween: Tween(end: shown ? 1 : 0),
            duration: CruMotion.of(context, _grow),
            curve: CruMotion.curve,
            builder: (context, ready, _) => _Green(
              panel: _panelHeight,
              top: top,
              map: ready * const Interval(0.5, 1).transform(grown.t),
            ),
          ),
          if (driving && _map != null && me != null)
            Positioned(
              right: MobileMetrics.gutter,
              bottom: _panelHeight + _melt,
              child: Opacity(
                opacity: const Interval(0.7, 1).transform(grown.t),
                child: MobileCircleButton(
                  icon: CruIconData.glyph(
                    _follow
                        ? PhosphorIconsRegular.path
                        : PhosphorIconsRegular.navigationArrow,
                  ),
                  semanticLabel: _follow
                      ? 'Show the whole way'
                      : 'Follow where I am',
                  onPressed: () {
                    setState(() {
                      _follow = !_follow;
                      _framed = false;
                    });
                    _aim();
                  },
                ),
              ),
            ),
          // The handle: a tap or a swipe down puts the card back.
          Positioned(
            left: 0,
            right: 0,
            top: 0,
            child: Opacity(
              opacity: const Interval(0.5, 1).transform(grown.t),
              child: Semantics(
                button: true,
                label: 'Back',
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => Navigator.of(context).maybePop(),
                  onVerticalDragUpdate: widget.onDrag,
                  onVerticalDragEnd: widget.onDragEnd,
                  child: Container(
                    height: top + 44,
                    padding: EdgeInsets.only(top: top + CruSpace.s12),
                    alignment: Alignment.topCenter,
                    child: Container(
                      width: 40,
                      height: 5,
                      decoration: ShapeDecoration(
                        color: Colors.white.withValues(alpha: 0.75),
                        shape: const StadiumBorder(),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            // Rides at the bottom of the growing box, not of the screen.
            child: Transform.translate(
              offset: Offset(0, grown.box.height - screen.height),
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onVerticalDragUpdate: widget.onDrag,
                onVerticalDragEnd: widget.onDragEnd,
                child: KeyedSubtree(
                  key: widget.panelKey,
                  child: Padding(
                    padding: EdgeInsets.fromLTRB(
                      CruSpace.s20,
                      CruSpace.s8,
                      CruSpace.s20,
                      CruSpace.s16 + MediaQuery.paddingOf(context).bottom,
                    ),
                    child: MorphScope(
                      side: MorphSide.destination,
                      group: _group,
                      registry: widget.registry,
                      hidden: grown.hidden,
                      child: Opacity(
                        opacity: const Interval(0.6, 0.95).transform(grown.t),
                        child: _panelBody(c, stage, token, left),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _panelBody(
    CruColors c,
    VisitStage stage,
    QueueEntry? token,
    DriveRoute? left,
  ) {
    final ink = c.onInk();
    const soft = VisitInk.accent;
    final driving = stage == VisitStage.booked || stage == VisitStage.onTheWay;
    final address = visitAddressText(widget.visit);
    // Opening it sets off, so "Booked" would only flash by.
    final now = driving ? VisitStage.onTheWay : stage;
    // Always two lines while driving, so nothing jumps when the way is found.
    final (String? big, String? small) = !driving
        ? (null, _travelled(token))
        : left != null
        ? (
            DashFormat.minutes(_minutes(left.duration)),
            '${_far(left.meters)} · there by '
                '${DashFormat.time(DateTime.now().add(left.duration))}',
          )
        : switch (_here) {
            _Here.off ||
            _Here.refused => ('Location is off', 'Turn it on to see the way.'),
            _ when _looked && _home == null => (
              'Not on the map',
              'This visit has no place Google can find.',
            ),
            _ when _noRoute => (
              'No route to show',
              'Google Maps can still take you there.',
            ),
            _ => ('Finding the way…', ''),
          };
    final phone = widget.patient?.phone.trim() ?? '';
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            const MorphTag(
              id: 'icon',
              child: CruIcon(CruIcons.home, size: 15, color: soft),
            ),
            const SizedBox(width: CruSpace.s6),
            Expanded(
              child: MorphTag.text(
                id: 'stage',
                text: '${now.labelFor(home: true)} · Home visit',
                style: MobileType.subhead.tint(soft),
              ),
            ),
          ],
        ),
        const SizedBox(height: CruSpace.s8),
        MorphTag.text(
          id: 'name',
          text: widget.name,
          style: MobileType.title.tint(ink.label),
        ),
        if (address != null) ...[
          const SizedBox(height: CruSpace.s4),
          Text(
            address,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: MobileType.subhead.tint(soft),
          ),
        ],
        const SizedBox(height: CruSpace.s16),
        if (big != null)
          Text(big, style: MobileType.title.tabular.tint(ink.label)),
        if (small != null)
          Text(small, style: MobileType.subhead.tabular.tint(soft)),
        const SizedBox(height: CruSpace.s16),
        if (driving) ...[
          Row(
            children: [
              if (_here == _Here.off || _here == _Here.refused)
                Expanded(
                  child: MobileInkButton(
                    label: 'Turn on location',
                    icon: CruIconData.glyph(PhosphorIconsRegular.crosshair),
                    quiet: true,
                    onPressed: _turnOnLocation,
                  ),
                )
              else if (_home != null || widget.mapsUrl != null)
                Expanded(
                  child: MobileInkButton(
                    label: 'Google Maps',
                    icon: CruIcons.arrowUpRight,
                    quiet: true,
                    onPressed: _directions,
                  ),
                ),
              if (phone.isNotEmpty) ...[
                const SizedBox(width: CruSpace.s8),
                Expanded(
                  child: MobileInkButton(
                    label: 'Call',
                    icon: CruIcons.phone,
                    quiet: true,
                    onPressed: () =>
                        PatientActions.call(context, widget.patient!),
                  ),
                ),
              ],
            ],
          ),
          const SizedBox(height: CruSpace.s12),
        ],
        if (driving || stage == VisitStage.waiting)
          MorphTag(
            id: 'button',
            // A box of its own, so the two labels cross-fade on the way.
            child: SizedBox(
              child: MobileInkButton(
                label: driving ? "I've arrived" : 'Start treatment',
                icon: driving ? CruIcons.check : CruIcons.play,
                onPressed: () =>
                    unawaited(driving ? _move(VisitStage.waiting) : _treat()),
              ),
            ),
          ),
      ],
    );
  }

  static String? _travelled(QueueEntry? token) {
    final d = visitTimes(token).travel;
    return d == null ? null : 'Travel ${DashFormat.minutes(_minutes(d))}';
  }
}
