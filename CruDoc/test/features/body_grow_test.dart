import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
// The stand-in page needs it; it always comes with flutter_inappwebview.
// ignore: depend_on_referenced_packages
import 'package:flutter_inappwebview_platform_interface/flutter_inappwebview_platform_interface.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:doctor_management_app/core/clinic/clinic_access.dart';
import 'package:doctor_management_app/core/clinic/clinic_session.dart';
import 'package:doctor_management_app/core/models/doctor_specialty.dart';
import 'package:doctor_management_app/features/dental/presentation/providers/dental_desktop_providers.dart';
import 'package:doctor_management_app/features/dental/records/dental_records_repo.dart';
import 'package:doctor_management_app/features/inventory/data/providers/inventory_providers.dart';
import 'package:doctor_management_app/features/inventory/data/repo/inventory_repository.dart';
import 'package:doctor_management_app/features/therapy/body/body_asset_server.dart';
import 'package:doctor_management_app/features/therapy/presentation/body_studio_screen.dart';
import 'package:doctor_management_app/features/therapy/presentation/widgets/body_chart_card.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

import '../patients/patients_fixtures.dart';

/// The Body chart card grows into the full screen and goes back, with one live
/// 3D page all the way. The page itself is a stand-in here.
/// Pictures: --dart-define=OUT=dir
const _out = String.fromEnvironment('OUT');

class _Repo extends DentalRecordsRepository {
  @override
  Future<List<DentalRecord>> forPatient(String d, String p, String k) async =>
      [];

  @override
  Future<List<DentalRecord>> all(String d, String kind) async => [];

  @override
  Future<void> save(String doctorId, DentalRecord r) async {}
}

class _Stock implements InventoryRepository {
  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

/// Every page made, and everything asked of it.
final _pages = <_Page>[];

class _Platform extends InAppWebViewPlatform {
  @override
  PlatformInAppWebViewWidget createPlatformInAppWebViewWidget(
    PlatformInAppWebViewWidgetCreationParams params,
  ) => _Web(params);

  @override
  PlatformInAppWebViewController createPlatformInAppWebViewController(
    PlatformInAppWebViewControllerCreationParams params,
  ) => _Page(params);
}

class _Web extends PlatformInAppWebViewWidget {
  _Web(super.params) : super.implementation();

  @override
  Widget build(BuildContext context) => _Picture(params);

  @override
  T controllerFromPlatform<T>(PlatformInAppWebViewController c) =>
      params.controllerFromPlatform!(c) as T;

  @override
  void dispose() {}
}

class _Page extends PlatformInAppWebViewController {
  _Page(super.params) : super.implementation();

  late Function _say;
  final asked = <String>[];
  Size size = Size.zero;
  Size? held;

  void say(Map<String, Object?> m) => _say([jsonEncode(m)]);

  @override
  void addJavaScriptHandler({
    required String handlerName,
    required Function callback,
  }) => _say = callback;

  @override
  Future<dynamic> evaluateJavascript({
    required String source,
    ContentWorld? contentWorld,
  }) async {
    asked.add(source);
    if (source.startsWith('body.grow(')) held = size;
  }

  @override
  void dispose({bool isKeepAlive = false}) {}
}

class _Picture extends StatefulWidget {
  const _Picture(this.params);

  final PlatformInAppWebViewWidgetCreationParams params;

  @override
  State<_Picture> createState() => _PictureState();
}

class _PictureState extends State<_Picture> {
  final page = _Page(
    const PlatformInAppWebViewControllerCreationParams(id: 'x'),
  );

  @override
  void initState() {
    super.initState();
    _pages.add(page);
    widget.params.onWebViewCreated?.call(
      widget.params.controllerFromPlatform!(page),
    );
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      page.size = box.biggest;
      return CustomPaint(painter: _Grid(), size: box.biggest);
    },
  );
}

class _Grid extends CustomPainter {
  @override
  void paint(Canvas canvas, Size s) {
    canvas.drawRect(Offset.zero & s, Paint()..color = const Color(0xFFDDE6FF));
    final p = Paint()..color = const Color(0xFF7088CC);
    for (var x = 0.0; x < s.width; x += 40) {
      canvas.drawLine(Offset(x, 0), Offset(x, s.height), p);
    }
    for (var y = 0.0; y < s.height; y += 40) {
      canvas.drawLine(Offset(0, y), Offset(s.width, y), p);
    }
  }

  @override
  bool shouldRepaint(_) => false;
}

void main() {
  final patient = fixturePatients.firstWhere((p) => p.id == 'p_soham');

  Future<void> run(
    WidgetTester t,
    Size size,
    String name, {
    bool still = false,
  }) async {
    InAppWebViewPlatform.instance = _Platform();
    _pages.clear();
    if (_out.isNotEmpty) await loadGoldenFonts();
    await t.runAsync(BodyAssetServer.ensureStarted);
    t.view.physicalSize = size;
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final key = GlobalKey();
    await t.pumpWidget(
      ProviderScope(
        overrides: [
          ...patientsOverrides(
            patients: fixturePatients,
            visits: const [],
            specialty: DoctorSpecialtyType.physiotherapy,
          ),
          clinicAccessProvider.overrideWith(
            (_) => Stream.value(ClinicAccess.owner('d', clinical: true)),
          ),
          activeClinicProvider.overrideWith((_) => Stream.value(null)),
          inventoryRepositoryProvider.overrideWithValue(_Stock()),
          dentalDoctorIdProvider.overrideWithValue('d'),
          dentalRecordsRepoProvider.overrideWithValue(_Repo()),
          patientRecordsProvider.overrideWith(
            (_, k) async => [
              if (k.kind == RecKind.muscleChart)
                DentalRecord.create('p_soham', RecKind.muscleChart, {
                  'findings': [
                    {
                      'id': 'soleus_r',
                      'status': 'affected',
                      'condition': 'Strain',
                      'pain': 3,
                    },
                  ],
                }),
            ],
          ),
        ],
        child: RepaintBoundary(
          key: key,
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: CruTheme.day(),
            home: Scaffold(
              body: ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  const SizedBox(height: 120, child: Text('Patient')),
                  BodyChartCard(patient: patient),
                  const SizedBox(height: 900),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    var n = 0;
    Future<void> snap(String what) async {
      if (_out.isEmpty) return;
      await t.runAsync(() async {
        final box =
            key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
        final image = await box.toImage();
        final png = await image.toByteData(format: ui.ImageByteFormat.png);
        final at = '${n++}'.padLeft(2, '0');
        File('$_out/${name}_${at}_$what.png')
          ..createSync(recursive: true)
          ..writeAsBytesSync(png!.buffer.asUint8List());
      });
    }

    for (var i = 0; i < 4; i++) {
      await t.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await t.pump(const Duration(milliseconds: 50));
    }
    await snap('first');
    expect(_pages, hasLength(1));
    final page = _pages.single;
    page.say({'type': 'ready', 'treatments': [], 'areas': []});
    await t.pump();
    await t.pump(const Duration(milliseconds: 300));
    expect(page.asked.where((s) => s.startsWith('body.mini(')), hasLength(1));
    expect(page.asked.any((s) => s.startsWith('body.findings(')), isTrue);
    await snap('card');

    Rect web() => t.getRect(find.byType(_Picture));
    final inCard = web();

    if (still) {
      for (var round = 0; round < 2; round++) {
        await t.tap(
          find
              .byWidgetPredicate(
                (w) =>
                    w is Semantics &&
                    w.properties.label == '3D body, full screen',
              )
              .first,
        );
        for (var i = 0; i < 3; i++) {
          await t.pump();
        }
        expect(web(), _offset(size) & _full(size));
        page.say({'type': 'back'});
        for (var i = 0; i < 3; i++) {
          await t.pump();
        }
        expect(find.byType(BodyStudioScreen), findsNothing);
        expect(web(), inCard);
        expect(_pages, hasLength(1));
      }
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(seconds: 2));
      return;
    }

    for (var round = 0; round < 2; round++) {
      await t.tap(
        find
            .byWidgetPredicate(
              (w) =>
                  w is Semantics &&
                  w.properties.label == '3D body, full screen',
            )
            .first,
      );
      for (var i = 0; i < 3; i++) {
        await t.pump();
        expect(find.byType(_Picture), findsOneWidget, reason: 'never hidden');
      }
      await snap('held');
      // Still at the card's corner, however long the page needs.
      expect(web().topLeft, inCard.topLeft);
      expect(web().size, _full(size));
      await t.pump(const Duration(milliseconds: 100));
      expect(web().topLeft, inCard.topLeft);
      page.say({'type': 'grown'});
      await t.pump();
      await t.pump();
      var last = web().topLeft.dy;
      for (var ms = 0; ms < 480; ms += 60) {
        await t.pump(const Duration(milliseconds: 60));
        expect(web().topLeft.dy, lessThanOrEqualTo(last));
        last = web().topLeft.dy;
        await snap('open');
      }
      await t.pump(const Duration(milliseconds: 80));
      expect(web(), _offset(size) & _full(size));
      expect(_pages, hasLength(1), reason: 'the page is never loaded again');
      expect(find.byType(BodyStudioScreen), findsOneWidget);
      await snap('full');

      page.say({'type': 'back'});
      await t.pump();
      await t.pump(const Duration(milliseconds: 100));
      // Still, until the page moves too.
      expect(web(), _offset(size) & _full(size));
      final shrink = page.asked.lastWhere((s) => s.startsWith('body.shrink('));
      final o =
          jsonDecode(shrink.substring(12, shrink.length - 1))
              as Map<String, dynamic>;
      final card = t.getSize(find.byType(BodyChartCard, skipOffstage: false));
      expect(
        o['h'] * _full(size).height,
        closeTo(size.width > 820 ? 640 : 420, .01),
      );
      expect(o['w'] * _full(size).width, lessThanOrEqualTo(card.width + .01));
      page.say({'type': 'faced', 'back': true, 'look': 'atlas'});
      await t.pump();
      for (var ms = 0; ms < 480; ms += 60) {
        await t.pump(const Duration(milliseconds: 60));
        await snap('back');
      }
      await t.pump(const Duration(milliseconds: 60));
      await t.pump(const Duration(milliseconds: 60));
      await t.pump();
      expect(find.byType(BodyStudioScreen), findsNothing);
      expect(web(), inCard);
      expect(_pages, hasLength(1), reason: 'the page is never loaded again');
      expect(bodyStudioOpen.value, isFalse);
      await snap('again');
    }
    // Leaving halfway in.
    await t.tap(
      find
          .byWidgetPredicate(
            (w) =>
                w is Semantics && w.properties.label == '3D body, full screen',
          )
          .first,
    );
    await t.pump();
    await t.pump();
    page.say({'type': 'grown'});
    await t.pump();
    await t.pump(const Duration(milliseconds: 80));
    await t.binding.handlePopRoute();
    await t.pumpAndSettle(const Duration(milliseconds: 40));
    expect(find.byType(BodyStudioScreen), findsNothing);
    expect(web(), inCard);
    expect(_pages, hasLength(1));
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 2));
  }

  testWidgets('with animations off it is there at once, and back at once', (
    t,
  ) async {
    t.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(t.platformDispatcher.clearAccessibilityFeaturesTestValue);
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (_) async => Directory.systemTemp.path,
    );
    await run(t, const Size(393, 852), 'still', still: true);
  }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

  for (final (name, size, platform) in [
    ('phone', const Size(393, 852), TargetPlatform.iOS),
    ('small', const Size(360, 640), TargetPlatform.android),
    ('tablet', const Size(1180, 820), TargetPlatform.iOS),
    ('pc', const Size(1360, 860), TargetPlatform.windows),
  ]) {
    testWidgets('the card grows into the full screen and back: $name', (
      t,
    ) async {
      t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('plugins.flutter.io/path_provider'),
        (_) async => Directory.systemTemp.path,
      );
      await run(t, size, name);
    }, variant: TargetPlatformVariant.only(platform));
  }
}

Offset _offset(Size s) => Offset(0, s.width > 820 ? 52 : 0);
Size _full(Size s) => Size(s.width, s.height - _offset(s).dy);
