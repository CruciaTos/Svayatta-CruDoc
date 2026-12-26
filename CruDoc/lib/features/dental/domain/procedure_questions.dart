// Which health questions a dental procedure needs: an extraction asks about
// blood thinners, a cleaning does not. It only picks the questions; what an
// answer means for the procedure is the dentist's to judge.

const _bleeds = {'thinners', 'bleeding', 'liver'};
const _bone = {'bone-medicine', 'jaw-radiation', 'steroids', 'diabetes'};
const _numb = {'numbing-reaction', 'heart', 'pregnant'};
const _gum = {'heart-valve'};
const _xray = {'pregnant'};

const _visit =
    r'(?:consult\w*|follow[ -]?ups?|review|check-?up|exam\w*|discussion|opinion|'
    r'(?:suture|stitch(?:es)?) removal|post[ -]?op\w*(?: \w+)?)';

/// A visit about the work, not the work: "Implant review", "Review of
/// extraction". Not "Extraction after consultation".
final _visitOnly = RegExp('^$_visit(?![a-z])|(?<!after )(?<![a-z])$_visit\$');
final _aside = RegExp('\\([^)]*(?:$_visit|estimated)[^)]*\\)');
final _xrays = RegExp(
  r'x-?ray|\brvg\b|\bopg\b|\biopa\b|cbct|radiograph|bitewing|ceph',
);
final _onImplant = RegExp(
  r'(crown|bridge|denture|prosthe\w+|abutment|impression|cap)\b.*\bimplant|'
  r'implant\b.*\b(crown|bridge|denture|prosthe\w+|abutment|impression|cap|'
  r'loading|maintenance|check)',
);
final _placing = RegExp(r'surg|plac|stage|immediate|insert|extract');
final _cuts = RegExp(
  r'biops|\w+ctomy\b|gingivoplast|depigment|mucocele|recontour|gum contour|'
  r'surg|impact|\bflap|graft|implant|mini[ -]?screw|\btads?\b|apic(?:o|ec)|'
  r'cyst|enucleat|crown lengthening|sinus|alveol|ridge|osteo|\btori?\b|'
  r'\btorus\b|hemisection|root amputation|transplant|fracture reduc|'
  r'expos(ure|e) of|canine exposure|socket (pres|graft)|\bprf\b|'
  r'all[ -]on[ -]\w+|pocket reduc|root coverage',
);
final _extraction = RegExp(
  r'extract|exodontia|\bexo\b|\bext\b|tooth removal|'
  r'remov(al|e) (of )?(\w+ )?(tooth|teeth|root stump)|root stump',
);
final _deep = RegExp(
  r'incision|drain|\bi ?& ?d\b|abscess|root plan|\bsrp\b|deep clean|'
  r'curettage|debridement|subgingival',
);
final _root = RegExp(
  r'root canal|\bre-?rct\b|\brct\b|endodon|pulp|apexif|apexogen',
);
final _clean = RegExp(r'scaling|prophylaxis|cleaning|ultrasonic');

/// Work that opens nothing: "Crown removal" before the crown it undoes.
final _nothing = RegExp(
  r'brace|aligner|orthodon|retainer|bracket|\bwire|denture|\brpd\b|'
  r'impression|trial|whiten|bleach|polish|fluoride|sealant|photo|scan|'
  r'guard|splint|space maintainer|re-?cement|instruct|certificate|shade|'
  r'study model|remov(al|e) of (crown|bridge|brace)|'
  r'(crown|bridge|cap) remov|desensiti|jewel',
);
final _filled = RegExp(
  r'filling|restor|composite|amalgam|\bgic\b|glass ionomer|inlay|onlay|'
  r'\bcrowns?\b|bridge|veneer|\bcaps?\b|post core|core build|an(a)?esthe|'
  r'nerve block|abutment|healing cap',
);

/// The questions (`HealthItem` ids) for the work [text] names, such as
/// "Extraction, crown (estimated ₹4500)". Empty for work that needs none, and
/// for work it does not know.
Set<String> questionsFor(String text) => {
  for (final p
      in text
          .toLowerCase()
          .replaceAll(_aside, ' ')
          .replaceAll(RegExp(r'i\s*&\s*d\b'), 'incision')
          .replaceAll(RegExp(r'post\s*(?:and|&)\s*core'), 'post core')
          .split(RegExp(r'\s*(?:[+,;/&]|\band\b|\bwith\b)\s*')))
    ..._part(p.trim()),
};

Set<String> _part(String p) {
  if (p.isEmpty || _visitOnly.hasMatch(p)) return const {};
  if (_xrays.hasMatch(p)) {
    // "X-ray guided implant" is still an implant.
    return {..._xray, ..._part(p.replaceAll(_xrays, ' ').trim())};
  }
  if (_onImplant.hasMatch(p) && !_placing.hasMatch(p)) return _numb;
  // A pulpectomy is root work, not a cut.
  if (_root.hasMatch(p) && !_placing.hasMatch(p)) return {..._gum, ..._numb};
  if (_cuts.hasMatch(p) || _extraction.hasMatch(p)) {
    return {..._bleeds, ..._bone, ..._gum, ..._numb};
  }
  if (_deep.hasMatch(p)) return {..._bleeds, ..._gum, ..._numb};
  if (_clean.hasMatch(p)) return _gum;
  if (_nothing.hasMatch(p)) return const {};
  if (_filled.hasMatch(p)) return _numb;
  return const {};
}
