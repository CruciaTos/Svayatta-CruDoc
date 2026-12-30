import 'package:doctor_management_app/features/appointments/domain/appointments_models.dart';
import 'package:doctor_management_app/features/dashboard/presentation/dashboard_actions.dart';

import 'package:doctor_management_app/features/voice/domain/fast_intent_gate.dart';
import 'package:doctor_management_app/features/voice/domain/voice_command.dart';
import 'package:doctor_management_app/features/voice/domain/voice_lexicon.dart';

/// A place to go: a screen, optionally with a Schedule view and day, and
/// in-screen spots (a Settings section, an Inventory tab, a filter, the
/// theme). [tab] is null for spots that don't change screen (the theme).
class NavTarget {
  const NavTarget({this.tab, this.view, this.date, this.spots = const {}});

  final int? tab;
  final ApptsView? view;
  final DateTime? date;

  /// [VoiceSpot.id]s, plus `revenue.period.today` / `week` / `month` / `year`.
  final Set<String> spots;

  bool sameAs(NavTarget? o) =>
      o != null &&
      o.tab == tab &&
      o.view == view &&
      o.date == date &&
      o.spots.length == spots.length &&
      o.spots.containsAll(spots);
}

/// Somewhere inside a screen voice can reach directly.
class VoiceSpot {
  const VoiceSpot(this.id, this.tab, this.label, this.phrases);

  final String id;

  /// null: no screen change (the theme).
  final int? tab;
  final String label;
  final List<String> phrases;
}

const voiceSpots = <VoiceSpot>[
  VoiceSpot('settings.profile', DesktopTab.settings, 'Profile', [
    'my profile',
    'profile settings',
    'edit my profile',
    'my account',
    'account details',
    'my details',
  ]),
  VoiceSpot('settings.plan', DesktopTab.settings, 'Plan & subscription', [
    'my plan',
    'subscription',
    'renew plan',
    'upgrade plan',
  ]),
  VoiceSpot('settings.clinic', DesktopTab.settings, 'Clinic & letterhead', [
    'clinic settings',
    'letterhead',
    'clinic details',
    'clinic address',
    'prescription header',
    'clinic profile',
    'clinic name',
    'clinic info',
  ]),
  VoiceSpot('settings.accounts', DesktopTab.settings, 'Accounts & devices', [
    'accounts and devices',
    'accounts devices',
    'connected accounts',
    'gmail',
    'google account',
    'linked accounts',
    'devices',
    'device settings',
    'logged in devices',
    'sign in accounts',
    'email account',
    'whatsapp account',
  ]),
  VoiceSpot('settings.appearance', DesktopTab.settings, 'Appearance', [
    'appearance',
    'theme settings',
    'display settings',
    'theme',
    'look and feel',
    'app theme',
    'screen theme',
  ]),
  VoiceSpot('settings.dental', DesktopTab.settings, 'Dental settings', [
    'dental settings',
    'tooth numbering',
    'dental preferences',
    'fdi numbering',
    'dental setup',
    'tooth chart settings',
  ]),
  VoiceSpot('settings.radiology', DesktopTab.settings, 'Radiology settings', [
    'radiology settings',
    'radiology preferences',
    'imaging settings',
    'pacs settings',
    'dicom settings',
    'radiology setup',
  ]),
  VoiceSpot('settings.about', DesktopTab.settings, 'About CruDoc', [
    'about crudoc',
    'about the app',
    'app version',
    'check for updates',
    'app info',
    'about crudoc app',
    'about this app',
    'updates available',
    'software version',
  ]),
  VoiceSpot('theme.evening', null, 'Evening mode', [
    'dark mode',
    'night mode',
    'evening mode',
    'dark theme',
    'make it dark',
    'dark',
    'night theme',
    'go dark',
  ]),
  VoiceSpot('theme.day', null, 'Day mode', [
    'light mode',
    'day mode',
    'light theme',
    'make it bright',
    'bright mode',
    'day theme',
    'go light',
  ]),
  VoiceSpot('theme.auto', null, 'Auto appearance', [
    'auto mode',
    'auto theme',
    'automatic theme',
    'automatic mode',
    'auto appearance',
    'system theme',
    'follow system',
  ]),
  VoiceSpot('inventory.items', DesktopTab.inventory, 'Items', [
    'all items',
    'item list',
    'items',
    'items list',
    'all stock',
    'stock list',
  ]),
  // Inventory's "New order" button opens this tab: the reorder queue.
  VoiceSpot('inventory.orders', DesktopTab.inventory, 'Orders', [
    'orders',
    'purchase orders',
    'reorders',
    'new order',
    'create order',
    'place order',
    'make order',
    'orders list',
    'purchase order list',
    'order list',
  ]),
  VoiceSpot('inventory.vendors', DesktopTab.inventory, 'Vendors', [
    'vendors',
    'suppliers',
    'dealers',
    'distributor',
    'distributors',
    'vendor list',
    'supplier list',
  ]),
  VoiceSpot('inventory.usage', DesktopTab.inventory, 'Usage', [
    'usage',
    'consumption',
    'stock usage',
    'usage log',
    'items used',
    'consumption report',
    'stock consumption',
  ]),
  VoiceSpot('inventory.low', DesktopTab.inventory, 'Low stock', [
    'low stock',
    'running low',
    'out of stock',
    'running out',
    'need to reorder',
    'kam stock',
    'khatam hone wala',
    'stock khatam',
    'low in stock',
  ]),
  VoiceSpot('inventory.expiring', DesktopTab.inventory, 'Expiring soon', [
    'expiring',
    'expiring soon',
    'expiry',
    'about to expire',
    'expiry list',
    'expiring medicines',
    'expire hone wale',
    'near expiry',
  ]),
  VoiceSpot('revenue.overview', DesktopTab.revenue, 'Overview', [
    'revenue overview',
    'accounts overview',
    'money overview',
    'income overview',
    'revenue summary',
    'hisaab overview',
  ]),
  VoiceSpot('revenue.invoices', DesktopTab.revenue, 'Invoices', [
    'invoices',
    'bills',
    'invoice list',
    'invoice',
    'all invoices',
    'bill list',
  ]),
  VoiceSpot('revenue.in', DesktopTab.revenue, 'Money in', [
    'money in',
    'income',
    'payments received',
    'money received',
    'collections',
    'received payments',
    'collection',
  ]),
  VoiceSpot('revenue.out', DesktopTab.revenue, 'Money out', [
    'money out',
    'expenses',
    'spending',
    'money spent',
    'expense list',
    'kharcha',
    'money going out',
  ]),
  VoiceSpot('patients.overdue', DesktopTab.patients, 'Follow-up overdue', [
    'follow up overdue',
    'overdue follow ups',
    'overdue patients',
    'missed follow ups',
    'followups overdue',
    'follow up due',
    'overdue follow up',
  ]),
  VoiceSpot('patients.balance', DesktopTab.patients, 'Balance due', [
    'balance due',
    'pending dues',
    'dues',
    'outstanding balance',
    'pending payments',
    'baaki',
    'udhaar',
    'patients who owe',
  ]),
  VoiceSpot('patients.treatment', DesktopTab.patients, 'In treatment', [
    'in treatment',
    'under treatment',
    'ongoing treatment',
    'treatment ongoing',
    'patients in treatment',
    'current treatment',
  ]),
  VoiceSpot('patients.new', DesktopTab.patients, 'New this month', [
    'new patients',
    'new this month',
    'new patient list',
    'recently added patients',
    'added this month',
    'new registrations',
  ]),
  VoiceSpot('patients.recent', DesktopTab.patients, 'Last 7 days', [
    'recent patients',
    'last 7 days',
    'last seven days',
    'seen this week',
    'recently seen',
    'this week patients',
    'patients this week',
  ]),
  VoiceSpot('patients.all', DesktopTab.patients, 'All patients', [
    'all patients',
    'every patient',
    'whole patient list',
    'full patient list',
    'complete patient list',
    'every patients',
  ]),
  VoiceSpot('action.newVisit', DesktopTab.dashboard, 'New visit', [
    'new visit',
    'check in',
    'walk in',
    'check in a patient',
    'walk in patient',
    'new check in',
    'register visit',
    'patient walked in',
  ]),
  // The buttons in screen headers: they open the same forms.
  VoiceSpot('action.recordPayment', DesktopTab.revenue, 'Record payment', [
    'record payment',
    'add payment',
    'new payment',
    'log payment',
    'enter payment',
    'take payment',
    'receive payment',
    'record income',
    'add income',
  ]),
  VoiceSpot('action.recordExpense', DesktopTab.revenue, 'Record expense', [
    'record expense',
    'add expense',
    'new expense',
    'log expense',
    'enter expense',
    'record spending',
  ]),
  VoiceSpot('action.newInvoice', DesktopTab.revenue, 'New invoice', [
    'new invoice',
    'create invoice',
    'make invoice',
    'add invoice',
    'generate invoice',
    'raise invoice',
    'new bill',
    'create bill',
    'make bill',
    'generate bill',
  ]),
  VoiceSpot('action.addItem', DesktopTab.inventory, 'Add item', [
    'add item',
    'new item',
    'create item',
    'add inventory item',
    'add to inventory',
    'add medicine',
    'new medicine',
    'add product',
    'new product',
  ]),
  VoiceSpot('action.newCampaign', DesktopTab.campaigns, 'New campaign', [
    'new campaign',
    'create campaign',
    'start campaign',
    'post campaign',
    'launch campaign',
    'new broadcast',
  ]),
  VoiceSpot('action.addFiles', DesktopTab.files, 'Add files', [
    'add file',
    'upload',
    'upload file',
    'attach file',
    'add document',
    'upload document',
    'add x ray',
    'upload x ray',
    'upload report',
  ]),
  VoiceSpot('action.newFolder', DesktopTab.files, 'New folder', [
    'new folder',
    'create folder',
    'make folder',
    'add folder',
    'add new folder',
    'create new folder',
    'new directory',
    'make a folder',
  ]),
];

/// Spots that open a form rather than show a place.
bool isActionSpot(String id) => id.startsWith('action.');

/// Everyday descriptions, only for the meaning-matcher: what a doctor
/// might say instead of a screen's name.
const _described = <String, List<String>>{
  'tab:0': ['main screen', 'start page', 'how is today going'],
  'tab:4': ['what does my day look like', 'my appointments', 'my calendar'],
  'tab:7': ['who is waiting', 'anyone waiting outside', 'waiting patients'],
  'tab:1': ['my patient list', 'look up a patient'],
  'tab:2': ['check my stock', 'supplies and materials'],
  'tab:3': [
    'how much money did I make',
    'how much did we collect',
    'my earnings',
    'money coming in',
  ],
  'tab:5': ['send messages to patients', 'bulk whatsapp', 'promotions'],
  'tab:6': ['record a consultation', 'dictate notes', 'take notes'],
  'tab:8': ['change settings', 'app settings'],
  'spot:inventory.low': [
    'what is running out',
    'what do I need to order',
    'supplies about to finish',
  ],
  'spot:inventory.expiring': ['what is about to expire', 'expired medicines'],
  'spot:patients.balance': [
    'who owes me money',
    'unpaid patients',
    'who has not paid',
  ],
  'spot:patients.overdue': [
    'who missed their follow up',
    'patients to call back',
  ],
  'spot:theme.evening': [
    'make the screen darker',
    'too bright, dim the screen',
  ],
  'spot:theme.day': ['make the screen brighter', 'too dark'],
  'spot:settings.clinic': ['change my clinic name', 'edit letterhead'],
  'spot:settings.accounts': ['connect my email', 'link google'],
  'spot:revenue.out': ['what did I spend', 'my expenses'],
  'spot:action.newVisit': ['a patient just walked in', 'register a walk in'],
};

/// Read-only questions answered in the voice pill.
enum VoiceQuestion {
  countAppointments,
  nextPatient,

  /// "Who was my last patient?"
  lastPatient,
  countPatients,

  /// "How much did I collect this month?"
  revenue,

  /// "When is Rahul's next appointment?"
  patientNext,

  /// "How many are waiting?"
  waiting,

  /// "Any free slot tomorrow evening?"
  freeSlot,
}

sealed class NavResult {
  const NavResult();
}

class NavNone extends NavResult {
  const NavNone();
}

class NavBack extends NavResult {
  const NavBack();
}

class NavHelp extends NavResult {
  const NavHelp();
}

class NavScreen extends NavResult {
  const NavScreen(this.target);
  final NavTarget target;
}

/// A screen this login's sidebar doesn't have ("lab cases" when
/// prosthodontics is off).
class NavUnavailable extends NavResult {
  const NavUnavailable(this.tab);
  final int tab;
}

class NavAsk extends NavResult {
  const NavAsk(
    this.question, {
    this.date,
    this.name = '',
    this.period,
    this.slot,
  });

  /// Who the question is about (patientNext).
  final String name;

  /// 'today' / 'week' / 'month' / 'year' (revenue).
  final String? period;

  /// 'morning' / 'afternoon' / 'evening' / 'any' (freeSlot).
  final String? slot;
  final VoiceQuestion question;
  final DateTime? date;
}

/// Words people use for each screen besides its sidebar name.
const _synonyms = <int, List<String>>{
  DesktopTab.dashboard: [
    'dashboard',
    'home',
    'home screen',
    'main screen',
    'overview',
    'start page',
    'home page',
  ],
  DesktopTab.appointments: [
    'schedule',
    'calendar',
    'appointments',
    'bookings',
    'diary',
    'appointment book',
    'opd list',
    'appointment list',
  ],
  DesktopTab.queue: [
    'queue',
    'waiting room',
    'waiting list',
    'live board',
    'live queue',
    'waiting patients',
    'token list',
    'patient queue',
    // How speech-to-text writes "queue" said on its own.
    'q',
    'cue',
    'que',
  ],
  DesktopTab.patients: [
    'patients',
    'patient list',
    'all patients',
    'mareez',
    'marij',
    'rugna',
    'case papers',
    'patient records',
  ],
  DesktopTab.files: [
    'files',
    'documents',
    'attachments',
    'folders',
    'x rays',
    'xrays',
    'scans',
    'uploads',
  ],
  DesktopTab.inventory: [
    'inventory',
    'stock',
    'stocks',
    'supplies',
    'store',
    'medicines',
    'materials',
    'dawai',
    'dawaiyan',
    'aushadh',
  ],
  DesktopTab.revenue: [
    'revenue',
    'payments',
    'billing',
    'collections',
    'earnings',
    'income',
    'accounts',
    'invoices',
    'money',
    'finance',
    'hisaab',
    'hisab',
    'bills',
  ],
  DesktopTab.campaigns: [
    'campaigns',
    'marketing',
    'broadcasts',
    'broadcast',
    'whatsapp',
    'reminders',
    'patient messages',
  ],
  DesktopTab.scribe: [
    'scribe',
    'dictation',
    'voice notes',
    'consultation notes',
    'dictate',
    'scribe screen',
  ],
  DesktopTab.settings: [
    'settings',
    'preferences',
    'setting',
    'configuration',
    'app settings',
    'my settings',
  ],
  DesktopTab.treatmentPlans: [
    'treatment plans',
    'treatment plan',
    'care plans',
    'plan list',
    'treatment planning',
    'dental plans',
  ],
  DesktopTab.recalls: [
    'recalls',
    'recall list',
    'due for recall',
    'recall patients',
    'recall due',
    'follow up recalls',
  ],
  DesktopTab.dentalReferrals: [
    'referrals',
    'referral',
    'referral list',
    'dental referrals',
    'referred patients',
    'outgoing referrals',
  ],
  DesktopTab.sterilization: [
    'sterilization',
    'sterilisation',
    'autoclave',
    'sterilizer',
    'sterilization log',
    'autoclave log',
  ],
  DesktopTab.procedures: [
    'procedures',
    'procedure list',
    'procedure log',
    'procedure charges',
    'dental procedures',
    'treatment procedures',
  ],
  DesktopTab.perioPatients: [
    'perio patients',
    'perio',
    'periodontal',
    'gum patients',
    'periodontal patients',
    'gum disease',
  ],
  DesktopTab.rootCanals: [
    'root canals',
    'root canal',
    'rct cases',
    'endo cases',
    'rct patients',
    'endodontic cases',
  ],
  DesktopTab.pedoChildren: [
    'children',
    'kids',
    'pediatric patients',
    'paediatric patients',
    'child patients',
    'pedodontics',
  ],
  DesktopTab.biopsies: [
    'biopsies',
    'biopsy',
    'biopsy list',
    'biopsy cases',
    'biopsy reports',
    'tissue biopsies',
  ],
  DesktopTab.oralMedLesions: [
    'lesions',
    'lesion',
    'oral lesions',
    'lesion list',
    'mouth lesions',
    'oral lesion list',
  ],
  DesktopTab.oralMedForms: [
    'forms',
    'clinical forms',
    'oral medicine forms',
    'case forms',
    'clinical form',
    'form list',
  ],
  DesktopTab.sedationCases: [
    'sedation cases',
    'sedation',
    'sedation list',
    'sedation case',
    'sedation patients',
    'anaesthesia cases',
  ],
  DesktopTab.emergency: [
    'emergency',
    'emergency protocols',
    'emergencies',
    'emergency kit',
    'emergency list',
    'medical emergency',
  ],
  DesktopTab.labCases: [
    'lab cases',
    'lab work',
    'lab',
    'lab case',
    'lab orders',
    'dental lab',
  ],
  DesktopTab.orthoPatients: [
    'ortho patients',
    'ortho',
    'braces patients',
    'orthodontic patients',
    'braces',
    'aligner patients',
  ],
  DesktopTab.healthCamps: [
    'camps',
    'health camps',
    'camp',
    'dental camps',
    'camp list',
    'outreach camps',
  ],
  DesktopTab.population: [
    'population',
    'population health',
    'community health',
    'population list',
    'community survey',
    'survey list',
  ],
  DesktopTab.surgeries: [
    'surgeries',
    'surgery list',
    'operations',
    'surgery',
    'operation list',
    'ot list',
  ],
  DesktopTab.implants: [
    'implants',
    'implant cases',
    'implant',
    'implant list',
    'implant patients',
    'implant planning',
  ],
  // Before To-do: with clinical work the Tasks page opens on All.
  DesktopTab.allTasks: ['tasks', 'all tasks', 'task list', 'my tasks'],
  DesktopTab.todos: [
    'tasks',
    'to do',
    'todo',
    'to do list',
    'todo list',
    'my to dos',
    'my tasks',
    'task list',
    'pending tasks',
    'open tasks',
    'overdue tasks',
    'my reminders',
    'things to do',
  ],
  DesktopTab.worklist: [
    'worklist',
    'work list',
    'radiology worklist',
    'scan worklist',
    'imaging worklist',
    'work queue',
  ],
  DesktopTab.reports: [
    'reports',
    'radiology reports',
    'report list',
    'scan reports',
    'imaging reports',
    'report',
  ],
  DesktopTab.referrers: [
    'referrers',
    'referring doctors',
    'referrer',
    'referring doctor',
    'referrer list',
    'doctors who refer',
  ],
  DesktopTab.physio: [
    'physio',
    'physiotherapy',
    'physiotherapist',
    'physio patients',
    'physio sessions',
    'rehab',
  ],
};

/// Very common short words that are also places ("today", "line", "records"):
/// they count only next to a "go there" verb, so they don't fire by accident
/// in ordinary talk. Mirrors [VoiceLexicon.needsVerbNouns].
const _verbOnly = <int, List<String>>{
  DesktopTab.dashboard: ['today', 'main', 'aaj ka'],
  DesktopTab.appointments: ['slots', 'opd'],
  DesktopTab.queue: ['waiting', 'token', 'tokens', 'line'],
  DesktopTab.patients: ['records', 'patient case'],
  DesktopTab.campaigns: ['messages', 'message', 'campaign'],
  DesktopTab.scribe: ['notes', 'consultation'],
  DesktopTab.settings: ['setup', 'preference'],
  DesktopTab.treatmentPlans: ['plans', 'plan'],
};

final _navVerbs = {...VoiceLexicon.navVerbs};

/// Words that mean the doctor is booking or editing, not moving around.
final _actionWords = {...VoiceLexicon.actionWords};

/// Words around a place's name that are not part of it.
const _glue = {'me', 'to', 'screen', 'page', 'tab', 'section', 'up', 'for'};

/// Small words a spot's phrase may have between its words.
const _fillers = {
  'a',
  'an',
  'the',
  'new',
  'one',
  'some',
  'my',
  'this',
  'that',
  'another',
  'please',
};

/// "2000", "₹500" spoken as digits: an amount between a command's words.
bool _isNumber(String w) =>
    RegExp(r'^\d+$').hasMatch(w) || w == 'rupee' || w == 'rs';

String _singular(String w) =>
    w.length > 3 && w.endsWith('s') && !w.endsWith('ss')
    ? w.substring(0, w.length - 1)
    : w;

List<String> _words(String phrase) => phrase.split(' ').map(_singular).toList();

/// Edit distance, capped at 2 (anything past that just means "far").
int _editDistance(String a, String b) {
  if (a == b) return 0;
  final la = a.length, lb = b.length;
  if ((la - lb).abs() > 2) return 3;
  var prev = List<int>.generate(lb + 1, (j) => j);
  for (var i = 1; i <= la; i++) {
    final cur = List<int>.filled(lb + 1, 0);
    cur[0] = i;
    for (var j = 1; j <= lb; j++) {
      cur[j] = a[i - 1] == b[j - 1]
          ? prev[j - 1]
          : 1 +
                [
                  prev[j - 1],
                  prev[j],
                  cur[j - 1],
                ].reduce((x, y) => x < y ? x : y);
    }
    prev = cur;
  }
  return prev[lb];
}

/// Whether a misheard word from speech-to-text should still count as [b]:
/// same word, or one typo/mis-transcription away, only once both words are
/// long enough that a stray letter can't turn one real word into another
/// ("stick" is not "stock", "filling" is not "billing"; "revenu" is
/// "revenue").
bool _wordClose(String a, String b) =>
    a == b ||
    (a.length >= 6 &&
        b.length >= 6 &&
        a[0] == b[0] &&
        _editDistance(a, b) <= 1);

/// Whether [said] is [word], give or take a plural or a misheard letter.
bool samePlaceWord(String said, String word) =>
    _wordClose(_singular(said), _singular(word));

/// The spots this login can reach: in-screen places of visible screens,
/// Dental / Radiology settings only for those specialists, and the theme.
List<VoiceSpot> visibleSpots(List<({int tab, String label})> visible) {
  final allowed = {for (final v in visible) v.tab};
  return [
    for (final s in voiceSpots)
      if ((s.tab == null || allowed.contains(s.tab)) &&
          (s.id != 'settings.dental' ||
              allowed.contains(DesktopTab.treatmentPlans)) &&
          (s.id != 'settings.radiology' ||
              allowed.contains(DesktopTab.worklist)))
        s,
  ];
}

/// Everything the meaning-matcher may choose from, as (`tab:N` or
/// `spot:ID`, phrases).
List<({String id, List<String> phrases})> semanticOptions(
  List<({int tab, String label})> visible,
) {
  final allowed = {for (final v in visible) v.tab};
  List<String> extra(String id) => _described[id] ?? const [];
  return [
    for (final v in visible)
      (
        id: 'tab:${v.tab}',
        phrases: [
          v.label.toLowerCase(),
          ...?_synonyms[v.tab],
          ...extra('tab:${v.tab}'),
        ],
      ),
    if (allowed.contains(DesktopTab.appointments))
      (
        id: 'tab:${DesktopTab.queue}',
        phrases: [..._synonyms[DesktopTab.queue]!, ...extra('tab:7')],
      ),
    // A near-guess shouldn't open a form; only the check-in is that
    // familiar.
    for (final s in visibleSpots(visible))
      if (!isActionSpot(s.id) || s.id == 'action.newVisit')
        (
          id: 'spot:${s.id}',
          phrases: [
            s.label.toLowerCase(),
            ...s.phrases,
            ...extra('spot:${s.id}'),
          ],
        ),
  ];
}

/// Turns a meaning-matcher answer back into a place to go.
NavTarget? targetFromOption(String id) {
  if (id.startsWith('tab:')) {
    final tab = int.tryParse(id.substring(4));
    return tab == null ? null : NavTarget(tab: tab);
  }
  if (id.startsWith('spot:')) {
    final spot = voiceSpots.where((s) => 'spot:${s.id}' == id).firstOrNull;
    return spot == null ? null : NavTarget(tab: spot.tab, spots: {spot.id});
  }
  return null;
}

/// Works out whether [text] asks to move around the app, and where to.
/// [visible] is this login's sidebar, so each specialty reaches exactly
/// its own screens.
NavResult resolveNavigation(
  String text,
  List<({int tab, String label})> visible,
  DateTime now,
) {
  final raw = tokenize(text);
  final t = raw.map(_singular).toList();
  if (t.isEmpty) return const NavNone();
  bool has(String w) => t.contains(w);
  bool seq(List<String> ws) {
    for (var i = 0; i + ws.length <= t.length; i++) {
      var ok = true;
      for (var k = 0; k < ws.length; k++) {
        if (!_wordClose(t[i + k], ws[k])) {
          ok = false;
          break;
        }
      }
      if (ok) return true;
    }
    return false;
  }

  if ((has('help') && t.length <= 5) ||
      seq(['what', 'can', 'i', 'say']) ||
      seq(['what', 'can', 'you', 'do'])) {
    return const NavHelp();
  }

  final cmd = VoiceCommand.parse(text, now);

  // Questions.
  final asking =
      has('how') ||
      has('who') ||
      has('whos') ||
      has('what') ||
      has('whats') ||
      has('any') ||
      has('when') ||
      seq(['is', 'there']) ||
      seq(['do', 'i', 'have']);
  if (asking) {
    if ((has('who') || has('whos')) &&
        (has('last') || has('previous')) &&
        (has('patient') || has('see') || has('saw') || has('seen'))) {
      return const NavAsk(VoiceQuestion.lastPatient);
    }
    if ((has('who') || has('whos')) && (has('next') || seq(['up', 'next']))) {
      return const NavAsk(VoiceQuestion.nextPatient);
    }
    if (seq(['how', 'many']) &&
        (has('appointment') ||
            has('booking') ||
            has('visit') ||
            has('patient') && cmd.date != null)) {
      return NavAsk(
        VoiceQuestion.countAppointments,
        date: cmd.date ?? DateTime(now.year, now.month, now.day),
      );
    }
    if (seq(['how', 'many']) && (has('waiting') || has('queue'))) {
      return const NavAsk(VoiceQuestion.waiting);
    }
    if (has('free') || has('available') || has('slot')) {
      return NavAsk(
        VoiceQuestion.freeSlot,
        date: cmd.date,
        slot: cmd.slot ?? 'any',
      );
    }
    if ((seq(['how', 'much']) || has('what')) &&
        t.any(
          const {
            'collect',
            'collected',
            'collection',
            'earn',
            'earned',
            'make',
            'made',
            'revenue',
            'income',
            'earning',
          }.contains,
        )) {
      final period = has('year') || has('yearly') || has('annual')
          ? 'year'
          : has('month')
          ? 'month'
          : has('week')
          ? 'week'
          : has('today') || has('daily')
          ? 'today'
          : null;
      return NavAsk(VoiceQuestion.revenue, period: period);
    }
    if (has('when') &&
        t.any(
          const {'next', 'appointment', 'coming', 'visit', 'due'}.contains,
        )) {
      return NavAsk(VoiceQuestion.patientNext, name: cmd.name);
    }
    if (seq(['how', 'many']) && has('patient')) {
      return const NavAsk(VoiceQuestion.countPatients);
    }
  }

  // "Add a new item", "record the payment": [ws] in order, with only
  // small words between.
  bool loose(List<String> ws) {
    for (var i = 0; i < t.length; i++) {
      if (!_wordClose(t[i], ws.first)) continue;
      var j = i + 1;
      var k = 1;
      while (k < ws.length && j < t.length) {
        if (_wordClose(t[j], ws[k])) {
          k++;
        } else if (!_fillers.contains(t[j]) && !_isNumber(t[j])) {
          break;
        }
        j++;
      }
      if (k == ws.length) return true;
    }
    return false;
  }

  // In-screen spots: sections, tabs, filters, the theme.
  final spots = visibleSpots(visible);
  final spotHits = <(VoiceSpot, int)>[];
  for (final s in spots) {
    // Its longest phrase said: "consumption report", not "consumption".
    var longest = 0;
    for (final p in s.phrases) {
      final w = _words(p);
      if (w.length > longest && loose(w)) longest = w.length;
    }
    if (longest > 0) spotHits.add((s, longest));
  }
  // "Add Paracetamol 500mg to the inventory", "put gloves in stock": a new
  // item, whatever it's called.
  final addItem = spots.where((s) => s.id == 'action.addItem').firstOrNull;
  if (addItem != null &&
      !spotHits.any((h) => isActionSpot(h.$1.id)) &&
      t.any(const {'add', 'put', 'enter', 'new'}.contains)) {
    for (var i = 1; i < t.length; i++) {
      if (t[i] != 'inventory' && t[i] != 'stock') continue;
      final before = {t[i - 1], if (i > 1) t[i - 2]};
      if (before.any(const {'to', 'in', 'into'}.contains)) {
        spotHits.add((addItem, 3));
        break;
      }
    }
  }
  spotHits.sort((a, b) => b.$2.compareTo(a.$2));

  if (t.any(_actionWords.contains) && spotHits.isEmpty) return const NavNone();

  // "go back", "back"
  if (t.length <= 3 && has('back') && !t.any((w) => _isScreenWord(w))) {
    return const NavBack();
  }

  // The longest screen name or synonym said.
  final allowed = {for (final v in visible) v.tab};
  int? tab;
  var bestLen = 0;
  final phrases = <(int, List<String>)>[
    for (final v in visible) (v.tab, _words(v.label.toLowerCase())),
    for (final e in _synonyms.entries)
      if (allowed.contains(e.key) ||
          (e.key == DesktopTab.queue &&
              allowed.contains(DesktopTab.appointments)))
        for (final s in e.value) (e.key, _words(s)),
  ];
  // The very common short words ("today", "line", "records") count only as
  // the whole of what was said next to a "go there" verb.
  if (t.any(_navVerbs.contains)) {
    final content = [
      for (final w in t)
        if (!_navVerbs.contains(w) &&
            !_fillers.contains(w) &&
            !_glue.contains(w))
          w,
    ];
    for (final e in _verbOnly.entries) {
      if (!allowed.contains(e.key) &&
          !(e.key == DesktopTab.queue &&
              allowed.contains(DesktopTab.appointments))) {
        continue;
      }
      for (final s in e.value) {
        final words = _words(s);
        if (words.join(' ') == content.join(' ')) phrases.add((e.key, words));
      }
    }
  }
  for (final (tb, words) in phrases) {
    if (words.length > bestLen && seq(words)) {
      tab = tb;
      bestLen = words.length;
    }
  }

  // A spot said more precisely than the screen ("low stock" beats
  // "stock") decides the screen.
  final topSpot = spotHits.isEmpty ? null : spotHits.first;
  var themeOnly = false;
  if (topSpot != null && (tab == null || topSpot.$2 > bestLen)) {
    if (topSpot.$1.tab == null) {
      themeOnly = tab == null;
    } else {
      tab = topSpot.$1.tab;
    }
    bestLen = topSpot.$2 > bestLen ? topSpot.$2 : bestLen;
  }

  // Schedule views and days: "this week", "month view", "what's on Friday".
  ApptsView? view;
  if (has('week') || has('weekly')) view = ApptsView.week;
  if (has('month') || has('monthly')) view = ApptsView.month;
  if (has('agenda')) view = ApptsView.agenda;
  if (seq(['day', 'view']) || has('daily')) view = ApptsView.day;
  if (has('live')) view = ApptsView.live;
  final whatsOn = (has('what') || has('whats')) && cmd.date != null;

  // "Record a payment", "add item": the action's own verb counts.
  final action = topSpot != null && isActionSpot(topSpot.$1.id)
      ? topSpot.$1
      : null;
  final verb = action != null || t.any(_navVerbs.contains);
  if (tab == null && !themeOnly && (whatsOn || (view != null && verb))) {
    tab = DesktopTab.appointments;
  }
  if (tab == null && !themeOnly) {
    if (!verb) return const NavNone();
    for (final e in _synonyms.entries) {
      for (final s in e.value) {
        final words = _words(s);
        // Only when the screen is what was asked for, not a word in passing.
        if (words.length >= bestLen &&
            t.length <= words.length + 4 &&
            seq(words)) {
          return NavUnavailable(e.key);
        }
      }
    }
    return const NavNone();
  }

  // Without "go to / open / show", only a bare place name counts.
  if (!verb && !whatsOn && t.length > bestLen + 2) return const NavNone();

  // An action opens its form on its screen, and nothing else ("new
  // invoice" isn't also the Invoices list).
  if (action != null && action.tab == tab) {
    return NavScreen(NavTarget(tab: tab, spots: {action.id}));
  }

  final chosen = <String>{
    for (final (s, _) in spotHits)
      if ((s.tab == null || s.tab == tab) && !isActionSpot(s.id)) s.id,
  };

  DateTime? date;
  if (tab == DesktopTab.appointments || tab == DesktopTab.queue) {
    date = cmd.date;
    if (date != null && view == null) view = ApptsView.day;
  } else if (tab == DesktopTab.revenue) {
    // Revenue periods: "today's collections", "this month's revenue".
    final period = view == ApptsView.week
        ? 'week'
        : view == ApptsView.month
        ? 'month'
        : has('year') || has('yearly') || has('annual')
        ? 'year'
        : cmd.date != null && _sameDay(cmd.date!, now)
        ? 'today'
        : null;
    if (period != null) chosen.add('revenue.period.$period');
    view = null;
  } else {
    view = null;
  }
  if (tab == DesktopTab.queue) view = null;
  return NavScreen(NavTarget(tab: tab, view: view, date: date, spots: chosen));
}

bool _sameDay(DateTime a, DateTime b) =>
    a.year == b.year && a.month == b.month && a.day == b.day;

bool _isScreenWord(String w) =>
    _synonyms.values.any((list) => list.any((s) => s.split(' ').contains(w)));

// ── For the fast lane (fast_intent_gate.dart) ──────────────────────────

final _needsVerbStems = {
  for (final n in VoiceLexicon.needsVerbNouns) _words(n).join(' '),
};

/// Every way to say a place this login can reach, for the fast lane's
/// confidence gate. Screens are reachable from anywhere; spots and forms
/// belong to their screen.
List<GatePhrase> fastGatePhrases(List<({int tab, String label})> visible) {
  final allowed = {for (final v in visible) v.tab};
  bool needsVerb(String p) => _needsVerbStems.contains(_words(p).join(' '));
  final out = <GatePhrase>[];
  void screen(int tab, Iterable<String> phrases, {bool verbOnly = false}) {
    for (final p in phrases) {
      out.add(
        GatePhrase(
          p,
          'tab:$tab',
          tab: tab,
          screen: true,
          needsVerb: verbOnly || needsVerb(p),
        ),
      );
    }
  }

  for (final v in visible) {
    screen(v.tab, [v.label.toLowerCase(), ...?_synonyms[v.tab]]);
    screen(v.tab, _verbOnly[v.tab] ?? const [], verbOnly: true);
  }
  if (allowed.contains(DesktopTab.appointments)) {
    screen(DesktopTab.queue, _synonyms[DesktopTab.queue]!);
    screen(DesktopTab.queue, _verbOnly[DesktopTab.queue]!, verbOnly: true);
  }
  for (final s in visibleSpots(visible)) {
    for (final p in [s.label.toLowerCase(), ...s.phrases]) {
      out.add(
        GatePhrase(
          p,
          'spot:${s.id}',
          tab: s.tab,
          form: isActionSpot(s.id),
          needsVerb: needsVerb(p),
        ),
      );
    }
  }
  return out;
}

/// The id [fastGatePhrases] gives a resolved place, so the gate and the
/// navigation parser can be checked against each other. Null for results
/// that are not one place (a date's view, several spots).
String? navTargetId(NavTarget t) {
  final action = t.spots.where(isActionSpot).firstOrNull;
  if (action != null) return 'spot:$action';
  final spots = [
    for (final s in t.spots)
      if (!s.startsWith('revenue.period.')) s,
  ];
  if (spots.length == 1) return 'spot:${spots.first}';
  if (spots.isEmpty && t.tab != null) return 'tab:${t.tab}';
  return null;
}
