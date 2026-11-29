import 'dart:io';
import 'dart:ui' show Offset, Rect, Size;

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

import 'package:doctor_management_app/features/scan/data/ocr/file_ocr_engine.dart';
import 'package:doctor_management_app/features/scan/data/ocr/ocr_images.dart';
import 'package:doctor_management_app/features/scan/data/ocr/ocr_models.dart';
import 'package:doctor_management_app/features/scan/data/ocr/ocr_orientation.dart';
import 'package:doctor_management_app/features/scan/data/ocr/windows_ocr_engine.dart';

List<OcrLine> linesOf(List<String> texts, {double? confidence}) => [
  for (var i = 0; i < texts.length; i++)
    OcrLine(
      texts[i],
      box: Rect.fromLTWH(0.1, 0.1 + i * 0.05, 0.5, 0.03),
      confidence: confidence,
    ),
];

// What Windows read from a synthetic page, upright and turned.
const upright = [
  'Dr. Anita Sharma, MBBS, MD',
  'City Care Clinic, Pune 411004',
  'Date: 12/11/2026',
  'Patient: Mr Soham Boridkar, 451M',
  'Phone: 98765 43210',
  'Diagnosis: Acute pharyngitis',
  'BP 130/80 mmHg Temp 99.4 F',
  '1. Tab Paracetamol 650 mg 1-0-1 x 5 days',
  '2. Cap Amoxicillin 500 mg 1-1-1 x 5 days',
  '3. Tab Pantoprazole 40 mg 1-0-0 before food',
  'Advice: warm saline gargles, plenty of fluids',
  'Follow up after 5 days',
];
const upsideDown = [
  'sKep g leue dn MOIIOA',
  'spy-ill 10 Aueld \'se161e6 eunes unem',
  'POOJ e\'0Jeq 0-0-L 6w epzeldowed qeL •C',
  'sKep g x L-L-L 6w 009 deo •Z',
  'sKep g x L-O-L 6w 099 lowepoæed qeL • L',
  '6HWW d8',
  'ewnoy',
  ':euol-ld',
  'weqos .1bN',
  ':elea',
  '900b eund aeo',
  'QIN \'S88bN \'euneqs euuy ua',
];
const sidewaysJunk = ['o', 'o', '3', 'o', '—h', '—l', 'o', '00', '0)', 'O'];

/// A reader that answers from [pages] and notes what it was asked.
class FakeReader {
  FakeReader(this.pages);

  final Map<(int, bool), OcrPass> pages;
  final asked = <(int, bool)>[];

  Future<OcrPass> call(int turns, bool enhanced) async {
    asked.add((turns, enhanced));
    return pages[(turns, enhanced)] ?? const OcrPass([]);
  }
}

OcrPass pass(List<String> texts, {double? degrees, double? confidence}) =>
    OcrPass(
      linesOf(texts, confidence: confidence),
      directions: [
        if (degrees != null)
          for (final t in texts) (degrees: degrees, weight: t.length * 1.0),
      ],
    );

class _FailingEngine extends FileOcrEngine {
  _FailingEngine(Directory folder, this.fail)
    : super(temporaryFolder: () async => folder);

  final bool fail;
  final seen = <String>[];
  var running = 0;
  var most = 0;
  var released = false;

  @override
  Future<OcrPass> recognise(String path, int width, int height) async {
    running++;
    if (running > most) most = running;
    expect(File(path).existsSync(), isTrue);
    seen.add(path);
    await Future<void>.delayed(const Duration(milliseconds: 5));
    running--;
    if (fail) throw const OcrUnavailableException('no');
    return pass(upright, degrees: 0);
  }

  @override
  Future<void> release() async => released = true;
}

void main() {
  group('line directions', () {
    test('runs clockwise from left to right', () {
      expect(lineDirection(Offset.zero, const Offset(10, 0)), 0);
      expect(lineDirection(Offset.zero, const Offset(0, 10)), 90);
      expect(lineDirection(Offset.zero, const Offset(0, -10)), -90);
      expect(lineDirection(Offset.zero, const Offset(-10, 0)).abs(), 180);
    });

    test('says how far to turn the page back', () {
      expect(quarterTurnsFor(0), 0);
      expect(quarterTurnsFor(7.3), 0);
      expect(quarterTurnsFor(-30), 0);
      expect(quarterTurnsFor(90), 3);
      expect(quarterTurnsFor(-90), 1);
      expect(quarterTurnsFor(180), 2);
      expect(quarterTurnsFor(-178), 2);
      expect(quarterTurnsFor(268), 1);
    });

    test('goes with the majority of the writing, by length', () {
      expect(turnsFromDirections(const []), isNull);
      expect(
        turnsFromDirections([
          (degrees: 90, weight: 80),
          (degrees: 0, weight: 10),
        ]),
        3,
      );
      expect(
        turnsFromDirections([
          (degrees: 90, weight: 10),
          (degrees: 0, weight: 10),
        ]),
        isNull,
      );
    });
  });

  group('boxes', () {
    test('become fractions of the page, kept inside it', () {
      expect(
        fractionOfPage(const Rect.fromLTRB(-5, 20, 50, 300), 100, 200),
        const Rect.fromLTRB(0, 0.1, 0.5, 1),
      );
      expect(fractionOfPage(const Rect.fromLTWH(1, 1, 1, 1), 0, 0), Rect.zero);
    });

    test('four quarter turns come back to the start', () {
      const box = Rect.fromLTRB(0.1, 0.2, 0.4, 0.25);
      var turned = box;
      for (var i = 0; i < 4; i++) {
        turned = turnBox(turned, 1);
      }
      expect(turned.left, closeTo(box.left, 1e-9));
      expect(turned.bottom, closeTo(box.bottom, 1e-9));
      expect(turnBox(Rect.zero, 2), Rect.zero);
    });

    test('turn the same way the picture is turned', () {
      final page = img.Image(width: 200, height: 100);
      img.fill(page, color: img.ColorRgb8(255, 255, 255));
      img.fillRect(
        page,
        x1: 20,
        y1: 10,
        x2: 59,
        y2: 29,
        color: img.ColorRgb8(0, 0, 0),
      );
      final jpeg = img.encodeJpg(page, quality: 95);
      const box = Rect.fromLTRB(0.1, 0.1, 0.3, 0.3);
      for (var turns = 1; turns < 4; turns++) {
        final out = img.decodeJpg(
          prepareOcrPage((jpeg: jpeg, turns: turns, enhance: false))!,
        )!;
        expect(out.width, turns.isOdd ? 100 : 200);
        final middle = turnBox(box, turns).center;
        final pixel = out.getPixel(
          (middle.dx * out.width).round(),
          (middle.dy * out.height).round(),
        );
        expect(pixel.r, lessThan(60), reason: '$turns turns');
      }
    });

    test('a level box on a sideways page is placed on the picture', () {
      // Text runs downwards (90 degrees): a wide level box stands upright.
      final placed = boxInPicture(
        const Rect.fromLTWH(40, 90, 120, 20),
        90,
        const Size(200, 200),
      );
      expect(placed.width, closeTo(20, 1e-6));
      expect(placed.height, closeTo(120, 1e-6));
    });
  });

  group('readability', () {
    test('tells an upright reading from an upside-down or sideways one', () {
      final good = readabilityOf(linesOf(upright));
      final flipped = readabilityOf(linesOf(upsideDown));
      final junk = readabilityOf(linesOf(sidewaysJunk));
      expect(good.isGood, isTrue);
      expect(flipped.isGood, isFalse);
      expect(junk.isGood, isFalse);
      expect(good.score, greaterThan(flipped.score * 2));
      expect(junk.score, lessThan(2));
    });

    test('counts Hindi and is weighted by confidence', () {
      final sure = readabilityOf(linesOf(['रोगी का नाम सोहम'], confidence: 1));
      final unsure = readabilityOf(
        linesOf(['रोगी का नाम सोहम'], confidence: 0.4),
      );
      expect(sure.share, 1);
      expect(unsure.score, closeTo(sure.score * 0.4, 1e-9));
    });

    test('nothing read is nothing', () {
      final none = readabilityOf(const []);
      expect(none.score, 0);
      expect(none.share, 0);
    });
  });

  group('readUpright', () {
    test('a good upright page is read once', () async {
      final reader = FakeReader({(0, false): pass(upright, degrees: 0)});
      final page = await readUpright(reader.call);
      expect(reader.asked, [(0, false)]);
      expect(page.turns, 0);
      expect(page.lines, hasLength(upright.length));
    });

    test('lines running sideways name the turn to try, and it stops', () async {
      final reader = FakeReader({
        (0, false): pass(upright, degrees: 90),
        (3, false): pass(upright, degrees: 0),
      });
      final page = await readUpright(reader.call);
      expect(reader.asked, [(0, false), (3, false)]);
      expect(page.turns, 3);
    });

    test(
      'a sideways reading that reads worse turned moves its boxes',
      () async {
        final reader = FakeReader({(0, false): pass(upright, degrees: 180)});
        final page = await readUpright(reader.call);
        expect(reader.asked, [(0, false), (2, false)]);
        expect(page.turns, 2);
        // The first line was near the top left; upright it is bottom right.
        expect(page.lines.last.text, upright.first);
        expect(page.lines.last.box.top, closeTo(0.87, 1e-9));
      },
    );

    test('an upside-down page with no direction clue is found', () async {
      final reader = FakeReader({
        (0, false): pass(upsideDown, degrees: 0),
        (1, false): pass(sidewaysJunk),
        (3, false): pass(sidewaysJunk),
        (2, false): pass(upright, degrees: 0),
      });
      final page = await readUpright(reader.call);
      expect(reader.asked, [(0, false), (1, false), (3, false), (2, false)]);
      expect(page.turns, 2);
      expect(page.text, contains('Paracetamol'));
    });

    test('stops at the first good turn', () async {
      final reader = FakeReader({
        (0, false): pass(sidewaysJunk, degrees: 0),
        (1, false): pass(upright, degrees: 0),
      });
      final page = await readUpright(reader.call);
      expect(reader.asked, isNot(contains((3, false))));
      expect(page.turns, 1);
    });

    test('a short clean label is not turned', () async {
      final reader = FakeReader({
        (0, false): pass(['Amoxicillin'], degrees: 0),
      });
      final page = await readUpright(reader.call);
      expect(reader.asked, [(0, false), (0, true)]);
      expect(page.turns, 0);
      expect(page.text, 'Amoxicillin');
    });

    test('a faint page is read from the enhanced copy', () async {
      final reader = FakeReader({(0, true): pass(upright, degrees: 0)});
      final page = await readUpright(reader.call);
      expect(reader.asked, [(0, false), (0, true)]);
      expect(page.text, contains('Paracetamol'));
    });

    test('a faint sideways page is turned using the enhanced copy', () async {
      final reader = FakeReader({
        (0, true): pass(sidewaysJunk),
        (3, true): pass(upright, degrees: 0),
      });
      final page = await readUpright(reader.call);
      expect(reader.asked, [(0, false), (0, true), (1, true), (3, true)]);
      expect(page.turns, 3);
    });

    test(
      'low confidence tries enhancement once and keeps the better',
      () async {
        final reader = FakeReader({
          (0, false): pass(upright, degrees: 0, confidence: 0.4),
          (0, true): pass(upright, degrees: 0, confidence: 0.9),
        });
        final page = await readUpright(reader.call);
        expect(reader.asked, [(0, false), (0, true)]);
        expect(page.lines.first.confidence, 0.9);
      },
    );

    test('a worse enhanced copy is thrown away', () async {
      final reader = FakeReader({
        (0, false): pass(upright, degrees: 0, confidence: 0.5),
        (0, true): pass(['Dr.'], degrees: 0, confidence: 0.5),
      });
      final page = await readUpright(reader.call);
      expect(page.lines, hasLength(upright.length));
    });

    test('a blank page ends empty and unturned', () async {
      final reader = FakeReader({});
      final page = await readUpright(reader.call);
      expect(page.isEmpty, isTrue);
      expect(page.turns, 0);
      expect(reader.asked.where((a) => a.$2), hasLength(1));
      expect(reader.asked, hasLength(5));
    });
  });

  group('Windows reply', () {
    test('lines become fractions and carry the skew', () {
      final read = windowsPass({
        'width': 1000,
        'height': 2000,
        'angle': 7.3,
        'lines': [
          {
            'text': 'Date',
            'left': 100.0,
            'top': 200.0,
            'width': 300.0,
            'height': 40.0,
          },
        ],
      });
      expect(read.lines.single.box, const Rect.fromLTRB(0.1, 0.1, 0.4, 0.12));
      expect(read.directions.single.degrees, 7.3);
    });

    test('no angle and no lines is fine', () {
      final read = windowsPass({
        'width': 10,
        'height': 10,
        'angle': null,
        'lines': <Object?>[],
      });
      expect(read.lines, isEmpty);
      expect(read.directions, isEmpty);
    });
  });

  group('page files', () {
    late Directory folder;
    final jpeg = img.encodeJpg(img.Image(width: 40, height: 20));

    setUp(() => folder = Directory.systemTemp.createTempSync('ocr_test'));
    tearDown(() => folder.deleteSync(recursive: true));

    List<FileSystemEntity> left() =>
        folder.listSync(recursive: true).whereType<File>().toList();

    test('the size is read without decoding', () {
      expect(ocrPageSize(jpeg), (width: 40, height: 20));
      expect(ocrPageSize(Uint8List.fromList([1, 2, 3])), isNull);
    });

    test('are deleted after a read, one read at a time', () async {
      final engine = _FailingEngine(folder, false);
      await Future.wait([engine.read(jpeg), engine.read(jpeg), engine.close()]);
      expect(engine.seen, hasLength(2));
      expect(engine.most, 1);
      expect(engine.released, isTrue);
      expect(left(), isEmpty);
    });

    test('are deleted when the read fails, and the next still runs', () async {
      final engine = _FailingEngine(folder, true);
      await expectLater(
        engine.read(jpeg),
        throwsA(isA<OcrUnavailableException>()),
      );
      await expectLater(
        engine.read(jpeg),
        throwsA(isA<OcrUnavailableException>()),
      );
      expect(engine.seen, hasLength(2));
      expect(left(), isEmpty);
    });

    test('left behind by a killed app are swept away', () async {
      final old = File('${folder.path}/ocr_pages/page_old.jpg')
        ..createSync(recursive: true)
        ..setLastModifiedSync(
          DateTime.now().subtract(const Duration(hours: 1)),
        );
      await _FailingEngine(folder, false).read(jpeg);
      expect(old.existsSync(), isFalse);
    });
  });
}
