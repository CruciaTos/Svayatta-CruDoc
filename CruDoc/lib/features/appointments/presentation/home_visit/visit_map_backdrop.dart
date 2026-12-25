import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';

import 'package:doctor_management_app/core/services/api_usage_service.dart';
import 'package:doctor_management_app/core/services/maps_key.dart';
import 'package:doctor_management_app/features/appointments/data/model/visits_model.dart';
import 'package:doctor_management_app/features/appointments/presentation/home_visit/visit_place.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

/// Quieter roads and dark land for the Evening look.
const mapEveningStyle =
    '[{"elementType":"geometry","stylers":[{"color":"#1d2430"}]},'
    '{"elementType":"labels.text.fill","stylers":[{"color":"#9aa7b8"}]},'
    '{"elementType":"labels.text.stroke","stylers":[{"color":"#1d2430"}]},'
    '{"featureType":"road","elementType":"geometry",'
    '"stylers":[{"color":"#36404f"}]},'
    '{"featureType":"water","elementType":"geometry",'
    '"stylers":[{"color":"#101722"}]},'
    '{"featureType":"poi","stylers":[{"visibility":"off"}]}]';

/// The home on the map: green, as home visits are everywhere else.
Marker visitMarker(LatLng at) => Marker(
  markerId: const MarkerId('home'),
  position: at,
  icon: BitmapDescriptor.defaultMarkerWithHue(150),
);

/// A still map behind a card's text, with the home on its right half where
/// no text covers it. It takes no touches: the card does.
class VisitMapBackdrop extends ConsumerWidget {
  const VisitMapBackdrop({super.key, required this.point, this.onPicture});

  final LatLng point;

  /// A picture of the drawn map, for the card's copy while it grows.
  final ValueChanged<Uint8List>? onPicture;

  static bool get _phone => !kIsWeb && liveMaps;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.cru;
    // The card's own colour shows until there is a picture.
    const blank = SizedBox.expand();
    if (!_phone) {
      ref.watch(mapsKeyProvider);
      final url = staticMapUrlFor(
        latitude: point.latitude,
        longitude: point.longitude,
      );
      if (url == null) return blank;
      ApiUsage.recordOnce(ApiService.maps, url, feature: 'visit_map');
      return CachedNetworkImage(
        imageUrl: url,
        fit: BoxFit.cover,
        placeholder: (_, _) => blank,
        errorWidget: (_, _, _) => blank,
      );
    }
    return IgnorePointer(
      child: ExcludeSemantics(
        child: LayoutBuilder(
          builder: (context, box) => GoogleMap(
            // A new point is a new map: a still one can't move its camera.
            key: ValueKey(point),
            initialCameraPosition: CameraPosition(target: point, zoom: 15),
            markers: {visitMarker(point)},
            style: c.isEvening ? mapEveningStyle : null,
            padding: EdgeInsets.only(left: box.maxWidth * 0.45),
            // Android draws it once as a picture, so a list stays smooth.
            liteModeEnabled: defaultTargetPlatform == TargetPlatform.android,
            scrollGesturesEnabled: false,
            zoomGesturesEnabled: false,
            tiltGesturesEnabled: false,
            rotateGesturesEnabled: false,
            zoomControlsEnabled: false,
            myLocationButtonEnabled: false,
            mapToolbarEnabled: false,
            compassEnabled: false,
            onMapCreated: onPicture == null
                ? null
                : (map) async {
                    // Once its tiles are in; without it the copy is plain.
                    await Future<void>.delayed(const Duration(seconds: 2));
                    if (!context.mounted) return;
                    try {
                      final png = await map.takeSnapshot();
                      if (png != null && context.mounted) onPicture!(png);
                    } catch (_) {}
                  },
          ),
        ),
      ),
    );
  }
}

/// Fades the map into the card's own colour: solid under the text on the
/// left and at the bottom, clear on the right.
class MapScrim extends StatelessWidget {
  const MapScrim({super.key, required this.start, required this.end});

  /// The card's colour under the text, and at its bottom edge.
  final Color start, end;

  @override
  Widget build(BuildContext context) => IgnorePointer(
    child: Stack(
      fit: StackFit.expand,
      children: [
        DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              stops: const [0, 0.42, 0.78, 1],
              colors: [
                start.withValues(alpha: 0.97),
                start.withValues(alpha: 0.86),
                start.withValues(alpha: 0.12),
                start.withValues(alpha: 0.05),
              ],
            ),
          ),
        ),
        DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              stops: const [0, 0.4, 0.72, 1],
              // The top row's buttons stay readable over a pale map.
              colors: [
                start.withValues(alpha: 0.85),
                start.withValues(alpha: 0),
                end.withValues(alpha: 0),
                end,
              ],
            ),
          ),
        ),
      ],
    ),
  );
}
