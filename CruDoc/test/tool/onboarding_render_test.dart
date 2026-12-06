import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:doctor_management_app/features/auth/presentation/auth_screen.dart';
import 'package:doctor_management_app/features/campaigns/data/providers/campaign_providers.dart';
import 'package:doctor_management_app/features/onboarding/presentation/onboarding_flow.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

const _outDir = 'build/onboarding_render';

void main() {
  testWidgets('render onboarding steps', (tester) async {
    Directory(_outDir).createSync(recursive: true);
    final loader = FontLoader('Geist');
    for (final w in ['Regular', 'Medium', 'SemiBold', 'Bold']) {
      loader.addFont(rootBundle.load('assets/fonts/Geist/Geist-$w.ttf'));
    }
    await loader.load();
    const flutterRoot = 'C:/Flutter/flutter_windows_3.41.4-stable/flutter';
    final icons = FontLoader('MaterialIcons')
      ..addFont(
        Future.value(
          ByteData.sublistView(
            File(
              '$flutterRoot/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf',
            ).readAsBytesSync(),
          ),
        ),
      );
    await icons.load();
    addTearDown(tester.view.reset);

    final boundary = GlobalKey();
    var gen = 0;
    Future<void> shot(String name, Size size, Widget child) async {
      gen++;
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = size;
      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(
        ProviderScope(
          key: ValueKey(gen),
          overrides: [
            whatsAppConnectionProvider.overrideWith(
              (ref) => Stream.value(null),
            ),
          ],
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: CruTheme.day(),
            home: RepaintBoundary(key: boundary, child: child),
          ),
        ),
      );
      await tester.runAsync(
        () => Future.delayed(const Duration(milliseconds: 300)),
      );
      await tester.pump(const Duration(seconds: 2));
      await tester.pump(const Duration(seconds: 2));
      await tester.runAsync(() async {
        final ro =
            boundary.currentContext!.findRenderObject()!
                as RenderRepaintBoundary;
        final img = await ro.toImage(pixelRatio: 1);
        final bd = await img.toByteData(format: ui.ImageByteFormat.png);
        File('$_outDir/$name.png').writeAsBytesSync(bd!.buffer.asUint8List());
      });
    }

    for (final size in [const Size(390, 844), const Size(1280, 800)]) {
      final tag = size.width < 600 ? 'phone' : 'pc';
      await shot('0_account_$tag', size, const AuthScreen());
      const names = [
        '1_name',
        '2_work',
        '3_specialty',
        '4_whatsapp',
        '5_welcome',
      ];
      for (var i = 0; i < names.length; i++) {
        await shot(
          '${names[i]}_$tag',
          size,
          i == names.length - 1
              ? OnboardingFlow(
                  onDone: () {},
                  initialName: 'Dr. Priya Sharma',
                  previewStep: i - 1,
                )
              : OnboardingFlow(onDone: () {}, previewStep: i),
        );
      }
    }
  });
}
