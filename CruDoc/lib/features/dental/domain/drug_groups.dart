// Which group a medicine belongs to, from its name as someone typed it:
// "Ecosprin 75", "tab. warferin 5mg od", "Clopitab-A".
//
// A list held in the app, so it works offline and gives the same answer every
// time. It is printed in docs/dental_safety_rules.md for a dentist and a
// pharmacist to check. Two things must stay true of it:
//  * a name it cannot place is handed back in [MedicineReading.unread], never
//    dropped;
//  * a guess at a misspelt name can raise a warning, but can never quiet one.

/// What matters about a medicine before dental work or beside a prescription.
enum DrugGroup {
  vitaminK('Warfarin or acenocoumarol'),
  doac('Newer blood thinner'),
  heparin('Blood thinner by injection'),
  antiplatelet('Aspirin, clopidogrel or similar'),
  thinner('Blood thinner, name not given'),
  jaw('Medicine linked to jaw bone not healing'),
  painkiller('Ibuprofen-type painkiller'),
  penicillin('Penicillin'),
  cephalosporin('Cephalosporin'),
  metronidazole('Metronidazole family'),
  macrolide('Macrolide antibiotic'),
  clindamycin('Clindamycin'),
  tetracycline('Tetracycline'),
  quinolone('Quinolone antibiotic'),
  sulfa('Sulfa medicine'),
  azole('Miconazole or fluconazole'),
  carbamazepine('Carbamazepine'),
  omeprazole('Omeprazole'),
  anaesthetic('Local anaesthetic'),
  latex('Latex');

  const DrugGroup(this.label);
  final String label;

  static const anticoagulants = {vitaminK, doac, heparin, thinner};
  static const bloodThinners = {...anticoagulants, antiplatelet};

  /// An allergy to one of these counts for the whole group.
  static const families = {
    painkiller,
    penicillin,
    cephalosporin,
    metronidazole,
    macrolide,
    clindamycin,
    tetracycline,
    quinolone,
    sulfa,
    azole,
    anaesthetic,
    latex,
  };
}

/// One medicine. No [groups]: it is known, and no rule is about it.
class Medicine {
  const Medicine(
    this.name,
    this.groups, {
    this.listed = const [],
    this.unlisted = const [],
    this.words = const [],
  });

  final String name;
  final Set<DrugGroup> groups;

  /// Brands seen on an Indian medicine listing (26 December 2026).
  final List<String> listed;

  /// Brands written from general knowledge: nobody has looked them up yet.
  final List<String> unlisted;

  /// Other spellings and plain words for it.
  final List<String> words;

  Iterable<String> get allNames => [name, ...words, ...listed, ...unlisted];
}

const _vitaminK = {DrugGroup.vitaminK},
    _doac = {DrugGroup.doac},
    _heparin = {DrugGroup.heparin},
    _platelet = {DrugGroup.antiplatelet},
    _jaw = {DrugGroup.jaw},
    _pain = {DrugGroup.painkiller},
    _penicillin = {DrugGroup.penicillin},
    _cef = {DrugGroup.cephalosporin},
    _metro = {DrugGroup.metronidazole},
    _macrolide = {DrugGroup.macrolide},
    _tetra = {DrugGroup.tetracycline},
    _quinolone = {DrugGroup.quinolone},
    _azole = {DrugGroup.azole},
    _numb = {DrugGroup.anaesthetic};

const _aspirin = Medicine(
  'aspirin',
  {DrugGroup.antiplatelet, DrugGroup.painkiller},
  words: ['acetylsalicylic acid', 'asprin'],
  listed: ['Ecosprin'],
  unlisted: ['Disprin', 'Loprin', 'Delisprin', 'Aspicot', 'Colsprin'],
);

const _clopidogrel = Medicine(
  'clopidogrel',
  _platelet,
  words: ['clopidogrel bisulphate'],
  listed: [
    'Aclotil',
    'Adplatt',
    'Antiban',
    'Aptogrel',
    'Asogrel',
    'Carpigrel',
    'Cenoza',
    'Ceruvin',
    'Cidogrel',
    'Clodrel',
    'Clofre',
    'Clolyse',
    'Clopcare',
    'Clopid',
    'Clopigrel',
    'Clopilet',
    'Clopione',
    'Clopitab',
    'Clopitec',
    'Cloplat',
    'Cloprez',
    'Copil',
    'Cugrel',
    'Deplatt',
    'Grelet',
    'Noklot',
    'Noplaq',
    'Nugrel',
    'Orawis',
    'Pidgrel',
    'Plagerine',
    'Plagril',
    'Platloc',
    'Platfree',
    'Platfrin',
    'Psygrel',
    'Stromix',
    'Thinrin',
    'Torplatt',
    'Torpido',
    'Zeter',
  ],
  unlisted: ['Plavix', 'Clavix', 'Clopivas'],
);

const _atorvastatin = Medicine(
  'atorvastatin',
  {},
  unlisted: ['Atorva', 'Aztor', 'Storvas', 'Atorlip', 'Lipitor', 'Tonact'],
);
const _rosuvastatin = Medicine(
  'rosuvastatin',
  {},
  unlisted: ['Rosuvas', 'Crestor', 'Rozavel', 'Rosave'],
);

/// The medicines some rule is about.
const List<Medicine> kRuleMedicines = [
  // ------------------------------------------------------- blood thinners
  Medicine(
    'warfarin',
    _vitaminK,
    words: ['warfarin sodium', 'coumadin'],
    listed: ['Warf', 'Sofarin', 'Uniwarfin'],
  ),
  Medicine(
    'acenocoumarol',
    _vitaminK,
    words: ['nicoumalone', 'acenocoumarin', 'acenocumarol'],
    listed: ['Acitrom'],
    unlisted: ['Sintrom', 'Sinthrome', 'Acenomac'],
  ),
  Medicine('phenindione', _vitaminK, unlisted: ['Dindevan']),
  Medicine(
    'apixaban',
    _doac,
    listed: [
      'Eliquis',
      'Apigat',
      'Apivas',
      'Apiban',
      'Pixaflo',
      'Zuvixa',
      'Xapilis',
      'Apxaban',
      'Apiquis',
      'Faxapix',
      'Apixapil',
      'Apixabid',
      'Prepixa',
      'Cadiquis',
      'Apigy',
      'Abaxis',
      'Paxiba',
      'Emboxan',
      'Thromboxan',
    ],
  ),
  Medicine(
    'rivaroxaban',
    _doac,
    listed: [
      'Xarelto',
      'Rivared',
      'Rivaban',
      'Rivaflo',
      'Rovor',
      'Rivarox',
      'Ricosprin',
    ],
  ),
  Medicine(
    'dabigatran',
    _doac,
    words: ['dabigatran etexilate'],
    listed: ['Pradaxa', 'Dabigat', 'Dabigo', 'Dabipla'],
    unlisted: ['Dabistar'],
  ),
  Medicine('edoxaban', _doac, unlisted: ['Lixiana', 'Savaysa']),
  Medicine(
    'heparin',
    _heparin,
    words: ['low molecular weight heparin', 'lmwh'],
  ),
  Medicine(
    'enoxaparin',
    _heparin,
    listed: ['Clexane'],
    unlisted: ['Lonopin', 'Lmwx', 'Enoxarin'],
  ),
  Medicine('dalteparin', _heparin, unlisted: ['Fragmin', 'Daltepin']),
  Medicine('tinzaparin', _heparin, unlisted: ['Innohep']),
  Medicine('fondaparinux', _heparin, unlisted: ['Arixtra', 'Fondared']),
  _aspirin,
  _clopidogrel,
  Medicine(
    'prasugrel',
    _platelet,
    listed: ['Prax', 'Prasita', 'Prasudoc', 'Prasuvas'],
    unlisted: ['Efient'],
  ),
  Medicine(
    'ticagrelor',
    _platelet,
    listed: [
      'Brilinta',
      'Axcer',
      'Ticaspan',
      'Ticamar',
      'Ticaboom',
      'Ticus',
      'Ticasure',
      'Ticagat',
      'Tikaglor',
      'Ticasave',
      'Ticavic',
      'Ticatime',
    ],
  ),
  Medicine('dipyridamole', _platelet, unlisted: ['Persantin']),
  Medicine('cilostazol', _platelet, unlisted: ['Pletoz', 'Cilodoc']),
  Medicine('ticlopidine', _platelet),
  Medicine(
    'a blood thinner',
    {DrugGroup.thinner},
    words: [
      'blood thinner',
      'thinner',
      'thinners',
      'blood thinners',
      'blood thinning',
      'anticoagulant',
      'anticoagulants',
      'anti coagulant',
      'antiplatelet',
      'antiplatelets',
      'khoon patla',
    ],
  ),
  // ----------------------------------------------------------- jaw bone
  Medicine(
    'alendronate',
    _jaw,
    words: ['alendronic acid', 'alendronate sodium'],
    listed: [
      'Osteofos',
      'Alensol',
      'Alendrate',
      'Zophost',
      'Ralenost',
      'Denfos',
      'Bifosa',
      'Restofos',
      'Alendix',
    ],
    unlisted: ['Fosamax'],
  ),
  Medicine(
    'risedronate',
    _jaw,
    words: ['risedronic acid', 'risedronate sodium'],
    listed: ['Risofos', 'Gemfos'],
    unlisted: ['Actonel'],
  ),
  Medicine(
    'ibandronate',
    _jaw,
    words: ['ibandronic acid'],
    listed: ['Idrofos', 'Bandrone', 'Bonvid', 'Aldrosis', 'Gemidro', 'Idromet'],
    unlisted: ['Bonviva', 'Boniva'],
  ),
  Medicine(
    'zoledronic acid',
    _jaw,
    words: ['zoledronate', 'zolendronic acid', 'zoledronic'],
    listed: ['Zoldonat', 'Zolprosis', 'Zoltero', 'Natzold', 'Gemdronic'],
    unlisted: ['Aclasta', 'Zometa', 'Reclast'],
  ),
  Medicine('pamidronate', _jaw, words: ['pamidronic acid']),
  Medicine('etidronate', _jaw),
  Medicine('clodronate', _jaw),
  Medicine(
    'denosumab',
    _jaw,
    listed: [
      'Prolia',
      'Xgeva',
      'Denoci',
      'Olimab',
      'Denuril',
      'Denoclast',
      'Denaxa',
      'Denu',
    ],
  ),
  Medicine('romosozumab', _jaw, unlisted: ['Evenity']),
  Medicine('bevacizumab', _jaw, unlisted: ['Avastin']),
  Medicine('sunitinib', _jaw, unlisted: ['Sutent']),
  Medicine('aflibercept', _jaw, unlisted: ['Zaltrap']),
  Medicine(
    'a medicine for bones',
    _jaw,
    words: [
      'bisphosphonate',
      'bisphosphonates',
      'bone injection',
      'bone injections',
      'injection for bones',
      'injections for bones',
      'osteoporosis injection',
      'osteoporosis tablet',
      'osteoporosis medicine',
    ],
  ),
  // -------------------------------------------------------- painkillers
  Medicine(
    'ibuprofen',
    _pain,
    unlisted: ['Brufen', 'Ibugesic', 'Combiflam', 'Advil'],
  ),
  Medicine(
    'diclofenac',
    _pain,
    unlisted: ['Voveran', 'Voltaren', 'Diclomol', 'Reactin', 'Enzoflam'],
  ),
  Medicine(
    'aceclofenac',
    _pain,
    unlisted: ['Zerodol', 'Hifenac', 'Aceclo', 'Dolowin'],
  ),
  Medicine('ketorolac', _pain, unlisted: ['Ketorol', 'Toradol', 'Ketanov']),
  Medicine('nimesulide', _pain, unlisted: ['Nise', 'Nimulid', 'Nicip']),
  Medicine('naproxen', _pain, unlisted: ['Naprosyn', 'Naxdom']),
  Medicine('mefenamic acid', _pain, unlisted: ['Meftal', 'Ponstan']),
  Medicine('etoricoxib', _pain, unlisted: ['Nucoxia', 'Etoshine', 'Arcoxia']),
  Medicine('piroxicam', _pain, unlisted: ['Dolonex']),
  Medicine('indomethacin', _pain, unlisted: ['Indocap']),
  Medicine('ketoprofen', _pain),
  Medicine('dexketoprofen', _pain),
  Medicine('lornoxicam', _pain),
  Medicine('meloxicam', _pain),
  Medicine('celecoxib', _pain),
  Medicine(
    'a painkiller',
    _pain,
    words: ['nsaid', 'nsaids', 'painkiller', 'painkillers', 'pain killer'],
  ),
  // -------------------------------------------------------- antibiotics
  Medicine(
    'amoxicillin',
    _penicillin,
    words: ['amoxycillin', 'amoxy', 'amox'],
    unlisted: ['Mox', 'Novamox', 'Amoxil', 'Wymox'],
  ),
  Medicine(
    'co-amoxiclav',
    _penicillin,
    words: ['amoxiclav', 'amoxyclav', 'amoxicillin clavulanate'],
    unlisted: ['Augmentin', 'Clavam', 'Moxikind', 'Moxclav', 'Advent'],
  ),
  Medicine('ampicillin', _penicillin, unlisted: ['Ampiclox', 'Megapen']),
  Medicine('cloxacillin', _penicillin),
  Medicine('piperacillin', _penicillin),
  Medicine(
    'penicillin',
    _penicillin,
    words: ['penicillins', 'phenoxymethylpenicillin', 'pencillin'],
    unlisted: ['Pentids', 'Penidure'],
  ),
  Medicine('cephalexin', _cef, words: ['cefalexin'], unlisted: ['Sporidex']),
  Medicine('cefadroxil', _cef, unlisted: ['Droxyl', 'Odoxil']),
  Medicine('cefixime', _cef, unlisted: ['Taxim', 'Zifi', 'Mahacef']),
  Medicine('cefuroxime', _cef, unlisted: ['Ceftum']),
  Medicine('cefpodoxime', _cef, unlisted: ['Cepodem', 'Monocef']),
  Medicine('ceftriaxone', _cef),
  Medicine('cefazolin', _cef),
  Medicine('cephalosporin', _cef, words: ['cephalosporins', 'cefalosporin']),
  Medicine(
    'metronidazole',
    _metro,
    unlisted: ['Flagyl', 'Metrogyl', 'Metrogyl DG'],
  ),
  Medicine('ornidazole', _metro, unlisted: ['Ornida', 'Dazolic']),
  Medicine('tinidazole', _metro, unlisted: ['Tiniba', 'Fasigyn']),
  Medicine('secnidazole', _metro),
  Medicine('satranidazole', _metro),
  Medicine(
    'ofloxacin with ornidazole',
    {DrugGroup.metronidazole, DrugGroup.quinolone},
    unlisted: ['O2', 'Zenflox OZ', 'Zanocin OZ', 'Oflox OZ'],
  ),
  Medicine(
    'azithromycin',
    _macrolide,
    unlisted: ['Azithral', 'Azee', 'Azax', 'Zithromax'],
  ),
  Medicine('clarithromycin', _macrolide, unlisted: ['Claribid']),
  Medicine('erythromycin', _macrolide, unlisted: ['Althrocin']),
  Medicine('roxithromycin', _macrolide, unlisted: ['Roxid']),
  Medicine(
    'clindamycin',
    {DrugGroup.clindamycin},
    unlisted: ['Dalacin', 'Dalcap', 'Clincin'],
  ),
  Medicine('doxycycline', _tetra, unlisted: ['Doxt', 'Doxy', 'Microdox']),
  Medicine('minocycline', _tetra),
  Medicine('tetracycline', _tetra, words: ['tetracyclines']),
  Medicine('ciprofloxacin', _quinolone, unlisted: ['Ciplox', 'Cifran']),
  Medicine('ofloxacin', _quinolone, unlisted: ['Zenflox', 'Zanocin', 'Oflox']),
  Medicine('levofloxacin', _quinolone, unlisted: ['Levoflox', 'Levomac']),
  Medicine('moxifloxacin', _quinolone),
  Medicine(
    'sulfamethoxazole',
    {DrugGroup.sulfa},
    words: [
      'sulfa',
      'sulpha',
      'sulfa drugs',
      'sulpha drugs',
      'sulphonamide',
      'sulfonamide',
      'sulfonamides',
      'cotrimoxazole',
      'co trimoxazole',
    ],
    unlisted: ['Septran', 'Bactrim'],
  ),
  // ----------------------------------------------- others with a rule
  Medicine(
    'fluconazole',
    _azole,
    unlisted: ['Forcan', 'Zocon', 'Syscan', 'Flucos'],
  ),
  Medicine('miconazole', _azole, unlisted: ['Daktarin']),
  Medicine(
    'carbamazepine',
    {DrugGroup.carbamazepine},
    unlisted: ['Tegretol', 'Mazetol', 'Tegrital', 'Zen Retard'],
  ),
  Medicine(
    'omeprazole',
    {DrugGroup.omeprazole},
    unlisted: ['Omez', 'Ocid', 'Omee'],
  ),
  Medicine(
    'lignocaine',
    _numb,
    words: [
      'lidocaine',
      'local anaesthetic',
      'local anesthetic',
      'local anaesthesia',
      'local anesthesia',
      'numbing injection',
      'novocaine',
    ],
    unlisted: ['Xylocaine', 'Lignox', 'Lox'],
  ),
  Medicine('articaine', _numb, unlisted: ['Septanest', 'Septocaine']),
  Medicine('bupivacaine', _numb, unlisted: ['Sensorcaine']),
  Medicine('mepivacaine', _numb, unlisted: ['Scandonest']),
  Medicine('prilocaine', _numb),
  Medicine('benzocaine', _numb),
  Medicine('latex', {DrugGroup.latex}, words: ['rubber', 'rubber gloves']),
];

/// Medicines the app knows and has no rule about. Naming one here silences
/// "Not recognised" for it, so it holds plain chemical names and only the
/// best-known brands.
const List<Medicine> kOtherMedicines = [
  // Diabetes.
  Medicine('metformin', {}, unlisted: ['Glycomet', 'Glyciphage']),
  Medicine('glimepiride', {}, unlisted: ['Amaryl']),
  Medicine('gliclazide', {}),
  Medicine('glipizide', {}),
  Medicine('sitagliptin', {}, unlisted: ['Januvia', 'Janumet']),
  Medicine('vildagliptin', {}, unlisted: ['Galvus']),
  Medicine('linagliptin', {}),
  Medicine('teneligliptin', {}),
  Medicine('dapagliflozin', {}),
  Medicine('empagliflozin', {}, unlisted: ['Jardiance']),
  Medicine('pioglitazone', {}),
  Medicine('voglibose', {}),
  Medicine('insulin', {}, unlisted: ['Mixtard', 'Lantus', 'Humalog']),
  // Blood pressure and heart.
  Medicine('amlodipine', {}, unlisted: ['Amlong', 'Amlokind', 'Stamlo']),
  Medicine('cilnidipine', {}),
  Medicine('nifedipine', {}, unlisted: ['Nicardia']),
  Medicine('telmisartan', {}, unlisted: ['Telma']),
  Medicine('losartan', {}, unlisted: ['Losar']),
  Medicine('olmesartan', {}),
  Medicine('valsartan', {}),
  Medicine('ramipril', {}),
  Medicine('enalapril', {}),
  Medicine('atenolol', {}),
  Medicine('metoprolol', {}),
  Medicine('bisoprolol', {}, unlisted: ['Concor']),
  Medicine('propranolol', {}),
  Medicine('carvedilol', {}),
  Medicine('hydrochlorothiazide', {}),
  Medicine('chlorthalidone', {}),
  Medicine('furosemide', {}, unlisted: ['Lasix']),
  Medicine('torsemide', {}),
  Medicine('spironolactone', {}),
  Medicine('digoxin', {}, unlisted: ['Lanoxin']),
  Medicine('isosorbide', {}),
  _atorvastatin,
  _rosuvastatin,
  Medicine('simvastatin', {}),
  Medicine('fenofibrate', {}),
  // Thyroid, stomach, chest, allergy.
  Medicine(
    'thyroxine',
    {},
    words: ['levothyroxine'],
    unlisted: ['Thyronorm', 'Eltroxin'],
  ),
  Medicine('carbimazole', {}),
  Medicine(
    'pantoprazole',
    {},
    unlisted: ['Pantocid', 'Pantop', 'Pan', 'Pan D'],
  ),
  Medicine('rabeprazole', {}),
  Medicine('famotidine', {}),
  Medicine('domperidone', {}),
  Medicine('ondansetron', {}),
  Medicine('salbutamol', {}, unlisted: ['Asthalin']),
  Medicine('budesonide', {}),
  Medicine('montelukast', {}),
  Medicine('cetirizine', {}),
  Medicine('levocetirizine', {}),
  Medicine('fexofenadine', {}),
  // Pain without the bleeding.
  Medicine(
    'paracetamol',
    {},
    words: ['acetaminophen'],
    unlisted: ['Dolo', 'Crocin', 'Calpol'],
  ),
  Medicine('tramadol', {}),
  // Vitamins.
  Medicine('calcium', {}, unlisted: ['Shelcal']),
  Medicine(
    'vitamin',
    {},
    words: [
      'vitamins',
      'multivitamin',
      'vitamin b',
      'vitamin c',
      'vitamin d',
      'vitamin d3',
      'vitamin e',
      'd3',
      '60k',
    ],
    unlisted: ['Becosules'],
  ),
  Medicine('folic acid', {}),
  Medicine('iron', {}),
  // Mouth care.
  Medicine('chlorhexidine', {}),
];

/// Medicines a reviewing dentist may well want a rule for. They are known, so
/// they do not show as "Not recognised", and the review page asks about them.
const List<Medicine> kAskReviewer = [
  Medicine(
    'prednisolone',
    {},
    words: ['steroid', 'steroids', 'prednisone'],
    unlisted: ['Wysolone', 'Omnacortil'],
  ),
  Medicine('methylprednisolone', {}, unlisted: ['Medrol']),
  Medicine('dexamethasone', {}),
  Medicine('deflazacort', {}),
  Medicine('methotrexate', {}),
  Medicine('azathioprine', {}),
  Medicine('mycophenolate', {}),
  Medicine('cyclosporine', {}, words: ['ciclosporin']),
  Medicine('tacrolimus', {}),
  Medicine('hydroxychloroquine', {}),
  Medicine('escitalopram', {}),
  Medicine('fluoxetine', {}),
  Medicine('sertraline', {}),
  Medicine('duloxetine', {}),
  Medicine('esomeprazole', {}, unlisted: ['Nexium']),
  Medicine('phenytoin', {}),
  Medicine('valproate', {}, words: ['sodium valproate', 'valproic acid']),
];

/// Combined tablets whose brand name alone does not say so.
const Map<String, List<Medicine>> kCombined = {
  'Clodrel Plus': [_clopidogrel, _aspirin],
  'Clodrel Forte': [_clopidogrel, _aspirin],
  'Noklot Plus': [_clopidogrel, _aspirin],
  'Nugrel Plus': [_clopidogrel, _aspirin],
  'Clasprin': [_clopidogrel, _aspirin],
  'Dospin': [_clopidogrel, _aspirin],
  'Myogrel': [_clopidogrel, _aspirin],
  'Clinga': [_clopidogrel, _aspirin],
  'Clopidex': [_clopidogrel, _aspirin],
  'Clopil': [_clopidogrel, _aspirin],
  'Clopirad': [_clopidogrel, _aspirin],
  'Cargrel': [_clopidogrel, _aspirin],
  'Synplatt': [_clopidogrel, _aspirin],
  'Thrombosprin': [_clopidogrel, _aspirin],
  'Vivosprin': [_clopidogrel, _aspirin],
  'Ecosprin C': [_aspirin, _clopidogrel],
  'Ecosprin Gold': [_aspirin, _clopidogrel],
};

/// Endings that name a second medicine: "Clopitab-A", "Rosuvas Gold".
const Map<String, List<Medicine>> _afterThinner = {
  'a': [_aspirin],
  'as': [_aspirin],
  'ap': [_aspirin],
  'asp': [_aspirin],
  'av': [_atorvastatin],
  'cv': [_atorvastatin],
};
const Map<String, List<Medicine>> _afterStatin = {
  'a': [_aspirin],
  'asp': [_aspirin],
  'cv': [_clopidogrel],
  'gold': [_aspirin, _clopidogrel],
};

/// Endings that add a blood pressure, sugar or fat medicine to one with no
/// rule: "Telma-H", "Glycomet GP".
const Set<String> kQuietEndings = {
  'h', 'am', 'ln', 'ct', 'gp', 'm', 'mf', 'f', 'at', 'beta', 'trio', 'forte', //
};

/// Endings that add paracetamol, a muscle relaxant or an enzyme to a
/// painkiller: "Zerodol-SP".
const Set<String> kPainkillerEndings = {'p', 'sp', 'th', 'd', 'plus', 'forte'};

/// Doses, forms and times, which name no medicine.
final _filler = RegExp(
  r'^(\d+|mg|mcg|ug|gm?|gms|ml|iu|units?|tabs?|tablets?|caps?|capsules?|inj|'
  r'injections?|syr|syp|syrup|drops?|gel|cream|t|od|bd|bid|tds|tid|qid|hs|sos|'
  r'prn|stat|once|twice|thrice|daily|every|alternate|days?|weeks?|weekly|'
  r'months?|monthly|years?|yearly|morning|noon|afternoon|evening|night|before|'
  r'after|with|food|meals?|breakfast|lunch|dinner|sr|xr|er|cr|mr|xl|la|dt|md|'
  r'the|an?|and|of|in|on|at|x|half|one|two|low|high|dose|since|for|takes?|taking|'
  r'regular|regularly|stopped|ago|now|still|acid|sodium|potassium|k)$',
);

/// One medicine found in what was typed.
class MedicineFound {
  const MedicineFound(this.medicine, this.typed, {this.guessed = false});

  final Medicine medicine;

  /// The entry it came from, as typed.
  final String typed;

  /// The spelling was close, not the same.
  final bool guessed;

  /// "Warf 5 (warfarin)", "Warferin (read as warfarin, please check)".
  String get text {
    if (guessed) return '$typed (read as ${medicine.name}, please check)';
    return typed.toLowerCase().contains(medicine.name.toLowerCase())
        ? typed
        : '$typed (${medicine.name})';
  }
}

class MedicineReading {
  const MedicineReading(this.found, this.unread);

  final List<MedicineFound> found;

  /// What could not be placed, as typed.
  final List<String> unread;
}

final _nonWord = RegExp(r'[^\p{L}\p{M}\d]+', unicode: true);
final _digitEdge = RegExp(r'(?<=\d)(?=[^\d\s])|(?<=[^\d\s])(?=\d)');

/// "Warf-5mg" as [warf, 5, mg].
List<String> medicineWords(String s) => [
  for (final w in s.toLowerCase().replaceAll(_nonWord, ' ').trim().split(' '))
    if (w.isNotEmpty) ...w.split(_digitEdge),
];

final Map<String, List<Medicine>> _byName = () {
  final m = <String, List<Medicine>>{};
  for (final med in [...kRuleMedicines, ...kOtherMedicines, ...kAskReviewer]) {
    for (final n in med.allNames) {
      m[medicineWords(n).join(' ')] = [med];
    }
  }
  for (final e in kCombined.entries) {
    m[medicineWords(e.key).join(' ')] = e.value;
  }
  return m;
}();

final int _longest = _byName.keys
    .map((k) => k.split(' ').length)
    .reduce((a, b) => a > b ? a : b);

/// Single-word names a misspelling may be read as: only those with a rule.
final List<MapEntry<String, List<Medicine>>> _guessable = [
  for (final e in _byName.entries)
    if (e.key.length >= 5 &&
        !e.key.contains(' ') &&
        e.value.any((m) => m.groups.isNotEmpty))
      e,
];

/// Every known name at the start of [words] from [i]: the longest wins.
(List<Medicine>, int)? _nameAt(List<String> words, int i) {
  for (var n = _longest; n > 0; n--) {
    if (i + n > words.length) continue;
    final hit = _byName[words.sublist(i, i + n).join(' ')];
    if (hit != null) return (hit, n);
  }
  return null;
}

/// Reads one entry of a medicine list.
MedicineReading readMedicine(String typed) {
  final entry = typed.trim();
  if (entry.isEmpty) return const MedicineReading([], []);
  final words = medicineWords(entry);
  final found = <MedicineFound>[];
  final left = <String>[];
  void add(List<Medicine> all, {bool guessed = false}) {
    for (final m in all) {
      if (!found.any((f) => f.medicine.name == m.name)) {
        found.add(MedicineFound(m, entry, guessed: guessed));
      }
    }
  }

  for (var i = 0; i < words.length;) {
    final hit = _nameAt(words, i);
    if (hit != null) {
      add(hit.$1);
      i += hit.$2;
      // What follows the name may add a second medicine.
      final after = hit.$1.any((m) => m.groups.contains(DrugGroup.antiplatelet))
          ? _afterThinner
          : hit.$1.any((m) => m.name.endsWith('vastatin'))
          ? _afterStatin
          : const <String, List<Medicine>>{};
      final quiet = hit.$1.every((m) => m.groups.isEmpty)
          ? kQuietEndings
          : hit.$1.every(
              (m) =>
                  m.groups.length == 1 &&
                  m.groups.contains(DrugGroup.painkiller),
            )
          ? kPainkillerEndings
          : const <String>{};
      for (var j = i; j < words.length; j++) {
        if (after[words[j]] case final more?) {
          add(more);
          i = j + 1;
        } else if (quiet.contains(words[j])) {
          i = j + 1;
        } else if (int.tryParse(words[j]) == null) {
          break;
        }
      }
      continue;
    }
    if (!_filler.hasMatch(words[i])) {
      final close = _closest(words[i]);
      close.isEmpty ? left.add(words[i]) : add(close, guessed: true);
    }
    i++;
  }
  // "Ecosprin (blood thinner)" has its name.
  if (found.any(
    (f) => f.medicine.groups.any(
      (g) => g != DrugGroup.thinner && DrugGroup.bloodThinners.contains(g),
    ),
  )) {
    found.removeWhere((f) => f.medicine.groups.contains(DrugGroup.thinner));
  }
  return MedicineReading(found, [
    if (found.isEmpty)
      entry
    else if (left.isNotEmpty)
      '"${left.join(' ')}" in $entry',
  ]);
}

List<Medicine> _closest(String word) {
  if (word.length < 5) return const [];
  final most = word.length >= 8 ? 2 : 1;
  var best = most + 1;
  var hit = <Medicine>[];
  for (final e in _guessable) {
    if ((e.key.length - word.length).abs() > most) continue;
    final d = _distance(word, e.key);
    if (d < best) {
      best = d;
      hit = [...e.value];
    } else if (d == best && d <= most) {
      hit.addAll(e.value.where((m) => !hit.contains(m)));
    }
  }
  return hit;
}

/// Letters to add, drop, change or swap to get from [a] to [b].
int _distance(String a, String b) {
  var before = <int>[];
  var last = [for (var j = 0; j <= b.length; j++) j];
  for (var i = 1; i <= a.length; i++) {
    final row = [i, for (var j = 1; j <= b.length; j++) 0];
    for (var j = 1; j <= b.length; j++) {
      final same = a[i - 1] == b[j - 1];
      var d = last[j - 1] + (same ? 0 : 1);
      if (last[j] + 1 < d) d = last[j] + 1;
      if (row[j - 1] + 1 < d) d = row[j - 1] + 1;
      if (i > 1 && j > 1 && a[i - 1] == b[j - 2] && a[i - 2] == b[j - 1]) {
        if (before[j - 2] + 1 < d) d = before[j - 2] + 1;
      }
      row[j] = d;
    }
    before = last;
    last = row;
  }
  return last[b.length];
}

/// The medicines with a rule that a passage of notes names, spelt right.
/// Notes are ordinary writing, so very short names are left out.
List<Medicine> medicinesNamedIn(String passage) {
  final words = medicineWords(passage);
  final out = <Medicine>[];
  for (var i = 0; i < words.length;) {
    final hit = _nameAt(words, i);
    if (hit == null) {
      i++;
      continue;
    }
    final name = words.sublist(i, i + hit.$2).join(' ');
    if (name.length >= 5 || name == 'warf' || name == 'prax') {
      out.addAll(hit.$1.where((m) => m.groups.isNotEmpty && !out.contains(m)));
    }
    i += hit.$2;
  }
  return out;
}

/// The lines of a scanned prescription or strip that name a medicine the app
/// knows, for the dentist to tick. What it cannot place is not listed, so the
/// paper still has to be read.
List<MedicineFound> medicinesInScan(String text) {
  final out = <MedicineFound>[];
  for (final raw in text.split('\n')) {
    // "1) Tab. Ecosprin 75 mg  1-0-0 x 30 days"
    final line = raw
        .replaceFirst(RegExp(r'^\W*\d{0,2}\s*[).:-]\s*'), '')
        .trim();
    if (line.length < 3 || line.length > 120) continue;
    final r = readMedicine(line);
    for (final f in r.found) {
      // A guess needs the line to be about a medicine: names and addresses
      // have words near a brand too.
      if (f.guessed && !_medicineLine.hasMatch(line)) continue;
      if (out.any((o) => o.medicine.name == f.medicine.name)) continue;
      out.add(MedicineFound(f.medicine, line, guessed: f.guessed));
    }
  }
  return out;
}

final _medicineLine = RegExp(
  r'\b(tab|cap|inj|syp|syr|drops?|mg|mcg|ml|iu|od|bd|tds|hs|sos)\b|\d-\d-\d|℞',
  caseSensitive: false,
);
