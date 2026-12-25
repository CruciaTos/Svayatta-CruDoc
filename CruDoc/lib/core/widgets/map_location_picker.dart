import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';

import 'package:doctor_management_app/core/services/device_location_service.dart';
import 'package:doctor_management_app/core/services/google_places_service.dart';
import 'package:doctor_management_app/core/services/map_sdk.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

typedef MapPoint = ({double latitude, double longitude});

/// A spot chosen on the map.
typedef MapPick = ({String address, double latitude, double longitude});

/// Whether this platform can show the interactive map (not Windows, macOS
/// or Linux, nor an iPhone built without a Maps key).
bool get supportsMapPicker => MapSdk.available;

/// The centre pin's size, and how far it sits above the map's middle (its
/// tip marks the spot).
const double _pinSize = 40;

/// A map that fills the box it is given, drawn inline (not as a new page),
/// so whatever has focus keeps it, the keyboard included.
///
/// The map moves under a fixed centre pin. The address sits on the map as a
/// small chip and "Use this location" as a small pill: the map itself is the
/// point. The map starts at [start], else where this device is, else
/// [fallback]. When [target] is set the camera flies there, animated (a place
/// chosen from the suggestions, or a pasted Maps link), and the chip shows
/// [targetLabel] for it.
class MapPickerPanel extends StatefulWidget {
  const MapPickerPanel({
    super.key,
    required this.onUse,
    this.start,
    this.fallback,
    this.target,
    this.targetLabel,
  });

  final ValueChanged<MapPick> onUse;
  final MapPoint? start;
  final MapPoint? fallback;
  final MapPoint? target;
  final String? targetLabel;

  @override
  State<MapPickerPanel> createState() => _MapPickerPanelState();
}

class _MapPickerPanelState extends State<MapPickerPanel> {
  /// Shown only when no place is known at all: the whole of India, for the
  /// doctor to zoom in from.
  static const LatLng _india = LatLng(20.5937, 78.9629);

  GoogleMapController? _controller;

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

  /// A place to fly to once the map exists.
  LatLng? _pendingFly;

  /// The chosen place and its name: kept in the chip while the map rests
  /// there, instead of a looked-up address.
  LatLng? _namedAt;
  String? _namedLabel;

  @override
  void initState() {
    super.initState();
    unawaited(_locate());
  }

  void _flyTo(MapPoint t, String? label) {
    final at = LatLng(t.latitude, t.longitude);
    _moved = true;
    _namedAt = at;
    _namedLabel = label;
    final controller = _controller;
    if (controller == null) {
      _pendingFly = at;
      return;
    }
    unawaited(controller.animateCamera(CameraUpdate.newLatLngZoom(at, 17)));
  }

  static bool _near(LatLng a, LatLng b) =>
      (a.latitude - b.latitude).abs() < 1e-4 &&
      (a.longitude - b.longitude).abs() < 1e-4;

  @override
  void didUpdateWidget(MapPickerPanel old) {
    super.didUpdateWidget(old);
    final t = widget.target;
    if (t != null && t != old.target) _flyTo(t, widget.targetLabel);
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _controller?.dispose();
    super.dispose();
  }

  Future<void> _locate() async {
    final here = await DeviceLocationService.instance.current();
    if (!mounted) return;
    final target = widget.target;
    // With a place to go to, start from where the doctor is and fly there,
    // so the move is seen.
    final from = target != null
        ? here ?? widget.fallback ?? widget.start
        : widget.start ?? here ?? widget.fallback;
    if (target != null) _flyTo(target, widget.targetLabel);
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
    final namedAt = _namedAt;
    if (namedAt != null && _namedLabel != null && _near(centre, namedAt)) {
      setState(() {
        _address = _namedLabel;
        _looking = false;
      });
      return;
    }
    // Moved away from the chosen place (not on the way to it): look it up.
    if (namedAt != null && _pendingFly == null && !_near(centre, namedAt)) {
      _namedAt = null;
      _namedLabel = null;
    }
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
    widget.onUse((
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
    return ClipRRect(
      borderRadius: BorderRadius.circular(CruRadius.control),
      child: Stack(
        fit: StackFit.expand,
        children: [
          _located ? _map(context) : ColoredBox(color: c.inset),
          // The pin's tip marks the spot; it lifts while the map moves.
          IgnorePointer(
            child: Center(
              child: AnimatedPadding(
                duration: CruMotion.of(context, CruMotion.fast),
                curve: CruMotion.curve,
                padding: EdgeInsets.only(
                  bottom: _pinSize + (_moving ? CruSpace.s16 : 0),
                ),
                child: Icon(
                  PhosphorIconsRegular.mapPin,
                  size: _pinSize,
                  color: c.accent,
                ),
              ),
            ),
          ),
          // Over the map, top left; the map's own locate button is top right.
          Positioned(
            left: CruSpace.s8,
            top: CruSpace.s8,
            right: CruSize.control + CruSpace.s16,
            child: Align(
              alignment: Alignment.centerLeft,
              child: DecoratedBox(
                decoration: ShapeDecoration(
                  color: c.surface.withValues(alpha: 0.94),
                  shape: cruShape(CruRadius.full),
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: CruSpace.s12,
                    vertical: CruSpace.s6,
                  ),
                  child: Text(
                    line,
                    style: CruType.caption.w500.tabular.tint(c.label),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ),
            ),
          ),
          Positioned(
            left: 0,
            right: 0,
            bottom: CruSpace.s12,
            child: Center(child: _usePill(c)),
          ),
        ],
      ),
    );
  }

  /// Small, so the map stays the point.
  Widget _usePill(CruColors c) {
    final on = _ready;
    return Semantics(
      button: true,
      enabled: on,
      label: 'Use this location',
      child: GestureDetector(
        onTap: on ? _use : null,
        child: AnimatedContainer(
          duration: CruMotion.of(context, CruMotion.fast),
          curve: CruMotion.curve,
          padding: const EdgeInsets.symmetric(
            horizontal: CruSpace.s16,
            vertical: CruSpace.s8,
          ),
          decoration: ShapeDecoration(
            color: on ? c.primaryButtonFill : c.surface.withValues(alpha: 0.94),
            shape: cruShape(CruRadius.full),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              CruIcon(
                CruIcons.check,
                size: 14,
                strokeWidth: 2.4,
                color: on ? c.primaryButtonText : c.label3,
              ),
              const SizedBox(width: CruSpace.s6),
              Text(
                'Use this location',
                style: CruType.subhead.w600.tint(
                  on ? c.primaryButtonText : c.label3,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _map(BuildContext context) {
    return GoogleMap(
      initialCameraPosition: CameraPosition(
        target: _initial ?? _india,
        zoom: _initial == null ? 4 : 17,
      ),
      onMapCreated: (controller) {
        _controller = controller;
        final fly = _pendingFly;
        if (fly == null) return;
        // Let the first frame land, then fly, so the move shows.
        Future<void>.delayed(const Duration(milliseconds: 250), () {
          if (!mounted || _controller != controller) return;
          _pendingFly = null;
          unawaited(
            controller.animateCamera(CameraUpdate.newLatLngZoom(fly, 17)),
          );
        });
      },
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
