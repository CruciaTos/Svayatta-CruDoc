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
import 'package:doctor_management_app/features/appointments/presentation/home_visit/home_visit_drive.dart';
import 'package:doctor_management_app/features/appointments/presentation/home_visit/visit_map_backdrop.dart';
import 'package:doctor_management_app/features/appointments/presentation/home_visit/visit_place.dart';
import 'package:doctor_management_app/features/appointments/presentation/widgets/visit_stage_control.dart';
import 'package:doctor_management_app/features/dashboard/domain/dashboard_format.dart';
import 'package:doctor_management_app/features/consult/presentation/consult_screen.dart';
import 'package:doctor_management_app/features/mobile/grow_card.dart';
import 'package:doctor_management_app/features/mobile/mobile_ink.dart';
import 'package:doctor_management_app/features/mobile/mobile_kit.dart';
import 'package:doctor_management_app/features/patients/data/models/patient.dart';
import 'package:doctor_management_app/features/patients/presentation/patient_actions.dart';
import 'package:doctor_management_app/features/queue/data/model/queue_entry_model.dart';
import 'package:doctor_management_app/features/queue/data/provider/queue_providers.dart';
import 'package:doctor_management_app/features/queue/domain/visit_stage.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';
import 'package:doctor_management_app/shared/widgets/morph_tag.dart';

/// How soft the edge is where the map melts into the green.
const _melt = 72.0;

/// The green card of a home visit, whichever stage it is at. The trip grows
/// out of it and goes back into it, even if its face changed meanwhile.
class HomeVisitCard extends ConsumerStatefulWidget {
  const HomeVisitCard({super.key, required this.visit, required this.face});

  final Visit visit;

  /// Draws the card with this map behind it, or none.
  final Widget Function(BuildContext context, Widget? map) face;

  @override
  ConsumerState<HomeVisitCard> createState() => _HomeVisitCardState();
}

class _HomeVisitCardState extends ConsumerState<HomeVisitCard> {
  /// The card's map as a picture, for its copy while it grows.
  Uint8List? _picture;

  @override
  Widget build(BuildContext context) {
    // A PC's picture needs the key, which can arrive after the card.
    ref.watch(mapsKeyProvider);
    final point = ref
        .watch(visitPointProvider(visitPlaceOf(widget.visit)))
        .value;
    final face = widget.face;
    return GrowCard(
      id: widget.visit.id,
      // Without a second live map.
      copy: (context) => face(
        context,
        _picture == null
            ? null
            : Image.memory(_picture!, fit: BoxFit.cover, gaplessPlayback: true),
      ),
      face: (context) => face(
        context,
        point == null || !canDrawVisitMap
            ? null
            : VisitMapBackdrop(
                point: point,
                onPicture: (png) => _picture = png,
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
  ThemeData? theme,
}) => openGrowCard<void>(
  context,
  from: [visit.id],
  theme: theme,
  page: HomeVisitTripScreen(
    visit: visit,
    name: name,
    patient: patient,
    mapsUrl: mapsUrl,
  ),
);

/// The card's green, over the whole box: solid under the panel, melting into
/// the map above it. [map] is how much of the map shows.
class _Green extends StatelessWidget {
  const _Green({required this.panel, required this.map, required this.top});

  final double panel, map, top;

  @override
  Widget build(BuildContext context) {
    final box = Grown.of(context).box;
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
  });

  final Visit visit;
  final String name;
  final Patient? patient;
  final String? mapsUrl;

  @override
  ConsumerState<HomeVisitTripScreen> createState() =>
      _HomeVisitTripScreenState();
}

class _HomeVisitTripScreenState extends ConsumerState<HomeVisitTripScreen> {
  double _panelHeight = 260;

  /// The map is drawn, so the green can melt off it.
  bool _mapReady = false;

  /// The map and the location wait for the card to finish growing: making a
  /// map stalls the screen for a moment, and asking for location covers it.
  bool _mapWanted = false;
  GoogleMapController? _map;

  /// It goes on without this screen, for the card in the notification shade.
  late final _drive = ref.read(homeVisitDriveProvider);
  int _routes = 0;

  LatLng? get _home => _drive.home;
  LatLng? get _me => _drive.me;
  Here get _here => _drive.here;

  /// The map keeps the phone in the middle, turned the way it drives.
  bool _follow = false;
  bool _framed = false;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _drive.addListener(_onDrive);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (_stage(ref.read(todaysQueueProvider).value) == VisitStage.booked) {
        unawaited(_move(VisitStage.onTheWay));
      }
    });
  }

  @override
  void dispose() {
    _drive.removeListener(_onDrive);
    _drive.close(this);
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

  /// The treatment begins: on to the consultation, or back to Home for
  /// someone who may not write one.
  Future<void> _treat() async {
    // Closed meanwhile: what is on top now is not this screen's to replace.
    if (!await _move(VisitStage.inConsultation) ||
        !mounted ||
        !(ModalRoute.of(context)?.isCurrent ?? false)) {
      return;
    }
    final token = _token(ref.read(todaysQueueProvider).value);
    if (token == null || !canOpenConsult(ref, widget.patient)) {
      return Navigator.of(context).pop();
    }
    unawaited(
      openConsult(
        context,
        entryId: token.id,
        name: widget.name,
        patient: widget.patient!,
        reason: widget.visit.treatmentType,
        homeVisit: widget.visit,
        replace: true,
      ),
    );
  }

  void _start() {
    final navigator = Navigator.of(context, rootNavigator: true);
    final theme = Theme.of(context);
    final (visit, name) = (widget.visit, widget.name);
    final (patient, mapsUrl) = (widget.patient, widget.mapsUrl);
    _drive.open(
      this,
      visit,
      name: name,
      mapsUrl: mapsUrl,
      reopen: () {
        if (!navigator.mounted) return;
        unawaited(
          openHomeVisitTrip(
            navigator.context,
            visit: visit,
            name: name,
            patient: patient,
            mapsUrl: mapsUrl,
            theme: theme,
          ),
        );
      },
    );
    _onDrive();
  }

  void _onDrive() {
    if (!mounted) return;
    setState(() {
      if (_routes != _drive.routes) {
        _routes = _drive.routes;
        if (!_follow) _framed = false;
      }
    });
    _aim();
  }

  Future<void> _turnOnLocation() async {
    final refused = _here == Here.refused;
    await (refused
        ? Geolocator.openAppSettings()
        : Geolocator.openLocationSettings());
    // Back from Settings.
    if (!mounted) return;
    late final AppLifecycleListener back;
    back = AppLifecycleListener(
      onResume: () {
        back.dispose();
        if (mounted) unawaited(_drive.watch());
      },
    );
  }

  void _aim() {
    final map = _map, home = _home;
    if (map == null || home == null) return;
    final me = _me;
    if (_follow && me != null) {
      unawaited(
        map.animateCamera(
          CameraUpdate.newCameraPosition(
            CameraPosition(
              target: me,
              zoom: 17,
              tilt: 45,
              bearing: _drive.heading,
            ),
          ),
        ),
      );
      return;
    }
    if (_framed) return;
    _framed = true;
    final points = [home, ?me, ...?_drive.route?.points];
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
    final url = _drive.directionsUrl;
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
    final h = Grown.of(context).panelKey.currentContext?.size?.height;
    if (h == null || (h - _panelHeight).abs() < 1) return;
    setState(() => _panelHeight = h);
    _framed = false;
    _aim();
  }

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
    final left = driving ? _drive.left : null;
    final top = MediaQuery.paddingOf(context).top;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _measurePanel();
    });
    final grown = Grown.of(context);
    if (grown.settled && !_mapWanted) {
      _mapWanted = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _start();
      });
    }
    final screen = MediaQuery.sizeOf(context);
    final live = liveMaps;
    final shown =
        (live ? _mapReady : canDrawVisitMap) && _home != null && _mapWanted;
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
                        myLocationEnabled: _here == Here.found,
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
            duration: CruMotion.of(context, kGrowTime),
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
          const Positioned(left: 0, right: 0, top: 0, child: GrowHandle()),
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            // Rides at the bottom of the growing box, not of the screen.
            child: Transform.translate(
              offset: Offset(0, grown.box.height - screen.height),
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onVerticalDragUpdate: grown.onDrag,
                onVerticalDragEnd: grown.onDragEnd,
                child: GrownPanel(
                  child: Padding(
                    padding: EdgeInsets.fromLTRB(
                      CruSpace.s20,
                      CruSpace.s8,
                      CruSpace.s20,
                      CruSpace.s16 + MediaQuery.paddingOf(context).bottom,
                    ),
                    child: Opacity(
                      opacity: const Interval(0.6, 0.95).transform(grown.t),
                      child: _panelBody(c, stage, token, left),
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
            DashFormat.minutes(wholeMinutes(left.duration)),
            '${farText(left.meters)} · there by '
                '${DashFormat.time(DateTime.now().add(left.duration))}',
          )
        : switch (_here) {
            Here.off ||
            Here.refused => ('Location is off', 'Turn it on to see the way.'),
            _ when _drive.looked && _home == null => (
              'Not on the map',
              'This visit has no place Google can find.',
            ),
            _ when _drive.noRoute => (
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
          id: 'name:${widget.visit.id}',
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
              if (_here == Here.off || _here == Here.refused)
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
            id: 'button:${widget.visit.id}',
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
    return d == null ? null : 'Travel ${DashFormat.minutes(wholeMinutes(d))}';
  }
}
