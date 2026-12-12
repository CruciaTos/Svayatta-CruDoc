/// What the scan review page suggests for each photo: whose it is and what its
/// note could say, read on this device and, when asked, by Sarvam. Nothing
/// here changes a photo's patient or note: the person taps.
library;

import 'dart:async';
import 'dart:isolate';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show StringCharacters;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:doctor_management_app/core/clinic/clinic_session.dart';
import 'package:doctor_management_app/core/pdf/data/doc_repository.dart';
import 'package:doctor_management_app/core/services/ai_consent.dart';
import 'package:doctor_management_app/core/services/auth_providers.dart';
import 'package:doctor_management_app/features/dashboard/data/providers/doctor_identity_provider.dart';
import 'package:doctor_management_app/features/files/presentation/widgets/note_editing.dart';
import 'package:doctor_management_app/features/patients/data/models/patient.dart';
import 'package:doctor_management_app/features/patients/domain/patient_completeness.dart';
import 'package:doctor_management_app/features/scan/data/ocr/ocr_engine_factory.dart';
import 'package:doctor_management_app/features/scan/data/ocr/ocr_models.dart';
import 'package:doctor_management_app/features/scan/data/sarvam/sarvam_scan_reader.dart';
import 'package:doctor_management_app/features/scan/data/scan_capture.dart';
import 'package:doctor_management_app/features/scan/data/scan_read_queue.dart';
import 'package:doctor_management_app/features/scan/data/suggest/note_suggester.dart';
import 'package:doctor_management_app/features/scan/data/suggest/patient_matcher.dart';
import 'package:doctor_management_app/features/team/data/team_providers.dart';

// ───────────────────────── Providers ─────────────────────────

/// Makes this device's page reader (null where there is none). Whoever calls
/// it closes the reader.
final scanOcrEngineProvider = Provider<OcrEngine? Function()>(
  (_) => createOcrEngine,
);

/// The one queue that reads pages here, shared by the camera and Review
/// photos.
final scanReadQueueProvider = Provider<ScanReadQueue>((ref) {
  final queue = ScanReadQueue(ref.watch(scanOcrEngineProvider));
  ref.onDispose(queue.dispose);
  return queue;
});

final scanSarvamReaderProvider = Provider<SarvamScanReader>(
  (_) => SarvamScanReader(),
);

/// The names and numbers on a page that are our own, never the patient's.
typedef ScanOwnDetails = ({List<String> names, List<String> phones});

final scanOwnDetailsProvider = Provider<ScanOwnDetails>((ref) {
  final identity = ref.watch(doctorIdentityProvider);
  final profile = ref.watch(doctorProfileProvider).value;
  final clinic = ref.watch(activeClinicProvider).value;
  final members = ref.watch(clinicMembersProvider).value ?? const [];
  final letterhead = ref.watch(clinicDocSettingsProvider).value;
  final mine = ref.watch(myDocProfileProvider).value;
  final user = ref.watch(authStateProvider).value;

  List<String> filled(Iterable<Object?> values) => {
    for (final v in values)
      if (v is String && v.trim().isNotEmpty) v.trim(),
  }.toList();

  return (
    names: filled([
      identity.fullName,
      identity.clinicName,
      clinic?.name,
      letterhead?.name,
      mine?.nameOnDocs,
      for (final m in members) m.name,
    ]),
    phones: filled([
      profile?['clinicPhone'],
      profile?['phone'],
      profile?['phoneNumber'],
      user?.phoneNumber,
      letterhead?.phone,
      mine?.phone,
      for (final m in members) m.phone,
    ]),
  );
});

// ───────────────────────── Notes ─────────────────────────

/// The most letters a photo's note may have. [sarvam]: it holds, or is about
/// to take, what Sarvam wrote.
int scanNoteLimit(String note, {required bool sarvam}) =>
    sarvam || note.characters.length > kFileNoteLimit
    ? kSarvamNoteLimit
    : kFileNoteLimit;

/// Whether [suggestion] still has something to give [note]. [accepted] is the
/// suggestion taken before.
bool scanSuggestionPending(String note, String? suggestion, String? accepted) {
  final offered = suggestion?.trim() ?? '';
  if (offered.isEmpty || offered == accepted?.trim()) return false;
  final had = {for (final line in note.split('\n')) line.trim()};
  return offered
      .split('\n')
      .any((line) => line.trim().isNotEmpty && !had.contains(line.trim()));
}

/// [note] once [suggestion] is accepted. Typed text is never lost: an empty
/// note, or one that is still exactly [earlier] (what was accepted before),
/// becomes the suggestion; anything else gets it on new lines. Only whole
/// lines that fit [limit] are added.
String noteWithSuggestion(
  String note,
  String suggestion, {
  String? earlier,
  required int limit,
}) {
  final offered = suggestion.trim();
  final typed = note.trim();
  final replace = typed.isEmpty || typed == earlier?.trim();
  final base = replace ? '' : note.trimRight();
  final had = {for (final line in base.split('\n')) line.trim()};
  var out = base;
  for (final line in offered.split('\n')) {
    if (base.isNotEmpty && (line.trim().isEmpty || had.contains(line.trim()))) {
      continue;
    }
    final next = out.isEmpty ? line : '$out\n$line';
    if (next.characters.length > limit) break;
    out = next;
  }
  // One line longer than the whole note: as much of it as fits.
  if (out.trim().isEmpty) out = offered.characters.take(limit).toString();
  return out.trimRight();
}

// ───────────────────────── Patients ─────────────────────────

enum ScanHintKind {
  /// One patient the page clearly names.
  confident,

  /// A few it could be.
  choices,

  /// A name no patient has.
  add,

  /// Nothing on this photo; the others of the batch are one patient's.
  fromPhoto,

  /// The page clearly names someone other than the patient chosen.
  differs,
}

/// What to offer about whose a photo is.
class ScanPatientHint {
  const ScanPatientHint(
    this.kind, {
    this.patient,
    this.candidates = const [],
    this.name,
    this.from,
  });

  final ScanHintKind kind;

  /// Who is offered: confident, fromPhoto and differs.
  final Patient? patient;

  /// Confident, differs and choices.
  final List<PatientCandidate> candidates;

  /// The name read off the page: add.
  final String? name;

  /// The number of the photo the patient comes from: fromPhoto.
  final int? from;

  String get label => switch (kind) {
    ScanHintKind.confident ||
    ScanHintKind.fromPhoto => '${patient!.fullName.trim()}?',
    ScanHintKind.choices =>
      candidates.length == 1
          ? '1 possible patient'
          : '${candidates.length} possible patients',
    ScanHintKind.add => 'Add "$name"',
    ScanHintKind.differs => 'Page says ${patient!.fullName.trim()}',
  };

  /// Said after [label], and never cut short.
  String? get suffix => from == null ? null : ' · from photo $from';
}

/// "42 yrs · Female · ••••3210" and why they were found, for telling two
/// patients apart. What the record doesn't say is left out.
String scanCandidateDetail(PatientCandidate candidate) {
  final p = candidate.patient;
  final born = p.dateOfBirth;
  // Quick-added patients are given 1 January, thirty years back.
  final quick =
      p.notes.contains('Added quickly') &&
      born.month == 1 &&
      born.day == 1 &&
      born.year == p.createdAt.year - 30;
  final gender = p.gender.trim();
  final digits = p.phone.replaceAll(RegExp(r'\D'), '');
  final facts = [
    if (!quick && !dobIsPlaceholder(p) && p.age > 0) '${p.age} yrs',
    if (gender.isNotEmpty && gender.toLowerCase() != 'unknown') gender,
    if (digits.length >= 4) '••••${digits.substring(digits.length - 4)}',
  ];
  return [
    if (facts.isNotEmpty) facts.join(' · '),
    if (candidate.reasons.isNotEmpty) candidate.reasons.join(' · '),
  ].join('\n');
}

// ───────────────────────── Controller ─────────────────────────

/// A photo that can be read.
abstract interface class ScanPhoto {
  /// The picture as taken; a retake is a different one.
  ScannedPage get page;

  /// It as shown: turned and mirrored.
  Future<ScannedPage> finished();
}

/// Where one photo's suggestions stand.
class ScanSuggestions {
  const ScanSuggestions({
    this.reading = false,
    this.status,
    this.sarvamBusy = false,
    this.sarvamRead = false,
    this.note,
    this.noteFromSarvam = false,
    this.fresh = false,
  });

  static const nothing = ScanSuggestions();

  /// This device has yet to finish reading it.
  final bool reading;

  /// How this device's reading of it went; null where it cannot read.
  final ScanReadStatus? status;
  final bool sarvamBusy;

  /// Sarvam has read it; it is not sent again.
  final bool sarvamRead;

  /// A note it could have.
  final String? note;
  final bool noteFromSarvam;

  /// [note] has just come from Sarvam and nothing has been typed since.
  final bool fresh;
}

class _Entry {
  _Entry(this.photo) : page = photo.page;

  final ScanPhoto photo;
  ScannedPage page;

  /// Goes up whenever the picture changes: older readings are stale.
  int look = 0;

  /// Just changed; read once it settles.
  bool waiting = false;
  Timer? timer;

  /// The picture handed to the reader for this look.
  Uint8List? asked;
  bool asking = false;

  bool deviceDone = false;
  OcrPage? device;
  String? deviceNote;
  PatientSuggestion? deviceMatch;

  OcrPage? sarvam;
  String? sarvamNote;
  PatientSuggestion? sarvamMatch;

  /// The Sarvam call in flight.
  Object? sarvamRequest;

  /// The server's retry id for this photo's Sarvam read. Kept after a
  /// failure so a retry is not charged twice; dropped on success or when
  /// the photo is replaced.
  String? sarvamRequestId;
  bool fresh = false;

  /// The latest matching asked for.
  int round = 0;

  void forgetDevice() {
    deviceDone = false;
    device = null;
    deviceNote = null;
    deviceMatch = null;
  }

  void forgetSarvam() {
    sarvam = null;
    sarvamNote = null;
    sarvamMatch = null;
    sarvamRequest = null;
    sarvamRequestId = null;
    fresh = false;
  }

  /// Sarvam's finding where it found anything, else the device's.
  PatientSuggestion? get match {
    final better = sarvamMatch;
    if (better != null &&
        (better.kind != MatchKind.none || better.readName != null)) {
      return better;
    }
    return deviceMatch ?? better;
  }
}

/// Matching a big clinic's patients, away from the screen's thread. Only what
/// is passed in goes across.
Future<List<PatientSuggestion>> _matchApart(
  List<OcrPage> pages,
  List<Patient> patients,
  List<String> names,
  List<String> phones,
) => Isolate.run(() {
  final index = PatientIndex(patients);
  return [
    for (final page in pages)
      matchPatient(page, index, staffNames: names, ownPhones: phones),
  ];
});

/// Has the photos read, the one in view first, and keeps what each could be
/// given. A photo's device reading is dropped when it is turned, mirrored or
/// retaken, and all of them when this is let go. Sarvam's, which is paid for,
/// only when it is retaken.
class ScanSuggestionController extends ChangeNotifier {
  ScanSuggestionController({
    required ScanReadQueue reader,
    required SarvamScanReader Function() sarvam,
    this.debounce = const Duration(milliseconds: 400),
    this.apartAbove = 3000,
  }) : _reader = reader,
       _sarvam = sarvam {
    _reader.retain();
  }

  final ScanReadQueue _reader;
  final SarvamScanReader Function() _sarvam;
  final Duration debounce;

  /// More patients than this are matched on another isolate.
  final int apartAbove;

  final _entries = <ScanPhoto, _Entry>{};
  ScanPhoto? _inView;
  bool _asking = false;
  bool _disposed = false;

  List<Patient>? _patients;
  PatientIndex? _index;
  Map<String, Patient>? _byId;
  ScanOwnDetails _own = (names: const [], phones: const []);
  int _round = 0;

  // ---- The photos ----------------------------------------------------------

  void add(ScanPhoto photo) {
    if (_disposed || _entries.containsKey(photo)) return;
    _entries[photo] = _Entry(photo);
    unawaited(_pump());
  }

  /// The photo being looked at is read next.
  void focus(ScanPhoto photo) {
    _inView = photo;
    unawaited(_pump());
  }

  /// [photo] was retaken, turned or mirrored.
  void changed(ScanPhoto photo) {
    final entry = _entries[photo];
    if (_disposed || entry == null) return;
    final retaken = !identical(entry.page, photo.page);
    _forget(entry);
    if (retaken) {
      entry
        ..page = photo.page
        ..forgetSarvam();
    }
    entry
      ..look += 1
      ..waiting = false
      ..forgetDevice();
    entry.timer?.cancel();
    // A retake settled in the camera, which has already begun on it.
    if (_reader.available && !retaken) {
      entry
        ..waiting = true
        ..timer = Timer(debounce, () {
          entry.waiting = false;
          unawaited(_pump());
        });
    }
    notifyListeners();
    if (retaken) unawaited(_pump());
  }

  /// Saved or removed: nothing more is done with it.
  void remove(ScanPhoto photo) {
    final entry = _entries.remove(photo);
    if (entry == null) return;
    entry.timer?.cancel();
    _forget(entry);
  }

  /// Takes [entry]'s pictures, and what they said, out of the reader.
  void _forget(_Entry entry) {
    for (final jpeg in [entry.page.jpeg, ?entry.asked]) {
      final shared = _entries.values.any(
        (o) => o != entry && identical(o.page.jpeg, jpeg),
      );
      if (!shared) _reader.drop(jpeg);
    }
    entry
      ..asked = null
      ..asking = false;
  }

  /// The person has typed over, or answered, a new Sarvam note.
  void seen(ScanPhoto photo) {
    final entry = _entries[photo];
    if (_disposed || entry == null || !entry.fresh) return;
    entry.fresh = false;
    notifyListeners();
  }

  // ---- What is known -------------------------------------------------------

  /// The patients the person may see.
  void setPatients(List<Patient> patients) {
    if (_disposed) return;
    _patients = patients;
    _index = null;
    _byId = null;
    unawaited(_match(_entries.values.toList()));
  }

  void setOwnDetails(ScanOwnDetails own) {
    if (_disposed ||
        (listEquals(own.names, _own.names) &&
            listEquals(own.phones, _own.phones))) {
      return;
    }
    _own = own;
    var changed = false;
    for (final e in _entries.values) {
      if (e.device case final page?) {
        e.deviceNote = _noteFor(page);
        changed = true;
      }
      if (e.sarvam case final page?) {
        e.sarvamNote = _noteFor(page);
        changed = true;
      }
    }
    if (changed) notifyListeners();
    unawaited(_match(_entries.values.toList()));
  }

  ScanSuggestions of(ScanPhoto photo) {
    final e = _entries[photo];
    if (e == null) return ScanSuggestions.nothing;
    final reading = _reader.available && !e.deviceDone;
    return ScanSuggestions(
      reading: reading,
      status: !_reader.available
          ? null
          : reading
          ? ScanReadStatus.reading
          : switch (e.device) {
              null => ScanReadStatus.failed,
              final page when page.isEmpty => ScanReadStatus.noText,
              _ => ScanReadStatus.read,
            },
      sarvamBusy: e.sarvamRequest != null,
      sarvamRead: e.sarvam != null,
      note: e.sarvamNote ?? e.deviceNote,
      noteFromSarvam: e.sarvamNote != null,
      fresh: e.fresh,
    );
  }

  /// What to offer about whose photo [index] of [batch] is. [canAdd]: the
  /// person may add patients. [kept]: a patient the page names that the
  /// person has already turned down for this photo.
  ScanPatientHint? patientHint(
    List<({ScanPhoto photo, Patient? patient})> batch,
    int index, {
    required bool canAdd,
    String? kept,
  }) {
    final entry = _entries[batch[index].photo];
    if (entry == null) return null;
    final chosen = batch[index].patient;
    final match = entry.match;
    final sure = _sure(match);
    if (chosen != null) {
      if (sure == null ||
          sure.patient.id == chosen.id ||
          sure.patient.id == kept) {
        return null;
      }
      return ScanPatientHint(
        ScanHintKind.differs,
        patient: sure.patient,
        candidates: [sure],
      );
    }
    if (match != null) {
      if (sure != null) {
        return ScanPatientHint(
          ScanHintKind.confident,
          patient: sure.patient,
          candidates: [sure],
        );
      }
      if (match.kind == MatchKind.choices && match.candidates.isNotEmpty) {
        // The only patient with that one name is offered by name. It stays a
        // choice: it never speaks for other photos or against a chosen one.
        if (match.nameOnly && match.candidates.length == 1) {
          return ScanPatientHint(
            ScanHintKind.confident,
            patient: match.candidates.single.patient,
            candidates: match.candidates,
          );
        }
        return ScanPatientHint(
          ScanHintKind.choices,
          candidates: match.candidates,
        );
      }
      final name = match.readName?.trim() ?? '';
      if (name.isNotEmpty) {
        return canAdd ? ScanPatientHint(ScanHintKind.add, name: name) : null;
      }
    }
    // Only once this photo has had its say.
    if (_reader.available && !entry.deviceDone) return null;
    if (entry.device != null && entry.deviceMatch == null) return null;
    // A photo with no writing (an X-ray, a mouth, a room) is not another page
    // of anyone's document.
    if (_reader.available &&
        !_looksWritten(entry.device) &&
        !_looksWritten(entry.sarvam)) {
      return null;
    }
    final others = <String, (Patient, int)>{};
    for (var i = 0; i < batch.length; i++) {
      if (i == index) continue;
      final p =
          batch[i].patient ?? _sure(_entries[batch[i].photo]?.match)?.patient;
      if (p != null) others.putIfAbsent(p.id, () => (p, i + 1));
    }
    if (others.length != 1) return null;
    final (patient, from) = others.values.single;
    return ScanPatientHint(
      ScanHintKind.fromPhoto,
      patient: patient,
      from: from,
    );
  }

  /// At least a couple of lines of real words: a page of writing.
  static bool _looksWritten(OcrPage? page) =>
      page != null &&
      page.lines.where((l) => _word.hasMatch(l.text)).length >= 2;

  static final _word = RegExp(r'[A-Za-zऀ-ॿ]{3}');

  static PatientCandidate? _sure(PatientSuggestion? match) =>
      match?.kind == MatchKind.confident ? match!.candidates.firstOrNull : null;

  // ---- Reading -------------------------------------------------------------

  /// The photo in view, then those after it, then those before.
  List<_Entry> _ordered() {
    final all = _entries.values.toList();
    final at = all.indexWhere((e) => identical(e.photo, _inView));
    return at <= 0 ? all : [...all.sublist(at), ...all.sublist(0, at).reversed];
  }

  /// Asks for every photo not yet asked for, and puts them in order.
  Future<void> _pump() async {
    if (_disposed || _asking || !_reader.available) return;
    // Taken before looking, so everything added in this turn is seen.
    _asking = true;
    await Future<void>.value();
    _asking = false;
    if (_disposed) return;
    final ordered = _ordered();
    for (final e in ordered) {
      if (!e.deviceDone && !e.waiting && !e.asking) unawaited(_read(e));
    }
    _reader.prefer([for (final e in ordered) e.asked ?? e.page.jpeg]);
  }

  Future<void> _read(_Entry entry) async {
    final look = entry.look;
    bool current() =>
        !_disposed && _entries[entry.photo] == entry && entry.look == look;
    entry.asking = true;
    try {
      final picture = await entry.photo.finished();
      if (!current()) return;
      entry.asked = picture.jpeg;
      final reading = _reader.read(picture.jpeg);
      // A picture only now made (turned) still goes first if it is in view.
      if (identical(entry.photo, _inView)) _reader.prefer([picture.jpeg]);
      final read = await reading;
      if (!current()) return;
      entry
        ..deviceDone = true
        ..device = read
        ..deviceNote = _noteFor(read);
      notifyListeners();
      unawaited(_match([entry]));
    } catch (e) {
      if (current()) {
        // Only the kind of failure: a page's words are never printed.
        debugPrint('[ScanSuggest] could not read a photo: ${e.runtimeType}');
        entry.deviceDone = true;
        notifyListeners();
      }
    } finally {
      if (current()) entry.asking = false;
    }
  }

  /// Sends one photo to Sarvam, once. Throws [AiConsentRequired] or
  /// [SarvamScanException] with a message to show; the device's suggestion
  /// stays either way.
  Future<void> readWithSarvam(
    ScanPhoto photo, {
    required String clinicId,
  }) async {
    final entry = _entries[photo];
    if (_disposed ||
        entry == null ||
        entry.sarvam != null ||
        entry.sarvamRequest != null) {
      return;
    }
    final request = Object();
    entry.sarvamRequest = request;
    notifyListeners();
    bool current() =>
        !_disposed &&
        _entries[photo] == entry &&
        identical(entry.sarvamRequest, request);
    try {
      final picture = await photo.finished();
      if (!current()) return;
      final id = entry.sarvamRequestId ??= newSarvamRequestId();
      final read = await _sarvam().read(
        picture.jpeg,
        clinicId: clinicId,
        requestId: id,
      );
      if (!current()) return;
      final note = _noteFor(read);
      entry
        ..sarvam = read
        ..sarvamNote = note
        ..sarvamRequestId = null
        ..fresh = note != null;
      unawaited(_match([entry]));
    } on AiConsentRequired {
      if (current()) rethrow;
    } on SarvamScanException {
      if (current()) rethrow;
    } catch (e) {
      debugPrint('[ScanSuggest] Sarvam failed: ${e.runtimeType}');
      if (current()) {
        throw const SarvamScanException(
          "Sarvam couldn't read this page. Try again.",
        );
      }
    } finally {
      if (current()) {
        entry.sarvamRequest = null;
        notifyListeners();
      }
    }
  }

  String? _noteFor(OcrPage page) {
    try {
      return suggestNote(page, staffNames: _own.names);
    } catch (e) {
      debugPrint('[ScanSuggest] no note: ${e.runtimeType}');
      return null;
    }
  }

  // ---- Matching ------------------------------------------------------------

  Future<void> _match(List<_Entry> entries) async {
    final patients = _patients;
    if (patients == null) return;
    final jobs = [
      for (final e in entries) ...[
        if (e.device case final page?) (entry: e, page: page),
        if (e.sarvam case final page?) (entry: e, page: page),
      ],
    ];
    if (jobs.isEmpty) return;
    final round = ++_round;
    for (final job in jobs) {
      job.entry.round = round;
    }
    final List<PatientSuggestion> found;
    try {
      if (patients.length > apartAbove && !kIsWeb) {
        found = await _matchApart(
          [for (final job in jobs) job.page],
          patients,
          _own.names,
          _own.phones,
        );
      } else {
        final index = _index ??= PatientIndex(patients);
        found = [
          for (final job in jobs)
            matchPatient(
              job.page,
              index,
              staffNames: _own.names,
              ownPhones: _own.phones,
            ),
        ];
      }
    } catch (e) {
      debugPrint('[ScanSuggest] could not match: ${e.runtimeType}');
      return;
    }
    if (_disposed) return;
    var changed = false;
    for (var i = 0; i < jobs.length; i++) {
      final (:entry, :page) = jobs[i];
      // A newer matching, of newer patients or readings, has taken over.
      if (entry.round != round) continue;
      final match = _asListed(found[i]);
      if (identical(page, entry.device)) entry.deviceMatch = match;
      if (identical(page, entry.sarvam)) entry.sarvamMatch = match;
      changed = true;
    }
    if (changed) notifyListeners();
  }

  /// [match] with the patients as they are in the list now (another isolate
  /// hands back copies).
  PatientSuggestion _asListed(PatientSuggestion match) {
    if (match.candidates.isEmpty) return match;
    final byId = _byId ??= {for (final p in _patients!) p.id: p};
    final candidates = [
      for (final c in match.candidates)
        if (byId[c.patient.id] case final patient?)
          PatientCandidate(
            patient: patient,
            score: c.score,
            reasons: c.reasons,
          ),
    ];
    return PatientSuggestion(
      kind: candidates.isEmpty ? MatchKind.none : match.kind,
      candidates: candidates,
      readName: match.readName,
      nameOnly: match.nameOnly,
    );
  }

  @override
  void dispose() {
    _disposed = true;
    for (final photo in _entries.keys.toList()) {
      remove(photo);
    }
    _reader.release();
    super.dispose();
  }
}
