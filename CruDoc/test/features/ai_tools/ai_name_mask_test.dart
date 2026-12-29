import 'package:flutter_test/flutter_test.dart';

import 'package:doctor_management_app/core/clinic/clinic_permission.dart';
import 'package:doctor_management_app/features/ai_tools/core/ai_agent.dart';
import 'package:doctor_management_app/features/ai_tools/core/ai_tool.dart';

void main() {
  group('AiNameMask', () {
    test('a name becomes tokens for the model and comes back', () {
      final m = AiNameMask()..learn('Rahul Sharma');
      final out = m.out('Book rahul SHARMA at 5');
      expect(out, 'Book P1 P2 at 5');
      expect(out.contains('Rahul'), isFalse);
      expect(m.back('Booked P1 P2.'), 'Booked Rahul Sharma.');
    });

    test('tokens are stable and tool arguments get names back', () {
      final m = AiNameMask()
        ..learn('Rahul Sharma')
        ..learn('Rahul Verma');
      expect(m.out('Rahul'), m.out('rahul'));
      expect(m.out('Verma'), 'P3');
      expect(m.backArgs({'query': 'P1 P2', 'limit': 3, 'patientId': 'P1'}), {
        'query': 'Rahul Sharma',
        'limit': 3,
        'patientId': 'P1', // ids are never touched
      });
    });

    test('a 2-letter name is hidden, an everyday word is not', () {
      final m = AiNameMask()
        ..learn('Om Do')
        ..learn('ओम');
      expect(m.out('do book Om for ओम'), 'do book P1 for P3');
      expect(m.out('OM and Do'), 'P1 and P2');
      expect(m.back('P1 is booked'), 'Om is booked');
    });

    test('a tool result is masked and learns names it carries', () {
      final m = AiNameMask();
      final json =
          m.outJson({
                'patientName': 'Asha Patil',
                'patientId': 'abc123',
                'reason': 'Follow up for Asha, call 98765 43210',
                'visits': [
                  {'with': 'Patil'},
                ],
              })!
              as Map;
      expect(json['patientName'], 'P1 P2');
      expect(json['patientId'], 'abc123');
      expect(json['reason'], 'Follow up for P1, call [phone]');
      expect((json['visits'] as List).first['with'], 'P2');
    });
  });

  test('toModelJson keeps note text out', () {
    final r = AiToolResult.ok({
      'conditions': ['Asthma'],
      'hasDoctorsNote': true,
      'doctorsNote': 'secret',
      'visits': [
        {'date': '2026-12-17', 'notes': 'secret'},
      ],
    });
    final j = r.toModelJson();
    expect(j.containsKey('doctorsNote'), isFalse);
    expect(j['hasDoctorsNote'], true);
    expect(((j['visits'] as List).first as Map).containsKey('notes'), isFalse);
    expect(j['conditions'], ['Asthma']);
  });

  test('AiToolContext.can denies a permission when access is null', () {
    final ctx = AiToolContext(
      read: <T>(p) => throw UnimplementedError(),
      access: null,
    );
    expect(ctx.can(null), isTrue);
    expect(ctx.can(ClinicPermission.billing), isFalse);
  });
}
