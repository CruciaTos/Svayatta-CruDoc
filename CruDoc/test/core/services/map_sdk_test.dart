import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';

import 'package:doctor_management_app/core/services/map_sdk.dart';
import 'package:doctor_management_app/core/services/maps_key.dart';
import 'package:doctor_management_app/core/widgets/map_location_picker.dart';
import 'package:doctor_management_app/core/widgets/visit_location_map.dart';
import 'package:doctor_management_app/features/appointments/presentation/home_visit/visit_map_backdrop.dart';
import 'package:doctor_management_app/features/appointments/presentation/home_visit/visit_place.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

void main() {
  const channel = MethodChannel('crudoc/display');

  Future<void> answer(WidgetTester t, Object? Function() reply) async {
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      channel,
      (_) async => reply(),
    );
    await MapSdk.load();
  }

  testWidgets('an iPhone with no Maps key never draws a live map', (t) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    for (final reply in <Object? Function()>[
      () => false,
      () => null,
      () => throw MissingPluginException(),
    ]) {
      await answer(t, reply);
      expect(MapSdk.available, isFalse);
      expect(supportsMapPicker, isFalse);
      expect(canDrawVisitMap, MapsKey.isSet);
      await t.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            theme: CruTheme.day(),
            home: const Column(
              children: [
                SizedBox(
                  height: 100,
                  child: VisitMapBackdrop(point: LatLng(19, 72)),
                ),
                VisitLocationMap(latitude: 19, longitude: 72),
              ],
            ),
          ),
        ),
      );
      expect(find.byType(GoogleMap), findsNothing);
      expect(t.takeException(), isNull);
    }
    await answer(t, () => true);
    expect(MapSdk.available, isTrue);
    expect(supportsMapPicker, isTrue);
    await answer(t, () => false);
    debugDefaultTargetPlatformOverride = null;
  });

  test('Android always can; a PC never can', () {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    expect(MapSdk.available, isTrue);
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    expect(MapSdk.available, isFalse);
    debugDefaultTargetPlatformOverride = null;
  });
}
