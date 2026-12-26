import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';

import 'package:doctor_management_app/features/radiology/ai/xray_accuracy.dart';

XrayMark _m(
  String image, {
  String kind = 'caries',
  String tooth = '',
  (double, double, double, double)? box,
  double? sure,
}) => XrayMark(
  image: image,
  kind: kind,
  tooth: tooth,
  box: box,
  confidence: sure,
);

const _a = (0.1, 0.1, 0.3, 0.3);
const _near = (0.12, 0.1, 0.32, 0.3);
const _far = (0.7, 0.7, 0.9, 0.9);

void main() {
  test('a mark counts once, for the same kind on the same image', () {
    final m = matchMarks(
      [_m('1', box: _a)],
      [
        _m('1', box: _near),
        _m('1', box: _a),
        _m('2', box: _a),
        _m('1', kind: 'periapical', box: _a),
      ],
    );
    expect(m.pairs.single.ai.box, _a, reason: 'the closest one');
    expect(m.missed, isEmpty);
    expect(m.extra, hasLength(3));
  });

  test('the tooth is enough without a box, a far box is not', () {
    expect(
      matchMarks([_m('1', tooth: '36')], [_m('1', tooth: '36')]).pairs,
      hasLength(1),
    );
    expect(
      matchMarks(
        [_m('1', tooth: '36', box: _a)],
        [_m('1', tooth: '37', box: _far)],
      ).pairs,
      isEmpty,
    );
    expect(matchMarks([_m('1')], [_m('1')]).pairs, isEmpty);
  });

  test('found, false alarms and tooth numbers are counted by problem', () {
    final s = scoreMarks(
      {'1', '2', '3', '4'},
      [
        _m('1', tooth: '36', box: _a),
        _m('2', tooth: '46', box: _a),
        _m('3', kind: 'impacted', tooth: '48', box: _a),
      ],
      [
        _m('1', tooth: '36', box: _near),
        _m('2', tooth: '47', box: _near),
        _m('4', tooth: '11', box: _a),
        _m('4', tooth: '21', box: _far),
        _m('9', tooth: '21', box: _far),
      ],
    );
    final c = s['caries']!;
    expect((c.real, c.found, c.extra), (2, 2, 2));
    expect((c.toothRight, c.toothKnown), (1, 2));
    expect(c.extraPerImage, 0.5);
    expect(c.meetsMinimum, isTrue);
    expect(s['impacted']!.foundShare, 0);
    expect(s['boneLoss']!.foundShare, isNull);
    expect(s['all']!.found, 2);
  });

  test('few X-rays give a wide range', () {
    XrayScore s(int real, int found) => XrayScore(
      images: 200,
      real: real,
      found: found,
      extra: 0,
      toothRight: 0,
      toothKnown: 0,
    );
    final few = s(10, 8).foundRange!, many = s(1000, 800).foundRange!;
    expect(few.$2 - few.$1, greaterThan(0.4));
    expect(many.$2 - many.$1, lessThan(0.06));
    expect(s(10, 10).foundRange!.$2, 1);
  });

  test('how sure it says it is, against how often it is right', () {
    final bands = sureness({'1', '2'}, [_m('1', tooth: '36')], [
      _m('1', tooth: '36', sure: 0.95),
      _m('2', tooth: '11', sure: 0.85),
      _m('2', tooth: '12', sure: 1),
    ]);
    expect(
      {
        for (final b in bands)
          if (b.marks > 0) b.band: (b.marks, b.right),
      },
      {'80 to 90%': (1, 0), '90 to 100%': (2, 1)},
    );
  });

  test('files are read, and a mistake names its line', () {
    final marks = readMarks(
      '\uFEFFimage,kind,tooth,x0,y0,x1,y1\r\n'
      '"a,1.png",Caries,36,0.3,0.3,0.1,0.1\r\n'
      '\r\n'
      'b.png,boneLoss,,,,,\r\n',
    );
    expect(marks.first.image, 'a,1.png');
    expect(marks.first.box, _a);
    expect(marks.last.box, isNull);
    final back = readMarks(writeMarks(marks));
    expect(back.first.image, 'a,1.png');
    expect(back.first.box, _a);
    expect(
      () => readMarks('image,kind\nx.png,crack'),
      throwsA(
        isA<FormatException>().having(
          (e) => e.message,
          'message',
          contains('Line 2'),
        ),
      ),
    );
    expect(
      () => readMarks('image,kind,x0,y0,x1,y1\nx.png,caries,10,20,30,40'),
      throwsFormatException,
    );
    expect(readImages('image,type\na.png,OPG\nb.png,small\n'), {
      'a.png',
      'b.png',
    });
  });

  test('the answer is read, and no answer is never "nothing found"', () {
    String reply(String text) => jsonEncode({
      'candidates': [
        {
          'content': {
            'parts': [
              {'text': text},
            ],
          },
        },
      ],
    });
    final marks = marksFromReply(
      reply(
        '```json\n[{"kind":"caries","tooth":36,"box":[0.3,0.1,0.1,0.3],'
        '"confidence":0.9},{"kind":"other"}]\n```',
      ),
      'a.png',
    );
    expect(marks.single.tooth, '36');
    expect(marks.single.box, _a);
    expect(marksFromReply(reply('[]'), 'a.png'), isEmpty);
    expect(() => marksFromReply(reply(''), 'a.png'), throwsFormatException);
    expect(() => marksFromReply('{}', 'a.png'), throwsFormatException);
  });

  test('the page says what cannot be said yet', () {
    final page = accuracyReport({'1'}, [_m('1', tooth: '36')], const []);
    expect(page, contains('Too few to say'));
    expect(page, contains('No healthy X-ray was in the set'));
    final b = accuracyReport({'1', '2'}, const [], [_m('2', tooth: '1')]);
    expect(b, contains('on 1 of the 2 healthy X-rays'));
  });

  test('two dentists are compared for a third to settle', () {
    final page = compareReport(
      [_m('1', tooth: '36', box: _a), _m('2', tooth: '11')],
      [_m('1', tooth: '37', box: _a), _m('3', tooth: '21')],
    );
    expect(page, contains('1 the same'));
    expect(page, contains('- 2: caries, tooth 11'));
    expect(page, contains('- 3: caries, tooth 21'));
    expect(page, contains('- 1: caries, tooth 36, or 37'));
  });
}
