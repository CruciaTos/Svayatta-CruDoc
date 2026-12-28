import 'package:doctor_management_app/core/services/callable_client.dart';
import 'package:doctor_management_app/features/dental/records/dental_records_repo.dart';
import 'package:doctor_management_app/features/therapy/data/home_facts.dart';
import 'package:doctor_management_app/features/therapy/data/home_report_sync.dart';
import 'package:flutter_test/flutter_test.dart';

class _Repo extends Fake implements DentalRecordsRepository {
  final rows = <String, DentalRecord>{};
  int writes = 0;

  @override
  Future<DentalRecord?> byId(String id) async => rows[id];

  @override
  Future<void> saveMany(String doctorId, List<DentalRecord> records) async {
    for (final r in records) {
      rows[r.id] = r;
      writes++;
    }
  }
}

class _Server extends CallableClient {
  final asked = <Map<String, dynamic>>[];
  Map<String, dynamic> days = {};

  @override
  Future<dynamic> call(
    String name,
    Map<String, dynamic> data, {
    Duration? timeout,
  }) async {
    expect(name, 'careReports');
    asked.add(data);
    return {
      'now': 500,
      'patients': [
        {'patientId': 'p', 'stopAt': 6, 'days': days},
      ],
    };
  }
}

void main() {
  Map<String, dynamic> day(int? pain) => {
    'done': ['raise'],
    'pain': pain,
    'feel': <String, dynamic>{},
  };

  test('answers land in one record a patient, older days kept', () async {
    final repo = _Repo(), server = _Server();
    final sync = HomeReportSync(repo: repo, clinicId: 'c', client: server);
    server.days = {'2026-12-24': day(5)};
    expect(await sync.pull(), 1);
    server.days = {'2026-12-25': day(3)};
    expect(await sync.pull(), 1);
    // The same again writes nothing.
    expect(await sync.pull(), 0);
    expect(repo.writes, 2);
    final r = repo.rows.values.single;
    expect(r.kind, RecKind.physioHomeReport);
    expect(r.patientId, 'p');
    expect(r.data['stopAt'], 6);
    expect((r.data['days'] as Map).keys, ['2026-12-24', '2026-12-25']);
    expect([for (final a in server.asked) a['since']], [0, 500, 500]);
  });

  test('reading one patient leaves the clock of the full read alone', () async {
    final server = _Server();
    final sync = HomeReportSync(repo: _Repo(), clinicId: 'c', client: server);
    await sync.pull(patientId: 'p');
    await sync.pull();
    expect(server.asked.first.containsKey('since'), isFalse);
    expect(server.asked.last['since'], 0);
  });

  test('the suggestions come from the records', () {
    final r = DentalRecord.create('p', RecKind.physioHomeReport, {
      'stopAt': 7,
      'days': {'2026-12-20': day(8)},
    });
    final f = homeFacts([r], DateTime(2026, 12, 26));
    expect(f.pain.single.value, 8);
    expect(f.stopped.single.value, 6);
  });
}
