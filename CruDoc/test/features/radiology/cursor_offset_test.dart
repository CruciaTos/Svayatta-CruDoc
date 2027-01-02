import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

import 'package:doctor_management_app/core/clinic/clinic_access.dart';
import 'package:doctor_management_app/core/clinic/clinic_session.dart';
import 'package:doctor_management_app/features/dashboard/data/providers/doctor_identity_provider.dart';
import 'package:doctor_management_app/features/dental/domain/tooth_numbering.dart';
import 'package:doctor_management_app/features/dental/presentation/providers/dental_desktop_providers.dart';
import 'package:doctor_management_app/features/radiology/data/radiology_models.dart';
import 'package:doctor_management_app/features/radiology/data/radiology_providers.dart';
import 'package:doctor_management_app/features/radiology/data/radiology_repository.dart';
import 'package:doctor_management_app/features/radiology/viewer/viewer_prefs.dart';
import 'package:doctor_management_app/features/radiology/viewer/viewport.dart';
import 'package:doctor_management_app/features/radiology/viewer/viewer_screen.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

import '../../patients/patients_fixtures.dart' show loadGoldenFonts;

class _Repo implements RadiologyRepository {
  _Repo(this.dir, this.saved);

  final Directory dir;
  RadStudy saved;

  @override
  Future<List<RadStudy>> studies(String doctorId) async => [saved];
  @override
  Future<RadStudy?> study(String id) async => saved;
  @override
  Future<void> saveStudy(String doctorId, RadStudy s) async => saved = s;
  @override
  Future<Directory> studyDir(String doctorId, String studyId) async => dir;
  @override
  Future<File> fileOf(String doctorId, String studyId, String path) async =>
      File(p.join(dir.path, path));
  @override
  Future<List<RadReport>> reports(String doctorId) async => const [];
  @override
  Future<List<RadTemplate>> templates(String doctorId) async => const [];
  @override
  Future<List<RadPhrase>> phrases(String doctorId) async => const [];
  @override
  Future<RadSettings> settings(String doctorId) async => const RadSettings(
    viewer: {
      RadViewerPrefs.cursorOffsetKey: true,
      RadViewerPrefs.cursorOffsetDistKey: 80.0,
    },
  );
  @override
  Future<void> saveSettings(String doctorId, RadSettings s) async {}
  @override
  Future<void> addAudit(String doctorId, RadAuditEvent e) async {}
  @override
  Future<bool?> isSynced(String id) async => true;
  @override
  dynamic noSuchMethod(Invocation i) =>
      throw UnimplementedError('${i.memberName}');
}

/// Photographs each step with `--dart-define=OUT=dir`.
const _out = String.fromEnvironment('OUT');

void main() {
  testWidgets('with the cursor offset Register draws at the ring', (t) async {
    await loadGoldenFonts();
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    t.view
      ..physicalSize = const Size(412, 915)
      ..devicePixelRatio = 1;
    addTearDown(t.view.reset);
    SharedPreferences.setMockInitialValues({});
    final dir = Directory.systemTemp.createTempSync('phone_panel');
    addTearDown(() => dir.deleteSync(recursive: true));
    await t.runAsync(() async {
      final rec = ui.PictureRecorder();
      Canvas(rec).drawRect(
        const Rect.fromLTWH(0, 0, 90, 120),
        Paint()
          ..shader = ui.Gradient.linear(
            Offset.zero,
            const Offset(90, 120),
            const [Color(0xFF202020), Color(0xFFB0B0B0)],
          ),
      );
      final image = await rec.endRecording().toImage(90, 120);
      final png = await image.toByteData(format: ui.ImageByteFormat.png);
      File(
        p.join(dir.path, 'x.png'),
      ).writeAsBytesSync(png!.buffer.asUint8List());
    });
    Future<void> settle() async {
      for (var i = 0; i < 8; i++) {
        await t.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 40)),
        );
        await t.pump(const Duration(milliseconds: 150));
      }
    }

    final study = RadStudy.fromJson({
      'id': 's',
      'patientId': 'p',
      'patientName': 'Test Patient',
      'modality': 'iopa',
      'studyDate': DateTime(2026, 12, 20).millisecondsSinceEpoch,
      'images': [
        {
          'id': 'i',
          'path': 'x.png',
          'kind': 'raster',
          'width': 90,
          'height': 120,
        },
      ],
    });
    final repo = _Repo(dir, study);
    final edge = GlobalKey();
    await t.pumpWidget(
      ProviderScope(
        overrides: [
          clinicAccessProvider.overrideWith(
            (_) => Stream.value(ClinicAccess.owner('d')),
          ),
          radiologyRepositoryProvider.overrideWithValue(repo),
          radDoctorIdProvider.overrideWithValue('d'),
          radDocsVersionProvider.overrideWith((_) => Stream.value(1)),
          radReferrersProvider.overrideWith((_) async => const []),
          doctorIdentityProvider.overrideWithValue(const DoctorIdentity()),
          toothNumberingProvider.overrideWith((_) async => ToothNumbering.fdi),
          dentalDoctorIdProvider.overrideWithValue('d'),
        ],
        child: RepaintBoundary(
          key: edge,
          child: MaterialApp(
            theme: CruTheme.day(),
            home: RadViewerScreen(studyId: 's', initialStudy: study),
          ),
        ),
      ),
    );
    await settle();
    Future<void> tap(String label) async {
      await t.tap(find.text(label).last);
      await settle();
    }

    Future<void> shot(String name) async {
      if (_out.isEmpty) return;
      await t.runAsync(() async {
        final img =
            await (edge.currentContext!.findRenderObject()!
                    as RenderRepaintBoundary)
                .toImage(pixelRatio: 2);
        final b = await img.toByteData(format: ui.ImageByteFormat.png);
        Directory(_out).createSync(recursive: true);
        File(
          p.join(_out, '$name.png'),
        ).writeAsBytesSync(b!.buffer.asUint8List());
      });
    }

    final view = find.byType(RadViewport);
    final pane = t.widget<RadViewport>(view).pane;
    final origin = t.getTopLeft(view);
    List<RadAnnotation> marks() => t.widget<RadViewport>(view).annotations;
    Offset end(RadAnnotation a, int i) =>
        origin + pane.pointToScreen(a.points[i]);
    void near(Offset a, Offset b) =>
        expect((a - b).distance, lessThan(0.6), reason: '$a is not $b');
    const gap = Offset(0, -80);

    expect(find.text('Register'), findsOneWidget);
    // The ring is there at once, with no tool picked. Dragging its dot aims
    // it; a finger anywhere else still moves the image.
    await shot('0_opened');
    expect(pane.cursor, isNotNull);
    final ring0 = pane.cursor!;
    final pan0 = pane.pan;
    final dot0 = origin + ring0 + gap * -1;
    await t.dragFrom(dot0, const Offset(30, 24));
    await settle();
    near(pane.cursor!, ring0 + const Offset(30, 24));
    expect(pane.pan, pan0);
    await t.dragFrom(dot0 + const Offset(-90, 60), const Offset(40, 0));
    await settle();
    near(pane.cursor!, ring0 + const Offset(30, 24));
    expect(pane.pan, isNot(pan0));
    // A double tap on the dot still fits the image.
    for (var i = 0; i < 2; i++) {
      await t.tapAt(dot0 + const Offset(30, 24));
      await t.pump(const Duration(milliseconds: 60));
    }
    await settle();
    expect(pane.pan, Offset.zero);
    expect(marks(), isEmpty);
    // Off and on again from the bar.
    await tap('Adjust');
    await tap('Offset');
    expect(pane.cursor, isNull);
    await tap('Offset');
    expect(pane.cursor, isNotNull);
    await shot('0_adjust');
    // The message about it has gone.
    await t.pump(const Duration(seconds: 6));
    await settle();
    await tap('Measure');
    await tap('Length');
    await shot('1_ready');
    expect(pane.cursor, isNotNull);

    final register = find.text('Register');
    final from = t.getCenter(view) + const Offset(-60, 40);
    final to = from + const Offset(110, 30);

    // The finger moves freely: it only aims.
    final g = await t.startGesture(from, pointer: 21);
    await g.moveBy(const Offset(40, 60));
    await g.moveTo(from);
    await t.pump();
    near(origin + pane.cursor!, from + gap);
    expect(pane.draft, isNull);
    expect(marks(), isEmpty);

    // Register held while the finger slides draws from ring to ring.
    final r = await t.startGesture(t.getCenter(register), pointer: 22);
    await t.pump(const Duration(milliseconds: 300));
    await g.moveTo(from + const Offset(50, 10));
    await t.pump(const Duration(milliseconds: 300));
    await shot('2_drawing');
    await g.moveTo(to);
    await r.up();
    await g.moveBy(const Offset(0, 50));
    await g.up();
    await settle();
    await shot('3_drawn');
    near(end(marks().single, 0), from + gap);
    near(end(marks().single, 1), to + gap);

    // Tapped at each end, with the finger lifted in between.
    final a1 = from + const Offset(0, 90);
    await t.tapAt(a1);
    await t.tap(register);
    await settle();
    expect(marks(), hasLength(1));
    expect(pane.draft, isNotNull);
    final h = await t.startGesture(a1 + const Offset(60, 20), pointer: 23);
    await h.moveTo(a1 + const Offset(90, 20));
    await h.up();
    await t.pump();
    expect(marks(), hasLength(1));
    await t.tap(register);
    await settle();
    expect(marks(), hasLength(2));
    near(end(marks().last, 0), a1 + gap);
    near(end(marks().last, 1), a1 + const Offset(90, 20) + gap);

    // Tapped twice on one spot: nothing is left behind.
    await t.tapAt(from + const Offset(0, 30));
    await t.tap(register);
    await t.pump(const Duration(seconds: 1));
    await t.tap(register);
    await settle();
    expect(pane.draft, isNull);
    expect(marks(), hasLength(2));

    // The slider moves the finger dot; the ring stays.
    final ring = pane.cursor!;
    t.widget<Slider>(find.byType(Slider).last).onChanged!(120);
    await settle();
    near(pane.cursor!, ring);
    await shot('4_wider');
    // Two fingers pinch; they never draw.
    final a = await t.startGesture(from, pointer: 7);
    final b = await t.startGesture(from + const Offset(80, 0), pointer: 8);
    await b.moveBy(const Offset(20, 0));
    await a.up();
    await b.up();
    await settle();
    expect(marks(), hasLength(2));

    // Points, and a pen line.
    await tap('Angle');
    for (final at in const [Offset(0, 0), Offset(70, 0), Offset(70, 70)]) {
      await t.tapAt(from + at);
      await t.tap(register);
      await t.pump(const Duration(seconds: 1));
    }
    await settle();
    expect(marks(), hasLength(3));
    expect(marks().last.points, hasLength(3));

    // ── Points already there ──
    await tap('Length');
    final pen0 = t.widget<RadViewport>(view).pane.pen!;
    const gap2 = Offset(0, -120);
    // A test's taps all carry the time zero; these tell one from two.
    var clock = const Duration(minutes: 1);
    Future<void> press() async {
      final g = await t.createGesture(pointer: 61);
      await g.down(t.getCenter(register), timeStamp: clock);
      await g.up(timeStamp: clock + const Duration(milliseconds: 30));
      clock += const Duration(milliseconds: 120);
      await t.pump(const Duration(milliseconds: 120));
    }

    Future<void> rest() {
      clock += const Duration(seconds: 1);
      return t.pump(const Duration(seconds: 1));
    }

    final first = marks().first;
    final other = end(first, 1);
    // A little off the point: one tap picks it up, and the ring goes to it.
    await t.tapAt(end(first, 0) - gap2 + const Offset(6, -4));
    await rest();
    expect(pen0.onPoint, isTrue);
    expect(find.textContaining('pick this point up'), findsOneWidget);
    await settle();
    await shot('5_on_point');
    await press();
    await settle();
    expect(pen0.carrying, isTrue);
    expect(marks(), hasLength(3));
    expect(pane.draft, isNull);
    near(origin + pane.cursor!, end(first, 0));
    expect(t.widget<RadViewport>(view).selectedId, first.id);
    // Carried with the finger, from wherever it is put down.
    final was = end(first, 0);
    await t.dragFrom(from + const Offset(90, 30), const Offset(25, 45));
    await settle();
    await shot('6_carrying');
    near(end(marks().first, 0), was + const Offset(25, 45));
    near(end(marks().first, 1), other);
    // The slider and a pinch leave it in hand.
    t.widget<Slider>(find.byType(Slider).last).onChanged!(110);
    await settle();
    t.widget<Slider>(find.byType(Slider).last).onChanged!(120);
    await settle();
    expect(pen0.carrying, isTrue);
    near(end(marks().first, 0), was + const Offset(25, 45));
    final scale0 = pane.scale;
    final p1 = await t.startGesture(from, pointer: 51);
    final p2 = await t.startGesture(from + const Offset(80, 0), pointer: 52);
    await p2.moveBy(const Offset(30, 0));
    await p1.up();
    await p2.up();
    await settle();
    expect(pane.scale, greaterThan(scale0));
    expect(pen0.carrying, isTrue);
    near(end(marks().first, 0), origin + pane.cursor!);
    // Back to where it was, for what follows.
    await t.tap(find.bySemanticsLabel('Undo'));
    await settle();
    expect(pen0.carrying, isFalse);
    pane.fit();
    await t.pump();
    final was2 = end(marks().first, 0);
    await t.tapAt(was2 - gap2);
    await rest();
    await press();
    await rest();
    await t.dragFrom(from + const Offset(90, 30), const Offset(25, 45));
    await settle();
    near(end(marks().first, 0), was2 + const Offset(25, 45));
    // The next tap puts it down; the finger then only aims.
    await press();
    await rest();
    expect(pen0.carrying, isFalse);
    await t.dragFrom(from + const Offset(90, 30), const Offset(20, 20));
    await settle();
    near(end(marks().first, 0), was2 + const Offset(25, 45));
    // One step to undo.
    await t.tap(find.bySemanticsLabel('Undo'));
    await settle();
    near(end(marks().first, 0), was2);
    expect(marks(), hasLength(3));

    // Held and slid, it is dragged and let go.
    await t.tapAt(was2 - gap2);
    await rest();
    final hold = await t.startGesture(t.getCenter(register), pointer: 41);
    final slide = await t.startGesture(was2 - gap2, pointer: 42);
    await slide.moveBy(const Offset(10, 10));
    await slide.moveBy(const Offset(10, 10));
    await hold.up();
    await slide.up();
    await settle();
    expect(pen0.carrying, isFalse);
    near(end(marks().first, 0), was2 + const Offset(20, 20));
    await t.tap(find.bySemanticsLabel('Undo'));
    await settle();

    // Undone while in hand, it goes back and is let go.
    await t.tapAt(was2 - gap2);
    await rest();
    await press();
    await rest();
    await t.dragFrom(from, const Offset(30, 0));
    await settle();
    expect(pen0.carrying, isTrue);
    await t.tap(find.bySemanticsLabel('Undo'));
    await settle();
    expect(pen0.carrying, isFalse);
    near(end(marks().first, 0), was2);

    // Two taps on a point leave it and start a new line there.
    await t.tapAt(was2 - gap2);
    await rest();
    await press();
    await press();
    await settle();
    expect(pen0.carrying, isFalse);
    expect(pane.draft, isNotNull);
    near(end(marks().first, 0), was2);
    await shot('7_new_here');
    await t.tapAt(was2 - gap2 + const Offset(20, 70));
    await rest();
    await press();
    await settle();
    expect(marks(), hasLength(4));
    near(end(marks().first, 0), was2);
    near(end(marks().last, 0), was2);
    near(end(marks().last, 1), was2 + const Offset(20, 70));
    await t.tap(find.bySemanticsLabel('Undo'));
    await settle();
    expect(marks(), hasLength(3));
    await tap('Draw');
    await tap('Pen');
    await t.tapAt(from + const Offset(20, -60));
    final pen = await t.startGesture(t.getCenter(register), pointer: 31);
    // Put down elsewhere, the finger takes the ring from where it was.
    final f = await t.startGesture(from + const Offset(0, 60), pointer: 32);
    await f.moveBy(const Offset(15, 10));
    await f.moveBy(const Offset(15, 10));
    await pen.up();
    await f.up();
    await settle();
    expect(marks(), hasLength(4));
    near(end(marks().last, 0), from + const Offset(20, -60 - 120));
    near(end(marks().last, 2), from + const Offset(50, -40 - 120));

    await tap('Move');
    expect(pane.cursor, isNotNull);

    debugDefaultTargetPlatformOverride = null;
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 5));
  });
}
