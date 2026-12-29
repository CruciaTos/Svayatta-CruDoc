/// Types of visit: each is a list of headings the session note is laid out
/// under. A heading with nothing said is left out, never filled in.
library;

import 'package:doctor_management_app/features/scribe/domain/note_blocks.dart';

/// Which specialty's visit types a clinician is offered.
abstract final class VisitSpecialty {
  static const dentist = 'dentist';
  static const physiotherapy = 'physiotherapy';
  static const homeopathy = 'homeopathy';
  static const general = 'general';
}

class VisitTemplate {
  const VisitTemplate({
    required this.id,
    required this.name,
    required this.headings,
    this.specialty = VisitSpecialty.general,
    this.builtIn = false,
  });

  final String id;
  final String name;
  final List<String> headings;
  final String specialty;

  /// Shipped with CruDoc; the clinic's own can be edited and deleted.
  final bool builtIn;

  /// Null for something that isn't a usable template (a newer shape).
  static VisitTemplate? fromMap(String id, Object? value) {
    if (value is! Map) return null;
    final name = value['name'];
    final headings = value['headings'];
    final specialty = value['specialty'];
    if (name is! String || name.trim().isEmpty || headings is! List) {
      return null;
    }
    final kept = [
      for (final h in headings)
        if (h is String && h.trim().isNotEmpty) h.trim(),
    ];
    if (kept.isEmpty) return null;
    return VisitTemplate(
      id: id,
      name: name.trim(),
      headings: kept,
      specialty: specialty is String ? specialty : VisitSpecialty.general,
    );
  }

  /// Only the fields this version knows: saving merges, so others stay.
  Map<String, dynamic> toMap() => {
    'name': name,
    'headings': headings,
    'specialty': specialty,
  };
}

VisitTemplate _built(String id, String specialty, String name, String h) =>
    VisitTemplate(
      id: 'builtin.$id',
      specialty: specialty,
      name: name,
      headings: h.split('|'),
      builtIn: true,
    );

final List<VisitTemplate> builtInVisitTemplates = [
  _built(
    'dentist.checkup',
    VisitSpecialty.dentist,
    'Check-up',
    'Presenting complaint|History|Teeth|Gums|X-ray findings|Assessment|'
        'Treatment plan|Medicines|Advice|Follow-up',
  ),
  _built(
    'dentist.rct',
    VisitSpecialty.dentist,
    'Root canal sitting',
    'Presenting complaint|Tooth|Anaesthetic|Treatment done|'
        'Canals and lengths|Temporary filling|Medicines|Advice|Follow-up',
  ),
  _built(
    'dentist.extraction',
    VisitSpecialty.dentist,
    'Extraction',
    'Presenting complaint|Tooth|Anaesthetic|Procedure done|Medicines|'
        'Advice|Follow-up',
  ),
  _built(
    'physio.first',
    VisitSpecialty.physiotherapy,
    'First assessment',
    'Presenting complaint|History|Pain|Movement|Strength|Special tests|'
        'Assessment|Treatment given|Home exercises|Follow-up',
  ),
  _built(
    'physio.followup',
    VisitSpecialty.physiotherapy,
    'Follow-up session',
    'Progress|Pain|Movement|Treatment given|Home exercises|Follow-up',
  ),
  _built(
    'homeo.first',
    VisitSpecialty.homeopathy,
    'First case',
    'Presenting complaint|History|Modalities|Mind|Generals|Past history|'
        'Assessment|Medicines|Advice|Follow-up',
  ),
  _built(
    'homeo.followup',
    VisitSpecialty.homeopathy,
    'Follow-up',
    'Changes since last visit|New symptoms|Assessment|Medicines|Advice|'
        'Follow-up',
  ),
  _built(
    'general.new',
    VisitSpecialty.general,
    'New complaint',
    'Presenting complaint|History|Examination|Assessment|Medicines|Advice|'
        'Follow-up',
  ),
  _built(
    'general.followup',
    VisitSpecialty.general,
    'Follow-up visit',
    'Progress|Examination|Assessment|Medicines|Advice|Follow-up',
  ),
];

/// The built-ins and the clinic's own for [specialty].
List<VisitTemplate> visitTemplatesFor(
  String specialty,
  Iterable<VisitTemplate> clinic,
) => [
  for (final t in builtInVisitTemplates)
    if (t.specialty == specialty) t,
  ...clinic.where((t) => t.specialty == specialty).toList()
    ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase())),
];

String _key(String heading) => heading.toLowerCase().replaceAll(
  RegExp(r'[^\p{L}\p{M}\p{N}]', unicode: true),
  '',
);

/// Headings that only name a part of a note. Any other heading says
/// something itself ("Tooth 36"), and stays with a line moved from under it.
const _usual = {
  'presentingcomplaint',
  'history',
  'examination',
  'assessment',
  'treatmentgiven',
  'advice',
  'followup',
  'vitals',
  'investigations',
  'subjective',
  'objective',
  'plan',
  'symptoms',
  'testsadvised',
  'doctorsimpression',
  'other',
};

/// What a heading the scribe usually writes may be called in a template.
const _same = [
  {'presentingcomplaint', 'chiefcomplaint', 'complaint', 'symptoms'},
  {'treatmentgiven', 'treatmentdone', 'proceduredone'},
  {'assessment', 'diagnosis', 'impression'},
  {'medicines', 'remedy', 'medications'},
  {'advice', 'homeadvice'},
  {'followup', 'nextvisit'},
];

/// Text a model writes for a heading nothing was said under. "None" and
/// "None reported" are answers, and stay.
final _nothing = RegExp(
  r'^-?\s*(not (mentioned|discussed|stated|recorded)|'
  r'nothing (said|mentioned|recorded)|n/?a|-)\.?$',
  caseSensitive: false,
);

/// The content lines of [notes], each with the heading it sits under.
List<({String heading, String line})> noteLines(String notes) => [
  for (final b in noteBlocks(notes))
    for (final l in b.lines) (heading: b.heading, line: l),
];

/// [notes] rearranged under [template]'s headings without losing a word: a
/// line moved away from a heading that says something keeps it in front.
///
/// [assigned] (one entry per [noteLines] line) is the index of the template
/// heading each line belongs to, or -1. Without it, lines move only where
/// the heading already matches. A line that fits no heading stays under its
/// own, after the template's, so nothing is lost and nothing is added.
String layOutNote(
  String notes,
  VisitTemplate template, {
  List<int>? assigned,
}) {
  final lines = noteLines(notes);
  final keys = [for (final h in template.headings) _key(h)];

  int byName(String heading) {
    final k = _key(heading);
    if (k.isEmpty) return -1;
    final exact = keys.indexOf(k);
    if (exact >= 0) return exact;
    for (final group in _same) {
      if (!group.contains(k)) continue;
      final i = keys.indexWhere(group.contains);
      if (i >= 0) return i;
    }
    return -1;
  }

  final under = List.generate(keys.length, (_) => <String>[]);
  final rest = <String, List<String>>{};
  for (var i = 0; i < lines.length; i++) {
    final (:heading, :line) = lines[i];
    final own = byName(heading);
    var to = assigned != null && i < assigned.length ? assigned[i] : -1;
    if (to < 0 || to >= keys.length) to = own;
    final keep =
        to >= 0 &&
        to != own &&
        heading.isNotEmpty &&
        !_usual.contains(_key(heading));
    (to >= 0 ? under[to] : rest.putIfAbsent(heading, () => [])).add(
      keep
          ? '- $heading: ${line.replaceFirst(RegExp(r'^[-•]\s*'), '')}'
          : line,
    );
  }
  // Text with no heading goes first, so it is not read as part of one.
  final loose = rest.remove('');
  return noteText([
    if (loose != null) NoteBlock('', loose),
    for (var i = 0; i < keys.length; i++)
      NoteBlock(template.headings[i], under[i]),
    for (final e in rest.entries) NoteBlock(e.key, e.value),
  ]);
}

/// A note written to [headings], with the ones nothing was said under taken
/// out.
String dropEmptyHeadings(String notes, List<String> headings) {
  final known = {
    for (final h in headings)
      if (_key(h).isNotEmpty) _key(h),
  };
  final blocks = <NoteBlock>[];
  for (final b in noteBlocks(notes)) {
    final kept = <NoteBlock>[];
    var heading = b.heading;
    var lines = <String>[];
    // A line read as a heading inside the block, and whether the model said
    // there was nothing under it.
    String? inner;
    var nothing = false;
    void close() {
      if (lines.isNotEmpty) {
        kept.add(NoteBlock(heading, lines));
      } else if (inner != null && !nothing) {
        // Nothing follows it, so it was something said, not a heading
        // ("Pain" under the complaint).
        if (kept.isEmpty) {
          kept.add(NoteBlock(b.heading, [inner]));
        } else {
          kept.last.lines.add(inner);
        }
      }
    }

    for (final (i, l) in b.lines.indexed) {
      if (!l.startsWith('-') && known.contains(_key(l))) {
        // An empty heading sat right above another heading without a blank line.
        close();
        lines = <String>[];
        nothing = false;
        heading = l.replaceFirst(RegExp(r':$'), '');
        // The block's own first heading may be dropped.
        inner = i == 0 && b.heading.isEmpty ? null : l;
      } else if (_nothing.hasMatch(l)) {
        nothing = true;
      } else {
        lines.add(l);
      }
    }
    close();
    blocks.addAll(kept);
  }
  return noteText(blocks);
}
