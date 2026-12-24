import 'dart:io';
import 'dart:ui' as ui;
import 'dart:ui' show DisplayFeature, DisplayFeatureType, DisplayFeatureState;

import 'package:doctor_management_app/core/services/demo_session_service.dart';
import 'package:doctor_management_app/core/utils/app_notice.dart';
import 'package:doctor_management_app/features/mobile/display_corners.dart';
import 'package:doctor_management_app/features/mobile/island_geometry.dart';
import 'package:doctor_management_app/features/mobile/mobile_island.dart';
import 'package:doctor_management_app/features/mobile/mobile_kit.dart';
import 'package:doctor_management_app/features/voice/voice_controller.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:flutter_test/flutter_test.dart';

const _dpr = 2.625;
const _out =
    r'C:\Soham\Kamachya_Goshti\Svayatta_CruDoc\CruDoc\handoff\out\island_cutouts';

/// One phone, as Flutter sees it: what [MediaQuery] reports, the cutout's
/// true outline where the platform gives one, and the real camera (drawn in
/// red on every frame).
class _Phone {
  const _Phone(
    this.name, {
    required this.kind,
    required this.size,
    required this.top,
    required this.radius,
    required this.camera,
    this.box,
    this.outline = true,
    this.ios = false,
    this.model,
  });

  final String name;
  final IslandCutout kind;
  final Size size;
  final double top;
  final double radius;
  final Rect? camera;
  final Rect? box;
  final bool outline;
  final bool ios;
  final String? model;
}

final _phones = <_Phone>[
  // Pixel 8a, numbers from `dumpsys display`.
  _Phone(
    'punch_center',
    kind: IslandCutout.punchCenter,
    size: const Size(412, 915),
    top: 46,
    radius: 48.76,
    camera: const Rect.fromLTRB(506 / _dpr, 35 / _dpr, 573 / _dpr, 102 / _dpr),
    box: const Rect.fromLTRB(486 / _dpr, 0, 596 / _dpr, 121 / _dpr),
  ),
  _Phone(
    'punch_left',
    kind: IslandCutout.punchLeft,
    size: const Size(412, 915),
    top: 40,
    radius: 40,
    camera: Rect.fromCircle(center: const Offset(30, 22), radius: 11),
    box: const Rect.fromLTRB(19, 0, 41, 33),
  ),
  _Phone(
    'punch_right',
    kind: IslandCutout.punchRight,
    size: const Size(384, 854),
    top: 36,
    radius: 36,
    camera: Rect.fromCircle(center: const Offset(357, 20), radius: 10),
    box: const Rect.fromLTRB(347, 0, 367, 30),
  ),
  // Android 11: no outline, only the box.
  _Phone(
    'punch_left_old',
    kind: IslandCutout.punchLeft,
    size: const Size(360, 800),
    top: 32,
    radius: 44,
    camera: Rect.fromCircle(center: const Offset(24, 18), radius: 9),
    box: const Rect.fromLTRB(12, 0, 36, 30),
    outline: false,
  ),
  _Phone(
    'pill_dual',
    kind: IslandCutout.pill,
    size: const Size(412, 915),
    top: 44,
    radius: 40,
    camera: const Rect.fromLTRB(166, 10, 246, 34),
    box: const Rect.fromLTRB(162, 0, 250, 38),
  ),
  const _Phone(
    'pill_ios',
    kind: IslandCutout.pill,
    size: Size(393, 852),
    top: 59,
    radius: 55,
    camera: Rect.fromLTWH((393 - 126) / 2, 11, 126, 37),
    ios: true,
  ),
  const _Phone(
    'notch_android',
    kind: IslandCutout.notch,
    size: Size(393, 873),
    top: 34,
    radius: 36,
    camera: Rect.fromLTRB(111, 0, 282, 32),
    box: Rect.fromLTRB(111, 0, 282, 32),
  ),
  const _Phone(
    'notch_ios',
    kind: IslandCutout.notch,
    size: Size(390, 844),
    top: 47,
    radius: 44,
    camera: Rect.fromLTWH(90, 0, 210, 34),
    ios: true,
  ),
  const _Phone(
    'iphone_13',
    kind: IslandCutout.notch,
    size: Size(390, 844),
    top: 47,
    radius: 44,
    camera: Rect.fromLTWH((390 - 162) / 2, 0, 162, 33),
    ios: true,
    model: 'iPhone14,5',
  ),
  const _Phone(
    'iphone_16_pro',
    kind: IslandCutout.pill,
    size: Size(402, 874),
    top: 62,
    radius: 55,
    camera: Rect.fromLTWH((402 - 126) / 2, 14, 126, 37),
    ios: true,
    model: 'iPhone17,1',
  ),
  const _Phone(
    'none_android',
    kind: IslandCutout.none,
    size: Size(360, 780),
    top: 0,
    radius: 24,
    camera: null,
  ),
  const _Phone(
    'none_ios',
    kind: IslandCutout.none,
    size: Size(375, 667),
    top: 20,
    radius: 0,
    camera: null,
    ios: true,
  ),
];

final _ctxProvider = StateProvider<IslandContext>(
  (ref) => _ctx(MobileTab.home),
);
final _voiceProvider = StateProvider<IslandVoice>((ref) => _voice());

IslandContext _ctx(int tab, {bool patient = false}) => (
  tab: tab,
  queue: (
    glance: (seen: 5, total: 12, waiting: 3),
    serving: (
      entryId: 'e1',
      name: 'Asha Rao',
      firstName: 'Asha',
      detail: '34 F · Cleaning',
    ),
    up: (
      entryId: 'e2',
      name: 'Ravi Kumar',
      details: 'Root canal',
      waitMinutes: 12,
      isNextInCallOrder: true,
    ),
    nextBooking: DateTime(2026, 11, 15, 16, 30),
    nextBookingName: 'Meera Shah',
  ),
  patient: patient
      ? (
          id: 'p1',
          name: 'Asha Rao',
          firstName: 'Asha',
          ageSex: '34 F',
          lastVisit: DateTime(2026, 11, 2),
          balance: 1500,
        )
      : null,
);

final _level = ValueNotifier<double>(0.6);

IslandVoice _voice({
  bool listening = false,
  String heard = '',
  String? understood,
  bool ready = false,
  VoiceAsk? ask,
}) => IslandVoice(
  available: true,
  listening: listening,
  heard: heard,
  understood: understood,
  ready: ready,
  need: null,
  error: null,
  ask: ask,
  level: _level,
  onTalkStart: () {},
  onTalkEnd: () {},
  onPick: (_) {},
);

class _Overlay extends CustomPainter {
  const _Overlay(this.phone);
  final _Phone phone;

  @override
  void paint(Canvas canvas, Size size) {
    final p = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1
      ..color = const Color(0xFFFF0000);
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Offset.zero & size,
        Radius.circular(phone.radius),
      ).deflate(0.5),
      p,
    );
    final c = phone.camera;
    if (c != null) {
      final r = RRect.fromRectAndRadius(
        c,
        Radius.circular(
          phone.kind == IslandCutout.notch ? 12 : c.shortestSide / 2,
        ),
      );
      canvas.drawRRect(r, Paint()..color = const Color(0xFF3A3A3A));
      canvas.drawRRect(r, p);
    }
  }

  @override
  bool shouldRepaint(_) => false;
}

void main() {
  setUpAll(() async {
    Directory(_out).createSync(recursive: true);
    final loader = FontLoader('Geist');
    for (final w in ['Regular', 'Medium', 'SemiBold', 'Bold']) {
      loader.addFont(rootBundle.load('assets/fonts/Geist/Geist-$w.ttf'));
    }
    await loader.load();
  });

  for (final phone in _phones) {
    testWidgets('island on ${phone.name}', (tester) async {
      await _run(tester, phone);
    });
  }
}

Future<void> _run(WidgetTester tester, _Phone phone) async {
  debugDefaultTargetPlatformOverride = phone.ios
      ? TargetPlatform.iOS
      : TargetPlatform.android;
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(
        const MethodChannel('crudoc/display'),
        (c) async => null,
      );
  DisplayCorners.android.value = phone.radius;
  DisplayCorners.cutouts.value = [
    if (!phone.ios && phone.outline && phone.camera != null) phone.camera!,
  ];
  DisplayCorners.model.value = phone.model;
  DemoSessionService.startDemoSession();

  tester.view.devicePixelRatio = _dpr;
  tester.view.physicalSize = phone.size * _dpr;
  tester.view.viewPadding = FakeViewPadding(top: phone.top * _dpr);
  tester.view.padding = FakeViewPadding(top: phone.top * _dpr);
  final box = phone.box;
  tester.view.displayFeatures = [
    if (box != null)
      DisplayFeature(
        bounds: box,
        type: DisplayFeatureType.cutout,
        state: DisplayFeatureState.unknown,
      ),
  ];
  addTearDown(() {
    tester.view.reset();
    debugDefaultTargetPlatformOverride = null;
    DemoSessionService.endDemoSession();
  });

  final boundary = GlobalKey();
  var gen = 0;
  late IslandGeometry geo;

  Future<void> mount({IslandContext? context_}) async {
    gen++;
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(milliseconds: 50));
    await tester.pumpWidget(
      ProviderScope(
        key: ValueKey(gen),
        overrides: [
          islandContextProvider.overrideWith(
            (ref) => context_ ?? ref.watch(_ctxProvider),
          ),
        ],
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: ThemeData(fontFamily: 'Geist'),
          home: RepaintBoundary(
            key: boundary,
            child: Consumer(
              builder: (context, ref, _) {
                geo = IslandGeometry.of(context);
                final below = phone.top + geo.reserveTop;
                return Stack(
                  children: [
                    Positioned.fill(
                      child: Container(color: const Color(0xFFF2F2F7)),
                    ),
                    for (var i = 0; i < 4; i++)
                      Positioned(
                        left: 16,
                        right: 16,
                        top: below + 8 + i * 110,
                        height: 90,
                        child: Container(
                          decoration: BoxDecoration(
                            color: const Color(0xFFD8D8DE),
                            borderRadius: BorderRadius.circular(24),
                          ),
                        ),
                      ),
                    Positioned.fill(
                      child: MobileIsland(
                        voice: ref.watch(_voiceProvider),
                        navContext: () => context,
                      ),
                    ),
                    Positioned.fill(
                      child: IgnorePointer(
                        child: CustomPaint(painter: _Overlay(phone)),
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 100));
  }

  ProviderContainer container() =>
      ProviderScope.containerOf(tester.element(find.byType(MobileIsland)));

  final frames = <String>[];
  Future<void> shot(String name) async {
    frames.add(name);
    await tester.runAsync(() async {
      final ro =
          boundary.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final img = await ro.toImage(pixelRatio: _dpr);
      final bd = await img.toByteData(format: ui.ImageByteFormat.png);
      File(
        '$_out/${phone.name}_$name.png',
      ).writeAsBytesSync(bd!.buffer.asUint8List());
    });
  }

  Future<void> settle() async {
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));
  }

  /// No label of the settled island touches the camera or leaves the screen.
  void expectClear(String state) {
    final camera = phone.camera;
    final texts = find.descendant(
      of: find.byType(MobileIsland),
      matching: find.byType(RichText),
    );
    for (final e in texts.evaluate()) {
      final ro = e.renderObject! as RenderBox;
      final rect = MatrixUtils.transformRect(
        ro.getTransformTo(null),
        Offset.zero & ro.size,
      );
      // Invisible size-holders aren't painted.
      var hidden = false;
      e.visitAncestorElements((a) {
        final w = a.widget;
        if (w is Visibility && !w.visible) hidden = true;
        return !hidden;
      });
      if (hidden) continue;
      final text = (e.widget as RichText).text.toPlainText();
      expect(rect.left, greaterThanOrEqualTo(0), reason: '$state "$text"');
      expect(
        rect.right,
        lessThanOrEqualTo(phone.size.width),
        reason: '$state "$text"',
      );
      if (camera != null) {
        expect(
          rect.overlaps(camera),
          isFalse,
          reason: '$state "$text" $rect under camera $camera',
        );
      }
    }
  }

  // rest, live and idle
  await mount();
  await settle();
  expect(geo.kind, phone.kind);
  final camera = phone.camera;
  if (camera != null) {
    // The resting shape covers the whole camera.
    final r = geo.restRect.inflate(0.01);
    expect(
      r.left <= camera.left &&
          r.right >= camera.right &&
          r.top <= camera.top &&
          r.bottom >= camera.bottom,
      isTrue,
      reason: 'rest $r does not cover $camera',
    );
  }
  expectClear('rest');
  await shot('rest');

  await mount(
    context_: (
      tab: MobileTab.home,
      queue: (
        glance: null,
        serving: null,
        up: null,
        nextBooking: null,
        nextBookingName: null,
      ),
      patient: null,
    ),
  );
  await settle();
  await shot('idle');

  // open and close, frame by frame
  Future<void> frameRun(String prefix) async {
    await tester.pump();
    var t = 0;
    for (final at in [50, 100, 150, 200]) {
      await tester.pump(Duration(milliseconds: at - t));
      t = at;
      await shot('$prefix$at');
    }
    await settle();
  }

  Future<void> tapRest() =>
      tester.tapAt(geo.restRect.center + const Offset(0, 2));

  await mount();
  await tester.pump(const Duration(milliseconds: 600));
  await tapRest();
  await frameRun('open');
  expectClear('peek');
  await shot('peek');
  // A tap anywhere else closes it.
  await tester.tapAt(Offset(phone.size.width / 2, phone.size.height - 40));
  await frameRun('close');
  await shot('closed');

  // the other grown states
  await mount();
  container().read(_voiceProvider.notifier).state = _voice(
    listening: true,
    heard: 'book a cleaning for asha tomorrow at',
  );
  await settle();
  expectClear('listening');
  await shot('listening');

  await mount();
  container().read(_voiceProvider.notifier).state = _voice(
    ask: VoiceAsk(
      prompt: 'Book Asha for 4:30 tomorrow?',
      options: const [VoiceChoice('Yes'), VoiceChoice('No')],
      onPick: (_) async {},
    ),
  );
  await settle();
  expectClear('ask');
  await shot('ask');

  await mount();
  AppNotices.show(
    AppNotice(text: 'Visit marked done', actionLabel: 'Undo', onAction: () {}),
  );
  await settle();
  expectClear('notice');
  await shot('notice');
  AppNotices.clear();
  await tester.pump(const Duration(seconds: 1));
  debugDefaultTargetPlatformOverride = null;
}
