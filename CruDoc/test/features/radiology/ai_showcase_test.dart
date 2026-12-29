// flutter test test/features/radiology/ai_showcase_test.dart
// Add --dart-define=OUT=dir to photograph the four sections as well.
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:doctor_management_app/features/dental/domain/dental_chart.dart';
import 'package:doctor_management_app/features/radiology/ai_showcase/ai_results.dart';
import 'package:doctor_management_app/features/radiology/ai_showcase/ai_samples.dart';
import 'package:doctor_management_app/features/radiology/ai_showcase/showcase_screen.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

const _out = String.fromEnvironment('OUT');

const _sections = [
  'Tooth numbers',
  'Small X-rays',
  '3D scan, tooth by tooth',
  'How the visit was explained',
];

void main() {
  group('reading answers', () {
    test('keeps good teeth, drops broken ones, ignores unknown fields', () {
      final r = AiTeethResult.fromJson({
        'model': 'm',
        'extra': 1,
        'teeth': [
          {
            'tooth': '55',
            'box': [0, 0, .5, .5],
            'new': true,
          },
          {
            'tooth': '36',
            'box': [0, 0, .5, .5],
            'outline': [
              [0, 0],
              [2, 0],
              'x',
            ],
            'confidence': 7,
          },
          {
            'tooth': '56',
            'box': [0, 0, .5, .5],
          },
          {
            'tooth': '19',
            'box': [0, 0, .5, .5],
          },
          {
            'tooth': 36,
            'box': [0, 0, .5, .5],
          },
          {
            'tooth': '11',
            'box': [0, 0, 1.5, .5],
          },
          {
            'tooth': '12',
            'box': [0, 0, .5],
          },
          'junk',
        ],
      });
      expect([for (final t in r.teeth) t.tooth], ['55', '36']);
      expect(r.teeth.last.outline, isEmpty);
      expect(r.teeth.last.confidence, isNull);
    });

    test('nothing throws on a wrong shape', () {
      for (final bad in [
        null,
        1,
        'x',
        <Object>[],
        {'teeth': 1, 'films': 'a', 'points': {}},
      ]) {
        expect(AiTeethResult.fromJson(bad).teeth, isEmpty);
        expect(AiFilmsResult.fromJson(bad).films, isEmpty);
        expect(AiScanReport.fromJson(bad).teeth, isEmpty);
        expect(AiTalkResult.fromJson(bad).points, isEmpty);
      }
    });

    test('a finding with nowhere to show it is dropped', () {
      final r = AiFilmsResult.fromJson({
        'films': [
          {
            'image': 0,
            'findings': [
              {'kind': 'caries', 'tooth': '16'},
              {
                'kind': 'somethingNew',
                'tooth': '16',
                'box': [0, 0, .1, .1],
              },
            ],
          },
          {'findings': []},
        ],
      });
      expect(r.films.single.findings.single.finding.label, 'Other finding');
      expect(r.films.single.findings.single.finding.confidence, isNull);
    });

    test('unknown stays unknown in a scan report, never 0', () {
      final t = AiScanReport.fromJson({
        'teeth': [
          {'tooth': '46', 'lesion_mm3': null, 'roots': -1},
        ],
      }).teeth['46']!;
      expect([t.missing, t.roots, t.canals, t.lesionMm3], everyElement(isNull));
    });

    test('a topic not answered is not the same as not said', () {
      final r = AiTalkResult.fromJson({
        'points': [
          {'topic': 'risks', 'said': false},
          {'topic': 'cost', 'said': 'yes'},
          {'topic': 'weather', 'said': true},
        ],
      });
      expect(r.points.keys, [AiTalkTopic.risks]);
    });

    test('every sample item is read, on the patient\'s own sides', () {
      Map j(String s) => jsonDecode(s) as Map;
      final teeth = AiTeethResult.fromJson(j(kSampleTeethJson));
      expect(
        teeth.teeth,
        hasLength((j(kSampleTeethJson)['teeth'] as List).length),
      );
      // The patient's right is on the left of the picture.
      for (final t in teeth.teeth) {
        final right = const {'1', '4'}.contains(t.tooth[0]);
        expect(t.box.center.dx < .5, right, reason: t.tooth);
      }
      final films = AiFilmsResult.fromJson(j(kSampleFilmsJson));
      expect(films.films, hasLength(4));
      expect(films.films.expand((f) => f.findings), hasLength(5));
      expect(
        AiScanReport.fromJson(j(kSampleScanJson)).teeth.keys,
        unorderedEquals([...DentalChart.adultUpper, ...DentalChart.adultLower]),
      );
      expect(
        AiTalkResult.fromJson(j(kSampleTalkJson)).points,
        hasLength(AiTalkTopic.values.length),
      );
    });
  });

  test('the folder imports nothing that could keep or send a sample', () {
    final files = Directory(
      'lib/features/radiology/ai_showcase',
    ).listSync().whereType<File>();
    for (final f in files) {
      for (final line in f.readAsLinesSync()) {
        if (!line.startsWith('import ')) continue;
        expect(
          line,
          isNot(
            matches(
              RegExp(
                'repositor|firestore|pdf|printing|riverpod|provider|share_plus|http',
              ),
            ),
          ),
          reason: f.path,
        );
      }
    }
  });

  final key = GlobalKey();
  Future<void> show(WidgetTester t, {required bool phone, bool dark = false}) {
    debugDefaultTargetPlatformOverride = phone
        ? TargetPlatform.android
        : TargetPlatform.windows;
    t.view
      ..physicalSize = phone ? const Size(412, 915) : const Size(1440, 900)
      ..devicePixelRatio = 1;
    return t.pumpWidget(
      RepaintBoundary(
        key: key,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: dark ? CruTheme.evening() : CruTheme.day(),
          home: const AiShowcaseScreen(),
        ),
      ),
    );
  }

  Future<void> done(WidgetTester t) async {
    debugDefaultTargetPlatformOverride = null;
    t.view.reset();
  }

  for (final phone in [true, false]) {
    final on = phone ? 'phone' : 'PC';
    testWidgets('the note stays, and nothing keeps a sample, on a $on', (
      t,
    ) async {
      await show(t, phone: phone);
      for (final section in _sections) {
        await t.tap(find.text(section));
        await t.pumpAndSettle();
        expect(find.text(kAiShowcaseNote), findsOneWidget, reason: section);
        await t.drag(find.byType(Scrollable).last, const Offset(0, -2000));
        await t.pumpAndSettle();
        expect(find.text(kAiShowcaseNote), findsOneWidget, reason: section);
        expect(
          t.getTopLeft(find.text(kAiShowcaseNote)).dy,
          lessThan(150),
          reason: section,
        );
        final words = RegExp(
          r'\b(save|share|print|export|copy|accept|download|send|add)\b',
          caseSensitive: false,
        );
        expect(find.textContaining(words), findsNothing, reason: section);
        expect(find.byType(CruButton), findsNothing);
        expect(find.byType(SelectableText), findsNothing);
        expect(find.byType(SelectionArea), findsNothing);
        // Back is the only icon button.
        expect(
          t.widget<CruIconButton>(find.byType(CruIconButton)).semanticLabel,
          'Back',
        );
        expect(t.takeException(), isNull, reason: section);
      }
      await done(t);
    });

    testWidgets('tapping a tooth tells about it, on a $on', (t) async {
      await show(t, phone: phone);
      await t.tap(find.byKey(const ValueKey('tooth 36')));
      await t.pumpAndSettle();
      expect(find.text('Lower left first molar'), findsOneWidget);
      expect(find.textContaining('AI confidence: '), findsOneWidget);
      await t.tap(find.text(_sections[2]));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey('scan 36')));
      await t.pumpAndSettle();
      expect(find.text('48 mm³'), findsOneWidget);
      await t.ensureVisible(find.byKey(const ValueKey('scan 46')));
      await t.tap(find.byKey(const ValueKey('scan 46')));
      await t.pumpAndSettle();
      expect(find.text('Missing'), findsOneWidget);
      expect(find.text('0 mm³'), findsNothing);
      await done(t);
    });
  }

  for (final (name, phone, dark) in const [
    ('pc', false, false),
    ('pc_dark', false, true),
    ('phone', true, false),
    ('phone_dark', true, true),
  ]) {
    testWidgets('pictures $name', skip: _out.isEmpty, (t) async {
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
      await show(t, phone: phone, dark: dark);
      for (var i = 0; i < _sections.length; i++) {
        await t.tap(find.text(_sections[i]));
        await t.pumpAndSettle();
        if (i == 0) await t.tap(find.byKey(const ValueKey('tooth 36')));
        if (i == 1) await t.tap(find.text('Periapical lesion'));
        if (i == 2) await t.tap(find.byKey(const ValueKey('scan 26')));
        await t.pumpAndSettle();
        Future<void> photo(String tag) => t.runAsync(() async {
          final box =
              key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
          final image = await box.toImage(pixelRatio: phone ? 2 : 1);
          final b = await image.toByteData(format: ui.ImageByteFormat.png);
          Directory(_out).createSync(recursive: true);
          await File(
            '$_out/${name}_${i + 1}$tag.png',
          ).writeAsBytes(b!.buffer.asUint8List());
          image.dispose();
        });
        await photo('');
        if (phone && (i == 1 || i == 2)) {
          await t.drag(find.byType(Scrollable).last, const Offset(0, -700));
          await t.pumpAndSettle();
          await photo('_end');
        }
        expect(t.takeException(), isNull);
      }
      await done(t);
    });
  }
}
