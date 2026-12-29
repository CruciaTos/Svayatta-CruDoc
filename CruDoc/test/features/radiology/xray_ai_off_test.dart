// flutter test --dart-define=XRAY_AI=off --dart-define=XRAY_AI_URL=https://x.test --dart-define=GEMINI_API_KEY=x test/features/radiology/xray_ai_off_test.dart
import 'dart:ui' as ui;

import 'package:doctor_management_app/features/radiology/ai/rad_ai.dart';
import 'package:doctor_management_app/features/radiology/ai/xray_ai_server.dart';
import 'package:doctor_management_app/features/radiology/viewer_plus/ceph/ceph_auto_place.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'a build with XRAY_AI=off has no X-ray AI, whatever else is set',
    () async {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      expect(XrayAiServer.enabled, isFalse);
      expect(container.read(radAiProviderProvider), isA<NoAiProvider>());
      expect(await container.read(xrayAiStatusProvider.future), isNull);
      final recorder = ui.PictureRecorder();
      ui.Canvas(recorder);
      final image = recorder.endRecording().toImageSync(4, 4);
      await expectLater(
        cephAutoPlace(image),
        throwsA(isA<XrayAiException>().having((e) => e.status, 'status', 501)),
      );
    },
    skip: !XrayAiServer.off,
  );
}
