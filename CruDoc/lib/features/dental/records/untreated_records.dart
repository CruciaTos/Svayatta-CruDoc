import 'package:doctor_management_app/features/dental/domain/untreated.dart';
import 'package:doctor_management_app/features/dental/records/dental_records_repo.dart';

/// Rows closed by hand, from their `untreatedClosed` records.
List<UntreatedClosing> untreatedClosings(Iterable<DentalRecord> records) => [
  for (final r in records)
    if (UntreatedOutcome.of(r.str('outcome')) case final outcome?)
      UntreatedClosing(
        patientId: r.patientId,
        keys: {
          if (r.data['keys'] case final List keys) ...keys.whereType<String>(),
        },
        outcome: outcome,
        at: r.recordedAt,
        until: r.date('until'),
      ),
];

/// The record that closes [keys]. A watched one says when to look again.
DentalRecord untreatedClosedRecord(
  String patientId,
  Iterable<String> keys,
  UntreatedOutcome outcome, {
  DateTime? until,
}) => DentalRecord.create(patientId, RecKind.untreatedClosed, {
  'keys': keys.toList(),
  'outcome': outcome.name,
  'until': ?until?.millisecondsSinceEpoch,
});

/// Work the dentist recorded outside the procedure log: filled root canals
/// ([endo]) and deep cleanings with a quadrant done ([srp]).
List<UntreatedWork> untreatedOtherWork({
  required Iterable<DentalRecord> endo,
  required Iterable<DentalRecord> srp,
}) => [
  for (final r in endo)
    if (r.str('status') == 'obturated')
      UntreatedWork(
        patientId: r.patientId,
        name: 'Root canal',
        teeth: [r.str('tooth')],
        at: r.date('obturatedOn') ?? r.recordedAt,
      ),
  for (final r in srp)
    if (r.data['quadrants'] case final Map quadrants)
      for (final q in quadrants.values)
        if (q is Map && q['status'] == 'done')
          UntreatedWork(
            patientId: r.patientId,
            name: 'Scaling and root planing',
            at: q['date'] is int
                ? DateTime.fromMillisecondsSinceEpoch(q['date'] as int)
                : r.recordedAt,
          ),
];
