import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:doctor_management_app/core/services/callable_client.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';
import 'package:doctor_management_app/features/dashboard/data/providers/doctor_identity_provider.dart';
import 'package:doctor_management_app/features/dental/records/dental_records_repo.dart';
import 'package:doctor_management_app/features/therapy/data/body_sessions.dart';
import 'package:doctor_management_app/features/therapy/data/care_share.dart';
import 'package:doctor_management_app/features/therapy/presentation/send_session_dialog.dart';
import '../patients/patients_fixtures.dart';

/// Hears what would go to the server.
class _Server extends CallableClient {
  final calls = <Map<String, dynamic>>[];
  CallableException? refuse;

  @override
  Future<dynamic> call(
    String name,
    Map<String, dynamic> data, {
    Duration? timeout,
  }) async {
    expect(name, 'shareCareSession');
    if (refuse != null) throw refuse!;
    calls.add(data);
    return {
      'url': data['stop'] == true ? null : 'https://care.test/#abc',
    };
  }
}

void main() {
  final patient = sohamBoridkar;
  final session = BodySession(
    visitId: 'v1',
    at: DateTime(2026, 12, 23, 9),
    label: 'Today',
    record: DentalRecord.create(patient.id, RecKind.physioSession, {
      'visitId': 'v1',
      'findings': [
        {'id': 'x', 'condition': 'Strain'},
      ],
      'exercises': [
        for (final n in ['Squat', 'Wall sit'])
          {'exerciseId': n, 'name': n, 'sets': 3, 'reps': 10, 'hold': 0, 'perDay': 2},
      ],
      'treatments': [
        {'id': 'us', 'name': 'Ultrasound', 'place': 'Shoulder', 'side': 'R', 'area': 'shoulder'},
      ],
    }),
  );

  late _Server server;
  late List<DateTime?> sent;
  String? copied;

  Future<void> open(WidgetTester t) async {
    server = _Server();
    sent = [];
    copied = null;
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (m) async {
        if (m.method == 'Clipboard.setData') {
          copied = (m.arguments as Map)['text'] as String;
        }
        return null;
      },
    );
    await t.pumpWidget(
      ProviderScope(
        overrides: [
          careShareApiProvider.overrideWithValue(CareShareApi(client: server)),
          doctorIdentityProvider.overrideWithValue(
            const DoctorIdentity(fullName: 'Dr Rao', clinicName: 'Move Well'),
          ),
        ],
        child: MaterialApp(
          theme: CruTheme.day(),
          home: Scaffold(
            body: SendSessionDialog(
              patient: patient,
              session: session,
              onSent: sent.add,
            ),
          ),
        ),
      ),
    );
    await t.pump();
  }

  testWidgets('sends what is ticked, and never the findings', (t) async {
    await open(t);
    await t.tap(find.text('Wall sit'));
    await t.pump();
    await t.tap(find.text('Copy link'));
    await t.pump();
    await t.pump();
    final data = server.calls.single;
    expect([for (final e in data['exercises'] as List) (e as Map)['name']], ['Squat']);
    expect(data['treatments'], hasLength(1));
    expect(data['date'], '2026-12-23');
    expect(data['sessionKey'], session.record!.id);
    expect(data['firstName'], patient.firstName);
    expect('$data', isNot(contains('Strain')));
    expect('$data', isNot(contains(patient.phone)));
    expect(copied, 'https://care.test/#abc');
    expect(sent.single, isNotNull);
    expect(find.text('Link copied.'), findsOneWidget);
  });

  testWidgets('nothing ticked sends nothing', (t) async {
    await open(t);
    for (final n in ['Squat', 'Wall sit', 'Ultrasound']) {
      await t.tap(find.text(n));
      await t.pump();
    }
    await t.tap(find.text('Copy link'));
    await t.pump();
    expect(server.calls, isEmpty);
    expect(find.text('Tick something to send.'), findsOneWidget);
  });

  testWidgets('a failure says so and marks nothing as sent', (t) async {
    await open(t);
    server.refuse = const CallableException('unavailable', '');
    await t.tap(find.text('Copy link'));
    await t.pump();
    await t.pump();
    expect(find.textContaining('Could not send'), findsOneWidget);
    expect(sent, isEmpty);
    expect(copied, isNull);
  });

  test('the message greets by first name and carries the link', () {
    final m = careMessage(
      firstName: 'Asha',
      clinicName: 'Move Well',
      url: 'https://care.test/#abc',
      exercises: true,
    );
    expect(m, contains('Hello Asha'));
    expect(m, contains('Move Well'));
    expect(m, contains('https://care.test/#abc'));
  });
}
