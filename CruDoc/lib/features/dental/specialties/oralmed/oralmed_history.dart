import 'package:flutter/material.dart' hide showDialog;
import 'package:flutter/services.dart';
import 'package:doctor_management_app/core/utils/app_notice.dart';
import 'package:doctor_management_app/features/dental/specialties/oralmed/note_format.dart';
import 'package:doctor_management_app/features/patients/domain/patients_builder.dart';
import 'package:doctor_management_app/core/layout/device_layout.dart';
import 'package:doctor_management_app/core/ui/pop_from_below.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:doctor_management_app/features/dental/presentation/desktop/dental_ui.dart';
import 'package:doctor_management_app/features/dental/records/dental_records_repo.dart';
import 'package:doctor_management_app/features/mobile/mobile_backdrop.dart';
import 'package:doctor_management_app/features/mobile/mobile_kit.dart';
import 'package:doctor_management_app/features/patients/data/models/patient.dart';
import 'package:doctor_management_app/features/patients/presentation/widgets/details/details_top_bar.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

/// Systemic conditions asked about in the oral medicine history.
const omConditions = [
  'Diabetes',
  'Hypertension',
  'Thyroid',
  'Asthma',
  'Epilepsy',
  'Bleeding disorder',
  'Hepatitis',
  'HIV',
  'Pregnancy',
  'Cancer / radiotherapy',
  'Other',
];

const _tobacco = {
  'none': 'None',
  'smoked': 'Smoked',
  'chewed': 'Chewed',
  'both': 'Smoked and chewed',
};

const _alcohol = {
  'none': 'None',
  'occasional': 'Occasional',
  'regular': 'Regular',
};

List<Map<String, String>> _rows(Object? raw, List<String> keys) => [
  if (raw is List)
    for (final r in raw)
      if (r is Map) {for (final k in keys) k: '${r[k] ?? ''}'.trim()},
];

/// The patient's oral medicine history (newest record), or null.
DentalRecord? omHistoryOf(List<DentalRecord> records) =>
    records.isEmpty ? null : records.first;

/// "Penicillin (rash), Latex"; "None" when the dentist recorded no known
/// allergies; null when allergies weren't recorded.
String? omAllergyText(DentalRecord? r) {
  if (r == null) return null;
  final list = _rows(r.data['allergies'], const ['to', 'reaction'])
      .where((a) => a['to']!.isNotEmpty)
      .map(
        (a) =>
            a['reaction']!.isEmpty ? a['to']! : '${a['to']} (${a['reaction']})',
      )
      .toList();
  if (list.isNotEmpty) return list.join(', ');
  return r.data['nka'] == true ? 'None' : null;
}

/// Tobacco or areca nut use: screen for potentially malignant disorders.
bool omHighRisk(DentalRecord? r) {
  final habits = r?.data['habits'];
  if (habits is! Map) return false;
  final t = '${habits['tobacco'] ?? 'none'}';
  return t != 'none' || habits['arecaNut'] == true;
}

/// "Diabetes, Hypertension · 2 medicines"; "Not recorded yet" when empty.
String omCardLine(DentalRecord? r) {
  if (r == null) return 'Not recorded yet';
  final conditions = r.data['systemic'] is List
      ? (r.data['systemic'] as List).map((e) => '$e').toList()
      : const <String>[];
  final meds = _rows(r.data['medications'], const [
    'name',
  ]).where((m) => m['name']!.isNotEmpty).length;
  final highRisk = omHighRisk(r);
  final notesText = '${r.data['notesText'] ?? ''}'.trim();
  if (conditions.isEmpty && meds == 0 && !highRisk && notesText.isNotEmpty) {
    final lines = notesText
        .split('\n')
        .map((l) => l.trim())
        .where((l) => l.isNotEmpty)
        .toList();
    if (lines.isNotEmpty) {
      return lines.first.replaceFirst(RegExp(r':$'), '');
    }
  }
  final parts = [
    if (conditions.isNotEmpty)
      conditions.join(', ')
    else
      'No systemic conditions',
    if (meds > 0) '$meds medicine${meds == 1 ? '' : 's'}',
    if (highRisk) 'high-risk habits',
  ];
  return parts.join(' · ');
}

/// Records or updates the patient's oral medicine history.
/// On phone, opens the clean notes page; on PC/tablet, opens the full form.
Future<void> showOmHistoryDialog(
  BuildContext context,
  Patient patient, {
  DentalRecord? existing,
}) {
  if (!usesDesktopLayout(context)) {
    return Navigator.of(context, rootNavigator: true).push<void>(
      MaterialPageRoute(
        builder: (_) => Theme(
          data: Theme.of(context),
          child: _PhoneDentalHistoryPage(patient: patient, existing: existing),
        ),
      ),
    );
  }
  return showDialog<void>(
    context: context,
    builder: (_) => _OmHistoryDialog(patient: patient, existing: existing),
  );
}

/// Focused allergies editor for phone profile (preserves all other fields in
/// [RecKind.omHistory]).
Future<void> showDentalAllergiesSheet(
  BuildContext context,
  Patient patient, {
  DentalRecord? existing,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Colors.transparent,
    builder: (_) => _DentalAllergiesSheet(patient: patient, existing: existing),
  );
}

class _Line {
  _Line(List<String> values)
    : fields = [for (final v in values) TextEditingController(text: v)];

  final List<TextEditingController> fields;

  void dispose() {
    for (final f in fields) {
      f.dispose();
    }
  }
}

class _OmHistoryDialog extends ConsumerStatefulWidget {
  const _OmHistoryDialog({required this.patient, this.existing});

  final Patient patient;
  final DentalRecord? existing;

  @override
  ConsumerState<_OmHistoryDialog> createState() => _OmHistoryDialogState();
}

class _OmHistoryDialogState extends ConsumerState<_OmHistoryDialog> {
  final Set<String> _conditions = {};
  final _conditionNotes = TextEditingController();
  final List<_Line> _meds = [];
  final List<_Line> _allergies = [];
  bool _nka = false;
  String _tobaccoUse = 'none';
  final _packYears = TextEditingController();
  bool _areca = false;
  String _alcoholUse = 'none';
  final _complaint = TextEditingController();
  final _duration = TextEditingController();
  bool _dirty = false;
  bool _saving = false;
  String? _notice;

  @override
  void initState() {
    super.initState();
    final d = widget.existing?.data ?? const <String, dynamic>{};
    if (d['systemic'] is List) {
      _conditions.addAll((d['systemic'] as List).map((e) => '$e'));
    }
    _conditionNotes.text = '${d['systemicNotes'] ?? ''}';
    for (final m in _rows(d['medications'], const [
      'name',
      'dose',
      'frequency',
    ])) {
      _meds.add(_Line([m['name']!, m['dose']!, m['frequency']!]));
    }
    for (final a in _rows(d['allergies'], const ['to', 'reaction'])) {
      _allergies.add(_Line([a['to']!, a['reaction']!]));
    }
    _nka = d['nka'] == true;
    final h = d['habits'];
    if (h is Map) {
      _tobaccoUse = _tobacco.containsKey(h['tobacco'])
          ? '${h['tobacco']}'
          : 'none';
      final py = h['packYears'];
      _packYears.text = py is num && py > 0 ? '$py' : '';
      _areca = h['arecaNut'] == true;
      _alcoholUse = _alcohol.containsKey(h['alcohol'])
          ? '${h['alcohol']}'
          : 'none';
    }
    _complaint.text = '${d['complaint'] ?? ''}';
    _duration.text = '${d['duration'] ?? ''}';
  }

  @override
  void dispose() {
    _conditionNotes.dispose();
    _packYears.dispose();
    _complaint.dispose();
    _duration.dispose();
    for (final l in [..._meds, ..._allergies]) {
      l.dispose();
    }
    super.dispose();
  }

  void _edited() {
    if (!_dirty) setState(() => _dirty = true);
  }

  Map<String, dynamic> _data() {
    List<Map<String, String>> rows(List<_Line> lines, List<String> keys) => [
      for (final l in lines)
        if (l.fields.first.text.trim().isNotEmpty)
          {
            for (var i = 0; i < keys.length; i++)
              keys[i]: l.fields[i].text.trim(),
          },
    ];
    final allergies = rows(_allergies, const ['to', 'reaction']);
    return {
      'systemic': [
        for (final c in omConditions)
          if (_conditions.contains(c)) c,
      ],
      'systemicNotes': _conditionNotes.text.trim(),
      'medications': rows(_meds, const ['name', 'dose', 'frequency']),
      'allergies': allergies,
      'nka': allergies.isEmpty && _nka,
      'habits': {
        'tobacco': _tobaccoUse,
        'packYears': _tobaccoUse == 'smoked' || _tobaccoUse == 'both'
            ? num.tryParse(_packYears.text.trim()) ?? 0
            : 0,
        'arecaNut': _areca,
        'alcohol': _alcoholUse,
      },
      'complaint': _complaint.text.trim(),
      'duration': _duration.text.trim(),
    };
  }

  Future<void> _save() async {
    setState(() {
      _saving = true;
      _notice = null;
    });
    try {
      final e = widget.existing;
      // The phone notes page keeps its text here; the full form must not drop it.
      final data = {
        ..._data(),
        if (e?.data['notesText'] != null) 'notesText': e!.data['notesText'],
        if (e?.data['notesRuns'] != null) 'notesRuns': e!.data['notesRuns'],
      };
      final draft = DentalRecord.create(
        widget.patient.id,
        RecKind.omHistory,
        data,
      );
      final versions = [
        if (e?.data['versions'] is List) ...(e!.data['versions'] as List),
        {
          'at': DateTime.now().millisecondsSinceEpoch,
          'summary': omCardLine(draft),
        },
      ];
      final r = e == null
          ? DentalRecord.create(widget.patient.id, RecKind.omHistory, {
              ...data,
              'versions': versions,
            })
          : e.copyWith(
              data: {...data, 'versions': versions},
              recordedAt: DateTime.now(),
            );
      await saveDentalRecord(ref, r);
      if (mounted) Navigator.of(context).pop();
    } catch (_) {
      setState(() {
        _saving = false;
        _notice = "Couldn't save the history. Try again.";
      });
    }
  }

  Widget _lines({
    required List<_Line> lines,
    required List<String> labels,
    required List<String> hints,
    required List<int> flex,
    required String addLabel,
    required List<String> blank,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final l in lines)
          Padding(
            padding: const EdgeInsets.only(bottom: CruSpace.s8),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Expanded(
                  child: CruFieldRow(
                    flex: flex,
                    children: [
                      for (var i = 0; i < labels.length; i++)
                        CruTextField(
                          label: labels[i],
                          controller: l.fields[i],
                          hint: hints[i],
                          textCapitalization: TextCapitalization.sentences,
                          onChanged: (_) => _edited(),
                        ),
                    ],
                  ),
                ),
                const SizedBox(width: CruSpace.s6),
                CruIconButton(
                  icon: CruIcons.close,
                  size: CruSize.control,
                  iconSize: 16,
                  semanticLabel: 'Remove',
                  tooltip: 'Remove',
                  onPressed: () => setState(() {
                    lines.remove(l);
                    l.dispose();
                    _dirty = true;
                  }),
                ),
              ],
            ),
          ),
        Align(
          alignment: Alignment.centerLeft,
          child: CruCapsuleButton(
            label: addLabel,
            icon: CruIcons.plus,
            onPressed: () => setState(() {
              lines.add(_Line(blank));
              _dirty = true;
            }),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    final smoker = _tobaccoUse == 'smoked' || _tobaccoUse == 'both';
    final highRisk = _tobaccoUse != 'none' || _areca;
    final updated = widget.existing?.updatedAt;
    return CruFormDialog(
      title: 'Oral medicine history',
      subtitle: widget.patient.fullName,
      leading: const CruIconTile(
        icon: RecIcons.consent,
        tone: CruTileTone.accent,
      ),
      submitLabel: 'Save history',
      onSubmit: _save,
      busy: _saving,
      dirty: _dirty,
      notice: _notice,
      footerHint: updated == null
          ? null
          : 'Last updated ${DentalFormat.date(updated)}',
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          CruFormSection(
            first: true,
            title: 'Systemic conditions',
            children: [
              DentalChipWrap<String>(
                options: omConditions,
                label: (s) => s,
                isSelected: _conditions.contains,
                onTap: (s) {
                  setState(
                    () => _conditions.contains(s)
                        ? _conditions.remove(s)
                        : _conditions.add(s),
                  );
                  _edited();
                },
              ),
              CruTextField(
                label: 'Notes',
                optional: true,
                controller: _conditionNotes,
                maxLines: 2,
                hint: 'Type 2 diabetes since 2019, HbA1c 7.1',
                textCapitalization: TextCapitalization.sentences,
                onChanged: (_) => _edited(),
              ),
            ],
          ),
          CruFormSection(
            title: 'Medicines',
            children: [
              _lines(
                lines: _meds,
                labels: const ['Medicine', 'Dose', 'How often'],
                hints: const ['Metformin', '500 mg', 'Twice a day'],
                flex: const [3, 2, 2],
                addLabel: 'Add medicine',
                blank: const ['', '', ''],
              ),
              Container(
                padding: const EdgeInsets.all(CruSpace.s12),
                decoration: ShapeDecoration(
                  color: c.inset,
                  shape: cruShape(CruRadius.control),
                ),
                child: Text(
                  'Checking medicines against each other needs a drug '
                  'database: not connected yet.',
                  style: CruType.subhead.tint(c.label2),
                ),
              ),
            ],
          ),
          CruFormSection(
            title: 'Allergies',
            children: [
              if (_allergies.isEmpty)
                Align(
                  alignment: Alignment.centerLeft,
                  child: DentalChoiceChip(
                    label: 'No known allergies',
                    selected: _nka,
                    onTap: () {
                      setState(() => _nka = !_nka);
                      _edited();
                    },
                  ),
                ),
              _lines(
                lines: _allergies,
                labels: const ['Allergic to', 'Reaction'],
                hints: const ['Penicillin', 'Rash'],
                flex: const [3, 2],
                addLabel: 'Add allergy',
                blank: const ['', ''],
              ),
            ],
          ),
          CruFormSection(
            title: 'Habits',
            children: [
              CruFieldFrame(
                label: 'Tobacco',
                child: DentalChipWrap<String>(
                  options: _tobacco.keys.toList(),
                  label: (k) => _tobacco[k]!,
                  isSelected: (k) => k == _tobaccoUse,
                  onTap: (k) {
                    setState(() => _tobaccoUse = k);
                    _edited();
                  },
                ),
              ),
              if (smoker)
                CruFieldRow(
                  children: [
                    CruTextField(
                      label: 'Pack-years',
                      optional: true,
                      controller: _packYears,
                      hint: '10',
                      tabular: true,
                      keyboardType: TextInputType.number,
                      onChanged: (_) => _edited(),
                    ),
                    const SizedBox.shrink(),
                  ],
                ),
              CruFieldFrame(
                label: 'Areca nut (supari, gutka)',
                child: DentalChipWrap<bool>(
                  options: const [false, true],
                  label: (v) => v ? 'Yes' : 'No',
                  isSelected: (v) => v == _areca,
                  onTap: (v) {
                    setState(() => _areca = v);
                    _edited();
                  },
                ),
              ),
              CruFieldFrame(
                label: 'Alcohol',
                child: DentalChipWrap<String>(
                  options: _alcohol.keys.toList(),
                  label: (k) => _alcohol[k]!,
                  isSelected: (k) => k == _alcoholUse,
                  onTap: (k) {
                    setState(() => _alcoholUse = k);
                    _edited();
                  },
                ),
              ),
              if (highRisk)
                Text(
                  'High-risk habits: screen for oral potentially malignant '
                  'disorders.',
                  style: CruType.subhead.w500.tint(c.amberText),
                ),
            ],
          ),
          CruFormSection(
            title: 'Chief complaint',
            children: [
              CruTextField(
                label: 'Complaint',
                optional: true,
                controller: _complaint,
                maxLines: 2,
                hint: 'Burning sensation on the tongue',
                textCapitalization: TextCapitalization.sentences,
                onChanged: (_) => _edited(),
              ),
              CruFieldRow(
                children: [
                  CruTextField(
                    label: 'For how long',
                    optional: true,
                    controller: _duration,
                    hint: '3 months',
                    onChanged: (_) => _edited(),
                  ),
                  const SizedBox.shrink(),
                ],
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Phone Dental history notes page: one clean free-text area with template
/// chips that insert sub-headings at the cursor, plus "All" for the full
/// outline. Converts legacy form fields into text under matching headings
/// and preserves all existing structured values on save.
class _PhoneDentalHistoryPage extends ConsumerStatefulWidget {
  const _PhoneDentalHistoryPage({required this.patient, this.existing});

  final Patient patient;
  final DentalRecord? existing;

  @override
  ConsumerState<_PhoneDentalHistoryPage> createState() =>
      _PhoneDentalHistoryPageState();
}

class _PhoneDentalHistoryPageState
    extends ConsumerState<_PhoneDentalHistoryPage>
    with WidgetsBindingObserver {
  static const _copyIcon = CruIconData(
    'M15 5.5A1.5 1.5 0 0 0 13.5 4h-8A1.5 1.5 0 0 0 4 5.5v8A1.5 1.5 0 0 0 5.5 15',
    rects: [(9, 9, 11, 11, 2)],
  );

  static const _headings = [
    'Chief complaint',
    'Past dental treatment',
    'Habits',
    'Oral hygiene',
    'Previous problems',
    'Family history',
  ];

  late final NoteController _ctrl;
  late DentalRecord? _record = widget.existing;

  /// Text and styles as last saved, to skip saving an unchanged note.
  late String _saved;
  final FocusNode _focus = FocusNode();
  bool _saving = false;
  String? _notice;

  @override
  void initState() {
    super.initState();
    _ctrl = NoteController(
      text: _initialText(widget.existing),
      runs: widget.existing?.data['notesRuns'],
    );
    _saved = _snapshot();
    WidgetsBinding.instance.addObserver(this);
  }

  String _snapshot() => '${_ctrl.text.trimRight()}\n${_ctrl.runs()}';

  // With no Done button, leaving the app saves too.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused) _save(leave: false);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _ctrl.dispose();
    _focus.dispose();
    super.dispose();
  }

  static String _initialText(DentalRecord? existing) {
    final d = existing?.data;
    if (d == null) return '';
    // Untrimmed at the front: the style runs count from the first letter.
    final saved = '${d['notesText'] ?? ''}'.trimRight();
    if (saved.isNotEmpty) return saved;

    final sections = <String>[];

    final complaint = '${d['complaint'] ?? ''}'.trim();
    final duration = '${d['duration'] ?? ''}'.trim();
    if (complaint.isNotEmpty || duration.isNotEmpty) {
      final line = duration.isEmpty
          ? complaint
          : (complaint.isEmpty ? duration : '$complaint ($duration)');
      sections.add('Chief complaint:\n$line');
    }

    final habitLines = <String>[];
    final h = d['habits'];
    if (h is Map) {
      final t = '${h['tobacco'] ?? 'none'}';
      final py = h['packYears'];
      if (t != 'none' && _tobacco.containsKey(t)) {
        final pyStr = py is num && py > 0 ? ' ($py pack-years)' : '';
        habitLines.add('Tobacco: ${_tobacco[t]}$pyStr');
      }
      if (h['arecaNut'] == true) {
        habitLines.add('Areca nut: Yes');
      }
      final alc = '${h['alcohol'] ?? 'none'}';
      if (alc != 'none' && _alcohol.containsKey(alc)) {
        habitLines.add('Alcohol: ${_alcohol[alc]}');
      }
    }
    if (habitLines.isNotEmpty) {
      sections.add('Habits:\n${habitLines.join('\n')}');
    }

    final prevLines = <String>[];
    if (d['systemic'] is List && (d['systemic'] as List).isNotEmpty) {
      prevLines.add(
        'Conditions: ${(d['systemic'] as List).map((e) => '$e').join(', ')}',
      );
    }
    final sysNotes = '${d['systemicNotes'] ?? ''}'.trim();
    if (sysNotes.isNotEmpty) {
      prevLines.add(sysNotes);
    }
    final allergyText = omAllergyText(existing);
    if (allergyText != null && allergyText.isNotEmpty) {
      prevLines.add(
        allergyText == 'None'
            ? 'Allergies: None known'
            : 'Allergies: $allergyText',
      );
    }
    final meds = _rows(d['medications'], const [
      'name',
      'dose',
      'frequency',
    ]).where((m) => m['name']!.isNotEmpty).toList();
    if (meds.isNotEmpty) {
      final list = meds
          .map(
            (m) => [
              m['name']!,
              if (m['dose']!.isNotEmpty) m['dose']!,
              if (m['frequency']!.isNotEmpty) m['frequency']!,
            ].join(' '),
          )
          .join(', ');
      prevLines.add('Medicines: $list');
    }
    if (prevLines.isNotEmpty) {
      sections.add('Previous problems:\n${prevLines.join('\n')}');
    }

    return sections.join('\n\n');
  }

  void _insertHeading(String heading) {
    final text = _ctrl.text;
    final sel = _ctrl.selection;
    final start = sel.isValid ? sel.start : text.length;
    final end = sel.isValid ? sel.end : text.length;
    final before = text.substring(0, start);
    final after = text.substring(end);
    final lead = before.isEmpty || before.endsWith('\n\n')
        ? ''
        : (before.endsWith('\n') ? '\n' : '\n\n');
    final insert = '$lead$heading:\n';
    final next = '$before$insert$after';
    final cursor = before.length + insert.length;
    _ctrl.value = TextEditingValue(
      text: next,
      selection: TextSelection.collapsed(offset: cursor),
    );
    _focus.requestFocus();
  }

  void _insertAll() {
    final text = _ctrl.text;
    final sel = _ctrl.selection;
    final start = sel.isValid ? sel.start : text.length;
    final end = sel.isValid ? sel.end : text.length;
    final before = text.substring(0, start);
    final after = text.substring(end);
    final lead = before.isEmpty || before.endsWith('\n\n')
        ? ''
        : (before.endsWith('\n') ? '\n' : '\n\n');
    final lower = text.toLowerCase();
    final missing = [
      for (final h in _headings)
        if (!lower.contains('${h.toLowerCase()}:')) '$h:\n',
    ];
    final blocks = missing.isEmpty
        ? [for (final h in _headings) '$h:\n']
        : missing;
    final outline = blocks.join('\n');
    final insert = '$lead$outline';
    final firstColon = before.length + lead.length + blocks.first.length;
    _ctrl.value = TextEditingValue(
      text: '$before$insert$after',
      selection: TextSelection.collapsed(offset: firstColon),
    );
    _focus.requestFocus();
  }

  Future<void> _save({bool leave = true}) async {
    if (_saving) return;
    if (_snapshot() == _saved) {
      if (leave) Navigator.of(context).pop();
      return;
    }
    setState(() {
      _saving = true;
      _notice = null;
    });
    try {
      final e = _record;
      final text = _ctrl.text.trimRight();
      final snapshot = _snapshot();
      final data = Map<String, dynamic>.from(e?.data ?? const {});
      data['notesText'] = text;
      data['notesRuns'] = _ctrl.runs(text.length);
      final draft = DentalRecord.create(
        widget.patient.id,
        RecKind.omHistory,
        data,
      );
      data['versions'] = [
        if (e?.data['versions'] is List) ...(e!.data['versions'] as List),
        {
          'at': DateTime.now().millisecondsSinceEpoch,
          'summary': omCardLine(draft),
        },
      ];
      final r = e == null
          ? DentalRecord.create(widget.patient.id, RecKind.omHistory, data)
          : e.copyWith(data: data, recordedAt: DateTime.now());
      await saveDentalRecord(ref, r);
      _record = r;
      _saved = snapshot;
      if (!mounted) return;
      if (leave) {
        Navigator.of(context).pop();
      } else {
        setState(() => _saving = false);
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _saving = false;
          _notice = "Couldn't save the note. Try again.";
        });
      }
    }
  }

  Future<void> _copy() async {
    await Clipboard.setData(ClipboardData(text: _ctrl.text));
    if (!mounted) return;
    ScaffoldMessenger.maybeOf(
      context,
    )?.showIsland(const SnackBar(content: Text('Note copied')));
  }

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _save();
      },
      child: Scaffold(
        backgroundColor: c.canvas,
        body: Stack(
          children: [
            const Positioned.fill(child: MobileBackdrop()),
            SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(
                  CruSpace.s16,
                  CruSpace.s8,
                  CruSpace.s16,
                  CruSpace.s16,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Align(
                      alignment: Alignment.centerLeft,
                      child: DetailsBackLink(
                        label: 'Back',
                        onBack: () => Navigator.of(context).maybePop(),
                      ),
                    ),
                    Row(
                      children: [
                        Expanded(
                          child: Semantics(
                            header: true,
                            child: Text(
                              'Patient note',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: MobileType.largeTitle.tint(c.label),
                            ),
                          ),
                        ),
                        _NoteMenu(
                          label: 'Headings',
                          icon: CruIcons.queue,
                          items: () => [
                            (label: 'All', on: false, onTap: _insertAll),
                            for (final h in _headings)
                              (
                                label: h,
                                on: false,
                                onTap: () => _insertHeading(h),
                              ),
                          ],
                        ),
                        const SizedBox(width: CruSpace.s8),
                        _NoteMenu(
                          label: 'Format',
                          text: 'Aa',
                          items: () => [
                            for (final (label, flag) in const [
                              ('Bold', NoteController.bold),
                              ('Italic', NoteController.italic),
                              ('Underline', NoteController.underline),
                            ])
                              (
                                label: label,
                                on: _ctrl.has(flag),
                                onTap: () => _ctrl.toggle(flag),
                              ),
                          ],
                        ),
                      ],
                    ),
                    const SizedBox(height: CruSpace.s12),
                    if (_notice != null) ...[
                      Text(
                        _notice!,
                        style: CruType.caption.w500.tint(c.amberText),
                      ),
                      const SizedBox(height: CruSpace.s8),
                    ],
                    Expanded(
                      child: CruCard(
                        padding: const EdgeInsets.all(CruSpace.s16),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    widget.patient.fullName,
                                    style: MobileType.title2.w700.tint(c.label),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                                CruIconButton(
                                  icon: _copyIcon,
                                  semanticLabel: 'Copy note',
                                  tooltip: 'Copy',
                                  onPressed: _copy,
                                ),
                              ],
                            ),
                            const SizedBox(height: CruSpace.s8),
                            Expanded(
                              child: TextField(
                                controller: _ctrl,
                                focusNode: _focus,
                                autofocus: true,
                                maxLines: null,
                                expands: true,
                                textAlignVertical: TextAlignVertical.top,
                                textCapitalization:
                                    TextCapitalization.sentences,
                                style: CruType.body.tint(c.label),
                                cursorColor: c.accent,
                                decoration: InputDecoration.collapsed(
                                  hintText: 'Write a note…',
                                  hintStyle: CruType.body.tint(c.label3),
                                ),
                              ),
                            ),
                            if (_record != null)
                              Text(
                                'Updated ${PatientFormat.weekdayDate(_record!.recordedAt)}',
                                textAlign: TextAlign.right,
                                style: CruType.caption.tabular.tint(c.label3),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// A capsule button with a drop-down list.
class _NoteMenu extends StatelessWidget {
  const _NoteMenu({
    required this.label,
    required this.items,
    this.icon,
    this.text,
  });

  /// Spoken name; the button shows [icon] or [text].
  final String label;
  final CruIconData? icon;
  final String? text;

  /// Read when the menu opens, so ticks match the selection then.
  final List<({String label, bool on, VoidCallback onTap})> Function() items;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    return CruPressable(
      onTap: () async {
        final box = context.findRenderObject()! as RenderBox;
        final at = box.localToGlobal(Offset(0, box.size.height));
        final list = items();
        final chosen = await showMenu<int>(
          context: context,
          requestFocus: false,
          color: c.surface,
          position: RelativeRect.fromLTRB(at.dx, at.dy, at.dx, 0),
          items: [
            for (var i = 0; i < list.length; i++)
              PopupMenuItem(
                value: i,
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        list[i].label,
                        style: CruType.body.tint(c.label),
                      ),
                    ),
                    if (list[i].on)
                      CruIcon(CruIcons.check, size: 16, color: c.accent),
                  ],
                ),
              ),
          ],
        );
        if (chosen != null) list[chosen].onTap();
      },
      scaleOnPress: false,
      semanticLabel: label,
      builder: (context, hovered) => Container(
        width: CruSize.control,
        height: CruSize.control,
        alignment: Alignment.center,
        decoration: ShapeDecoration(
          color: hovered ? c.hoverFill : c.surface,
          shape: cruShape(
            CruRadius.control,
            side: BorderSide(color: c.hairline),
          ),
        ),
        child: icon != null
            ? CruIcon(icon!, size: 18, color: c.label2)
            : Text(text!, style: CruType.body.w600.tint(c.label2)),
      ),
    );
  }
}

class _DentalAllergiesSheet extends ConsumerStatefulWidget {
  const _DentalAllergiesSheet({required this.patient, this.existing});

  final Patient patient;
  final DentalRecord? existing;

  @override
  ConsumerState<_DentalAllergiesSheet> createState() =>
      _DentalAllergiesSheetState();
}

class _DentalAllergiesSheetState extends ConsumerState<_DentalAllergiesSheet> {
  final List<_Line> _allergies = [];
  bool _nka = false;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    final d = widget.existing?.data ?? const <String, dynamic>{};
    for (final a in _rows(d['allergies'], const ['to', 'reaction'])) {
      _allergies.add(_Line([a['to']!, a['reaction']!]));
    }
    _nka = d['nka'] == true;
    if (_allergies.isEmpty && !_nka) {
      _allergies.add(_Line(['', '']));
    }
  }

  @override
  void dispose() {
    for (final l in _allergies) {
      l.dispose();
    }
    super.dispose();
  }

  Future<void> _save() async {
    if (_saving) return;
    setState(() => _saving = true);
    try {
      final list = [
        for (final l in _allergies)
          if (l.fields[0].text.trim().isNotEmpty)
            {
              'to': l.fields[0].text.trim(),
              'reaction': l.fields[1].text.trim(),
            },
      ];
      final e = widget.existing;
      final data = Map<String, dynamic>.from(e?.data ?? const {});
      data['allergies'] = list;
      data['nka'] = list.isEmpty && _nka;
      final r = e == null
          ? DentalRecord.create(widget.patient.id, RecKind.omHistory, data)
          : e.copyWith(data: data, recordedAt: DateTime.now());
      await saveDentalRecord(ref, r);
      if (mounted) Navigator.of(context).pop();
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    return ClipRRect(
      borderRadius: const BorderRadius.vertical(
        top: Radius.circular(CruRadius.card),
      ),
      child: Container(
        color: c.surface,
        child: SafeArea(
          top: false,
          child: Padding(
            padding: EdgeInsets.fromLTRB(
              CruSpace.s20,
              CruSpace.s16,
              CruSpace.s20,
              MediaQuery.viewInsetsOf(context).bottom + CruSpace.s20,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        'Allergies',
                        style: CruType.title2.tint(c.label),
                      ),
                    ),
                    CruIconButton(
                      icon: CruIcons.close,
                      semanticLabel: 'Close',
                      onPressed: () => Navigator.of(context).pop(),
                    ),
                  ],
                ),
                const SizedBox(height: CruSpace.s12),
                Align(
                  alignment: Alignment.centerLeft,
                  child: DentalChoiceChip(
                    label: 'No known allergies',
                    selected: _nka,
                    onTap: () => setState(() {
                      _nka = !_nka;
                      if (_nka) {
                        for (final l in _allergies) {
                          l.dispose();
                        }
                        _allergies.clear();
                      } else if (_allergies.isEmpty) {
                        _allergies.add(_Line(['', '']));
                      }
                    }),
                  ),
                ),
                if (!_nka) ...[
                  const SizedBox(height: CruSpace.s12),
                  for (var i = 0; i < _allergies.length; i++)
                    Padding(
                      padding: const EdgeInsets.only(bottom: CruSpace.s8),
                      child: Row(
                        children: [
                          Expanded(
                            flex: 3,
                            child: CruTextField(
                              label: 'Allergic to',
                              controller: _allergies[i].fields[0],
                              autofocus: i == 0,
                              hint: 'Penicillin',
                            ),
                          ),
                          const SizedBox(width: CruSpace.s8),
                          Expanded(
                            flex: 2,
                            child: CruTextField(
                              label: 'Reaction',
                              controller: _allergies[i].fields[1],
                              hint: 'Rash',
                            ),
                          ),
                        ],
                      ),
                    ),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: CruCapsuleButton(
                      label: 'Add allergy',
                      icon: CruIcons.plus,
                      onPressed: () =>
                          setState(() => _allergies.add(_Line(['', '']))),
                    ),
                  ),
                ],
                const SizedBox(height: CruSpace.s16),
                CruButton(
                  label: _saving ? 'Saving…' : 'Save',
                  large: true,
                  expand: true,
                  onPressed: _saving ? null : _save,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
