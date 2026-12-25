import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart' show LatLng;

import 'package:doctor_management_app/core/services/google_places_service.dart';
import 'package:doctor_management_app/core/services/map_sdk.dart';
import 'package:doctor_management_app/core/services/maps_key.dart';
import 'package:doctor_management_app/core/utils/maps_link.dart';
import 'package:doctor_management_app/features/appointments/data/model/visits_model.dart';

/// What a visit says about where it is.
typedef VisitPlace = ({double? lat, double? lng, String? link, String address});

VisitPlace visitPlaceOf(Visit v) => (
  lat: v.latitude,
  lng: v.longitude,
  link: v.mapsLink,
  address: v.address.trim(),
);

final _point = RegExp(r'^(-?\d{1,3}\.\d+)\s*,\s*(-?\d{1,3}\.\d+)$');

/// The address in words, or null when only a point was picked on the map:
/// "19.25630, 72.85767" tells nobody anything beside the map itself.
String? visitAddressText(Visit v) {
  final a = v.address.trim();
  return a.isEmpty || _point.hasMatch(a) || looksLikeMapsLink(a) ? null : a;
}

/// The point [p] names by itself, without asking Google.
LatLng? savedPoint(VisitPlace p) {
  if (p.lat != null && p.lng != null) return LatLng(p.lat!, p.lng!);
  for (final text in [?p.link, p.address]) {
    final at = pointFromMapsLink(text);
    if (at != null) return LatLng(at.latitude, at.longitude);
  }
  final m = _point.firstMatch(p.address);
  if (m == null) return null;
  final lat = double.parse(m.group(1)!), lng = double.parse(m.group(2)!);
  return lat.abs() > 90 || lng.abs() > 180 ? null : LatLng(lat, lng);
}

/// Where a visit is on the map: its saved point, else its address looked up.
/// Null when neither says.
final visitPointProvider = FutureProvider.autoDispose
    .family<LatLng?, VisitPlace>((ref, place) async {
      final saved = savedPoint(place);
      if (saved != null) return saved;
      if (place.address.isEmpty || looksLikeMapsLink(place.address)) {
        return null;
      }
      final at = await GooglePlacesService.instance.geocode(place.address);
      return at == null ? null : LatLng(at.latitude, at.longitude);
    });

/// Phones, tablets and the web draw a real map; a PC shows a picture of it.
bool get liveMaps => MapSdk.available;

/// A map of some kind can be drawn. If not, cards stay plain.
bool get canDrawVisitMap => liveMaps || MapsKey.isSet;
