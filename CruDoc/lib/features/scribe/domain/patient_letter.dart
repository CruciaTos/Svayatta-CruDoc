/// The letter a patient gets after a visit, built only from what is in the
/// confirmed note and the booked next visit.
library;

import 'package:intl/intl.dart';

import 'package:doctor_management_app/features/scribe/data/models/consultation_note.dart';
import 'package:doctor_management_app/features/scribe/data/models/physio_findings.dart';
import 'package:doctor_management_app/features/scribe/domain/note_blocks.dart';

class LetterParts {
  const LetterParts({
    this.found = const [],
    this.done = const [],
    this.medicines = const [],
    this.home = const [],
    this.followUp = const [],
    this.leftOut = const [],
    this.keptAsWritten = const [],
  });

  final List<String> found;
  final List<String> done;
  final List<String> medicines;
  final List<String> home;

  /// What the note says about coming back.
  final List<String> followUp;

  /// Headings and lines of the note that are not in the letter, so the
  /// doctor is told before approving.
  final List<String> leftOut;

  /// Parts left in the note's own words because the AI changed a detail.
  final List<String> keptAsWritten;

  bool get isEmpty =>
      found.isEmpty &&
      done.isEmpty &&
      medicines.isEmpty &&
      home.isEmpty &&
      followUp.isEmpty;

  /// Only findings, work done and home care are rewritten in plain words;
  /// medicines and the next visit go into the letter verbatim.
  bool get hasAiWork =>
      found.isNotEmpty || done.isNotEmpty || home.isNotEmpty;

  LetterParts copyWith({
    List<String>? found,
    List<String>? done,
    List<String>? home,
    List<String>? keptAsWritten,
  }) => LetterParts(
    found: found ?? this.found,
    done: done ?? this.done,
    medicines: medicines,
    home: home ?? this.home,
    followUp: followUp,
    leftOut: leftOut,
    keptAsWritten: keptAsWritten ?? this.keptAsWritten,
  );
}

String _bare(String line) => line.replaceFirst(RegExp(r'^[-•]\s*'), '').trim();

enum _To { found, done, medicines, home, next, record }

/// Names a section goes by, exactly (case and punctuation aside).
final Map<String, _To> _sectionNames = {
  for (final (to, names) in const [
    (
      _To.found,
      'examination|findings|x-ray findings|assessment|diagnosis|impression|'
          'clinical impression|teeth|gums|tooth',
    ),
    (
      _To.done,
      'treatment given|treatment given today|treatment done|procedure done|'
          'procedure|therapy given|anaesthetic|anesthetic|temporary filling|'
          'canals|canals and lengths',
    ),
    (_To.medicines, 'medicines|medicine|medications|medication|prescription|rx|remedy'),
    (
      _To.home,
      'advice|home advice|home care|home exercises|home exercise programme|'
          'instructions|after care',
    ),
    (_To.next, 'follow up|next visit'),
    (
      _To.record,
      'history|past history|medical history|medication history|drug history|'
          'past medicines|past medication|current medicines|'
          'current medication|previous medicines|stopped medicines|'
          'medicines stopped|allergies|allergy|drug allergies|'
          'medicine allergies|medication allergies|presenting complaint|'
          'chief complaint|complaint|symptoms|plan|treatment plan|treatment|'
          'vitals|investigations|subjective|objective|tests advised|other|'
          'progress|changes since last visit|new symptoms|modalities|mind|'
          'generals|pain|movement|strength|special tests',
    ),
  ])
    for (final n in names.split('|')) _name(n): to,
};

/// Words that also start an ordinary sentence ("Pain: apply ice"): they name
/// a section only when nothing follows them on the line.
final _aloneOnly = {
  for (final n in const [
    'pain',
    'movement',
    'strength',
    'mind',
    'generals',
    'modalities',
    'progress',
    'symptoms',
    'new symptoms',
    'complaint',
    'vitals',
    'investigations',
    'special tests',
    'other',
    'treatment',
    'tooth',
    'teeth',
    'gums',
    'procedure',
  ])
    _name(n),
};

String _name(String s) => s.toLowerCase().replaceAll(
  RegExp(r'[^\p{L}\p{M}\p{N}]', unicode: true),
  '',
);

/// Where a block's heading sends its lines. Looser than [_sectionNames],
/// for "Examination findings" or "Advice to patient".
_To? _looseSection(String heading) {
  final h = heading.toLowerCase();
  // Never a list of things to take.
  if (RegExp(
    r'allerg|history|past|previous|current|stopped|reaction|avoid',
  ).hasMatch(h)) {
    return _To.record;
  }
  for (final (to, pattern) in const [
    (_To.next, r'follow[ -]?up|next visit'),
    (_To.medicines, r'medicine|medication|remedy|prescription'),
    (
      _To.done,
      r'treatment (given|done)|procedure|therapy given|an(a)?esthetic|'
          r'temporary filling|^canals',
    ),
    (_To.home, r'advice|home|after ?care|instruction'),
    (
      _To.found,
      r'examination|finding|assessment|diagnosis|impression|'
          r'^teeth$|^gums$|^tooth$',
    ),
  ]) {
    if (RegExp(pattern).hasMatch(h)) return to;
  }
  return null;
}

/// These say nothing without their heading ("Anaesthetic: None").
const _keepsHeading = {
  'tooth',
  'anaesthetic',
  'anesthetic',
  'temporaryfilling',
  'canals',
  'canalsandlengths',
};

/// "Medicines" or "Medicines: Amoxicillin" at the start of a line.
({String head, _To to, String rest})? _named(String line) {
  final i = line.indexOf(':');
  final head = (i < 0 ? line : line.substring(0, i)).trim();
  final rest = i < 0 ? '' : line.substring(i + 1).trim();
  final key = _name(head);
  final to = _sectionNames[key];
  if (to == null || (rest.isNotEmpty && _aloneOnly.contains(key))) return null;
  return (head: head, to: to, rest: rest);
}

/// Headings the patient's letter takes from. Anything else (history, pain
/// scores, the complaint) stays in the record, and is listed in
/// [LetterParts.leftOut].
LetterParts letterPartsOf(ConsultationNote note) {
  final found = <String>[];
  final done = <String>[];
  final medicines = <String>[];
  final home = <String>[];
  final next = <String>[];
  final leftOut = <String>{};
  final lists = {
    _To.found: found,
    _To.done: done,
    _To.medicines: medicines,
    _To.home: home,
    _To.next: next,
  };

  _To? to;
  // The heading to put before each line, and the one to report in place of
  // the lines under it.
  String? label;
  String? omit;
  // A heading that stood alone, a blank line above what it heads.
  var carry = false;

  void open(_To? section, String head) {
    to = section;
    label = _keepsHeading.contains(_name(head)) ? head : null;
    omit = section == _To.record ? head : null;
  }

  void put(String line) {
    final list = lists[to];
    // Allergies and stopped drugs are never printed as ones to take.
    if (list == null ||
        (to == _To.medicines &&
            RegExp(r'allerg|\bstopped\b', caseSensitive: false)
                .hasMatch(line))) {
      leftOut.add(omit ?? line);
      return;
    }
    final head = label;
    list.add(
      head == null || line.toLowerCase().startsWith(head.toLowerCase())
          ? line
          : '$head: $line',
    );
  }

  for (final b in noteBlocks(note.notes)) {
    // The assistant's prescription nobody has signed is not one to take.
    final unsigned = RegExp(
      r'draft prescription',
      caseSensitive: false,
    ).hasMatch('${b.heading}\n${b.lines.join('\n')}');
    if (unsigned) {
      for (final l in [b.heading, ...b.lines]) {
        if (_bare(l).isNotEmpty) leftOut.add(_bare(l));
      }
      carry = false;
      continue;
    }
    var bareHeading = false;
    if (b.heading.isNotEmpty) {
      final named = _named(b.heading);
      if (named != null) {
        open(named.to, named.head);
        if (named.rest.isNotEmpty) put(named.rest);
      } else {
        final loose = _looseSection(b.heading);
        open(loose, b.heading);
        // A heading that says something itself ("Tooth 36") is a line too.
        if (loose != _To.record &&
            (loose == null ||
                RegExp(r'\d').hasMatch(b.heading) ||
                b.heading.split(RegExp(r'\s+')).length > 3)) {
          put(b.heading);
        }
      }
    } else if (!carry) {
      open(null, '');
    }
    for (final l in b.lines) {
      final line = _bare(l);
      if (line.isEmpty) continue;
      final named = _named(line);
      bareHeading = named != null && named.rest.isEmpty;
      if (named == null) {
        put(line);
        continue;
      }
      if (named.to == _To.record) {
        leftOut.add(named.head);
        // "History: diabetic" is that one line. Under Medicines, what follows
        // "Allergies:" must not be printed as a medicine either.
        if (named.rest.isNotEmpty && to != _To.medicines) continue;
        open(named.to, named.head);
        omit = null;
        continue;
      }
      open(named.to, named.head);
      if (named.rest.isNotEmpty) put(named.rest);
    }
    carry = bareHeading;
  }

  // Older notes hold their parts in fields instead of text.
  if (note.notes.trim().isEmpty) {
    found.addAll([for (final d in note.diagnosisSuggestions) ?_nonEmpty(d)]);
    String rows(String key) => [
      for (final spec in PhysioFindings.tableSpecs)
        if (spec.key == key)
          for (final r in note.physio.tableOf(key))
            PhysioFindings.formatRow(spec, r),
    ].join('\n');
    done.addAll([for (final l in rows('treatment').split('\n')) ?_nonEmpty(l)]);
    home.addAll([
      ?_nonEmpty(note.advice),
      for (final l in rows('homeExercises').split('\n')) ?_nonEmpty(l),
    ]);
  }
  // Only for a note with no text: once there is text, it is what counts.
  if (note.notes.trim().isEmpty) {
    medicines.addAll([
      for (final m in note.medicines)
        ?_nonEmpty(
          [
            m.name,
            m.dosage,
            m.instructions,
          ].map((s) => s.trim()).where((s) => s.isNotEmpty).join(', '),
        ),
    ]);
  }

  return LetterParts(
    found: found,
    done: done,
    medicines: medicines,
    home: home,
    followUp: next,
    leftOut: leftOut.toList(),
  );
}

String? _nonEmpty(String s) => s.trim().isEmpty ? null : s.trim();

/// The letter as plain text. The booked [nextVisit] goes first; what the
/// note says about coming back stays with it. [followUpDate] is used only
/// when there is neither.
String composeLetter({
  required LetterParts parts,
  required String patientName,
  required DateTime visitDate,
  DateTime? nextVisit,
  DateTime? followUpDate,
  String doctor = '',
  String clinic = '',
}) {
  final name = patientName.trim();
  final next = [
    if (nextVisit != null)
      'Booked: ${DateFormat('EEE d MMM yyyy, h:mm a').format(nextVisit)}',
    ...parts.followUp,
    if (nextVisit == null && parts.followUp.isEmpty && followUpDate != null)
      DateFormat('EEE d MMM yyyy').format(followUpDate),
  ];
  String block(String title, List<String> lines, {bool list = false}) =>
      lines.isEmpty
      ? ''
      : [title, for (final l in lines) list ? '- $l' : l].join('\n');
  return [
    name.isEmpty ? 'Hello,' : 'Dear $name,',
    'This is about your visit on ${DateFormat('d MMM yyyy').format(visitDate)}.',
    block('What we found', parts.found),
    block('What was done', parts.done),
    block('Medicines', parts.medicines, list: true),
    block('What to do at home', parts.home),
    block('Next visit', next),
    [doctor.trim(), clinic.trim()].where((s) => s.isNotEmpty).join('\n'),
  ].where((s) => s.isNotEmpty).join('\n\n');
}
