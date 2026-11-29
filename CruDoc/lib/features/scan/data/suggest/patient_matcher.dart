/// Suggests whose a scanned page is. A wrong patient is worse than none, so
/// "confident" needs a strong match well clear of the next one.
library;

import 'dart:math' as math;
import 'dart:typed_data';

import 'package:doctor_management_app/core/clinic/clinic_access.dart';
import 'package:doctor_management_app/core/clinic/clinic_permission.dart';
import 'package:doctor_management_app/core/utils/search_normalisation.dart';
import 'package:doctor_management_app/features/patients/data/models/patient.dart';
import 'package:doctor_management_app/features/patients/domain/patient_completeness.dart';
import 'package:doctor_management_app/features/scan/data/ocr/ocr_models.dart';
import 'package:doctor_management_app/features/scan/data/suggest/name_text.dart';
import 'package:doctor_management_app/features/scan/data/suggest/page_facts.dart';

enum MatchKind { confident, choices, none }

class PatientCandidate {
  const PatientCandidate({
    required this.patient,
    required this.score,
    required this.reasons,
  });

  final Patient patient;
  final double score;

  /// Short, fit to show: "Name matches", "Phone matches".
  final List<String> reasons;
}

class PatientSuggestion {
  const PatientSuggestion({
    required this.kind,
    this.candidates = const [],
    this.readName,
    this.nameOnly = false,
  });

  static const PatientSuggestion none = PatientSuggestion(kind: MatchKind.none);

  final MatchKind kind;

  /// Confident: exactly one. Choices: one to three, or with [nameOnly] up to
  /// [kNameOnlyLimit]. None: empty.
  final List<PatientCandidate> candidates;

  /// The patient's name as written in a labelled or titled place, titles
  /// removed; null if unsure. For "Add patient".
  final String? readName;

  /// The page gave one name only (a first name or a surname): [candidates] are
  /// everyone who has it.
  final bool nameOnly;
}

/// A name more patients than this share suggests nobody.
const kNameOnlyLimit = 20;

/// The patients [access] lets the person see: never an archived one, and for
/// a doctor held to their own patients, not another doctor's.
List<Patient> visiblePatients(Iterable<Patient> all, ClinicAccess? access) {
  if (access != null && !access.can(ClinicPermission.patientsView)) {
    return const [];
  }
  return [
    for (final p in all)
      if (!p.isArchived &&
          (access == null ||
              !access.scopedToAssignedPatients ||
              p.assignedDoctorUids.isEmpty ||
              p.assignedDoctorUids.contains(access.uid)))
        p,
  ];
}

// ───────────────────────── Index ─────────────────────────

class _Entry {
  _Entry(Patient p, DateTime now)
    : patient = p,
      words = [...nameWords(p.firstName), ...nameWords(p.lastName)],
      age = _knownAge(p, now),
      gender = genderOf(p.gender);

  final Patient patient;

  /// First name first.
  final List<String> words;

  /// Null when the date of birth is only a placeholder.
  final int? age;
  final PageGender? gender;

  static int? _knownAge(Patient p, DateTime now) {
    final born = p.dateOfBirth;
    var years = now.year - born.year;
    if (now.month < born.month ||
        (now.month == born.month && now.day < born.day)) {
      years--;
    }
    // Quick-added patients are given 1 January, thirty years back.
    final quick =
        p.notes.contains('Added quickly') &&
        born.month == 1 &&
        born.day == 1 &&
        born.year == p.createdAt.year - 30;
    return years < 1 || quick || dobIsPlaceholder(p) ? null : years;
  }
}

/// What the page's confusions leave unchanged, for finding words to compare.
String _blockKey(String word) {
  final s = word
      .replaceAll('ph', 'f')
      .replaceAll('rn', 'm')
      .replaceAll('cl', 'd')
      .replaceAll(RegExp('[uw]|vv'), 'v')
      .replaceAll(RegExp('[1l]'), 'i')
      .replaceAll('0', 'o')
      .replaceAll('5', 's')
      .replaceAll('8', 'b')
      .replaceAll('ee', 'i')
      .replaceAll('oo', 'v');
  final out = StringBuffer();
  var last = -1;
  for (final unit in s.codeUnits) {
    if (unit != last) out.writeCharCode(unit);
    last = unit;
  }
  return out.toString();
}

Set<int> _pairs(String key) {
  final s = '^$key\$';
  return {
    for (var i = 0; i + 1 < s.length; i++)
      (s.codeUnitAt(i) << 16) | s.codeUnitAt(i + 1),
  };
}

/// Words found by their letter pairs, so a wrong first letter still finds
/// them without comparing against every word.
class _WordIndex {
  final words = <String>[];
  final _ids = <String, int>{};
  final _owners = <List<int>>[];
  final _folds = <String>[];
  final _keyLengths = <int>[];
  final _pairCounts = <int>[];
  final _byPair = <int, List<int>>{};
  Uint8List? _shared;

  void add(String word, int owner) {
    var id = _ids[word];
    if (id == null) {
      id = words.length;
      _ids[word] = id;
      words.add(word);
      _owners.add([]);
      _folds.add(soundFold(word));
      final key = _blockKey(word);
      final pairs = _pairs(key);
      _keyLengths.add(key.length);
      _pairCounts.add(pairs.length);
      for (final pair in pairs) {
        (_byPair[pair] ??= []).add(id);
      }
    }
    final owners = _owners[id];
    if (owners.isEmpty || owners.last != owner) owners.add(owner);
  }

  bool contains(String word) => _ids.containsKey(word);

  List<int> ownersOf(String word) => _owners[_ids[word]!];

  int ownerCount(Iterable<String> found) =>
      found.fold(0, (n, w) => n + ownersOf(w).length);

  /// The known words like [query], with how alike each is. A higher [floor]
  /// looks at fewer words.
  Map<String, double> like(String query, {double floor = kWordFloor}) {
    final found = <String, double>{};
    if (_ids.containsKey(query)) found[query] = 1;
    if (query.length < 3) return found;
    final key = _blockKey(query);
    final pairs = _pairs(key);
    final shared = _shared ??= Uint8List(words.length);
    final touched = <int>[];
    for (final pair in pairs) {
      for (final id in _byPair[pair] ?? const <int>[]) {
        if (shared[id] == 0) touched.add(id);
        if (shared[id] < 255) shared[id]++;
      }
    }
    final fold = soundFold(query);
    for (final id in touched) {
      final n = shared[id];
      shared[id] = 0;
      // Longer words must share a larger part of their pairs.
      final both = pairs.length + _pairCounts[id];
      final share = floor >= 0.8 ? 4 : (both > 16 ? 9 : 10) / 2;
      if (n < 2 ||
          n * share < both ||
          (_keyLengths[id] - key.length).abs() > 3) {
        continue;
      }
      final s = wordSimilarity(
        query,
        words[id],
        foldA: fold,
        foldB: _folds[id],
      );
      if (s >= floor) found[words[id]] = s;
    }
    return found;
  }
}

/// Patients prepared for matching. Build once and use for every page.
class PatientIndex {
  PatientIndex(Iterable<Patient> patients, {DateTime? now}) {
    final today = now ?? DateTime.now();
    for (final p in patients) {
      final i = _entries.length;
      final e = _Entry(p, today);
      _entries.add(e);
      for (final w in e.words) {
        _words.add(w, i);
      }
      if (e.words.length > 1) {
        _joined
          ..add('${e.words.first}${e.words.last}', i)
          ..add('${e.words.last}${e.words.first}', i);
      }
      void file(Map<String, List<int>> map, String key) =>
          (map[key] ??= []).add(i);
      final phone = normalizePhoneDigits(p.phone);
      if (phone.length == 10) file(_byPhone, phone);
      final old = recordKey(p.oldId);
      if (old.length >= 3) file(_byRecord, old);
      final abha = p.abhaNumber.replaceAll(RegExp(r'\D'), '');
      if (abha.length == 14) file(_byAbha, abha);
    }
  }

  final _entries = <_Entry>[];
  final _words = _WordIndex();
  final _joined = _WordIndex();
  final _byPhone = <String, List<int>>{};
  final _byRecord = <String, List<int>>{};
  final _byAbha = <String, List<int>>{};
}

// ───────────────────────── Matching ─────────────────────────

/// A strong match needs at least this much, with no word weaker than
/// [_sureWord] or naming someone else, and to lead the next patient by [_margin] (by [_exactMargin]
/// when its words are read exactly and the next one's are not).
const _sureScore = 0.82;
const _sureWord = 0.81;
const _margin = 0.08;
const _exactMargin = 0.05;
const _exactWord = 0.94;

class _Hit {
  _Hit(this.entry);

  final _Entry entry;
  NameAlignment name = NameAlignment.none;
  double nameScore = 0;
  bool unlabelled = false;

  /// Surname read well, first name only roughly: worth offering when the age
  /// or sex also agrees, never assumed.
  bool near = false;
  bool phone = false;
  bool record = false;
  bool abha = false;

  double total = 0;
  bool genderDiffers = false;
  bool ageFar = false;
  final reasons = <String>[];

  bool get identified => phone || record || abha;
  bool get exact => name.shape == NameShape.full && name.weakest >= _exactWord;
}

/// Looks words up once per page.
class _Lookup {
  _Lookup(this.index);

  final PatientIndex index;
  final _words = <String, Map<String, double>>{};
  final _joined = <String, Map<String, double>>{};
  final _near = <String, List<String>>{};
  final _other = <(String, String), double>{};

  double similarity(String read, String known) {
    final looked = _words[read];
    if (looked != null) {
      final s = looked[known];
      if (s != null) return s;
      if (index._words.contains(known)) return 0;
    }
    return _other[(read, known)] ??= wordSimilarity(read, known);
  }

  /// [read] and each pair of its neighbours run together.
  Iterable<String> _pieces(List<String> read) sync* {
    for (var i = 0; i < read.length; i++) {
      if (read[i].length >= 2) yield read[i];
      if (i + 1 < read.length) yield '${read[i]}${read[i + 1]}';
    }
  }

  Map<String, double> _like(String word) =>
      _words[word] ??= index._words.like(word);

  /// Only the close ones: enough where nothing says the words are a name.
  List<String> _close(String word) => _near[word] ??= [
    for (final e
        in (_words[word] ?? index._words.like(word, floor: 0.8)).entries)
      if (e.value >= 0.8) e.key,
  ];

  /// Patients whose names run together are like one of [read], or all of it.
  Set<int> joinedIn(List<String> read) {
    final long = {
      for (final w in read)
        if (w.length >= 6) w,
      if (read.length > 1 && read.join().length >= 6) read.join(),
    };
    return {
      for (final word in long)
        for (final form in (_joined[word] ??= index._joined.like(
          word,
          floor: 0.8,
        )).keys)
          ...index._joined.ownersOf(form),
    };
  }

  /// Patients with a word like one of [read].
  Set<int> anyOf(List<String> read) => {
    for (final piece in _pieces(read))
      for (final word in _like(piece).keys) ...index._words.ownersOf(word),
  };

  /// Patients whose first name and surname are both close to something read.
  Set<int> bothOf(List<String> read) {
    final groups = [for (final piece in _pieces(read)) _close(piece)]
      ..removeWhere((g) => g.isEmpty);
    if (groups.length < 2) return {};
    final near = {for (final g in groups) ...g};
    // Two groups must hit, so the most crowded one need not be walked.
    final sizes = {for (final g in groups) g: index._words.ownerCount(g)};
    groups.sort((a, b) => sizes[a]!.compareTo(sizes[b]!));
    groups.removeLast();
    return {
      for (final group in groups)
        for (final word in group)
          for (final i in index._words.ownersOf(word))
            if (near.contains(index._entries[i].words.first) &&
                near.contains(index._entries[i].words.last))
              i,
    };
  }
}

const _labelWeight = {
  NameSource.field: 1.0,
  NameSource.patientLabel: 1.0,
  NameSource.nameLabel: 1.0,
  NameSource.titled: 0.98,
};

bool _fromLabelCounts(NameAlignment a) => switch (a.shape) {
  NameShape.full => a.value >= 0.72,
  NameShape.single => a.value >= 0.6,
  NameShape.initials || NameShape.firstOnly => a.weakest >= 0.8,
  NameShape.surnameOnly => a.weakest >= 0.85,
  NameShape.none => false,
};

const _nearScore = 0.5;

/// How alike two words are with no cut-off.
double _roughly(String a, String b) =>
    1 - editCost(a, b) / math.max(a.length, b.length);

/// The surname is among [read] and another word is somewhat like the first
/// name: "Sinam Borrdkar" for Soham Boridkar.
bool _nearlyNamed(List<String> read, _Entry entry, _Lookup lookup) {
  if (entry.words.length < 2) return false;
  final first = entry.words.first;
  for (var i = 0; i < read.length; i++) {
    if (lookup.similarity(read[i], entry.words.last) < 0.85) continue;
    for (var j = 0; j < read.length; j++) {
      if (j != i &&
          read[j].length >= 3 &&
          first.length >= 3 &&
          _roughly(read[j], first) >= 0.6) {
        return true;
      }
    }
  }
  return false;
}

void _matchLabelled(PageFacts facts, _Lookup lookup, Map<int, _Hit> hits) {
  for (final read in facts.names) {
    final titles = read.name.titles;
    final forms = [
      read.name.words,
      // "Baby" or "Kum" may be part of the stored name.
      for (final t in titles)
        if (const {'baby', 'master', 'kum', 'km', 'sri'}.contains(t))
          [t, ...read.name.words],
    ];
    for (final words in forms) {
      final used = words.take(6).toList();
      final joined = lookup.joinedIn(used);
      for (final i in {...lookup.anyOf(used), ...joined}) {
        final entry = lookup.index._entries[i];
        final a = alignName(
          used,
          entry.words,
          similarity: lookup.similarity,
          tryJoined: joined.contains(i),
        );
        if (!_fromLabelCounts(a)) {
          if (_nearlyNamed(used, entry, lookup)) {
            final hit = hits[i] ??= _Hit(entry);
            if (hit.nameScore == 0) {
              hit
                ..nameScore = _nearScore
                ..near = true;
            }
          }
          continue;
        }
        final score = a.value * _labelWeight[read.source]!;
        final hit = hits[i] ??= _Hit(entry);
        if (hit.near || score > hit.nameScore) {
          hit
            ..nameScore = score
            ..name = a
            ..near = false;
        }
      }
    }
  }
}

/// Runs of words that could be names, from lines about nobody else.
Iterable<(List<String>, double)> _windows(PageFacts facts) sync* {
  final relation = RegExp(
    r'(?<![A-Za-z])(?:[sdwch]\s*/\s*o|father|mother|guardian|husband|'
    r'relative|nominee)(?![A-Za-z])|वडिल|पित|आई|माता|पती|पति',
    caseSensitive: false,
  );
  // "Test Name", "Drug name": whatever follows is not read unlabelled.
  final labelled = RegExp(
    r'(?<![A-Za-z])name(?![A-Za-z])|(?<![ऀ-ॿ])(?:नां?व|नाम)(?![ऀ-ॿ])',
    caseSensitive: false,
  );
  for (final line in facts.lines) {
    if (line.doctor || line.clinic) continue;
    if (line.readings.any(labelled.hasMatch)) continue;
    final confidence = line.line.confidence;
    if (confidence != null && confidence < 0.5) continue;
    for (var reading in line.readings) {
      final cut = relation.firstMatch(reading);
      if (cut != null) reading = reading.substring(0, cut.start);
      var run = <String>[];
      final runs = <List<String>>[];
      for (final token in reading.split(RegExp(r'[\s.,;:()\[\]]+'))) {
        final word = comparableWord(token);
        final digits = RegExp('[0-9]').allMatches(word).length;
        if (word.isEmpty || isCommonWord(token) || digits * 2 >= word.length) {
          if (run.isNotEmpty) runs.add(run);
          run = [];
        } else {
          run.add(word);
        }
      }
      if (run.isNotEmpty) runs.add(run);
      for (final words in runs) {
        for (var i = 0; i < words.length; i++) {
          // A name written as one word.
          if (words[i].length >= 8) yield ([words[i]], line.top);
          for (var n = 2; n <= 4 && i + n <= words.length; n++) {
            if (n == 4 && words.length != 4) continue;
            yield (words.sublist(i, i + n), line.top);
          }
        }
      }
    }
  }
}

void _matchUnlabelled(PageFacts facts, _Lookup lookup, Map<int, _Hit> hits) {
  // Very long pages are searched only so far.
  var left = 600;
  for (final (words, top) in _windows(facts)) {
    if (left-- == 0) break;
    bool? doctor;
    // Words run together are looked for one at a time.
    final joined = words.length == 1 ? lookup.joinedIn(words) : const <int>{};
    // Both first name and surname must be there.
    for (final i in {...lookup.bothOf(words), ...joined}) {
      final entry = lookup.index._entries[i];
      final a = alignName(
        words,
        entry.words,
        similarity: lookup.similarity,
        tryJoined: joined.contains(i),
      );
      if (a.shape != NameShape.full || a.value < 0.86 || a.weakest < 0.8) {
        continue;
      }
      if (doctor ??= facts.isDoctorName(words)) break;
      final weight = top < 0.35 ? 0.93 : (top < 0.65 ? 0.89 : 0.85);
      final hit = hits[i] ??= _Hit(entry);
      if (a.value * weight > hit.nameScore) {
        hit
          ..nameScore = a.value * weight
          ..name = a
          ..unlabelled = true;
      }
    }
  }
}

void _score(_Hit hit, PageFacts facts) {
  var total = hit.nameScore;
  if (hit.nameScore > 0) {
    hit.reasons.add(switch (hit.name.shape) {
      NameShape.firstOnly => 'First name matches',
      NameShape.surnameOnly => 'Surname matches',
      NameShape.none when hit.near => 'Surname matches',
      _ => 'Name matches',
    });
  }
  if (hit.phone) {
    total += 0.45;
    hit.reasons.add('Phone matches');
  }
  if (hit.record) {
    total += 0.45;
    hit.reasons.add('Patient ID matches');
  }
  if (hit.abha) {
    total += 0.6;
    hit.reasons.add('ABHA matches');
  }
  final age = facts.age;
  final known = hit.entry.age;
  if (age != null && known != null) {
    final apart = (age - known).abs();
    if (apart <= 1) {
      total += 0.06;
      hit.reasons.add('Age $age matches');
    } else if (apart > 3) {
      total -= 0.15;
      hit.ageFar = true;
    }
  }
  final gender = facts.gender;
  if (gender != null && hit.entry.gender != null) {
    if (gender == hit.entry.gender) {
      total += 0.03;
      hit.reasons.add('Gender matches');
    } else {
      total -= 0.12;
      hit.genderDiffers = true;
    }
  }
  hit.total = total;
}

/// Whether a read word is a real name of its own that is more than a
/// respelling of the word it was matched to.
bool _isAnotherName(WordPair p, _Entry entry, PatientIndex index) {
  final read = nameSound(p.read), known = nameSound(p.known);
  if (read == known) return false;
  if (commonNameSounds.contains(read) || index._words.contains(p.read)) {
    return true;
  }
  // Names run together: "RahulPatil" is not Rahul Patel.
  return !entry.words.contains(p.known) &&
      commonNameSounds.any(
        (n) => n.length >= 4 && read.contains(n) && !known.contains(n),
      );
}

bool _detailsAgree(_Hit hit, PageFacts facts) {
  final age = facts.age, known = hit.entry.age;
  final sex = facts.gender, theirs = hit.entry.gender;
  final ageKnown = age != null && known != null;
  final sexKnown = sex != null && theirs != null;
  if (ageKnown && (age - known).abs() > 1) return false;
  if (sexKnown && sex != theirs) return false;
  return ageKnown || sexKnown;
}

bool _confident(
  _Hit top,
  _Hit? second,
  PatientIndex index, {
  required bool labelUnmatched,
}) {
  if (top.genderDiffers && top.ageFar) return false;
  final name = top.name;
  // Another real name, not a misreading: at most a choice.
  if (name.pairs.any((p) => _isAnotherName(p, top.entry, index))) return false;
  final strong =
      name.shape == NameShape.full &&
      name.value >= _sureScore &&
      name.weakest >= _sureWord &&
      !(top.unlabelled && labelUnmatched) &&
      top.total >= _sureScore;
  // A phone or record number, with a name that agrees.
  final backed =
      top.identified &&
      top.nameScore > 0 &&
      name.shape != NameShape.surnameOnly &&
      name.weakest >= 0.8;
  if (!strong && !backed) return false;
  if (second == null) return true;
  final needed = top.exact && !second.exact ? _exactMargin : _margin;
  return top.total - second.total >= needed - 1e-9;
}

/// Close enough for one word to stand for a patient: a respelling, or one
/// plain misreading.
bool _veryClose(String read, String known) =>
    known.length >= 4 &&
    (wordSimilarity(read, known) >= 0.92 ||
        editCost(read, known, 0.4) <= 0.4 + 1e-9);

/// Everyone with one of [words] among their names, the latest seen first. Never
/// confident. Null when nobody has any of them.
PatientSuggestion? _matchNameOnly(
  Set<String> words,
  PageFacts facts,
  PatientIndex index,
) {
  final perWord = <Map<int, _Hit>>[];
  for (final word in words) {
    if (word.length < 4) continue;
    final found = <int, _Hit>{};
    for (final known in index._words.like(word, floor: 0.8).keys) {
      if (!_veryClose(word, known)) continue;
      final pair = WordPair(word, known, wordSimilarity(word, known));
      for (final i in index._words.ownersOf(known)) {
        final entry = index._entries[i];
        if (_isAnotherName(pair, entry, index)) continue;
        final at = entry.words.indexOf(known);
        final shape = entry.words.length > 1 && at == 0
            ? NameShape.firstOnly
            : (at > 0 && at == entry.words.length - 1
                  ? NameShape.surnameOnly
                  : NameShape.single);
        found[i] = _Hit(entry)
          ..name = NameAlignment(shape, pair.similarity, [pair])
          ..nameScore = 0.55 * pair.similarity;
      }
    }
    if (found.isNotEmpty) perWord.add(found);
  }
  if (perWord.isEmpty) return null;

  // Two names on two lines: whoever has both, else whoever has either.
  final all = <int, _Hit>{for (final found in perWord.reversed) ...found};
  final both = [
    for (final e in all.entries)
      if (perWord.every((found) => found.containsKey(e.key))) e.value,
  ];
  var ranked = both.isNotEmpty ? both : all.values.toList();
  for (final h in ranked) {
    _score(h, facts);
  }
  ranked.removeWhere((h) => h.genderDiffers && h.ageFar);
  final fitting = [
    for (final h in ranked)
      if (!h.genderDiffers && !h.ageFar) h,
  ];
  if (fitting.isNotEmpty) ranked = fitting;
  if (ranked.length > kNameOnlyLimit) return PatientSuggestion.none;
  if (ranked.isEmpty) {
    return PatientSuggestion(kind: MatchKind.none, readName: facts.readName);
  }
  ranked.sort((a, b) {
    // Agreeing age and sex first.
    final more = (b.total - b.nameScore) - (a.total - a.nameScore);
    var c = more.abs() < 1e-9 ? 0 : more.sign.toInt();
    if (c == 0) {
      c = b.entry.patient.updatedAt.compareTo(a.entry.patient.updatedAt);
    }
    return c != 0 ? c : a.entry.patient.id.compareTo(b.entry.patient.id);
  });
  return PatientSuggestion(
    kind: MatchKind.choices,
    candidates: [
      for (final h in ranked)
        PatientCandidate(
          patient: h.entry.patient,
          score: h.total,
          reasons: List.unmodifiable(h.reasons),
        ),
    ],
    readName: facts.readName,
    nameOnly: true,
  );
}

/// Whose [page] is, among the patients of [index].
PatientSuggestion matchPatient(
  OcrPage page,
  PatientIndex index, {
  Iterable<String> staffNames = const [],
  Iterable<String> ownPhones = const [],
}) {
  final facts = PageFacts.read(
    page,
    staffNames: staffNames,
    ownPhones: ownPhones,
  );
  final lookup = _Lookup(index);
  final hits = <int, _Hit>{};
  _matchLabelled(facts, lookup, hits);
  final labelledFound = hits.values.any((h) => !h.near);
  if (!labelledFound) _matchUnlabelled(facts, lookup, hits);

  void identify(
    Map<String, List<int>> map,
    Set<String> keys,
    void Function(_Hit) mark,
  ) {
    for (final key in keys) {
      for (final i in map[key] ?? const <int>[]) {
        mark(hits[i] ??= _Hit(index._entries[i]));
      }
    }
  }

  identify(index._byPhone, facts.phones, (h) => h.phone = true);
  identify(index._byRecord, facts.patientIds, (h) => h.record = true);
  identify(index._byAbha, facts.abhaNumbers, (h) => h.abha = true);

  // One name alone, labelled or not, with nothing stronger beside it.
  if (facts.names.every((n) => n.name.words.length == 1) &&
      !hits.values.any(
        (h) =>
            h.identified ||
            h.name.shape == NameShape.full ||
            h.name.shape == NameShape.initials,
      )) {
    final found = _matchNameOnly(
      facts.names.isEmpty
          ? facts.loneNames()
          : {for (final n in facts.names) n.name.words.single},
      facts,
      index,
    );
    if (found != null) return found;
    // A rougher reading of a labelled name is still offered, but never as
    // another real name (Patil is not Patel).
    hits.removeWhere(
      (_, h) => h.name.pairs.any((p) => _isAnotherName(p, h.entry, index)),
    );
  }

  final ranked = hits.values.toList();
  for (final h in ranked) {
    _score(h, facts);
  }
  // A rough first name needs the age or sex behind it, and neither against.
  ranked.removeWhere(
    (h) => h.near && !h.identified && !_detailsAgree(h, facts),
  );
  ranked.sort((a, b) {
    var c = b.total.compareTo(a.total);
    if (c == 0) c = b.nameScore.compareTo(a.nameScore);
    if (c == 0) {
      c = b.entry.patient.updatedAt.compareTo(a.entry.patient.updatedAt);
    }
    return c != 0 ? c : a.entry.patient.id.compareTo(b.entry.patient.id);
  });

  final readName = facts.readName;
  // Many only-nearly names are no suggestion at all.
  final onlyNear = ranked.every((h) => h.near && !h.identified);
  if (ranked.isEmpty || (onlyNear && ranked.length > 3)) {
    return PatientSuggestion(kind: MatchKind.none, readName: readName);
  }

  PatientCandidate candidate(_Hit h) => PatientCandidate(
    patient: h.entry.patient,
    score: h.total,
    reasons: List.unmodifiable(h.reasons),
  );
  final top = ranked.first;
  final sure = _confident(
    top,
    ranked.length > 1 ? ranked[1] : null,
    index,
    labelUnmatched: facts.names.isNotEmpty && !labelledFound,
  );
  final least = math.min(top.total, top.total * 0.6);
  return PatientSuggestion(
    kind: sure ? MatchKind.confident : MatchKind.choices,
    candidates: sure
        ? [candidate(top)]
        : [
            for (final h in ranked.where((h) => h.total >= least).take(3))
              candidate(h),
          ],
    readName: readName,
  );
}
