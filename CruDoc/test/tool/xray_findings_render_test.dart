import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

import 'package:doctor_management_app/core/clinic/clinic_access.dart';
import 'package:doctor_management_app/core/clinic/clinic_models.dart';
import 'package:doctor_management_app/core/clinic/clinic_permission.dart';
import 'package:doctor_management_app/core/clinic/clinic_session.dart';
import 'package:doctor_management_app/features/dashboard/data/providers/doctor_identity_provider.dart';
import 'package:doctor_management_app/features/dental/domain/tooth_numbering.dart';
import 'package:doctor_management_app/features/dental/presentation/desktop/chart/tooth_textures.dart';
import 'package:doctor_management_app/features/dental/presentation/providers/dental_desktop_providers.dart';
import 'package:doctor_management_app/features/dental/records/dental_records_repo.dart';
import 'package:doctor_management_app/features/radiology/ai/rad_ai.dart';
import 'package:doctor_management_app/features/radiology/ai/xray_ai_server.dart';
import 'package:doctor_management_app/features/radiology/ai/xray_send.dart';
import 'package:doctor_management_app/features/radiology/data/radiology_models.dart';
import 'package:doctor_management_app/features/radiology/data/radiology_providers.dart';
import 'package:doctor_management_app/features/radiology/data/radiology_repository.dart';
import 'package:doctor_management_app/features/radiology/data/tooth_marks.dart';
import 'package:doctor_management_app/features/radiology/presentation/reports/report_editor_screen.dart';
import 'package:doctor_management_app/features/radiology/presentation/reports/report_pdf.dart';
import 'package:doctor_management_app/features/radiology/presentation/reports/report_share.dart';
import 'package:doctor_management_app/features/radiology/viewer/finding_dialog.dart';
import 'package:doctor_management_app/features/radiology/viewer/side_panel.dart';
import 'package:doctor_management_app/features/radiology/viewer/viewer_screen.dart';
import 'package:doctor_management_app/features/radiology/viewer/viewport.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

/// Photographs findings on an X-ray: the viewer, the marking window, the
/// report and both PDFs, and strips of frames of how findings move. The X-ray
/// is a drawing. Run alone:
///   flutter test test/tool/xray_findings_render_test.dart --dart-define=OUT=dir
/// With --dart-define=XRAY=path the strips use a real X-ray of the training
/// set, its boxes (annotations/instances_val.json beside it) standing in for
/// the AI's answer. The picture is only copied to a temporary folder.
const _out = String.fromEnvironment('OUT');
const _real = String.fromEnvironment('XRAY');

class _Repo implements RadiologyRepository {
  _Repo(this.dir, this.saved);

  final Directory dir;
  RadStudy saved;
  RadReport? report;

  @override
  Future<List<RadStudy>> studies(String doctorId) async => [saved];
  @override
  Future<RadStudy?> study(String id) async => saved;

  /// Set to make writing the study fail.
  var fail = false;
  final audits = <String>[];

  @override
  Future<void> saveStudy(String doctorId, RadStudy s) async {
    if (fail) throw const FileSystemException('disk full');
    saved = s;
  }

  @override
  Future<Directory> studyDir(String doctorId, String studyId) async => dir;
  @override
  Future<File> fileOf(String doctorId, String studyId, String path) async =>
      File(p.join(dir.path, path));
  @override
  Future<List<RadReport>> reports(String doctorId) async => [?report];
  @override
  Future<void> saveReport(String doctorId, RadReport r) async => report = r;
  @override
  Future<List<RadTemplate>> templates(String doctorId) async => const [];
  @override
  Future<List<RadPhrase>> phrases(String doctorId) async => const [];
  @override
  Future<RadSettings> settings(String doctorId) async =>
      const RadSettings(aiEnabled: {'secondRead': true});
  @override
  Future<void> addAudit(String doctorId, RadAuditEvent e) async =>
      audits.add(e.action);
  @override
  Future<bool?> isSynced(String id) async => true;
  @override
  Future<void> saveSettings(String doctorId, RadSettings s) async {}
  @override
  dynamic noSuchMethod(Invocation i) =>
      throw UnimplementedError('${i.memberName}');
}

RadAiFinding _f(
  String id,
  RadAiKind kind,
  String tooth,
  Rect box, {
  double sure = 1,
  String status = 'pending',
  String label = '',
}) => RadAiFinding(
  id: id,
  kind: kind,
  label: label,
  confidence: sure,
  tooth: tooth,
  box: box,
  status: status,
);

RadStudy _study() {
  var s = RadStudy.fromJson({
    'id': 's',
    'patientId': 'p',
    'patientName': 'Test Patient',
    'modality': 'opg',
    'images': [
      {
        'id': 'i',
        'path': 'xray.png',
        'kind': 'raster',
        'width': 1400,
        'height': 700,
      },
    ],
    'studyDate': DateTime(2026, 12, 20).millisecondsSinceEpoch,
    'aiReads': [
      {
        'id': 'r',
        'imageId': 'i',
        'model': 'sample',
        'findings': [
          _f('a', RadAiKind.caries, '46', _box(1, 2), sure: 0.82).toJson(),
          _f('b', RadAiKind.periapical, '36', _box(1, 13), sure: 0.44).toJson(),
        ],
      },
    ],
  });
  s = radWithHandMark(s, 'i', _f('c', RadAiKind.crown, '16', _box(0, 2)));
  s = radWithHandMark(
    s,
    'i',
    _f('d', RadAiKind.impacted, '48', _box(1, 0), label: 'Leaning forward'),
  );
  return s;
}

Rect _box(int row, int i) => Rect.fromLTWH(
  (108 + i * 75) / 1400,
  (row == 0 ? 130 : 360) / 700,
  70 / 1400,
  200 / 700,
);

/// Two rows of tooth shapes: enough to see where marks land.
Future<Uint8List> _xray() async {
  final rec = ui.PictureRecorder();
  final c = Canvas(rec)..drawColor(const Color(0xFF1A1A1A), BlendMode.src);
  for (var row = 0; row < 2; row++) {
    for (var i = 0; i < 16; i++) {
      final r = _box(row, i);
      final px = Rect.fromLTRB(
        r.left * 1400,
        r.top * 700,
        r.right * 1400,
        r.bottom * 700,
      ).deflate(6);
      c.drawRRect(
        RRect.fromRectAndRadius(px, const Radius.circular(24)),
        Paint()..color = const Color(0xFFB0B0B0),
      );
    }
  }
  final image = await rec.endRecording().toImage(1400, 700);
  final b = await image.toByteData(format: ui.ImageByteFormat.png);
  return b!.buffer.asUint8List();
}

class _Ai implements RadAiProvider {
  var answer = Completer<List<RadAiFinding>>();
  var asked = false;

  @override
  bool get connected => true;
  @override
  String get model => 'sample';
  @override
  Future<List<RadAiFinding>> secondRead(
    Uint8List pngPixelsOnly, {
    required String modality,
  }) {
    asked = true;
    return answer.future;
  }
}

/// A study with one hand mark, and what the stand-in AI will answer.
class _Sample {
  _Sample(this.study, this.answer);

  final RadStudy study;
  final List<RadAiFinding> answer;

  RadAiFinding _of(String id) => answer.firstWhere((f) => f.id == id);
  Rect box(String id) => _of(id).box!;

  /// The words on [id]'s card: each sample finding has its own.
  String name(String id) => _of(id).label;
}

/// Kinds the tooth chart has no place for come second to fourth, so accepting
/// them needs no chart in this test. Only the second has a tooth number.
const _kinds = [
  (RadAiKind.caries, ''),
  (RadAiKind.calculus, '26'),
  (RadAiKind.retainedRoot, ''),
  (RadAiKind.resorption, ''),
  (RadAiKind.periapical, ''),
  (RadAiKind.impacted, ''),
  (RadAiKind.caries, '46'),
  (RadAiKind.crown, ''),
];

Future<_Sample> _sample(WidgetTester t, Directory dir) async {
  var width = 1400, height = 700, path = 'xray.png';
  var boxes = [
    for (final (row, i) in const [
      (0, 2),
      (0, 12),
      (1, 3),
      (1, 9),
      (0, 6),
      (1, 14),
      (1, 1),
      (0, 9),
    ])
      _box(row, i),
  ];
  if (_real.isNotEmpty) {
    await t.runAsync(() async {
      final file = File(_real);
      final bytes = await file.readAsBytes();
      path = 'real${p.extension(_real)}';
      await File(p.join(dir.path, path)).writeAsBytes(bytes);
      final image = await decodeImageFromList(bytes);
      width = image.width;
      height = image.height;
      image.dispose();
      final coco = jsonDecode(
        await File(
          p.join(
            file.parent.parent.parent.path,
            'annotations',
            'instances_val.json',
          ),
        ).readAsString(),
      );
      final id = (coco['images'] as List).firstWhere(
        (i) => p.basename('${i['file_name']}') == p.basename(_real),
      )['id'];
      boxes = [
        for (final a in coco['annotations'] as List)
          if (a['image_id'] == id && a['category_id'] != 6)
            Rect.fromLTWH(
              a['bbox'][0] / width,
              a['bbox'][1] / height,
              a['bbox'][2] / width,
              a['bbox'][3] / height,
            ),
      ];
    });
  }
  final count = math.min(boxes.length, _kinds.length);
  final answer = [
    for (var i = 0; i < count; i++)
      RadAiFinding(
        id: 'a$i',
        kind: _kinds[i].$1,
        label: '${_kinds[i].$1.label}, place ${i + 1}',
        confidence: 0.55 + i * 0.05,
        tooth: _kinds[i].$2,
        box: boxes[i],
      ),
  ];
  var study = RadStudy.fromJson({
    'id': 's',
    'patientId': 'p',
    'patientName': 'Test Patient',
    'modality': 'opg',
    'images': [
      {
        'id': 'i',
        'path': path,
        'kind': 'raster',
        'width': width,
        'height': height,
      },
    ],
    'studyDate': DateTime(2026, 12, 20).millisecondsSinceEpoch,
  });
  study = radWithHandMark(
    study,
    'i',
    _f(
      'h',
      RadAiKind.crown,
      '16',
      Rect.fromLTWH(0.32, 0.46, 0.04, 0.11),
      status: 'accepted',
    ),
  );
  return _Sample(study, answer);
}

void main() {
  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('xray_render'));
  tearDown(() => dir.deleteSync(recursive: true));

  Future<void> ready(WidgetTester t) async {
    Directory(_out).createSync(recursive: true);
    SharedPreferences.setMockInitialValues({});
    final geist = FontLoader('Geist');
    for (final w in ['Regular', 'Medium', 'SemiBold', 'Bold']) {
      geist.addFont(rootBundle.load('assets/fonts/Geist/Geist-$w.ttf'));
    }
    await geist.load();
    for (final (f, file) in const [
      ('PhosphorRegular', 'Phosphor'),
      ('PhosphorFill', 'Phosphor-Fill'),
    ]) {
      await (FontLoader('packages/crudoc_shared/$f')..addFont(
            rootBundle.load(
              'packages/crudoc_shared/lib/fonts/phosphor/$file.ttf',
            ),
          ))
          .load();
    }
    await t.runAsync(() async {
      await ToothTextures.instance.ensureLoaded();
      await ToothTextures.instance.settled;
    });
    await t.runAsync(() async {
      await File(p.join(dir.path, 'xray.png')).writeAsBytes(await _xray());
    });
  }

  Future<void> settle(WidgetTester t) async {
    for (var i = 0; i < 8; i++) {
      await t.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 60)),
      );
      await t.pump(const Duration(milliseconds: 150));
    }
  }

  final key = GlobalKey();
  Future<void> photo(WidgetTester t, String name, double ratio) async {
    expect(t.takeException(), isNull, reason: name);
    await t.runAsync(() async {
      final box =
          key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final image = await box.toImage(pixelRatio: ratio);
      final b = await image.toByteData(format: ui.ImageByteFormat.png);
      await File('$_out/$name.png').writeAsBytes(b!.buffer.asUint8List());
      image.dispose();
    });
  }

  Widget app(
    _Repo repo,
    Widget home, {
    required bool dark,
    RadAiProvider? ai,
    XrayAiStatus? server,
    ClinicAccess? access,
  }) => ProviderScope(
    overrides: [
      clinicAccessProvider.overrideWith(
        (_) => Stream.value(access ?? ClinicAccess.owner('d')),
      ),
      if (server != null)
        xrayAiStatusProvider.overrideWith((_) async => server),
      if (ai != null) ...[
        radAiProviderProvider.overrideWithValue(ai),
        patientRecordsProvider((
          patientId: 'p',
          kind: RecKind.aiConsent,
        )).overrideWith(
          (_) async => [
            DentalRecord.create('p', RecKind.aiConsent, {
              'use': 'xray',
              'agreed': true,
              'version': kXrayAiConsentVersion,
            }),
          ],
        ),
      ],
      radiologyRepositoryProvider.overrideWithValue(repo),
      radDoctorIdProvider.overrideWithValue('d'),
      radDocsVersionProvider.overrideWith((_) => Stream.value(1)),
      radReferrersProvider.overrideWith((_) async => const []),
      doctorIdentityProvider.overrideWithValue(const DoctorIdentity()),
      toothNumberingProvider.overrideWith((_) async => ToothNumbering.fdi),
      dentalDoctorIdProvider.overrideWithValue('d'),
    ],
    child: RepaintBoundary(
      key: key,
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: dark ? CruTheme.evening() : CruTheme.day(),
        home: home,
      ),
    ),
  );

  for (final (name, phone, dark) in const [
    ('pc', false, false),
    ('pc_dark', false, true),
    ('phone', true, false),
  ]) {
    testWidgets('viewer $name', skip: _out.isEmpty, (t) async {
      debugDefaultTargetPlatformOverride = phone
          ? TargetPlatform.android
          : TargetPlatform.windows;
      t.view
        ..physicalSize = phone ? const Size(412, 915) : const Size(1440, 900)
        ..devicePixelRatio = 1;
      await ready(t);
      final repo = _Repo(dir, _study());
      await t.pumpWidget(
        app(
          repo,
          RadViewerScreen(studyId: 's', initialStudy: repo.saved),
          dark: dark,
        ),
      );
      await settle(t);
      await photo(t, 'viewer_$name', phone ? 2 : 1);
      if (!phone) {
        await t.tap(find.text('Teeth').last);
        await settle(t);
        await photo(t, 'viewer_${name}_teeth', 1);
        // Mark one by hand: the tool's key, then a box on the picture.
        await t.sendKeyEvent(LogicalKeyboardKey.keyS);
        await t.pump();
        await t.dragFrom(const Offset(500, 420), const Offset(40, 90));
        await settle(t);
        expect(find.byType(RadFindingDialog), findsOneWidget);
        await photo(t, 'dialog_$name', 1);
        await t.tap(
          find.descendant(
            of: find.byType(RadFindingDialog),
            matching: find.text('44'),
          ),
        );
        await t.tap(find.text('Fractured tooth'));
        await settle(t);
        await photo(t, 'dialog_${name}_picked', 1);
        await t.tap(find.text('Save'));
        await settle(t);
        final made = radToothMarks(
          repo.saved,
        ).where((m) => m.tooth == '44').single;
        expect(
          (made.confirmed, made.finding.kind),
          (true, RadAiKind.fractured),
        );
        expect(made.finding.box!.width, greaterThan(0.02));
        await photo(t, 'viewer_${name}_marked', 1);
      }
      if (phone) {
        await t.tap(find.text('Tooth').last);
        await settle(t);
        await photo(t, 'viewer_phone_tooth', 2);
        await t.tap(find.text('Findings'));
        await settle(t);
        await photo(t, 'viewer_phone_teeth', 2);
      }
      debugDefaultTargetPlatformOverride = null;
      t.view.reset();
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(seconds: 5));
    });
  }

  // ───────────────────────────── Motion strips ─────────────────────────────

  Future<ui.Image> grab(WidgetTester t, Rect crop, double ratio) async {
    late ui.Image cut;
    await t.runAsync(() async {
      final box =
          key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final whole = await box.toImage(pixelRatio: ratio);
      final src = Rect.fromLTWH(
        (crop.left * ratio).roundToDouble(),
        (crop.top * ratio).roundToDouble(),
        (crop.width * ratio).roundToDouble(),
        (crop.height * ratio).roundToDouble(),
      );
      final rec = ui.PictureRecorder();
      Canvas(rec).drawImageRect(whole, src, Offset.zero & src.size, Paint());
      cut = await rec.endRecording().toImage(
        src.width.toInt(),
        src.height.toInt(),
      );
      whole.dispose();
    });
    return cut;
  }

  /// The frames side by side, each with its moment, as one picture.
  Future<void> sheet(
    WidgetTester t,
    String name,
    List<(String, ui.Image)> frames, {
    required int columns,
  }) async {
    expect(t.takeException(), isNull, reason: name);
    await t.runAsync(() async {
      const gap = 10.0, head = 30.0;
      final w = frames.first.$2.width.toDouble();
      final h = frames.first.$2.height.toDouble();
      final rows = (frames.length / columns).ceil();
      final size = Size(
        columns * w + (columns + 1) * gap,
        rows * (h + head) + (rows + 1) * gap,
      );
      final rec = ui.PictureRecorder();
      final c = Canvas(rec)..drawColor(const Color(0xFFFF00AA), BlendMode.src);
      for (var i = 0; i < frames.length; i++) {
        final at = Offset(
          gap + (i % columns) * (w + gap),
          gap + (i ~/ columns) * (h + head + gap),
        );
        c.drawRect(
          at & Size(w, head),
          Paint()..color = const Color(0xFFFFFFFF),
        );
        (TextPainter(
          text: TextSpan(
            text: frames[i].$1,
            style: const TextStyle(
              fontFamily: 'Geist',
              fontSize: 18,
              color: Color(0xFF000000),
            ),
          ),
          textDirection: TextDirection.ltr,
        )..layout()).paint(c, at + const Offset(8, 4));
        c.drawImage(frames[i].$2, at + const Offset(0, head), Paint());
      }
      final image = await rec.endRecording().toImage(
        size.width.toInt(),
        size.height.toInt(),
      );
      final b = await image.toByteData(format: ui.ImageByteFormat.png);
      await File('$_out/$name.png').writeAsBytes(b!.buffer.asUint8List());
      image.dispose();
    });
  }

  /// Frames at each of [times] (ms after now). The first is taken at once.
  Future<List<(String, ui.Image)>> strip(
    WidgetTester t,
    List<int> times,
    Rect crop, {
    double ratio = 1,
  }) async {
    final out = <(String, ui.Image)>[];
    var now = 0;
    for (final at in times) {
      if (at > now) await t.pump(Duration(milliseconds: at - now));
      now = at;
      out.add(('$at ms', await grab(t, crop, ratio)));
    }
    return out;
  }

  /// Pixels that differ, as a count and the area they are in.
  Future<(int, Rect)> differ(
    WidgetTester t,
    ui.Image a,
    ui.Image b, {
    List<Rect> but = const [],
  }) async {
    var n = 0;
    Rect? area;
    await t.runAsync(() async {
      final x = (await a.toByteData())!.buffer.asUint32List();
      final y = (await b.toByteData())!.buffer.asUint32List();
      expect(x.length, y.length);
      for (var i = 0; i < x.length; i++) {
        if (x[i] == y[i]) continue;
        final at = Offset((i % a.width).toDouble(), (i ~/ a.width).toDouble());
        if (but.any((r) => r.contains(at))) continue;
        n++;
        final dot = at & const Size(1, 1);
        area = area == null ? dot : area!.expandToInclude(dot);
      }
    });
    return (n, area ?? Rect.zero);
  }

  /// Waits, without letting the clock move, until [done].
  Future<void> until(WidgetTester t, bool Function() done) async {
    for (var i = 0; i < 1000 && !done(); i++) {
      await t.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await t.pump();
    }
    expect(done(), isTrue);
  }

  for (final (name, phone) in const [('pc', false), ('phone', true)]) {
    testWidgets('motion $name', skip: _out.isEmpty, (t) async {
      debugDefaultTargetPlatformOverride = phone
          ? TargetPlatform.android
          : TargetPlatform.windows;
      t.view
        ..physicalSize = phone ? const Size(412, 915) : const Size(1440, 900)
        ..devicePixelRatio = 1;
      await ready(t);
      SharedPreferences.setMockInitialValues({'ai.consent.v1': 'yes'});
      final sample = await _sample(t, dir);
      final repo = _Repo(dir, sample.study);
      final ai = _Ai();
      await t.pumpWidget(
        app(
          repo,
          RadViewerScreen(studyId: 's', initialStudy: repo.saved),
          dark: false,
          ai: ai,
        ),
      );
      await settle(t);
      final viewport = find.byType(RadViewport);
      final area = t.getRect(viewport);
      final pane = t.widget<RadViewport>(viewport).pane;
      final host = t.state(find.byType(RadViewerScreen)) as RadSidePanelHost;
      // The picture decodes off the test's clock.
      await until(t, () => pane.hasImage && pane.image != null);
      await settle(t);
      final ratio = phone ? 2.0 : 1.0;
      // 'Details' is far along the phone's bottom row, past the edge.
      Future<void> details() async {
        final row = find.byWidgetPredicate(
          (w) => w is ListView && w.scrollDirection == Axis.horizontal,
        );
        await t.dragUntilVisible(
          find.text('Details'),
          row.last,
          const Offset(-80, 0),
        );
        await t.pump(const Duration(seconds: 1));
        await t.tap(find.text('Details'));
        await settle(t);
      }

      Future<void> openPanel() async {
        if (find.byType(RadViewerSidePanel).evaluate().isNotEmpty) return;
        await details();
      }

      Future<void> closePanel() async {
        if (!phone || find.byType(RadViewerSidePanel).evaluate().isEmpty) {
          return;
        }
        await details();
      }

      if (phone) await openPanel();
      await t.tap(find.text('Teeth').last);
      await settle(t);
      Rect panel() => t.getRect(find.byType(RadViewerSidePanel));
      Offset onScreen(Rect box) =>
          area.topLeft +
          pane.toScreen(
            box.center.dx * pane.px!.width,
            box.center.dy * pane.px!.height,
          );
      final before = await grab(t, area, ratio);

      // Reading: the dentist has seen what is sent and said yes.
      await t.tap(find.text('Check with AI'));
      await settle(t);
      await until(t, () => find.text('Send to the AI').evaluate().isNotEmpty);
      await settle(t);
      await settle(t);
      await t.tap(find.text('Send to the AI'));
      await until(t, () => host.aiReading != null);
      // The review window goes; the line is 300 ms into its first pass.
      await t.pump(const Duration(milliseconds: 1));
      await t.pump(const Duration(milliseconds: 300));
      if (phone) {
        // The panel made way by itself, so the line can be seen.
        expect(find.byType(RadViewerSidePanel), findsNothing);
      } else {
        expect(find.text('Reading the X-ray…'), findsOneWidget);
        await sheet(t, 'motion_${name}_reading_button', [
          ('while reading', await grab(t, panel(), ratio)),
        ], columns: 1);
      }
      final reading = await strip(t, [0, 450, 900, 1350], area, ratio: ratio);
      await sheet(t, 'motion_${name}_reading', [
        for (final f in reading) ('reading +${f.$1}', f.$2),
      ], columns: phone ? 4 : 2);

      // Arriving. On a PC the cards come in beside the boxes.
      ai.answer.complete(sample.answer);
      await until(t, () => host.aiReading == null);
      var panelFrames = <(String, ui.Image)>[];
      final boxFrames = <(String, ui.Image)>[];
      var now = 0;
      for (final at in const [0, 120, 250, 400, 700]) {
        if (at > now) await t.pump(Duration(milliseconds: at - now));
        now = at;
        boxFrames.add(('$at ms', await grab(t, area, ratio)));
        if (!phone) panelFrames.add(('$at ms', await grab(t, panel(), 1)));
      }
      // Past the toast and every clock: the same, pixel for pixel.
      await t.pump(const Duration(seconds: 8));
      await t.pumpAndSettle();
      final rest = await grab(t, area, ratio);
      boxFrames.add(('at rest', rest));
      await sheet(t, 'motion_${name}_arriving', boxFrames, columns: 3);
      final toast = find.textContaining('suggestions to check');
      expect(toast, findsNothing);
      final arrived = await differ(
        t,
        boxFrames[4].$2,
        rest,
        // The toast, while it was up.
        but: [
          Rect.fromLTRB(
            0,
            (area.height - 110) * ratio,
            area.width * ratio,
            area.height * ratio,
          ),
        ],
      );
      debugPrint(
        '$name arriving: 700 ms vs rest, ${arrived.$1} px differ '
        '${arrived.$2}',
      );
      expect(arrived.$1, 0);

      // A fresh viewer on what was saved draws the same boxes: no leftover.
      expect(t.binding.hasScheduledFrame, isFalse);
      expect((await differ(t, before, rest)).$1, greaterThan(0));

      if (!phone) {
        panelFrames.add(('at rest', await grab(t, panel(), 1)));
        await sheet(t, 'motion_${name}_cards', panelFrames, columns: 6);
      } else {
        await openPanel();
        await sheet(t, 'motion_${name}_cards', [
          ('at rest', await grab(t, panel(), ratio)),
        ], columns: 1);
      }

      // Picking: from the card. Zoomed in first, so the view has to move.
      Finder card(String id) => find.text(sample.name(id));
      await openPanel();
      await closePanel();
      pane
        ..scale = 2.6
        ..pan = const Offset(-100, 0)
        ..touch();
      await settle(t);
      await openPanel();
      await t.ensureVisible(card('a0'));
      await t.pumpAndSettle();
      await t.tap(card('a0'));
      await t.pump();
      expect(host.selectedMark, 'a0');
      final picking = await strip(
        t,
        [0, 60, 130, 200, 260],
        area,
        ratio: ratio,
      );
      await t.pumpAndSettle();
      final held = await grab(t, area, ratio);
      picking.add(('at rest', held));
      await sheet(t, 'motion_${name}_picking', picking, columns: 3);
      expect((await differ(t, picking[4].$2, held)).$1, 0);
      final at = onScreen(sample.box('a0'));
      expect((at - area.center).distance, lessThan(2));

      // Accept: one with a tooth (dashes close, the buttons cross-fade).
      Finder accept(String id) => find.descendant(
        of: find.ancestor(of: card(id), matching: find.byType(Column)).at(0),
        matching: find.text('Accept'),
      );
      // Let go, fit, and hold one box up close.
      await openPanel();
      await t.ensureVisible(card('a0'));
      await t.pumpAndSettle();
      await t.tap(card('a0'));
      await settle(t);
      await openPanel();
      pane.fit();
      await settle(t);
      await t.ensureVisible(card('a1'));
      await t.pumpAndSettle();
      Rect near(String id) => Rect.fromCenter(
        center: onScreen(sample.box(id)),
        width: 220,
        height: 220,
      ).intersect(area);
      await t.tap(accept('a1'));
      await t.pump();
      var box = <(String, ui.Image)>[];
      var cards = <(String, ui.Image)>[];
      Future<void> both(List<int> times, String id) async {
        box = [];
        cards = [];
        var now = 0;
        for (final at in times) {
          if (at > now) await t.pump(Duration(milliseconds: at - now));
          now = at;
          if (!phone) box.add(('$at ms', await grab(t, near(id), 2)));
          cards.add(('$at ms', await grab(t, panel(), ratio)));
        }
        await t.pump(const Duration(seconds: 8));
        await t.pumpAndSettle();
        if (!phone) box.add(('at rest', await grab(t, near(id), 2)));
        cards.add(('at rest', await grab(t, panel(), ratio)));
      }

      await both([0, 70, 130, 200, 260], 'a1');
      if (!phone) {
        await sheet(t, 'motion_${name}_accepting', box, columns: 6);
        expect((await differ(t, box[4].$2, box.last.$2)).$1, 0);
      }
      await sheet(t, 'motion_${name}_accepting_cards', cards, columns: 6);

      // Accept one with no tooth number: the dentist picks it first.
      await t.ensureVisible(accept('a2'));
      await t.pumpAndSettle();
      await t.tap(accept('a2'));
      await settle(t);
      expect(find.byType(RadFindingDialog), findsOneWidget);
      // A dialog on the PC, a sheet on the phone: close either the same way.
      Navigator.of(t.element(find.byType(RadFindingDialog))).pop();
      await settle(t);
      expect(
        radToothMarks(repo.saved).singleWhere((m) => m.id == 'a2').waiting,
        isTrue,
        reason: 'cancel changes nothing',
      );
      await t.tap(accept('a2'));
      await settle(t);
      await t.tap(
        find.descendant(
          of: find.byType(RadFindingDialog),
          matching: find.text('36'),
        ),
      );
      await t.tap(find.text('Save'));
      await until(
        t,
        () => radToothMarks(
          repo.saved,
        ).singleWhere((m) => m.id == 'a2').confirmed,
      );
      await both([0, 70, 130, 200, 260], 'a2');
      await sheet(t, 'motion_${name}_accept_picked_tooth', cards, columns: 6);

      // Reject.
      await t.ensureVisible(card('a3'));
      await t.pumpAndSettle();
      final reject = find.descendant(
        of: find.ancestor(of: card('a3'), matching: find.byType(Column)).at(0),
        matching: find.text('Reject'),
      );
      final spot = near('a3');
      await t.tap(reject);
      await t.pump();
      box = [];
      cards = [];
      var passed = 0;
      for (final at in const [0, 60, 120, 180, 260]) {
        if (at > passed) await t.pump(Duration(milliseconds: at - passed));
        passed = at;
        if (!phone) box.add(('$at ms', await grab(t, spot, 2)));
        cards.add(('$at ms', await grab(t, panel(), ratio)));
      }
      await t.pump(const Duration(seconds: 8));
      await t.pumpAndSettle();
      if (!phone) {
        box.add(('at rest', await grab(t, spot, 2)));
        await sheet(t, 'motion_${name}_rejecting', box, columns: 6);
        expect((await differ(t, box[4].$2, box.last.$2)).$1, 0);
      }
      cards.add(('at rest', await grab(t, panel(), ratio)));
      await sheet(t, 'motion_${name}_rejecting_cards', cards, columns: 6);

      // A box drawn by hand: held while it is labelled, gone on Cancel.
      if (!phone) {
        pane.fit();
        await settle(t);
        // Test pointers all say the same time: start the second box away
        // from the first, or it reads as a double click.
        Future<void> draw([double right = 0]) async {
          await t.sendKeyEvent(LogicalKeyboardKey.keyS);
          await t.pump();
          await t.dragFrom(
            // Left of where the dialog opens, so both can be seen.
            area.topLeft + Offset(area.width * 0.1 + right, area.height * 0.42),
            const Offset(60, 80),
          );
          await settle(t);
        }

        final spot = Rect.fromLTWH(
          area.left + area.width * 0.1 - 40,
          area.top + area.height * 0.42 - 40,
          140,
          160,
        );
        await draw();
        await t.tap(find.text('Cancel'));
        await t.pump();
        final gone = await strip(t, [0, 50, 100, 160, 400], spot, ratio: 2);
        await sheet(t, 'motion_${name}_draft_cancel', gone, columns: 5);
        await draw(12);
        await t.tap(
          find.descendant(
            of: find.byType(RadFindingDialog),
            matching: find.text('44'),
          ),
        );
        await t.tap(find.text('Fractured tooth'));
        await t.tap(find.text('Save'));
        await until(
          t,
          () => radToothMarks(repo.saved).any((m) => m.tooth == '44'),
        );
        final made = await strip(t, [0, 60, 130, 250, 600], spot, ratio: 2);
        await sheet(t, 'motion_${name}_hand_saved', made, columns: 5);
      }

      await t.pumpAndSettle();
      expect(t.binding.hasScheduledFrame, isFalse);
      debugDefaultTargetPlatformOverride = null;
      t.view.reset();
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(seconds: 5));
    });
  }

  testWidgets('phone dark: how a read ends', skip: _out.isEmpty, (t) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    t.view
      ..physicalSize = const Size(412, 915)
      ..devicePixelRatio = 1;
    await ready(t);
    SharedPreferences.setMockInitialValues({'ai.consent.v1': 'yes'});
    final sample = await _sample(t, dir);
    final repo = _Repo(dir, sample.study);
    final ai = _Ai();
    await t.pumpWidget(
      app(
        repo,
        RadViewerScreen(studyId: 's', initialStudy: repo.saved),
        dark: true,
        ai: ai,
        server: const XrayAiStatus(
          findings: XrayAiModel(
            'sample',
            unproven: true,
            kinds: ['crown', 'impacted'],
          ),
        ),
      ),
    );
    await settle(t);
    final pane = t.widget<RadViewport>(find.byType(RadViewport)).pane;
    final host = t.state(find.byType(RadViewerScreen)) as RadSidePanelHost;
    await until(t, () => pane.hasImage && pane.image != null);
    await settle(t);
    Future<void> openPanel() async {
      if (find.byType(RadViewerSidePanel).evaluate().isNotEmpty) return;
      final row = find.byWidgetPredicate(
        (w) => w is ListView && w.scrollDirection == Axis.horizontal,
      );
      await t.dragUntilVisible(
        find.text('Details'),
        row.last,
        const Offset(-80, 0),
      );
      await t.pump(const Duration(seconds: 1));
      await t.tap(find.text('Details'));
      await settle(t);
    }

    Future<void> check() async {
      await openPanel();
      await t.tap(find.text('Teeth').last);
      await settle(t);
      await t.tap(find.text('Check with AI'));
      await settle(t);
      await until(t, () => find.text('Send to the AI').evaluate().isNotEmpty);
      await settle(t);
      await settle(t);
      ai
        ..answer = Completer()
        ..asked = false;
      await t.tap(find.text('Send to the AI'));
      await until(t, () => host.aiReading != null && ai.asked);
      await t.pump(const Duration(milliseconds: 400));
    }

    /// Lets the message over the picture come and go.
    Future<void> gone() async {
      await settle(t);
      await t.pump(const Duration(seconds: 9));
      await settle(t);
    }

    Future<void> answered() async {
      await until(t, () => host.aiReading == null);
      await t.pump();
    }

    // Motion off: the panel stays, and says what was looked for.
    CruMotion.forceReduced = true;
    addTearDown(() => CruMotion.forceReduced = false);
    await check();
    expect(find.byType(RadViewerSidePanel), findsOneWidget);
    ai.answer.complete(const []);
    await answered();
    await gone();
    expect(
      find.text('Nothing found. Looked for crowns and impacted teeth only.'),
      findsOneWidget,
    );
    await photo(t, 'phone_dark_nothing_found', 2);
    CruMotion.forceReduced = false;

    // A failure is said over the picture, and kept for the panel.
    await check();
    expect(find.byType(RadViewerSidePanel), findsNothing);
    ai.answer.completeError(Exception('offline'));
    await answered();
    await settle(t);
    const failed = "Couldn't reach the AI. This X-ray was not checked.";
    expect(find.text(failed), findsOneWidget);
    await photo(t, 'phone_dark_failed', 2);
    await gone();
    await openPanel();
    expect(find.text(failed), findsOneWidget);
    await photo(t, 'phone_dark_failed_panel', 2);

    // Arriving, with the panel out of the way.
    await check();
    final screen = Offset.zero & const Size(412, 915);
    ai.answer.complete(sample.answer);
    await answered();
    await sheet(
      t,
      'motion_phone_dark_arriving',
      await strip(t, [0, 120, 250, 400, 900], screen, ratio: 2),
      columns: 5,
    );
    expect(find.text('8 suggestions to check'), findsOneWidget);
    await t.tap(find.text('See them'));
    await settle(t);
    expect(find.byType(RadViewerSidePanel), findsOneWidget);
    await photo(t, 'phone_dark_see_them', 2);

    await t.pump(const Duration(seconds: 8));
    await t.pumpAndSettle();
    debugDefaultTargetPlatformOverride = null;
    t.view.reset();
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 5));
  });

  testWidgets(
    'who may only look, a failed save, and undo',
    skip: _out.isEmpty,
    (t) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      t.view
        ..physicalSize = const Size(1440, 900)
        ..devicePixelRatio = 1;
      await ready(t);
      Future<void> open(
        _Repo repo, [
        ClinicAccess? access,
        XrayAiStatus? server,
      ]) async {
        await t.pumpWidget(
          app(
            repo,
            RadViewerScreen(studyId: 's', initialStudy: repo.saved),
            dark: false,
            access: access,
            server: server,
          ),
        );
        await settle(t);
        await t.tap(find.text('Teeth').last);
        await settle(t);
      }

      Future<void> draw() async {
        await t.sendKeyEvent(LogicalKeyboardKey.keyS);
        await t.pump();
        await t.dragFrom(const Offset(500, 420), const Offset(40, 90));
        await settle(t);
      }

      List<String> ids(_Repo repo) =>
          [for (final m in radToothMarks(repo.saved)) m.id]..sort();

      // An assistant: the records can be read, nothing can be changed.
      var repo = _Repo(dir, _study());
      await open(
        repo,
        const ClinicAccess(
          clinicId: 'c',
          uid: 'd',
          roleId: 'assistant',
          roleName: 'Assistant',
          kind: MemberKind.staff,
          perms: {ClinicPermission.clinicalView},
        ),
      );
      final untouched = repo.saved;
      for (final words in ['Accept', 'Reject', 'Add to chart']) {
        expect(find.text(words), findsNothing, reason: words);
      }
      await draw();
      expect(find.byType(RadFindingDialog), findsNothing);
      await t.sendKeyEvent(LogicalKeyboardKey.keyK);
      await settle(t);
      expect(find.text('Key image saved'), findsNothing);
      expect(identical(repo.saved, untouched), isTrue);
      await photo(t, 'viewer_view_only', 1);
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(seconds: 9));

      // A save that fails is made again by the next one.
      repo = _Repo(dir, _study());
      await open(repo);
      repo.fail = true;
      await t.tap(find.text('Reject').first);
      await settle(t);
      expect(ids(repo), ['a', 'b', 'c', 'd']);
      expect(find.text('Reject'), findsOneWidget);
      repo.fail = false;
      await t.tap(find.text('Reject'));
      await settle(t);
      expect(ids(repo), ['c', 'd']);
      expect(
        repo.audits.where((a) => a == 'Rejected AI finding'),
        hasLength(2),
      );

      // Undo on the message brings the last one back.
      await t.tap(find.text('Undo'));
      await settle(t);
      expect(ids(repo), hasLength(3));

      // Ctrl+Z takes away the hand mark just made.
      await draw();
      await t.tap(
        find.descendant(
          of: find.byType(RadFindingDialog),
          matching: find.text('44'),
        ),
      );
      await t.tap(find.text('Fractured tooth'));
      await t.tap(find.text('Save'));
      await settle(t);
      expect(ids(repo), hasLength(4));
      await t.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await t.sendKeyEvent(LogicalKeyboardKey.keyZ);
      await t.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await settle(t);
      expect(ids(repo), hasLength(3));

      // Our own AI server has nothing ready: the button is off and says why.
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(seconds: 9));
      await open(_Repo(dir, _study()), null, const XrayAiStatus());
      await t.tap(find.text('Check with AI'));
      await settle(t);
      expect(find.text('Send to the AI'), findsNothing);
      expect(
        find.text("The X-ray AI is not ready, or can't be reached."),
        findsOneWidget,
      );
      await photo(t, 'viewer_ai_not_ready', 1);

      await t.pump(const Duration(seconds: 9));
      await t.pumpAndSettle();
      debugDefaultTargetPlatformOverride = null;
      t.view.reset();
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(seconds: 5));
    },
  );

  testWidgets('report and PDFs', skip: _out.isEmpty, (t) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    t.view
      ..physicalSize = const Size(1440, 1400)
      ..devicePixelRatio = 1;
    await ready(t);
    var s = radChangeFinding(
      _study(),
      'a',
      (f) => f.copyWith(status: 'accepted'),
    );
    s = radChangeFinding(s, 'b', (f) => f.copyWith(status: 'accepted'));
    final repo = _Repo(dir, s);
    await t.pumpWidget(
      app(repo, const RadReportEditorScreen(studyId: 's'), dark: false),
    );
    await settle(t);
    await photo(t, 'report_before', 1);
    await t.tap(find.text('Add findings from the images'));
    await settle(t);
    await photo(t, 'report', 1);
    expect(find.text('Add findings from the images'), findsNothing);

    final container = ProviderScope.containerOf(
      t.element(find.byType(RadReportEditorScreen)),
    );
    final words = radReportText(s).teeth;
    await t.runAsync(() async {
      final closeUps = await radToothCloseUps(
        container.read(radiologyProvider),
        s,
        words.keys.toSet(),
      );
      RadReportPdfData data(ToothNumbering n) => RadReportPdfData(
        study: s,
        report: repo.report!.copyWith(toothFindings: words),
        letterhead: const RadLetterhead(doctorName: 'Test Dentist'),
        closeUps: closeUps,
        numbering: n,
      );
      expect(closeUps.keys.toSet(), {'46', '36', '16', '48'});
      for (final n in ToothNumbering.values) {
        await File(
          '$_out/report_${n.name}.pdf',
        ).writeAsBytes(await buildRadReportPdf(data(n)));
        await File(
          '$_out/patient_${n.name}.pdf',
        ).writeAsBytes(await buildRadPatientPdf(data(n)));
      }
    });
    debugDefaultTargetPlatformOverride = null;
    t.view.reset();
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 5));
  });
}
