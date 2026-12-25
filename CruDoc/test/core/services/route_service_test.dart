import 'package:flutter_test/flutter_test.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';

import 'package:doctor_management_app/core/services/route_service.dart';
import 'package:doctor_management_app/features/appointments/presentation/home_visit/visit_place.dart';

void main() {
  test('decodes Google\'s own polyline example', () {
    expect(decodePolyline('_p~iF~ps|U_ulLnnqC_mqNvxq`@'), const [
      LatLng(38.5, -120.2),
      LatLng(40.7, -120.95),
      LatLng(43.252, -126.453),
    ]);
  });

  test('reads a route, and nothing from a reply without one', () {
    final r = RouteService.parse({
      'routes': [
        {
          'duration': '600s',
          'distanceMeters': 5200,
          'polyline': {'encodedPolyline': '_p~iF~ps|U_ulLnnqC'},
        },
      ],
    })!;
    expect(r.duration, const Duration(minutes: 10));
    expect(r.meters, 5200);
    expect(RouteService.parse({}), isNull);
    expect(RouteService.parse({'routes': <dynamic>[]}), isNull);
  });

  test('half way there, half the drive is left; off the road shows', () {
    const r = DriveRoute(
      points: [LatLng(19, 72), LatLng(19, 72.1), LatLng(19, 72.2)],
      meters: 20000,
      duration: Duration(minutes: 40),
    );
    final half = r.from(const LatLng(19, 72.1));
    expect(half.left.meters, closeTo(10000, 50));
    expect(half.left.duration.inMinutes, closeTo(20, 1));
    expect(half.offRoad, lessThan(1));
    expect(r.from(const LatLng(19.01, 72.05)).offRoad, closeTo(1112, 5));
  });

  test('finds the point a visit already names', () {
    VisitPlace at(String address, [String? link]) =>
        (lat: null, lng: null, link: link, address: address);
    expect(
      savedPoint(at('19.25630, 72.85767')),
      const LatLng(19.2563, 72.85767),
    );
    expect(
      savedPoint(at('', 'https://www.google.com/maps/@19.1,72.8,15z')),
      const LatLng(19.1, 72.8),
    );
    expect(savedPoint(at('12 Hill Road, Bandra')), isNull);
  });
}
