import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import 'package:doctor_management_app/features/dental/records/dental_records_repo.dart';
import 'package:doctor_management_app/features/homeopathy/data/homeopathy_questions.dart';
import 'package:doctor_management_app/features/homeopathy/data/models/homeopathy_case_sheet.dart';
import 'package:doctor_management_app/features/homeopathy/data/providers/homeopathy_providers.dart';
import 'package:doctor_management_app/features/patients/data/models/patient.dart';
import 'package:doctor_management_app/features/patients/presentation/widgets/details/details_common.dart'
    show KnownAllergies;
import 'package:doctor_management_app/features/therapy/presentation/widgets/physio_form.dart';
import 'package:doctor_management_app/features/therapy/presentation/widgets/place_picker.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

/// One talk with a homeopathy patient, two short questions a page. The
/// answers go into the case sheet.
class HomeopathyTalkForm extends ConsumerStatefulWidget {
  const HomeopathyTalkForm({
    super.key,
    required this.patient,
    required this.talk,
    required this.sheet,
    required this.onSaved,
  });

  final Patient patient;
  final HomeoTalk talk;

  /// What is on the case sheet already; null when there is none.
  final HomeopathyCaseSheet? sheet;

  /// The sheet as saved, ahead of the stream that follows.
  final ValueChanged<HomeopathyCaseSheet> onSaved;

  @override
  ConsumerState<HomeopathyTalkForm> createState() => _HomeopathyTalkFormState();
}

class _HomeopathyTalkFormState extends ConsumerState<HomeopathyTalkForm> {
  late final _empty = HomeopathyCaseSheet.empty(
    id: '',
    patientId: widget.patient.id,
    doctorId: widget.patient.doctorId,
  );
  late final HomeopathyCaseSheet _from = widget.sheet ?? _empty;

  /// The answers as they stand, and as they were saved last. Only what
  /// differs is written.
  late final _said = {for (final q in HomeoQuestion.values) q: q.read(_from)};
  late final _savedSaid = {..._said};
  late final _words = {
    for (final w in HomeoWords.values)
      w: TextEditingController(
        text: w == HomeoWords.allergies && _none ? '' : w.read(_from),
      ),
  };
  late final _savedWords = {for (final w in HomeoWords.values) w: _text(w)};

  /// Words of the doctor's own among the choices: they stay to be seen, and
  /// can be tapped off and on again.
  late final _own = {
    for (final q in HomeoQuestion.values)
      q: {
        for (final s in _said[q]!)
          if (!q.options.containsKey(s)) s: s,
      },
  };
  late bool _none =
      KnownAllergies.parse(HomeoWords.allergies.read(_from))?.none ?? false;
  bool _saving = false;

  String _text(HomeoWords w) {
    final t = _words[w]!.text.trim();
    return w == HomeoWords.allergies && t.isEmpty && _none ? 'None' : t;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Taken before anything is tapped or typed.
    _savedSaid;
    _savedWords;
    _own;
    PhysioTalkScope.maybeOf(context)?.keep = _write;
  }

  @override
  void dispose() {
    for (final t in _words.values) {
      t.dispose();
    }
    super.dispose();
  }

  /// One save at a time: each starts from the sheet the last one left.
  Future<void> _last = Future.value();

  Future<void> _write() {
    // Read now: a moment later this page may be gone.
    final said = {
      for (final e in _said.entries)
        if (!listEquals(e.value, _savedSaid[e.key])) e.key: e.value,
    };
    final words = {
      for (final w in HomeoWords.values)
        if (_text(w) != _savedWords[w]) w: _text(w),
    };
    if (said.isEmpty && words.isEmpty) return _last;
    final repo = ref.read(homeopathyRepositoryProvider);
    final id = widget.patient.id, saved = widget.onSaved;

    Future<void> save() async {
      // The sheet as it is now: a recording or another device may have added
      // to it since this page opened.
      var s = await repo.getCaseSheetForPatient(id) ?? _from;
      for (final e in said.entries) {
        s = e.key.write(s, e.value);
      }
      for (final e in words.entries) {
        s = e.key.write(s, e.value);
      }
      if (s.id.isEmpty) s = s.copyWith(id: const Uuid().v4());
      // It is on the phone at once; without a signal the cloud never answers,
      // and the doctor must not wait for it.
      await repo
          .saveCaseSheet(s)
          .timeout(
            const Duration(seconds: 3),
            onTimeout: kIsWeb ? null : () {},
          );
      _savedSaid.addAll(said);
      _savedWords.addAll(words);
      saved(s.copyWith(updatedAt: DateTime.now()));
    }

    final run = _last.then((_) => save());
    _last = run.catchError((_) {});
    return run;
  }

  Future<void> _save() async {
    setState(() => _saving = true);
    try {
      await _write();
      if (mounted) physioFormDone(context);
    } catch (_) {
      if (!mounted) return;
      setState(() => _saving = false);
      recToast(context, 'Could not save. Try again.');
    }
  }

  Widget _ask(HomeoQuestion q) => ChipQuestion<String>(
    label: q.label,
    options: {...q.options, ..._own[q]!},
    selected: _said[q]!.toSet(),
    onTap: (id) => setState(() => _said[q] = q.tap(_said[q]!, id)),
  );

  Widget _inWords(
    HomeoWords w,
    String label, {
    required String hint,
    bool optional = false,
  }) => CruTextField(
    label: label,
    labelStyle: CruType.headline.tint(context.cru.label),
    controller: _words[w]!,
    optional: optional,
    hint: hint,
    textCapitalization: TextCapitalization.sentences,
    onChanged: (_) => setState(() {
      if (w == HomeoWords.allergies && _words[w]!.text.trim().isNotEmpty) {
        _none = false;
      }
    }),
  );

  PhysioStep _page(String title, List<Widget> asks) => PhysioStep(
    title: title,
    children: [
      for (final (i, a) in asks.indexed) ...[
        if (i > 0) const SizedBox(height: CruSpace.s32),
        a,
      ],
    ],
  );

  List<PhysioStep> get _story => [
    _page('What brings them in?', [
      _inWords(
        HomeoWords.problem,
        'In their words',
        hint: 'Headache most mornings',
      ),
      _inWords(
        HomeoWords.place,
        'Where is it?',
        hint: 'Left side of the head',
        optional: true,
      ),
    ]),
    _page('How it began', [
      _ask(HomeoQuestion.onset),
      _ask(HomeoQuestion.since),
    ]),
    _page('What set it off', [_ask(HomeoQuestion.cause)]),
    _page('What it is like', [
      _ask(HomeoQuestion.feels),
      _ask(HomeoQuestion.time),
    ]),
    _page('What changes it', [
      _ask(HomeoQuestion.worse),
      _ask(HomeoQuestion.better),
    ]),
  ];

  /// Periods are asked of a woman, and of a girl old enough to have them.
  bool get _periods =>
      widget.patient.gender.trim().toLowerCase() == 'female' &&
      (widget.patient.age ?? 0) >= 9;

  List<PhysioStep> get _nature => [
    _page('Heat and cold', [
      _ask(HomeoQuestion.thermal),
      _ask(HomeoQuestion.sweat),
    ]),
    _page('Thirst and appetite', [
      _ask(HomeoQuestion.thirst),
      _ask(HomeoQuestion.appetite),
    ]),
    _page('Food', [
      _ask(HomeoQuestion.cravings),
      _ask(HomeoQuestion.aversions),
    ]),
    _page('Sleep and dreams', [
      _ask(HomeoQuestion.sleep),
      _ask(HomeoQuestion.dreams),
    ]),
    if (_periods)
      _page('Periods', [_ask(HomeoQuestion.cycle), _ask(HomeoQuestion.flow)]),
    _page('Their nature', [
      _ask(HomeoQuestion.nature),
      _ask(HomeoQuestion.comfort),
    ]),
    _page('Fears and company', [
      _ask(HomeoQuestion.fears),
      _ask(HomeoQuestion.company),
    ]),
  ];

  List<PhysioStep> get _past => [
    _page('Allergies and medicines', [
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _inWords(
            HomeoWords.allergies,
            'Any allergies?',
            hint: 'Penicillin, dust, peanuts',
          ),
          const SizedBox(height: CruSpace.s12),
          PhysioChip(
            label: 'No allergies',
            selected: _none,
            onTap: () => setState(() {
              _none = !_none;
              if (_none) _words[HomeoWords.allergies]!.clear();
            }),
          ),
        ],
      ),
      _inWords(
        HomeoWords.medicines,
        'Medicines they take',
        hint: 'Blood pressure tablet, steroid cream',
        optional: true,
      ),
    ]),
    _page('Past illnesses', [
      _ask(HomeoQuestion.illnesses),
      _inWords(
        HomeoWords.surgeries,
        'Operations or injuries',
        hint: 'Appendix removed in 2019',
        optional: true,
      ),
    ]),
    _page('In the family', [_ask(HomeoQuestion.family)]),
  ];

  @override
  Widget build(BuildContext context) => PhysioSteps(
    saving: _saving,
    saveEarly: true,
    onSave: _save,
    steps: switch (widget.talk) {
      HomeoTalk.story => _story,
      HomeoTalk.nature => _nature,
      HomeoTalk.past => _past,
    },
  );
}
