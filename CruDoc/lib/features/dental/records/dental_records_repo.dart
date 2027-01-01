import 'package:doctor_management_app/core/services/row_undo.dart';
import 'package:doctor_management_app/core/utils/app_notice.dart';

import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import 'package:doctor_management_app/core/database/local_database.dart';
import 'package:doctor_management_app/core/services/firestore_sync_service.dart';
import 'package:doctor_management_app/core/services/local_database_service.dart';
import 'package:doctor_management_app/features/dental/presentation/providers/dental_desktop_providers.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

/// Kinds of dental clinical record.
abstract final class RecKind {
  static const perio = 'perio';
  static const perioDx = 'perioDx';
  static const srp = 'srp';
  static const endo = 'endo';
  static const consent = 'consent';
  static const recall = 'recall';
  static const recallRule = 'recallRule';
  static const pain = 'pain';
  static const tmd = 'tmd';
  static const frankl = 'frankl';
  static const checklist = 'checklist';
  static const meta = 'meta';

  /// What the 3D view found on the tongue, cheeks, lips, palate and jaw
  /// joints `{visitId, findings: {partId: [issueId]}}` (patientId = patient,
  /// one per visit, updated in place, holding everything known by then).
  static const mouthExam = 'mouthExam';

  /// Oral medicine history (one per patient, updated in place).
  static const omHistory = 'omHistory';

  /// Bold, italic and underline of a patient's note (one per patient).
  static const noteStyle = 'noteStyle';

  /// Eruption chart (one per patient, updated in place).
  static const eruption = 'eruption';

  /// The clinic's own emergency protocols (no patient).
  static const emergencyProtocol = 'emergencyProtocol';

  /// Referrals sent and received (patientId = patient).
  static const referral = 'referral';

  /// Referral contacts / directory (patientId = '').
  static const referralContact = 'referralContact';

  /// Prosthodontic lab cases (patientId = patient).
  static const labCase = 'labCase';

  /// Untreated work someone closed by hand `{keys: [UntreatedItem.key],
  /// outcome: watching|elsewhere|notInterested, until?}` (patientId =
  /// patient, one per closing).
  static const untreatedClosed = 'untreatedClosed';

  /// What the patient said about a cloud AI seeing their X-rays `{use, agreed,
  /// guardian, version, text, askedBy}` (patientId = patient, one per answer;
  /// the newest counts).
  static const aiConsent = 'aiConsent';

  /// Orthodontic photo series (patientId = patient).
  static const photoSet = 'photoSet';

  /// Orthodontic cases (patientId = patient).
  static const orthoCase = 'orthoCase';

  /// Sedation and anaesthesia cases (patientId = patient).
  static const sedationCase = 'sedationCase';

  /// Clinic custom form templates (patientId = '').
  static const formTemplate = 'formTemplate';

  /// Patient filled form responses (patientId = patient).
  static const formResponse = 'formResponse';

  /// Physiotherapy session photo series (patientId = patient).
  static const physioPhotoSet = 'physioPhotoSet';

  /// Physiotherapy 3D muscle chart findings (patientId = patient).
  static const muscleChart = 'muscleChart';

  /// What one physiotherapy session held on the 3D body
  /// `{visitId, exercises: [HepItem], treatments: [{id, name, area, side,
  /// place, at?, n?, part?}], findings?}` (patientId = patient, one per
  /// visit, updated in place). `visitId` is empty on a day with no visit.
  static const physioSession = 'physioSession';

  /// Files added from a visit's session pop-up: one record per visit,
  /// `{visitId, fileIds}` (any specialty).
  static const visitFiles = 'visitFiles';

  /// Physiotherapy exercises the physio added, or media attached to a bundled
  /// exercise: `{exerciseId, custom?, ...}` (patientId = '').
  static const physioExercise = 'physioExercise';

  /// What is planned for a session `{session, from, treatment, exercises,
  /// check}` (patientId = patient, any specialty). `from` is the session it
  /// was written at the end of. `session` is the one it was used in, a visit
  /// or a token id; empty while it still waits for the next one.
  static const sessionPlan = 'sessionPlan';

  /// Physiotherapy home exercise program (patientId = patient).
  static const physioHep = 'physioHep';

  /// What the patient marked on their exercise page, as they reported it
  /// `{stopAt, days: {yyyy-MM-dd: {done, pain, feel}}}` (patientId = patient,
  /// one per patient, updated in place).
  static const physioHomeReport = 'physioHomeReport';

  /// One physiotherapy goal with a target date
  /// `{text, target, status, note}` (patientId = patient).
  static const physioGoal = 'physioGoal';

  /// Physiotherapy intake screening: which red and yellow flags were asked
  /// about and what the answer was `{flags: {id: present|absent}, note}`
  /// (patientId = patient, one per patient, updated in place).
  static const physioScreening = 'physioScreening';

  /// Physiotherapy health check `{answers: {itemId: present|absent}, places:
  /// {itemId: [place]}, medicines, surgeries, allergies, noAllergies,
  /// confirmedAt}` (patientId = patient, one per patient, updated in place).
  /// Cancer, steroids and fever are answered in `physioScreening`.
  static const physioHealth = 'physioHealth';

  /// The health questions a dentist asked, the same shape as `physioHealth`
  /// with every answer in `answers` (patientId = patient, one per patient,
  /// updated in place). Apart from `physioHealth`, so asking one does not
  /// make a dental patient a physio patient.
  static const dentalHealth = 'dentalHealth';

  /// Health questions sent to the patient's own page, and what they sent back
  /// `{askedAt, at, answers: {itemId: bool}, medicines, allergies}`
  /// (patientId = patient, one per patient, updated in place).
  static const healthForm = 'healthForm';

  /// Physiotherapy first assessment, one per problem the patient came with
  /// `{problem, places, onset, since, feels, timing, worse, better, past,
  /// work, limits}` (patientId = patient).
  static const physioIntake = 'physioIntake';

  /// The physio's own opinion, and the suggestions they set aside
  /// `{text, patternId, intakeId, dismissed}` (patientId = patient, one per
  /// `physioIntake`, updated in place).
  static const physioOpinion = 'physioOpinion';

  /// A saved home exercise program the clinic reuses, same shape as
  /// `physioHep` (`{title, note, items}`) but belonging to no patient
  /// (patientId = '', clinic-wide).
  static const physioHepTemplate = 'physioHepTemplate';

  /// Physiotherapy pain and function score `{pain, worst, function, note}`
  /// (patientId = patient).
  static const physioProgress = 'physioProgress';

  /// Physiotherapy ROM and strength assessment
  /// `{region, rows: [{move, lDeg, rDeg, lMmt, rMmt, lPhotos, rPhotos}],
  /// note}`
  /// (patientId = patient).
  static const physioRom = 'physioRom';

  /// Physiotherapy session package
  /// `{name, total, price?, validUntil?, note, used: [epochMs]}`
  /// (patientId = patient).
  static const physioPackage = 'physioPackage';

  /// Physiotherapy special test result `{testId, side, result, note}`
  /// (patientId = patient).
  static const physioTestResult = 'physioTestResult';

  /// A neurological screen of one limb region
  /// `{region, findings: [{level, side, power?, sensation, reflex}],
  /// upperMotorSigns: [id], note}` (patientId = patient).
  ///
  /// Red flags are NOT stored here: bladder and bowel change, saddle
  /// numbness and progressive weakness belong to `physioScreening`, which
  /// raises its own banner. Two copies of the same question is how one ends
  /// up unanswered.
  static const physioNeuroScreen = 'physioNeuroScreen';

  /// One completed outcome measure `{scaleId, answers: {itemId: index},
  /// value?, note}` (patientId = patient).
  ///
  /// `answers` for a questionnaire, `value` for a measure that is a single
  /// figure (a walk distance, a timed test). The score itself is never
  /// stored: it is derived from the answers every time, so a scoring rule
  /// that is corrected also corrects the history instead of leaving old
  /// records carrying a number nothing can reproduce.
  static const physioScaleScore = 'physioScaleScore';

  /// One electrotherapy or modality application in a session
  /// `{modalityId, site, minutes, params: {paramId: value}, note}`
  /// (patientId = patient).
  ///
  /// One record per application, not per session: a knee and a shoulder
  /// treated on the same day were two applications at two sets of settings,
  /// and a log that averaged them could not answer what was actually given.
  static const physioModality = 'physioModality';

  /// The supplies each physio treatment usually takes, and the stock items
  /// they come from `{kits: {treatmentId: [supply]}, links: {name: itemId}}`
  /// (patientId = '', clinic-wide).
  static const physioKits = 'physioKits';

  /// Homeopathy dose plan `{remedy, potency, pattern, days?, reviewOn, note,
  /// recallId?}` (patientId = patient).
  static const homeoDosePlan = 'homeoDosePlan';

  /// Homeopathy totality (one per patient, updated in place)
  /// `{items: [{source, text, tier, miasm, skip}], miasmCase: [...]}`.
  static const homeoTotality = 'homeoTotality';

  /// Homeopathy repertorization `{rubrics: [{id, weight}], note,
  /// chosenRemedy?}` (patientId = patient).
  static const homeoRepertorization = 'homeoRepertorization';

  /// Homeopathy remedy dispensed to a patient
  /// `{remedy, potency, form, qty, unit, note, stockId?, stockTaken?}`
  /// (patientId = patient).
  static const homeoDispense = 'homeoDispense';

  /// One visit's photographs of a skin case `{date, notes,
  /// sites: {key: label}, photos: {key: localPath}}` (patientId = patient).
  ///
  /// Sites are named per patient rather than chosen from a fixed list,
  /// because a skin case has its lesions wherever it has them: one wart on a
  /// thumb, or patches on both elbows and the scalp. The physiotherapy photo
  /// set uses fixed posture slots for the opposite reason — every patient
  /// has one anterior view.
  static const homeoLesionPhoto = 'homeoLesionPhoto';

  /// Homeopathy remedy stock line `{remedy, potency, form, qty, unit, low?}`
  /// (patientId = '', clinic-wide).
  static const homeoStock = 'homeoStock';
}

/// One clinical record (a perio exam, an endo record, a signed consent,
/// a recall…) stored as JSON, so each kind can grow without migrations.
class DentalRecord {
  const DentalRecord({
    required this.id,
    required this.patientId,
    required this.kind,
    required this.data,
    required this.recordedAt,
    required this.createdAt,
    required this.updatedAt,
  });

  factory DentalRecord.create(
    String patientId,
    String kind,
    Map<String, dynamic> data, {
    DateTime? at,
  }) {
    final now = DateTime.now();
    return DentalRecord(
      id: const Uuid().v4(),
      patientId: patientId,
      kind: kind,
      data: data,
      recordedAt: at ?? now,
      createdAt: now,
      updatedAt: now,
    );
  }

  final String id;

  /// Empty for clinic-wide records (recall rules).
  final String patientId;
  final String kind;
  final Map<String, dynamic> data;

  /// When it happened (exam date, signing time, recall due date…).
  final DateTime recordedAt;
  final DateTime createdAt;
  final DateTime updatedAt;

  String str(String key) => data[key] is String ? data[key] as String : '';
  int? integer(String key) => (data[key] as num?)?.toInt();
  double? number(String key) => (data[key] as num?)?.toDouble();
  DateTime? date(String key) => data[key] is int
      ? DateTime.fromMillisecondsSinceEpoch(data[key] as int)
      : null;

  DentalRecord copyWith({Map<String, dynamic>? data, DateTime? recordedAt}) =>
      DentalRecord(
        id: id,
        patientId: patientId,
        kind: kind,
        data: data ?? this.data,
        recordedAt: recordedAt ?? this.recordedAt,
        createdAt: createdAt,
        updatedAt: DateTime.now(),
      );
}

/// Local store for dental clinical records (`dental_records` table).
class DentalRecordsRepository {
  DentalRecordsRepository({LocalDatabaseService? db})
    : _db = db ?? LocalDatabaseService.instance;

  /// For code with no providers, such as background tasks.
  static final DentalRecordsRepository instance = DentalRecordsRepository();

  final LocalDatabaseService _db;

  static final StreamController<void> _changesController =
      StreamController<void>.broadcast();
  static Stream<void> get changes => _changesController.stream;
  static void notifyRecordsChanged() {
    if (!_changesController.isClosed) {
      _changesController.add(null);
    }
  }

  DentalRecord _fromRow(Map<String, Object?> r) {
    Map<String, dynamic> data;
    try {
      final d = jsonDecode(r['data'] as String? ?? '{}');
      data = d is Map ? Map<String, dynamic>.from(d) : {};
    } catch (_) {
      data = {};
    }
    DateTime t(Object? v) =>
        DateTime.fromMillisecondsSinceEpoch((v as int?) ?? 0);
    return DentalRecord(
      id: r['id'] as String,
      patientId: r['patientId'] as String? ?? '',
      kind: r['kind'] as String? ?? '',
      data: data,
      recordedAt: t(r['recordedAt']),
      createdAt: t(r['createdAt']),
      updatedAt: t(r['updatedAt']),
    );
  }

  Future<List<DentalRecord>> forPatient(
    String doctorId,
    String patientId,
    String kind,
  ) async {
    final db = await _db.localDatabase;
    final rows = await db.query(
      'dental_records',
      where: 'doctorId = ? AND patientId = ? AND kind = ? AND isDeleted = 0',
      whereArgs: [doctorId, patientId, kind],
      orderBy: 'recordedAt DESC',
    );
    return rows.map(_fromRow).toList();
  }

  /// Every record of one patient, newest first, in a single query.
  Future<List<DentalRecord>> allForPatient(
    String doctorId,
    String patientId,
  ) async {
    final db = await _db.localDatabase;
    final rows = await db.query(
      'dental_records',
      where: 'doctorId = ? AND patientId = ? AND isDeleted = 0',
      whereArgs: [doctorId, patientId],
      orderBy: 'recordedAt DESC',
    );
    return rows.map(_fromRow).toList();
  }

  Future<DentalRecord?> byId(String id) async {
    final db = await _db.localDatabase;
    final rows = await db.query(
      'dental_records',
      where: 'id = ? AND isDeleted = 0',
      whereArgs: [id],
      limit: 1,
    );
    return rows.isEmpty ? null : _fromRow(rows.first);
  }

  Future<List<DentalRecord>> all(String doctorId, String kind) async {
    final db = await _db.localDatabase;
    final rows = await db.query(
      'dental_records',
      where: 'doctorId = ? AND kind = ? AND isDeleted = 0',
      whereArgs: [doctorId, kind],
      orderBy: 'recordedAt DESC',
    );
    return rows.map(_fromRow).toList();
  }

  Future<void> save(String doctorId, DentalRecord r) async {
    final db = await _db.localDatabase;
    await db.insert('dental_records', {
      'id': r.id,
      'doctorId': doctorId,
      'patientId': r.patientId,
      'kind': r.kind,
      'data': jsonEncode(r.data),
      'recordedAt': r.recordedAt.millisecondsSinceEpoch,
      'isDeleted': 0,
      'createdAt': r.createdAt.millisecondsSinceEpoch,
      'updatedAt': r.updatedAt.millisecondsSinceEpoch,
      'syncStatus': 'pending',
      'pendingDelete': 0,
    }, conflictAlgorithm: LocalConflictAlgorithm.replace);
    notifyRecordsChanged();
    unawaited(FirestoreSyncService.instance.triggerPostWriteSync());
  }

  /// Saves many records in transactions of at most 400 rows, then syncs once.
  Future<void> saveMany(String doctorId, List<DentalRecord> records) async {
    if (records.isEmpty) return;
    final db = await _db.localDatabase;
    for (var i = 0; i < records.length; i += 400) {
      final chunk = records.skip(i).take(400);
      await db.transaction((txn) async {
        for (final r in chunk) {
          await txn.insert('dental_records', {
            'id': r.id,
            'doctorId': doctorId,
            'patientId': r.patientId,
            'kind': r.kind,
            'data': jsonEncode(r.data),
            'recordedAt': r.recordedAt.millisecondsSinceEpoch,
            'isDeleted': 0,
            'createdAt': r.createdAt.millisecondsSinceEpoch,
            'updatedAt': r.updatedAt.millisecondsSinceEpoch,
            'syncStatus': 'pending',
            'pendingDelete': 0,
          }, conflictAlgorithm: LocalConflictAlgorithm.replace);
        }
      });
    }
    notifyRecordsChanged();
    unawaited(FirestoreSyncService.instance.triggerPostWriteSync());
  }

  Future<void> delete(String id) async {
    final db = await _db.localDatabase;
    await db.update(
      'dental_records',
      {
        'isDeleted': 1,
        'syncStatus': 'pending',
        'pendingDelete': 0,
        'updatedAt': DateTime.now().millisecondsSinceEpoch,
      },
      where: 'id = ?',
      whereArgs: [id],
    );
    notifyRecordsChanged();
    unawaited(FirestoreSyncService.instance.triggerPostWriteSync());
  }

  /// Completed procedures since [since], for recall suggestions.
  Future<List<({String patientId, String name, DateTime at})>>
  completedProcedures(
    String doctorId,
    DateTime since, {
    String? patientId,
  }) async {
    final db = await _db.localDatabase;
    final rows = await db.query(
      'procedure_log_entries',
      columns: ['patientId', 'procedureName', 'performedAt'],
      where:
          "doctorId = ? AND isDeleted = 0 AND status = 'completed' AND performedAt >= ?"
          '${patientId == null ? '' : ' AND patientId = ?'}',
      whereArgs: [doctorId, since.millisecondsSinceEpoch, ?patientId],
      orderBy: 'performedAt DESC',
    );
    return [
      for (final r in rows)
        (
          patientId: r['patientId'] as String? ?? '',
          name: r['procedureName'] as String? ?? '',
          at: DateTime.fromMillisecondsSinceEpoch(
            r['performedAt'] as int? ?? 0,
          ),
        ),
    ];
  }
}

final dentalRecordsRepoProvider = Provider<DentalRecordsRepository>(
  (ref) => DentalRecordsRepository(),
);

typedef RecKey = ({String patientId, String kind});

final dentalRecordsVersionProvider = StreamProvider<int>((ref) async* {
  yield 0;
  int version = 0;
  await for (final _ in DentalRecordsRepository.changes) {
    yield ++version;
  }
});

/// One patient's records of a kind, newest first.
final patientRecordsProvider =
    FutureProvider.family<List<DentalRecord>, RecKey>((ref, k) {
      ref.watch(dentalRecordsVersionProvider);
      final doctorId = ref.watch(dentalDoctorIdProvider);
      return ref
          .watch(dentalRecordsRepoProvider)
          .forPatient(doctorId, k.patientId, k.kind);
    });

/// All of one patient's records grouped by kind, each list newest first.
/// One query, so a card showing every kind stays light.
final patientRecordsByKindProvider =
    FutureProvider.family<Map<String, List<DentalRecord>>, String>((
      ref,
      patientId,
    ) async {
      ref.watch(dentalRecordsVersionProvider);
      final doctorId = ref.watch(dentalDoctorIdProvider);
      final all = await ref
          .watch(dentalRecordsRepoProvider)
          .allForPatient(doctorId, patientId);
      final byKind = <String, List<DentalRecord>>{};
      for (final r in all) {
        (byKind[r.kind] ??= []).add(r);
      }
      return byKind;
    });

/// Every record of a kind in the clinic, newest first.
final clinicRecordsProvider = FutureProvider.family<List<DentalRecord>, String>(
  (ref, kind) {
    ref.watch(dentalRecordsVersionProvider);
    final doctorId = ref.watch(dentalDoctorIdProvider);
    return ref.watch(dentalRecordsRepoProvider).all(doctorId, kind);
  },
);

/// Saves [r] and refreshes the lists that show it.
Future<void> saveDentalRecord(WidgetRef ref, DentalRecord r) async {
  await ref
      .read(dentalRecordsRepoProvider)
      .save(ref.read(dentalDoctorIdProvider), r);
  ref.invalidate(
    patientRecordsProvider((patientId: r.patientId, kind: r.kind)),
  );
  ref.invalidate(clinicRecordsProvider(r.kind));
}

/// Saves records for a screen that may be gone before the write is through:
/// everything it needs is read now, and the lists that show them follow the
/// store by themselves.
Future<void> Function(DentalRecord r) recordSaver(WidgetRef ref) {
  final repo = ref.read(dentalRecordsRepoProvider);
  final doctorId = ref.read(dentalDoctorIdProvider);
  return (r) => repo.save(doctorId, r);
}

/// Deletes [r]. With [done] ("Goal deleted") it says so, with Undo;
/// [onUndone] then refreshes what the caller refreshed itself. [also] are
/// other records the caller deletes or changes along with it, in [before].
Future<void> deleteDentalRecord(
  WidgetRef ref,
  DentalRecord r, {
  String? done,
  List<String> also = const [],
  Future<void> Function()? before,
  void Function(ProviderContainer container)? onUndone,
}) async {
  final repo = ref.read(dentalRecordsRepoProvider);
  if (done == null) {
    await before?.call();
    await repo.delete(r.id);
  } else {
    final messenger = ScaffoldMessenger.maybeOf(ref.context);
    final container = ProviderScope.containerOf(ref.context, listen: false);
    final ids = [r.id, ...also];
    final undo = await RowUndo.record(
      {
        'dental_records': (
          'id IN (${List.filled(ids.length, '?').join(',')})',
          ids,
        ),
      },
      () async {
        await before?.call();
        await repo.delete(r.id);
      },
    );
    AppNotices.undo(
      done,
      undo == null
          ? null
          : () async {
              await undo.apply();
              onUndone?.call(container);
            },
      messenger: messenger,
    );
    if (!ref.context.mounted) return;
  }
  ref.invalidate(
    patientRecordsProvider((patientId: r.patientId, kind: r.kind)),
  );
  ref.invalidate(clinicRecordsProvider(r.kind));
}

/// A short message at the bottom of the window.
void recToast(BuildContext context, String message) {
  ScaffoldMessenger.maybeOf(context)
    ?..hideCurrentSnackBar()
    ..showIsland(
      SnackBar(
        content: Text(message),
        behavior: SnackBarBehavior.floating,
        width: 420,
      ),
    );
}

/// Stroke icons for the clinical records (24-unit viewBox).
abstract final class RecIcons {
  /// Perio: a tooth with the gum line.
  static const perio = CruIconData.glyph(PhosphorIconsRegular.tooth);

  /// Endo: a root with its canal.
  // Kept drawn: no Phosphor match.
  static const endo = CruIconData(
    'M8 3.5h8M9 3.5c0 5 1 10 3 17 2-7 3-12 3-17M12 6v10',
    subject: TileTone.treatment,
  );

  /// Consent: a page with a signature.
  static const consent = CruIconData.glyph(PhosphorIconsRegular.signature);

  /// Recall: a bell.
  static const recall = CruIconData.glyph(PhosphorIconsRegular.bell);

  /// Pain: a pulse line.
  static const pain = CruIconData.glyph(
    PhosphorIconsRegular.pulse,
    subject: TileTone.attention,
  );

  /// Sedation: sleep.
  static const sedation = CruIconData.glyph(
    PhosphorIconsRegular.moon,
    subject: TileTone.treatment,
  );

  /// Behaviour: a face.
  static const frankl = CruIconData.glyph(PhosphorIconsRegular.smiley);

  /// Medical history: a page with a medical cross.
  static const history = CruIconData.glyph(PhosphorIconsRegular.firstAid);

  /// Root planing: a curette.
  // Kept drawn: no Phosphor match.
  static const srp = CruIconData(
    'M4.5 19.5l9.5-9.5M14 10c-1-2-.5-4 1.3-5.2 1.6-1.1 3.7-.6 4.2 1',
    subject: TileTone.treatment,
  );

  /// Photo series: a camera.
  static const camera = CruIconData.glyph(PhosphorIconsRegular.camera);

  /// Forms: a page with ticked lines.
  static const form = CruIconData.glyph(PhosphorIconsRegular.listChecks);

  /// The patient's own report: an open page to read.
  static const patientReport = CruIconData.glyph(
    PhosphorIconsRegular.bookOpenText,
  );

  /// Checklist: a clipboard with a tick.
  static const checklist = CruIconData.glyph(PhosphorIconsRegular.checkSquare);
}
