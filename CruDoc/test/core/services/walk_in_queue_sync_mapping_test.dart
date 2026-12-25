import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:doctor_management_app/core/services/sync_row_mapper.dart';

/// What a downloaded queue document does to the local row. The upload side
/// (FirestoreSyncService._firestoreDataFor) writes `calledAt: null` as an
/// explicit key and sends it with SetOptions(merge: true), which overwrites
/// the server field with null; it does not skip nulls. So a released token
/// reaches other devices as waiting with no calledAt, and this is the other
/// half: that null clears the field on the receiving device.
Map<String, Object?> _download(Map<String, Object?> data) => syncSqliteRowFor(
  'walk_in_queue',
  'q1',
  data,
  'clinic-1',
  holdsClinicalFields: true,
  decrypt: (s) => s ?? '',
  now: 1000,
);

void main() {
  final calledAt = DateTime(2026, 12, 12, 10, 30);
  final base = <String, Object?>{
    'status': 'called',
    'tokenNumber': 3,
    'queueDate': '2026-12-12',
    'checkedInAt': Timestamp.fromDate(DateTime(2026, 12, 12, 9)).millisecondsSinceEpoch,
    'calledAt': calledAt.millisecondsSinceEpoch,
  };

  test('a called token downloads with its calledAt', () {
    final row = _download(base);
    expect(row['status'], 'called');
    expect(row['calledAt'], calledAt.millisecondsSinceEpoch);
  });

  test('a released token (waiting, calledAt null) clears calledAt locally', () {
    final row = _download({...base, 'status': 'waiting', 'calledAt': null});
    expect(row['status'], 'waiting');
    expect(row.containsKey('calledAt'), isTrue,
        reason: 'the column is written, so the old value cannot linger');
    expect(row['calledAt'], isNull);
    expect(row['tokenNumber'], 3);
    expect(row['checkedInAt'], base['checkedInAt']);
  });

  test('arrival downloads, and going back to booked clears it', () {
    final here = DateTime(2026, 12, 12, 9, 5).millisecondsSinceEpoch;
    expect(_download({...base, 'arrivedAt': here})['arrivedAt'], here);
    final row = _download({...base, 'arrivedAt': null});
    expect(row.containsKey('arrivedAt'), isTrue);
    expect(row['arrivedAt'], isNull);
  });

  test('setting off for a home visit downloads, and clears', () {
    final left = DateTime(2026, 12, 12, 9, 5).millisecondsSinceEpoch;
    expect(
      _download({...base, 'travelStartedAt': left})['travelStartedAt'],
      left,
    );
    expect(_download(base)['travelStartedAt'], isNull);
  });

  test('a document with no calledAt field at all also clears it', () {
    final withoutField = {...base, 'status': 'waiting'}..remove('calledAt');
    final row = _download(withoutField);
    expect(row['calledAt'], isNull);
  });
}
