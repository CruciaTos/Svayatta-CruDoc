import 'package:flutter_test/flutter_test.dart';

import 'package:doctor_management_app/features/dental/records/dental_records_repo.dart';
import 'package:doctor_management_app/features/therapy/data/body_sessions.dart';
import 'package:doctor_management_app/features/therapy/data/session_machines.dart';
import 'package:doctor_management_app/features/therapy/data/session_note_draft.dart';
import 'package:doctor_management_app/features/therapy/domain/modality_models.dart';

class _Repo extends DentalRecordsRepository {
  final rows = <String, DentalRecord>{};

  @override
  Future<List<DentalRecord>> forPatient(String d, String p, String k) async => [
    for (final r in rows.values)
      if (r.patientId == p && r.kind == k) r,
  ];

  @override
  Future<void> save(String d, DentalRecord r) async => rows[r.id] = r;

  @override
  Future<void> delete(String id) async => rows.remove(id);
}

Map<String, dynamic> _t(String id, String place, [String side = 'R']) => {
  'id': id,
  'name': id.toUpperCase(),
  'area': place.toLowerCase(),
  'side': side,
  'place': place,
};

const _squat = {
  'exerciseId': 'squat',
  'name': 'Squat',
  'sets': 3,
  'reps': 10,
  'hold': 0,
  'perDay': 1,
};

void main() {
  final n = DateTime.now();
  final today = DateTime(n.year, n.month, n.day, 12);
  late _Repo repo;
  setUp(() => repo = _Repo());

  Future<BodySessionBook> open([DateTime? at]) async {
    final b = BodySessionBook(
      repo: repo,
      doctorId: 'd',
      patientId: 'p',
      clock: () => at ?? today,
      machines: SessionMachineLog(repo: repo, doctorId: 'd', patientId: 'p'),
    );
    await b.load();
    return b;
  }

  Future<List<ModalityApplication>> log() async => modalityApplications(
    await repo.forPatient('d', 'p', RecKind.physioModality),
  );

  test('last time is offered, never added by itself', () async {
    final before = await open(today.subtract(const Duration(days: 7)));
    before.setExercises(before.today, [_squat]);
    before.setTreatments(before.today, [_t('tens', 'Knee'), _t('hot', 'Knee')]);
    await before.saved;
    final b = await open();
    expect(b.today.isEmpty, isTrue);
    expect(b.lastTime(b.today)!.exercises.single.name, 'Squat');
    b.setTreatments(b.today, [_t('tens', 'Knee')]);
    expect(b.lastTime(b.today)!.treatments.single.id, 'hot');
    // Not into a day that is over.
    expect(b.lastTime(b.sessions.last), isNull);
  });

  test('a machine on the body is logged once, and leaves with it', () async {
    final b = await open();
    b.setTreatments(b.today, [_t('tens', 'Knee'), _t('dry', 'Knee')]);
    b.setTreatments(b.today, [_t('tens', 'Knee'), _t('dry', 'Knee')]);
    await b.saved;
    final a = (await log()).single;
    expect((a.modalityId, a.site), ('tens', 'Knee, right'));
    expect(a.isIncomplete, isTrue);

    // Settings typed in come back when the treatment does.
    await repo.save(
      'd',
      a.record.copyWith(data: {...a.record.data, 'minutes': 20}),
    );
    b.setTreatments(b.today, []);
    await b.saved;
    expect(await log(), isEmpty);
    b.setTreatments(b.today, [_t('tens', 'Knee')]);
    await b.saved;
    expect((await log()).single.minutes, 20);
  });

  test('one already logged by hand is taken over, not doubled', () async {
    DentalRecord hand(String site) => DentalRecord.create(
      'p',
      RecKind.physioModality,
      ModalityApplication.toData(
        modalityId: 'tens',
        site: site,
        minutes: 15,
        params: const {'frequency': '80'},
        note: '',
      ),
      at: today,
    );
    await repo.save('d', hand('R knee'));
    await repo.save('d', hand('L shoulder'));
    final b = await open();
    b.setTreatments(b.today, [_t('tens', 'Knee')]);
    await b.saved;
    final all = await log();
    expect(all, hasLength(2));
    final mine = all.singleWhere((a) => a.record.str('sessionId').isNotEmpty);
    expect((mine.site, mine.minutes), ('R knee', 15));
  });

  test('last settings: the same place first, and only written ones', () {
    ModalityApplication app(String site, int daysAgo, String? hz) =>
        ModalityApplication.fromRecord(
          DentalRecord.create(
            'p',
            RecKind.physioModality,
            ModalityApplication.toData(
              modalityId: 'tens',
              site: site,
              minutes: hz == null ? null : 20,
              params: {'frequency': ?hz},
              note: '',
            ),
            at: today.subtract(Duration(days: daysAgo)),
          ),
        );
    final all = [
      app('R knee', 0, null),
      app('L shoulder', 3, '100'),
      app('Knee, right', 7, '80'),
    ];
    ModalityApplication? find(String site, [String id = 'tens']) =>
        lastSettings(all, modalityId: id, site: site);
    expect(settingsText(find('Knee, right')!), '80 Hz · 20 min');
    expect(settingsText(find('Lower back')!), '100 Hz · 20 min');
    expect(find('Knee, right', 'ift'), isNull);
  });

  test('the note says only what was recorded, and only once', () {
    final s = BodySession(
      visitId: 'v',
      at: today,
      label: '',
      record: DentalRecord.create('p', RecKind.physioSession, {
        'findings': [
          {'id': 'm_biceps_brachii_muscle_r', 'condition': 'Strain', 'pain': 3},
        ],
        'treatments': [_t('dry', 'Neck')],
        'supplies': {
          'dry|neck|R|Neck|': [
            {'name': 'Needles', 'qty': 6},
            {'name': 'Gel', 'qty': 0, 'open': true},
          ],
        },
        'exercises': [_squat],
      }),
    );
    final text = sessionNoteDraft(s);
    expect(
      text,
      'Findings\n- Right biceps brachii: Strain; pain 3 of 10\n\n'
      'Treatment given\n- DRY: Neck, right; Needles 6\n\n'
      'Home exercises\n- Squat: 3 sets x 10 reps, 1 time a day',
    );
    expect(sessionNoteDraft(s, note: 'Felt better.\n\n$text'), isEmpty);
    expect(
      sessionNoteDraft(s, note: text.replaceFirst('Needles 6', '6 needles')),
      isEmpty,
    );
    expect(
      sessionNoteDraft(
        s,
        note: 'Home exercises\n- Squat: 3 sets x 10 reps, 1 time a day',
      ),
      isNot(contains('Squat')),
    );
  });
}
