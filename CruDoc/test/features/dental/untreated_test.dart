import 'package:flutter_test/flutter_test.dart';

import 'package:doctor_management_app/features/appointments/data/model/visits_model.dart';
import 'package:doctor_management_app/features/dental/data/models/dental_procedure_log_model.dart';
import 'package:doctor_management_app/features/dental/data/models/tooth_chart_entry_model.dart';
import 'package:doctor_management_app/features/dental/data/models/treatment_plan_line_item_model.dart';
import 'package:doctor_management_app/features/dental/domain/untreated.dart';
import 'package:doctor_management_app/features/dental/records/dental_records_repo.dart';
import 'package:doctor_management_app/features/dental/records/untreated_records.dart';

final _now = DateTime(2026, 12, 26, 9);
DateTime _ago(int days) => DateTime(_now.year, _now.month, _now.day - days, 11);

var _n = 0;

ToothChartEntryModel _found(
  String tooth,
  ToothCondition condition,
  int daysAgo, {
  String patient = 'p',
}) => _row(tooth, daysAgo, condition: condition.name, patient: patient);

ToothChartEntryModel _row(
  String tooth,
  int daysAgo, {
  String? condition,
  String? treatment,
  String patient = 'p',
}) => ToothChartEntryModel(
  id: 'c${_n++}',
  doctorId: 'd',
  patientId: patient,
  toothNumber: tooth,
  condition: condition,
  treatment: treatment,
  recordedAt: _ago(daysAgo),
  createdAt: _ago(daysAgo),
  updatedAt: _ago(daysAgo),
);

TreatmentPlanLineItemModel _plan(
  String name,
  int daysAgo, {
  List<String> teeth = const [],
  String status = 'proposed',
  int? changed,
  String patient = 'p',
  String? id,
}) => TreatmentPlanLineItemModel(
  id: id ?? 'i${_n++}',
  doctorId: 'd',
  patientId: patient,
  treatmentPlanId: 't',
  procedureName: name,
  toothNumbers: teeth,
  status: status,
  createdAt: _ago(daysAgo),
  updatedAt: _ago(changed ?? daysAgo),
);

DentalProcedureLogModel _log(
  String name,
  int daysAgo, {
  List<String> teeth = const [],
  String status = 'completed',
}) => DentalProcedureLogModel(
  id: 'l${_n++}',
  doctorId: 'd',
  patientId: 'p',
  procedureName: name,
  toothNumbers: teeth,
  status: status,
  performedAt: _ago(daysAgo),
  createdAt: _ago(daysAgo),
  updatedAt: _ago(daysAgo),
);

Visit _visit(int inDays, {VisitStatus status = VisitStatus.scheduled}) => Visit(
  id: 'v${_n++}',
  patientId: 'p',
  scheduledStart: _ago(-inDays),
  durationMinutes: 30,
  address: '',
  status: status,
  treatmentType: 'Cleaning',
  createdAt: _ago(30),
  updatedAt: _ago(30),
);

List<UntreatedPatient> _all({
  List<ToothChartEntryModel> chart = const [],
  List<TreatmentPlanLineItemModel> plans = const [],
  List<DentalProcedureLogModel> logs = const [],
  List<Visit> visits = const [],
  List<UntreatedWork> other = const [],
  List<UntreatedClosing> closings = const [],
  List<XrayFinding> xray = const [],
  Set<String> active = const {'p', 'q'},
  DateTime? now,
}) => untreated(
  chart: chart,
  plans: plans,
  logs: logs,
  visits: visits,
  activePatientIds: active,
  now: now ?? _now,
  otherWork: other,
  closings: closings,
  xray: xray,
);

XrayFinding _film(
  String tooth,
  int daysAgo, [
  ToothCondition condition = ToothCondition.caries,
]) => XrayFinding(
  patientId: 'p',
  tooth: tooth,
  condition: condition,
  at: _ago(daysAgo),
);

/// Each row of the one patient, as "Decay, tooth 36".
List<String> _texts(List<UntreatedPatient> all) => [
  for (final p in all)
    for (final i in p.items) i.text(),
];

void main() {
  group('planned treatment', () {
    test('waits 3 days once agreed and 14 once suggested', () {
      expect(
        _texts(
          _all(
            plans: [
              _plan('Crown', 2, teeth: ['11'], status: 'accepted'),
              _plan('Filling', 13, teeth: ['12']),
            ],
          ),
        ),
        isEmpty,
      );
      final all = _all(
        plans: [
          _plan('Crown', 3, teeth: ['11'], status: 'accepted'),
          _plan('Filling', 14, teeth: ['12']),
        ],
      );
      expect(
        {for (final i in all.single.items) i.label: i.group},
        {'Crown': UntreatedGroup.agreed, 'Filling': UntreatedGroup.suggested},
      );
    });

    test('work logged but never invoiced is done', () {
      expect(
        _all(
          plans: [
            _plan('Composite filling', 30, teeth: ['36'], status: 'accepted'),
          ],
          logs: [
            _log('Tooth filling (GIC)', 10, teeth: ['36']),
          ],
        ),
        isEmpty,
      );
    });

    test('work before the plan, on another tooth or unfinished is not it', () {
      for (final log in [
        _log('Filling', 40, teeth: ['36']),
        _log('Filling', 10, teeth: ['37']),
        _log('Filling', 10, teeth: ['36'], status: 'inProgress'),
        _log('Crown', 10, teeth: ['36']),
      ]) {
        expect(
          _texts(
            _all(
              plans: [
                _plan('Filling', 30, teeth: ['36'], status: 'accepted'),
              ],
              logs: [log],
            ),
          ),
          ['Filling, tooth 36'],
        );
      }
    });

    test('a follow-up about the work is not the work', () {
      expect(
        _all(
          plans: [
            _plan('Root canal', 30, teeth: ['36'], status: 'accepted'),
          ],
          logs: [
            _log('Root canal follow-up', 10, teeth: ['36']),
          ],
        ),
        hasLength(1),
      );
    });

    test('only the teeth still to do are listed', () {
      expect(
        _texts(
          _all(
            plans: [
              _plan('Filling', 30, teeth: ['36', '37'], status: 'accepted'),
            ],
            logs: [
              _log('Filling', 10, teeth: ['36']),
            ],
          ),
        ),
        ['Filling, tooth 37'],
      );
    });

    test('two problems on one tooth are settled one by one', () {
      expect(
        _texts(
          _all(
            plans: [
              _plan('Root canal', 30, teeth: ['36'], status: 'accepted'),
              _plan('Crown', 30, teeth: ['36'], status: 'accepted'),
            ],
            logs: [
              _log('Root canal', 10, teeth: ['36']),
            ],
          ),
        ),
        ['Crown, tooth 36'],
      );
    });

    test('scaling has no tooth and is matched by its kind', () {
      final plans = [_plan('Scaling', 30, status: 'accepted')];
      expect(_all(plans: plans), hasLength(1));
      expect(_all(plans: plans, logs: [_log('Scaling', 5)]), isEmpty);
      expect(
        _all(plans: plans, logs: [_log('Scaling and root planing', 5)]),
        isEmpty,
      );
    });

    test('an extracted tooth needs nothing but its replacement', () {
      final all = _all(
        chart: [_row('36', 5, condition: 'missing', treatment: 'extraction')],
        plans: [
          _plan('Root canal', 30, teeth: ['36'], status: 'accepted'),
          _plan('Implant', 30, teeth: ['36'], status: 'accepted'),
        ],
      );
      expect(_texts(all), ['Implant, tooth 36']);
    });

    test('a tooth that was saved is not coming out', () {
      expect(
        _all(
          plans: [
            _plan('Extraction', 30, teeth: ['36']),
          ],
          logs: [
            _log('Root canal', 10, teeth: ['36']),
          ],
        ),
        isEmpty,
      );
    });

    test('declined, invoiced and archived are never chased', () {
      expect(
        _all(
          plans: [
            _plan('Crown', 60, teeth: ['11'], status: 'declined'),
            _plan('Crown', 60, teeth: ['12'], status: 'invoiced'),
          ],
        ),
        isEmpty,
      );
      expect(
        _all(
          plans: [
            _plan('Crown', 60, teeth: ['11'], status: 'accepted'),
          ],
          active: const {'q'},
        ),
        isEmpty,
      );
    });

    test('a saved note on an old filling is not a new filling', () {
      expect(
        _texts(
          _all(
            chart: [
              _row('36', 400, treatment: 'filling'),
              _row('36', 5, treatment: 'filling'),
            ],
            plans: [
              _plan('Filling', 30, teeth: ['36'], status: 'accepted'),
            ],
          ),
        ),
        ['Filling, tooth 36'],
      );
    });
  });

  group('found, with no plan', () {
    test('appears after 14 days', () {
      expect(_all(chart: [_found('36', ToothCondition.caries, 13)]), isEmpty);
      final item = _all(
        chart: [_found('36', ToothCondition.caries, 14)],
      ).single.items.single;
      expect(item.text(), 'Decay, tooth 36');
      expect(item.group, UntreatedGroup.noPlan);
    });

    test('charted again at each visit, it counts from the first time', () {
      final item = _all(
        chart: [
          _found('36', ToothCondition.caries, 90),
          _found('36', ToothCondition.periapicalLesion, 2),
        ],
      ).single.items.single;
      expect(item.label, 'Periapical lesion');
      expect(item.since, _ago(90));
    });

    test('treated later or extracted, it goes', () {
      for (final log in [
        _log('Filling', 5, teeth: ['36']),
        _log('Extraction', 5, teeth: ['36']),
        _log('Pulpotomy', 5, teeth: ['36']),
      ]) {
        expect(
          _all(chart: [_found('36', ToothCondition.caries, 60)], logs: [log]),
          isEmpty,
        );
      }
    });

    test('an X-ray or a polish is not treatment', () {
      for (final name in ['RVG X-ray', 'Polishing', 'Consultation']) {
        expect(
          _all(
            chart: [_found('36', ToothCondition.caries, 60)],
            logs: [
              _log(name, 5, teeth: ['36']),
            ],
          ),
          hasLength(1),
          reason: name,
        );
      }
    });

    test('a filling does not settle an infected root', () {
      final chart = [_found('36', ToothCondition.periapicalLesion, 60)];
      expect(
        _all(
          chart: chart,
          logs: [
            _log('Filling', 5, teeth: ['36']),
          ],
        ),
        hasLength(1),
      );
      expect(
        _all(
          chart: chart,
          other: [
            UntreatedWork(
              patientId: 'p',
              name: 'Root canal',
              teeth: const ['36'],
              at: _ago(5),
            ),
          ],
        ),
        isEmpty,
      );
    });

    test('charted as needing care after the work, it is open again', () {
      expect(
        _all(
          chart: [
            _found('36', ToothCondition.caries, 90),
            _found('36', ToothCondition.caries, 20),
          ],
          logs: [
            _log('Restorative work', 40, teeth: ['36']),
          ],
        ),
        hasLength(1),
      );
    });

    test('a plan for the tooth speaks for it, even before its 14 days', () {
      expect(
        _all(
          chart: [_found('36', ToothCondition.caries, 60)],
          plans: [
            _plan('Filling', 2, teeth: ['36']),
          ],
        ),
        isEmpty,
      );
      expect(
        _all(
          chart: [_found('36', ToothCondition.caries, 60)],
          plans: [
            _plan('Filling', 50, teeth: ['36'], status: 'declined'),
          ],
        ),
        isEmpty,
      );
    });

    test('milk teeth and impacted teeth are left out', () {
      expect(
        _all(
          chart: [
            _found('75', ToothCondition.caries, 60),
            _found('38', ToothCondition.impacted, 60),
          ],
        ),
        isEmpty,
      );
      expect(
        _texts(
          _all(
            chart: [_found('38', ToothCondition.impacted, 60)],
            plans: [
              _plan('Extraction', 30, teeth: ['38']),
            ],
          ),
        ),
        ['Extraction, tooth 38'],
      );
    });

    test('bone loss on several teeth is one row', () {
      final chart = [
        for (final t in ['31', '32', '41'])
          _found(t, ToothCondition.boneLoss, 60),
      ];
      expect(_texts(_all(chart: chart)), ['Gum treatment, teeth 31, 32, 41']);
      expect(_all(chart: chart, logs: [_log('Scaling', 5)]), isEmpty);
      expect(
        _all(chart: chart, plans: [_plan('Scaling and root planing', 2)]),
        isEmpty,
      );
    });
  });

  test('a visit for something else shows the date and hides nothing', () {
    final all = _all(
      chart: [_found('36', ToothCondition.caries, 60)],
      visits: [_visit(9), _visit(3)],
    );
    expect(all.single.nextVisit, _ago(-3));
    expect(
      _all(
        chart: [_found('36', ToothCondition.caries, 60)],
        visits: [_visit(3, status: VisitStatus.cancelled)],
      ).single.nextVisit,
      isNull,
    );
  });

  test('older than a year is kept apart', () {
    final p = _all(
      chart: [
        _found('36', ToothCondition.periapicalLesion, 400),
        _found('26', ToothCondition.caries, 60),
      ],
    ).single;
    expect([for (final i in p.items) i.older], [false, true]);
    expect(p.recent!.line(), 'Decay, tooth 26');
    expect(p.line(), 'Decay, tooth 26 and 1 more');
    expect(
      _all(chart: [_found('36', ToothCondition.caries, 400)]).single.recent,
      isNull,
    );
  });

  test('root infection, fracture, decay, then the rest; oldest first', () {
    final all = _all(
      chart: [
        _found('11', ToothCondition.caries, 90),
        _found('12', ToothCondition.fractured, 20),
        _found('13', ToothCondition.periapicalLesion, 20),
        _found('14', ToothCondition.caries, 200),
        _found('15', ToothCondition.periapicalLesion, 30, patient: 'q'),
      ],
    );
    expect([for (final p in all) p.patientId], ['q', 'p']);
    expect(
      [for (final i in all.last.items) i.teeth.single],
      ['13', '12', '14', '11'],
    );
  });

  group('closed by hand', () {
    UntreatedClosing closing(
      UntreatedOutcome outcome,
      int daysAgo, {
      DateTime? until,
    }) => untreatedClosings([
      untreatedClosedRecord(
        'p',
        const ['tooth:36:caries'],
        outcome,
        until: until,
      ).copyWith(recordedAt: _ago(daysAgo)),
    ]).single;

    final chart = [_found('36', ToothCondition.caries, 60)];

    test('done elsewhere and not interested stay closed', () {
      for (final o in [
        UntreatedOutcome.elsewhere,
        UntreatedOutcome.notInterested,
      ]) {
        expect(_all(chart: chart, closings: [closing(o, 5)]), isEmpty);
      }
    });

    test('a watched one comes back on its day', () {
      final c = closing(UntreatedOutcome.watching, 5, until: _ago(-90));
      expect(_all(chart: chart, closings: [c]), isEmpty);
      expect(_all(chart: chart, closings: [c], now: _ago(-91)), hasLength(1));
    });

    test('found again after it was closed, it is new', () {
      expect(
        _all(
          chart: [
            _found('36', ToothCondition.caries, 200),
            _row('36', 150, treatment: 'filling'),
            _found('36', ToothCondition.caries, 20),
          ],
          closings: [closing(UntreatedOutcome.elsewhere, 100)],
        ),
        hasLength(1),
      );
    });
  });

  test('deep cleaning and filled canals count from their own records', () {
    final work = untreatedOtherWork(
      endo: [
        DentalRecord.create('p', RecKind.endo, {
          'tooth': '36',
          'status': 'obturated',
          'obturatedOn': _ago(5).millisecondsSinceEpoch,
        }),
        DentalRecord.create('p', RecKind.endo, {
          'tooth': '46',
          'status': 'inProgress',
        }),
      ],
      srp: [
        DentalRecord.create('p', RecKind.srp, {
          'quadrants': {
            'UR': {'status': 'done', 'date': _ago(4).millisecondsSinceEpoch},
            'LL': {'status': 'planned'},
          },
        }),
      ],
    );
    expect(
      _texts(
        _all(
          other: work,
          plans: [
            _plan('Root canal', 30, teeth: ['36'], status: 'accepted'),
            _plan('Root canal', 30, teeth: ['46'], status: 'accepted'),
            _plan('Scaling', 30, status: 'accepted'),
          ],
        ),
      ),
      ['Root canal, tooth 46'],
    );
  });

  group('seen on an X-ray', () {
    test('listed after 14 days, under found, saying where from', () {
      expect(_all(xray: [_film('36', 13)]), isEmpty);
      final item = _all(xray: [_film('36', 14)]).single.items.single;
      expect(item.text(), 'Decay, tooth 36 (X-ray)');
      expect(item.group, UntreatedGroup.noPlan);
      expect(item.key, 'tooth:36:caries');
      expect(_all(xray: [_film('36', 400)]).single.items.single.older, isTrue);
    });

    test('two films are one row, from the first', () {
      final item = _all(
        xray: [_film('36', 20), _film('36', 60)],
      ).single.items.single;
      expect(item.since, _ago(60));
    });

    test('already charted is one row, from the film', () {
      final item = _all(
        chart: [_found('36', ToothCondition.caries, 20)],
        xray: [_film('36', 60)],
      ).single.items.single;
      expect(item.text(), 'Decay, tooth 36');
      expect(item.since, _ago(60));
    });

    test('planned, or treated after the film, it goes', () {
      final xray = [_film('36', 60)];
      expect(
        _all(
          xray: xray,
          plans: [
            _plan('Filling', 2, teeth: ['36']),
          ],
        ),
        isEmpty,
      );
      expect(
        _all(
          xray: xray,
          plans: [
            _plan('Filling', 30, teeth: ['36'], status: 'declined'),
          ],
        ),
        isEmpty,
      );
      expect(
        _all(
          xray: xray,
          logs: [
            _log('Filling', 5, teeth: ['36']),
          ],
        ),
        isEmpty,
      );
      expect(
        _all(
          chart: [_row('36', 5, treatment: 'filling')],
          xray: xray,
        ),
        isEmpty,
      );
    });

    test('treated before the film, it still shows', () {
      for (final chart in [
        [_row('36', 90, treatment: 'filling')],
        // The chart still reads decay, but that decay was filled.
        [_found('36', ToothCondition.caries, 200)],
      ]) {
        expect(
          _texts(
            _all(
              chart: chart,
              logs: [
                _log('Filling', 90, teeth: ['36']),
              ],
              xray: [_film('36', 60)],
            ),
          ),
          ['Decay, tooth 36 (X-ray)'],
        );
      }
    });

    test('extracted or missing on or after the film, it goes', () {
      for (final days in [60, 5]) {
        expect(
          _all(
            chart: [_row('36', days, condition: 'missing')],
            xray: [_film('36', 60)],
          ),
          isEmpty,
        );
      }
    });

    test('closed, it stays closed once charted, and a new one reopens', () {
      final closings = [
        UntreatedClosing(
          patientId: 'p',
          keys: const {'tooth:36:caries'},
          outcome: UntreatedOutcome.notInterested,
          at: _ago(40),
        ),
      ];
      expect(_all(xray: [_film('36', 60)], closings: closings), isEmpty);
      expect(
        _all(
          chart: [_found('36', ToothCondition.caries, 20)],
          xray: [_film('36', 60)],
          closings: closings,
        ),
        isEmpty,
      );
      expect(
        _all(
          xray: [_film('36', 60), _film('36', 20)],
          logs: [
            _log('Filling', 30, teeth: ['36']),
          ],
          closings: closings,
        ),
        hasLength(1),
      );
    });

    test('bone loss joins the one gum row; treated gums stay done', () {
      final film = [_film('41', 30, ToothCondition.boneLoss)];
      final chart = [_found('31', ToothCondition.boneLoss, 90)];
      final item = _all(chart: chart, xray: film).single.items.single;
      expect(item.text(), 'Gum treatment, teeth 31, 41 (X-ray)');
      expect(item.key, 'gums');
      expect(
        _texts(_all(chart: chart, xray: film, logs: [_log('Scaling', 60)])),
        ['Bone loss, tooth 41 (X-ray)'],
      );
      expect(
        _all(chart: chart, xray: film, logs: [_log('Scaling', 5)]),
        isEmpty,
      );
    });

    test('an archived patient is left out', () {
      expect(_all(xray: [_film('36', 60)], active: const {'q'}), isEmpty);
    });
  });

  test('the message never says what is wrong', () {
    expect(
      untreatedMessage(name: 'Asha', doctor: 'Mehta'),
      'Hello Asha, Dr. Mehta had advised a treatment at an earlier visit. '
      'Would you like to book a time?',
    );
    expect(
      untreatedMessage(name: 'Asha', doctor: 'Dr Mehta'),
      contains('Asha, Dr Mehta had'),
    );
    expect(untreatedMessage(name: 'Asha'), contains('your dentist had'));
  });
}
