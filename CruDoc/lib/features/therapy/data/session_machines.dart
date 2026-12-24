import 'package:doctor_management_app/features/dental/records/dental_records_repo.dart';
import 'package:doctor_management_app/features/therapy/body/body_models.dart';
import 'package:doctor_management_app/features/therapy/data/session_supplies.dart';
import 'package:doctor_management_app/features/therapy/domain/modality_models.dart';

/// The electrotherapy catalogue's id for a 3D page treatment, for the ones
/// that are given with a machine and logged with their settings.
const Map<String, String> kMachineOf = {
  'tens': 'tens',
  'ift': 'ift',
  'us': 'ultrasound',
  'swd': 'swd',
  'laser': 'laser',
  'nmes': 'nmes',
  'traclum': 'traction',
  'traccer': 'traction',
  'hot': 'hotpack',
  'wax': 'wax',
  'cold': 'cryo',
};

/// "Shoulder, right".
String treatmentPlace(Map<String, dynamic> t) => [
  t['place'] as String? ?? '',
  if (t['side'] == 'L') 'left' else if (t['side'] == 'R') 'right',
].where((s) => s.isNotEmpty).join(', ');

/// Keeps the electrotherapy log in step with a session's treatments, so one
/// given on the 3D body is not logged a second time by hand. The log entry
/// says which session and treatment it is (`sessionId`, `treatmentKey`); its
/// settings are left for the physio.
class SessionMachineLog {
  SessionMachineLog({
    required this.repo,
    required this.doctorId,
    required this.patientId,
  });

  final DentalRecordsRepository repo;
  final String doctorId;
  final String patientId;

  /// Entries taken off the log while the page is open: putting the treatment
  /// back brings its settings back too.
  final _removed = <String, Map<String, dynamic>>{};

  static Map<String, Map<String, dynamic>> _machines(DentalRecord? r) => {
    for (final t in (r?.data['treatments'] as List? ?? const []))
      if (kMachineOf.containsKey((t as Map)['id']))
        treatmentKey(Map<String, dynamic>.from(t)): Map<String, dynamic>.from(
          t,
        ),
  };

  Future<void> follow(DentalRecord? was, DentalRecord now) async {
    final before = _machines(was), after = _machines(now);
    final gone = before.keys.where((k) => !after.containsKey(k)).toList();
    final added = after.keys.where((k) => !before.containsKey(k)).toList();
    if (gone.isEmpty && added.isEmpty) return;
    final log = await repo.forPatient(
      doctorId,
      patientId,
      RecKind.physioModality,
    );
    for (final k in gone) {
      for (final r in log) {
        if (r.str('sessionId') != now.id || r.str('treatmentKey') != k) {
          continue;
        }
        _removed[k] = r.data;
        await repo.delete(r.id);
      }
    }
    for (final k in added) {
      if (log.any(
        (r) => r.str('sessionId') == now.id && r.str('treatmentKey') == k,
      )) {
        continue;
      }
      final t = after[k]!, link = {'sessionId': now.id, 'treatmentKey': k};
      final byHand = log.where((r) => _same(r, t, now.recordedAt)).firstOrNull;
      if (byHand != null) {
        log.remove(byHand);
        await repo.save(
          doctorId,
          byHand.copyWith(data: {...byHand.data, ...link}),
        );
        continue;
      }
      await repo.save(
        doctorId,
        DentalRecord.create(patientId, RecKind.physioModality, {
          ...ModalityApplication.toData(
            modalityId: kMachineOf[t['id']]!,
            site: treatmentPlace(t),
            minutes: null,
            params: const {},
            note: '',
          ),
          'reason': ?(now.data['reasons'] as Map?)?[k],
          ...?_removed.remove(k),
          ...link,
        }, at: now.recordedAt),
      );
    }
  }

  /// Already logged by hand that day: the same machine on the same place.
  static bool _same(DentalRecord r, Map<String, dynamic> t, DateTime day) {
    if (r.str('sessionId').isNotEmpty) return false;
    if (r.str('modalityId') != kMachineOf[t['id']]) return false;
    final d = r.recordedAt;
    if (d.year != day.year || d.month != day.month || d.day != day.day) {
      return false;
    }
    final at = bodySite(r.str('site')), here = bodySite(treatmentPlace(t));
    return at.area == null ||
        (at.area == here.area && (at.side == null || at.side == here.side));
  }
}

/// The settings this patient last had on the machine of [modalityId]: on the
/// same place when there is one, else anywhere. Null when none were written
/// down. A suggestion for the physio to take, never filled in by itself.
ModalityApplication? lastSettings(
  Iterable<ModalityApplication> all, {
  required String modalityId,
  required String site,
  String? except,
  DateTime? before,
}) {
  final past = [
    for (final a in all)
      if (a.modalityId == modalityId &&
          a.id != except &&
          (a.settingsLine.isNotEmpty || a.minutes != null) &&
          (before == null || !a.givenAt.isAfter(before)))
        a,
  ]..sort((a, b) => b.givenAt.compareTo(a.givenAt));
  final here = bodySite(site);
  return past.where((a) => bodySite(a.site) == here).firstOrNull ??
      past.firstOrNull;
}

/// "80 Hz · 200 µs · 20 min".
String settingsText(ModalityApplication a) => [
  if (a.settingsLine.isNotEmpty) a.settingsLine,
  if (a.minutes != null) '${a.minutes} min',
].join(' · ');
