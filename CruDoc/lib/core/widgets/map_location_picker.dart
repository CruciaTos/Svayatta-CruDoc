import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' show lerpDouble;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';

import 'package:doctor_management_app/core/services/device_location_service.dart';
import 'package:doctor_management_app/core/services/google_places_service.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

typedef MapPoint = ({double latitude, double longitude});

/// A spot chosen on the map.
typedef MapPick = ({String address, double latitude, double longitude});

/// Whether this platform can show the interactive map (not Windows, macOS
/// or Linux).
bool get supportsMapPicker =>
    kIsWeb ||
    defaultTargetPlatform == TargetPlatform.android ||
    defaultTargetPlatform == TargetPlatform.iOS;

/// Opens a map window over [cover], growing out of [from] (the pin icon that
/// was tapped). The map is moved
/// under a fixed centre pin; returns the spot under it, or null if closed.
///
/// The map starts at [start], else where this device is, else [fallback].
Future<MapPick?> showMapLocationPicker(
  BuildContext context, {
  required Rect from,
  required Rect cover,
  MapPoint? start,
  MapPoint? fallback,
}) {
  final duration = CruMotion.of(context);
  return Navigator.of(context, rootNavigator: true).push<MapPick>(
    PageRouteBuilder<MapPick>(
      opaque: false,
      barrierDismissible: true,
      barrierLabel: 'Close map',
      barrierColor: context.cru.label.withValues(alpha: 0.24),
      transitionDuration: duration,
      reverseTransitionDuration: duration,
      pageBuilder: (context, animation, _) => _PickerFrame(
        animation: animation,
        from: from,
        cover: cover,
        child: _PickerBody(start: start, fallback: fallback),
      ),
      transitionsBuilder: (_, _, _, child) => child,
    ),
  );
}

/// The height of the address and button under the map. Fixed, so the pin can
/// fly to the exact middle of the map above it.
const double _panelHeight = 104;

/// The centre pin's size, and how far it sits above the map's middle.
const double _pinSize = 40;
const double _pinRise = CruSpace.s16;

/// The box growing out of the pin to fill [cover], and shrinking back into
/// it. The pin stays on the field as the open/close
/// button, and a second pin flies from it to the middle of the map.
class _PickerFrame extends StatelessWidget {
  const _PickerFrame({
    required this.animation,
    required this.from,
    required this.cover,
    required this.child,
  });

  final Animation<double> animation;
  final Rect from;
  final Rect cover;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    // Never up under the status bar, if the sheet is scrolled that far.
    final top = math.max(cover.top, MediaQuery.paddingOf(context).top);
    final target = Rect.fromLTRB(cover.left, top, cover.right, cover.bottom);
    final mapCentre = Offset(
      target.center.dx,
      target.top + (target.height - _panelHeight) / 2 - _pinRise,
    );
    final curved = CurvedAnimation(
      parent: animation,
      curve: CruMotion.curve,
      reverseCurve: CruMotion.curve.flipped,
    );
    // A circle the size of the pin's button, inside its touch area.
    final knob = Rect.fromCircle(center: from.center, radius: CruSpace.s18);
    return AnimatedBuilder(
      animation: curved,
      builder: (context, _) {
        final t = curved.value;
        final size = lerpDouble(CruSpace.s20, _pinSize, t)!;
        return Stack(
          children: [
            Positioned.fromRect(
              rect: Rect.lerp(knob, target, t)!,
              child: Material(
                color: c.surface.withValues(alpha: (t * 4).clamp(0.0, 1.0)),
                clipBehavior: Clip.antiAlias,
                borderRadius: BorderRadius.circular(
                  lerpDouble(CruSpace.s18, CruRadius.card, t)!,
                ),
                child: OverflowBox(
                  minWidth: target.width,
                  maxWidth: target.width,
                  minHeight: target.height,
                  maxHeight: target.height,
                  alignment: Alignment.topCenter,
                  child: Opacity(opacity: t.clamp(0.0, 1.0), child: child),
                ),
              ),
            ),
            // Flies out to the map; the map's own pin takes over on arrival.
            if (!animation.isCompleted && t > 0)
              Positioned.fromRect(
                rect: Rect.fromCenter(
                  center: Offset.lerp(from.center, mapCentre, t)!,
                  width: size,
                  height: size,
                ),
                child: IgnorePointer(
                  child: Icon(Icons.location_pin, size: size, color: c.accent),
                ),
              ),
            // The pin on the field, filled while the map is open.
            Positioned.fromRect(
              rect: from,
              child: Semantics(
                button: true,
                label: 'Close map',
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => Navigator.of(context).maybePop(),
                  child: Center(
                    child: Container(
                      width: knob.width,
                      height: knob.height,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: Color.lerp(c.surface, c.accent, t),
                      ),
                      child: Icon(
                        t < 0.5 ? Icons.place_outlined : Icons.location_pin,
                        size: CruSpace.s20,
                        color: Color.lerp(c.accent, c.surface, t),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

class _PickerBody extends StatefulWidget {
  const _PickerBody({this.start, this.fallback});

  final MapPoint? start;
  final MapPoint? fallback;

  @override
  State<_PickerBody> createState() => _PickerBodyState();
}

class _PickerBodyState extends State<_PickerBody> {
  /// Shown only when no place is known at all: the whole of India, for the
  /// doctor to zoom in from.
  static const LatLng _india = LatLng(20.5937, 78.9629);

  Animation<double>? _opening;

  /// The map is added once the box has finished growing: a platform view
  /// can't be resized smoothly.
  bool _open = false;

  /// The box is at rest, so this body draws the centre pin itself.
  bool _settled = false;

  bool _located = false;
  LatLng? _initial;
  bool _hasHere = false;

  LatLng? _centre;
  String? _address;
  bool _moving = false;
  bool _looking = false;

  /// With no starting place the pin means nothing until the map is moved.
  bool _moved = false;

  Timer? _debounce;

  @override
  void initState() {
    super.initState();
    unawaited(_locate());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_opening != null) return;
    final animation = ModalRoute.of(context)?.animation;
    _opening = animation;
    _open = _settled = animation == null || animation.isCompleted;
    animation?.addStatusListener(_onStatus);
  }

  void _onStatus(AnimationStatus status) {
    if (!mounted) return;
    setState(() {
      _settled = status == AnimationStatus.completed;
      // The map stays while the box shrinks away.
      if (_settled) _open = true;
    });
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _opening?.removeStatusListener(_onStatus);
    super.dispose();
  }

  Future<void> _locate() async {
    final here = await DeviceLocationService.instance.current();
    if (!mounted) return;
    final from = widget.start ?? here ?? widget.fallback;
    setState(() {
      _located = true;
      _hasHere = here != null;
      _initial = from == null ? null : LatLng(from.latitude, from.longitude);
      _centre = _initial;
    });
  }

  void _onIdle() {
    final centre = _centre;
    setState(() => _moving = false);
    if (centre == null || (_initial == null && !_moved)) return;
    _debounce?.cancel();
    setState(() => _looking = true);
    _debounce = Timer(const Duration(milliseconds: 350), () async {
      final address = await GooglePlacesService.instance.reverseGeocode(
        centre.latitude,
        centre.longitude,
      );
      // The map may have moved on while this was being looked up.
      if (!mounted || _centre != centre) return;
      setState(() {
        _address = address;
        _looking = false;
      });
    });
  }

  String get _coordinates {
    final centre = _centre!;
    return '${centre.latitude.toStringAsFixed(5)}, '
        '${centre.longitude.toStringAsFixed(5)}';
  }

  bool get _ready =>
      _centre != null && !_moving && !_looking && (_initial != null || _moved);

  void _use() {
    final centre = _centre!;
    Navigator.of(context).pop<MapPick>((
      address: _address ?? _coordinates,
      latitude: centre.latitude,
      longitude: centre.longitude,
    ));
  }

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    final line = _moving || _looking
        ? 'Finding the address…'
        : !_ready
        ? 'Move the map to the home'
        : _address ?? _coordinates;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: Stack(
            alignment: Alignment.center,
            children: [
              Positioned.fill(
                child: _open && _located
                    ? _map(context)
                    : ColoredBox(color: c.inset),
              ),
              // The pin's tip marks the spot; it lifts while the map moves.
              if (_settled)
                IgnorePointer(
                  child: AnimatedPadding(
                    duration: CruMotion.of(context, CruMotion.fast),
                    curve: CruMotion.curve,
                    padding: EdgeInsets.only(
                      bottom: 2 * _pinRise + (_moving ? CruSpace.s16 : 0),
                    ),
                    child: Icon(
                      Icons.location_pin,
                      size: _pinSize,
                      color: c.accent,
                    ),
                  ),
                ),
            ],
          ),
        ),
        SizedBox(
          height: _panelHeight,
          child: Padding(
            padding: const EdgeInsets.all(CruSpace.s12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(
                  child: Text(
                    line,
                    style: CruType.subhead.tint(c.label),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                CruButton(
                  label: 'Use this location',
                  expand: true,
                  onPressed: _ready ? _use : null,
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _map(BuildContext context) {
    return GoogleMap(
      initialCameraPosition: CameraPosition(
        target: _initial ?? _india,
        zoom: _initial == null ? 4 : 17,
      ),
      onCameraMoveStarted: () => setState(() {
        _debounce?.cancel();
        _moving = true;
        _looking = false;
      }),
      onCameraMove: (position) {
        if (_initial == null && position.target != _india) _moved = true;
        _centre = position.target;
      },
      onCameraIdle: _onIdle,
      myLocationEnabled: _hasHere,
      myLocationButtonEnabled: _hasHere,
      zoomControlsEnabled: false,
      mapToolbarEnabled: false,
      tiltGesturesEnabled: false,
      rotateGesturesEnabled: false,
      gestureRecognizers: {
        Factory<OneSequenceGestureRecognizer>(EagerGestureRecognizer.new),
      },
    );
  }
}
