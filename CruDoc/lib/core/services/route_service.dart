import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart' show LatLng;

import 'package:doctor_management_app/core/services/api_gateway.dart';
import 'package:doctor_management_app/core/services/api_usage_service.dart';
import 'package:doctor_management_app/core/services/maps_key.dart';

/// A drive from one point to another, with traffic as it was when asked.
class DriveRoute {
  const DriveRoute({
    required this.points,
    required this.meters,
    required this.duration,
  });

  final List<LatLng> points;
  final int meters;
  final Duration duration;

  /// What is left of the drive from [here], and how far [here] is from the
  /// road. The time left shrinks with the distance.
  ({DriveRoute left, double offRoad}) from(LatLng here) {
    if (points.length < 2) return (left: this, offRoad: 0);
    var best = double.infinity;
    var at = 0;
    var on = points.first;
    for (var i = 0; i < points.length - 1; i++) {
      final p = _nearestOn(points[i], points[i + 1], here);
      final d = metersBetween(p, here);
      if (d < best) {
        best = d;
        at = i;
        on = p;
      }
    }
    final rest = [on, ...points.skip(at + 1)];
    final whole = _length(points);
    final share = whole == 0 ? 0.0 : _length(rest) / whole;
    return (
      left: DriveRoute(
        points: rest,
        meters: (meters * share).round(),
        duration: duration * share,
      ),
      offRoad: best,
    );
  }

  static double _length(List<LatLng> p) {
    var sum = 0.0;
    for (var i = 0; i < p.length - 1; i++) {
      sum += metersBetween(p[i], p[i + 1]);
    }
    return sum;
  }

  static LatLng _nearestOn(LatLng a, LatLng b, LatLng p) {
    // Flat over one stretch of road, with longitude scaled to latitude.
    final k = math.cos(p.latitude * math.pi / 180);
    final dx = (b.longitude - a.longitude) * k;
    final dy = b.latitude - a.latitude;
    final len = dx * dx + dy * dy;
    if (len == 0) return a;
    final t =
        (((p.longitude - a.longitude) * k * dx +
                    (p.latitude - a.latitude) * dy) /
                len)
            .clamp(0.0, 1.0);
    return LatLng(
      a.latitude + dy * t,
      a.longitude + (b.longitude - a.longitude) * t,
    );
  }
}

/// Straight-line metres between two points.
double metersBetween(LatLng a, LatLng b) {
  const r = math.pi / 180;
  final h =
      math.pow(math.sin((b.latitude - a.latitude) * r / 2), 2) +
      math.cos(a.latitude * r) *
          math.cos(b.latitude * r) *
          math.pow(math.sin((b.longitude - a.longitude) * r / 2), 2);
  return 2 * 6371000 * math.asin(math.min(1, math.sqrt(h)));
}

/// Google's encoded polyline, as points.
List<LatLng> decodePolyline(String text) {
  final out = <LatLng>[];
  var i = 0, lat = 0, lng = 0;
  int? next() {
    var shift = 0, value = 0;
    while (i < text.length) {
      final b = text.codeUnitAt(i++) - 63;
      value |= (b & 0x1f) << shift;
      shift += 5;
      if (b < 0x20) return (value & 1) != 0 ? ~(value >> 1) : value >> 1;
    }
    return null;
  }

  while (i < text.length) {
    final a = next(), b = next();
    if (a == null || b == null) break;
    lat += a;
    lng += b;
    out.add(LatLng(lat / 1e5, lng / 1e5));
  }
  return out;
}

/// Asks Google Routes for the drive between two points.
abstract final class RouteService {
  /// Null with no key, no road between them, or no network. Never guesses.
  static Future<DriveRoute?> drive(LatLng from, LatLng to) async {
    final key = ApiGateway.enabled ? '' : await MapsKey.load();
    if (key.isEmpty && !ApiGateway.enabled) return null;
    Map<String, Object> place(LatLng p) => {
      'location': {
        'latLng': {'latitude': p.latitude, 'longitude': p.longitude},
      },
    };
    try {
      final response = await ApiGateway.post(
        Uri.parse(
          'https://routes.googleapis.com/directions/v2:computeRoutes',
        ),
        headers: {
          'Content-Type': 'application/json',
          'X-Goog-Api-Key': key,
          'X-Goog-FieldMask':
              'routes.duration,routes.distanceMeters,'
              'routes.polyline.encodedPolyline',
        },
        body: jsonEncode({
          'origin': place(from),
          'destination': place(to),
          'travelMode': 'DRIVE',
          'routingPreference': 'TRAFFIC_AWARE',
          'regionCode': 'IN',
        }),
      ).timeout(const Duration(seconds: 15));
      ApiUsage.record(
        ApiService.maps,
        feature: 'visit_route',
        error: response.statusCode != 200,
      );
      if (response.statusCode != 200) {
        debugPrint('Route ${response.statusCode}');
        return null;
      }
      return parse(jsonDecode(response.body) as Map<String, dynamic>);
    } catch (e) {
      debugPrint('Route failed: ${e.runtimeType}');
      return null;
    }
  }

  @visibleForTesting
  static DriveRoute? parse(Map<String, dynamic> body) {
    final route =
        (body['routes'] as List<dynamic>?)?.firstOrNull
            as Map<String, dynamic>?;
    final line =
        (route?['polyline'] as Map<String, dynamic>?)?['encodedPolyline']
            as String?;
    final seconds = double.tryParse(
      (route?['duration'] as String? ?? '').replaceAll('s', ''),
    );
    if (line == null || seconds == null) return null;
    final points = decodePolyline(line);
    if (points.length < 2) return null;
    return DriveRoute(
      points: points,
      meters: (route?['distanceMeters'] as num?)?.toInt() ?? 0,
      duration: Duration(seconds: seconds.round()),
    );
  }
}
