import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:doctor_management_app/features/dental/presentation/procedure_health.dart';
import 'package:doctor_management_app/core/clinic/clinic_permission.dart';
import 'package:doctor_management_app/core/clinic/clinic_session.dart';
import 'package:doctor_management_app/core/models/doctor_specialty.dart';
import 'package:doctor_management_app/core/providers/specialty_provider.dart';
import 'package:doctor_management_app/features/appointments/data/model/visits_model.dart';
import 'package:doctor_management_app/features/appointments/data/providers/visit_providers.dart';
import 'package:doctor_management_app/features/appointments/presentation/session_details_sheet.dart';
import 'package:doctor_management_app/features/appointments/presentation/widgets/visit_stage_control.dart';
import 'package:doctor_management_app/features/consult/data/consult_parts.dart';
import 'package:doctor_management_app/features/consult/data/session_plan.dart';
import 'package:doctor_management_app/features/consult/presentation/consult_forms.dart';
import 'package:doctor_management_app/features/dashboard/domain/dashboard_format.dart';
import 'package:doctor_management_app/features/dental/domain/tooth_numbering.dart';
import 'package:doctor_management_app/features/dental/presentation/desktop/dental_ui.dart';
import 'package:doctor_management_app/features/dental/presentation/desktop/untreated_list.dart';
import 'package:doctor_management_app/features/dental/presentation/providers/untreated_providers.dart';
import 'package:doctor_management_app/features/dental/records/dental_records_repo.dart';
import 'package:doctor_management_app/features/dental/specialties/oralmed/oralmed_history.dart';
import 'package:doctor_management_app/features/files/data/file_models.dart';
import 'package:doctor_management_app/features/files/data/files_providers.dart';
import 'package:doctor_management_app/features/files/data/files_repository.dart';
import 'package:doctor_management_app/features/files/presentation/files_actions.dart';
import 'package:doctor_management_app/features/homeopathy/data/homeopathy_questions.dart';
import 'package:doctor_management_app/features/homeopathy/data/models/homeopathy_case_sheet.dart';
import 'package:doctor_management_app/features/homeopathy/data/providers/homeopathy_providers.dart';
import 'package:doctor_management_app/features/homeopathy/presentation/homeopathy_case_taking_sheet.dart';
import 'package:doctor_management_app/features/homeopathy/presentation/widgets/homeopathy_talk_form.dart';
import 'package:doctor_management_app/features/mobile/grow_card.dart';
import 'package:doctor_management_app/features/mobile/mobile_ink.dart';
import 'package:doctor_management_app/features/mobile/mobile_kit.dart';
import 'package:doctor_management_app/features/mobile/mobile_more.dart';
import 'package:doctor_management_app/features/patients/data/models/patient.dart';
import 'package:doctor_management_app/features/patients/data/providers/patients_list_providers.dart';
import 'package:doctor_management_app/features/patients/data/providers/session_files_provider.dart';
import 'package:doctor_management_app/features/patients/domain/patient_completeness.dart';
import 'package:doctor_management_app/features/patients/domain/patients_builder.dart';
import 'package:doctor_management_app/features/patients/presentation/widgets/details/details_common.dart';
import 'package:doctor_management_app/features/queue/data/model/queue_entry_model.dart';
import 'package:doctor_management_app/features/queue/data/provider/queue_providers.dart';
import 'package:doctor_management_app/features/scribe/data/models/consultation_note.dart';
import 'package:doctor_management_app/features/scribe/data/providers/scribe_providers.dart';
import 'package:doctor_management_app/features/scribe/presentation/consultation_scribe_launcher.dart';
import 'package:doctor_management_app/features/scribe/presentation/scribe_recording_sheet.dart';
import 'package:doctor_management_app/features/scribe/presentation/session_note_screen.dart';
import 'package:doctor_management_app/features/therapy/data/first_assessment.dart';
import 'package:doctor_management_app/features/therapy/data/health_check.dart';
import 'package:doctor_management_app/features/therapy/domain/physio_extras_models.dart';
import 'package:doctor_management_app/features/therapy/presentation/body_studio_screen.dart';
import 'package:doctor_management_app/features/therapy/presentation/physio_screen.dart';
import 'package:doctor_management_app/features/therapy/presentation/widgets/first_assessment_card.dart';
import 'package:doctor_management_app/features/therapy/presentation/widgets/health_check_card.dart';
import 'package:doctor_management_app/features/therapy/presentation/widgets/physio_form.dart';
import 'package:doctor_management_app/features/therapy/presentation/widgets/screening_card.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';
import 'package:doctor_management_app/shared/widgets/morph_tag.dart';

/// Home's Up next card, whoever it shows.
const kUpNextCard = 'up-next';

/// Whether this user and patient have a consultation to open: it reads and
/// writes clinical records.
bool canOpenConsult(WidgetRef ref, Patient? patient) =>
    patient != null &&
    ref.read(clinicCanProvider(ClinicPermission.clinicalEdit));

/// Opens the consultation of the token [entryId]: the card grows into it.
/// [start] calls the patient in, once the screen is on its way; when it
/// fails the screen goes back. [card] is the card tapped, when it is neither
/// this visit's own nor the plain Up next card; [from] is for a screen other
/// than Home, whose cards are still there behind it.
Future<void> openConsult(
  BuildContext context, {
  required String entryId,
  required String name,
  required Patient patient,
  String? reason,
  int? token,
  Visit? homeVisit,
  String? card,
  List<String>? from,
  Future<bool> Function()? start,
  bool replace = false,
}) => openGrowCard<void>(
  context,
  replace: replace,
  from: from ?? [?homeVisit?.id, ?card, kUpNextCard],
  page: ConsultScreen(
    entryId: entryId,
    name: name,
    patient: patient,
    reason: reason,
    token: token,
    homeVisit: homeVisit,
    start: start,
    begins: start != null || replace,
  ),
);

/// Opens the session of [visit] out of [card] to read or change, whatever
/// stage the visit is at; the visit itself is not started or finished.
/// [over]: it is done, missed or from an earlier day.
Future<void> openVisitSession(
  BuildContext context, {
  required Visit visit,
  required String name,
  required Patient patient,
  required bool over,
  required String card,
  String? reason,
}) => openGrowCard<void>(
  context,
  from: [card],
  page: ConsultScreen(
    entryId: visit.id,
    name: name,
    patient: patient,
    reason: reason,
    homeVisit: visit.visitType == VisitType.home ? visit : null,
    viewing: visit,
    over: over,
    begins: false,
  ),
);

enum _Stage { asking, session, next }

/// The consultation, from start to finish. A new patient is asked what is
/// not known yet, a page at a time; for a returning one it opens on what was
/// planned for today. Finishing asks what to do next time, and that is what
/// the next session opens on.
class ConsultScreen extends ConsumerStatefulWidget {
  const ConsultScreen({
    super.key,
    required this.entryId,
    required this.name,
    required this.patient,
    this.reason,
    this.token,
    this.homeVisit,
    this.start,
    this.begins = true,
    this.viewing,
    this.over = false,
  });

  final String entryId;
  final String name;
  final Patient patient;
  final String? reason;
  final int? token;
  final Visit? homeVisit;
  final Future<bool> Function()? start;

  /// Just called in, not gone back to: only then is a new patient walked
  /// through the questions. After that the session lists what is left.
  final bool begins;

  /// Opened to read or change, not as the consultation in progress.
  final Visit? viewing;

  /// [viewing] is behind them: only what was written for it is shown.
  final bool over;

  @override
  ConsumerState<ConsultScreen> createState() => _ConsultScreenState();
}

class _ConsultScreenState extends ConsumerState<ConsultScreen> {
  late final _life = AppLifecycleListener(onPause: () => unawaited(_keep()));
  late final _today = _PlanFields();
  late final _after = _PlanFields();

  /// Null until what is known about the patient is loaded.
  _Stage? _stage;
  List<ConsultPart> _parts = const [];
  int _at = 0;
  double _within = 0;

  /// The part on screen. Kept as it was made: saving halfway must not make
  /// it anew around a different set of questions.
  Widget? _form;
  PhysioTalk? _talk;

  /// The patient with the details just asked, before the lists have them.
  Patient? _patient;
  Patient get patient => _patient ?? widget.patient;

  /// The case sheet as just saved, before the stream has it.
  HomeopathyCaseSheet? _sheet;

  /// Without a signal a new patient's case sheet is looked for in vain, and
  /// the session does not wait for that. Answers are still added to whatever
  /// sheet there turns out to be.
  bool _sheetLate = false;
  late final Timer _sheetWait;

  /// The patient was with the doctor: once they are not, this is over.
  late bool _serving = _entry?.status == QueueStatus.inConsultation;
  bool _busy = false;
  late final Future<void> Function(DentalRecord) _save = recordSaver(ref);

  @override
  void initState() {
    super.initState();
    _life;
    _save;
    _serving;
    _sheetWait = Timer(const Duration(seconds: 4), () {
      _sheetLate = true;
      if (mounted && _homeopath && _stage == null) setState(() {});
    });
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      final start = widget.start;
      if (start == null) return;
      // Calling the patient in changes the card, so not while it is growing.
      await Future<void>.delayed(CruMotion.of(context, kGrowTime));
      if (!mounted || !(ModalRoute.of(context)?.isActive ?? false)) return;
      if (!await start()) _leave();
    });
  }

  @override
  void dispose() {
    _sheetWait.cancel();
    _life.dispose();
    _today.dispose();
    _after.dispose();
    super.dispose();
  }

  /// The consultation is over. Whatever is open above it, such as a
  /// recording, is the doctor's to close first; then this goes too.
  bool _over = false;

  void _leave() {
    final route = mounted ? ModalRoute.of(context) : null;
    if (route == null || !route.isActive) return;
    if (route.isCurrent) return Navigator.of(context).pop();
    _over = true;
  }

  // ───────────────────────────── What is known ─────────────────────────────

  QueueEntry? get _entry => ref
      .read(todaysQueueProvider)
      .value
      ?.where((e) => e.id == widget.entryId)
      .firstOrNull;

  /// The visit, or for a walk-in the token itself.
  String get _key =>
      (widget.viewing ?? widget.homeVisit)?.id ??
      _entry?.linkedVisitId ??
      widget.entryId;

  bool get _physio => ref.read(isPhysiotherapyProvider);
  bool get _homeopath => ref.read(isHomeopathyProvider);

  /// Null while it loads; what cannot be read counts as not there.
  List<DentalRecord>? _records(String kind) {
    final r = ref.watch(
      patientRecordsProvider((patientId: patient.id, kind: kind)),
    );
    return r.hasError ? const [] : r.value;
  }

  void _begin(_Known k) {
    _today.show(
      planFor(
            // The plan still waiting is for the next session, not this one.
            widget.over
                ? k.plans.where((r) => r.str('session') == _key)
                : k.plans,
            _key,
            lastSeen: widget.over ? null : k.lastSeen,
            body: k.body,
          ) ??
          const SessionPlan(),
    );
    _after.show(planAfter(k.plans, _key) ?? const SessionPlan());
    final first = isFirstConsult(
      finishedVisits: k.finished,
      earlierSession: k.earlierSession,
      hasStory: k.story != null || homeoStoryTaken(k.sheet),
    );
    if (first && widget.begins) {
      _ask([...k.gaps, ConsultPart.papers]);
    } else {
      _stage = _Stage.session;
    }
  }

  // ───────────────────────────── Asking ─────────────────────────────

  /// The details missing when the asking began.
  List<String> _lacking = const [];

  void _ask(List<ConsultPart> parts) {
    _parts = parts;
    _lacking = missingDetails(patient);
    _stage = _Stage.asking;
    _open(0);
  }

  void _open(int i) {
    _at = i;
    _within = 0;
    _form = null;
    _talk = PhysioTalk(
      onDone: () => _turn(i + 1),
      onBack: i > 0
          ? () => _turn(i - 1, keep: true)
          : _parts.length == 1
          ? () => _turn(1, keep: true)
          : null,
      onPage: (t) => setState(() => _within = t),
      button: (label, onPressed) => _button(label, onPressed),
    );
  }

  bool _turning = false;

  /// On to part [i]. The parts share answers, so the next one is made only
  /// from records read after this one was saved: made from older ones, it
  /// would ask again and write over a red flag.
  Future<void> _turn(int i, {bool keep = false}) async {
    if (_turning) return;
    _turning = true;
    try {
      if (keep && !await _keep()) return;
      if (_physio) {
        await Future.wait([
          for (final kind in const [
            RecKind.physioIntake,
            RecKind.physioGoal,
            ...HealthCheck.kinds,
          ])
            ref.refresh(
              patientRecordsProvider((
                patientId: patient.id,
                kind: kind,
              )).future,
            ),
        ]);
      }
    } catch (e) {
      // The session page asks nothing by itself, so nothing is built on
      // answers that may be old.
      debugPrint('consultation: could not read the answers again: $e');
      i = _parts.length;
    } finally {
      _turning = false;
    }
    if (!mounted) return;
    setState(() => i < _parts.length ? _open(i) : _stage = _Stage.session);
  }

  Widget _part(ConsultPart p, _Known k) => switch (p) {
    ConsultPart.details => MissingDetailsForm(
      patient: patient,
      ask: _lacking,
      onSaved: (after) => _patient = after,
    ),
    ConsultPart.story when _homeopath => _homeoTalk(HomeoTalk.story, k),
    ConsultPart.nature => _homeoTalk(HomeoTalk.nature, k),
    ConsultPart.past => _homeoTalk(HomeoTalk.past, k),
    ConsultPart.story => FirstAssessmentForm(
      patient: patient,
      existing: k.story,
      goal: k.goal,
    ),
    ConsultPart.health => HealthCheckForm(patient: patient, check: k.health),
    ConsultPart.safety => ScreeningForm(
      patient: patient,
      existing: k.health.screening,
      only: switch (unaskedFlags(k.health.screening, k.story)) {
        final left when left.isNotEmpty => left,
        _ => null,
      },
    ),
    ConsultPart.papers => Consumer(
      builder: (context, ref, _) =>
          PapersForm(files: _files(ref), onAdd: _addPapers, onOpen: _openPaper),
    ),
  };

  Widget _homeoTalk(HomeoTalk talk, _Known k) => HomeopathyTalkForm(
    patient: patient,
    talk: talk,
    sheet: k.sheet,
    onSaved: (after) => _sheet = after,
  );

  /// Saves whatever is typed or tapped and not saved yet. False when it
  /// could not. Both begin at once: this screen may be gone a moment later.
  Future<bool> _keep() async {
    try {
      await Future.wait([
        if (_stage != null) _keepPlans(),
        if (_stage == _Stage.asking) ?_talk?.keep?.call(),
      ]);
      return true;
    } catch (e) {
      debugPrint('consultation: could not keep the answers: $e');
      if (mounted) recToast(context, 'Could not save. Try again.');
      return false;
    }
  }

  /// [used]: the session is over, so its plan is spent even if it was only
  /// read.
  Future<void> _keepPlans({bool used = false}) async {
    final id = patient.id;
    for (final (fields, session, from) in [
      (_today, _key, null),
      (_after, '', _key),
    ]) {
      final was = fields.plan, now = fields.now;
      final spend =
          used && session.isNotEmpty && !now.isEmpty && was.session != session;
      if (was.sameWords(now) && !spend) continue;
      final r = now.toRecord(id, session: session, from: from ?? was.from);
      fields.plan = SessionPlan.of(r);
      try {
        await _save(r);
      } catch (_) {
        // Still to be saved: the next try must not pass it by.
        fields.plan = was;
        rethrow;
      }
    }
  }

  // ───────────────────────────── Papers ─────────────────────────────

  Visit? _visit(WidgetRef ref) =>
      widget.viewing ??
      widget.homeVisit ??
      ref
          .watch(patientSummaryProvider(patient.id))
          .value
          ?.visits
          .where((v) => v.id == _key)
          .firstOrNull;

  List<PatientFile> _files(WidgetRef ref) {
    final all = ref.watch(sessionFilesProvider(patient.id));
    final visit = _visit(ref);
    if (visit != null) return all.forVisit(visit);
    final now = DateTime.now();
    return [
      for (final f in all.files)
        if (DateUtils.isSameDay(f.createdAt, now)) f,
    ];
  }

  Future<void> _addPapers() async {
    if (_busy) return;
    _busy = true;
    final id = patient.id;
    try {
      Future<Set<String>> ids() async => {
        for (final f in await FilesRepository.instance.files(patientId: id))
          f.id,
      };
      final before = await ids();
      if (!mounted) return;
      await FilesActions.pickAndAdd(context, patientId: id);
      final added = (await ids()).difference(before);
      if (added.isEmpty || !mounted) return;
      ref.invalidate(patientFilesProvider(id));
      final visit = ref
          .read(patientSummaryProvider(id))
          .value
          ?.visits
          .where((v) => v.id == _key)
          .firstOrNull;
      if (visit != null) await linkFilesToVisit(ref, visit, added);
    } finally {
      _busy = false;
    }
  }

  void _openPaper(PatientFile f) =>
      unawaited(FilesActions.open(context, f, patientName: patient.fullName));

  // ───────────────────────────── AI Scribe ─────────────────────────────

  /// Listens to the consultation and writes its session note, which joins the
  /// record only once the doctor has checked it.
  Future<void> _record(Visit visit) async {
    if (_busy) return;
    _busy = true;
    try {
      unawaited(_keep());
      final type = ref.read(activeDoctorSpecialtyProvider).value?.type;
      // In the chair, one tap takes their consent and starts.
      final now = widget.viewing == null;
      await showScribeFlow(
        context,
        visit: visit,
        patient: patient,
        specialty:
            (type == null ? null : autoScribeSpecialtyFor(type)) ??
            SessionSpecialty.none,
        queueEntryId: now ? widget.entryId : null,
        tokenNumber: now ? widget.token : null,
      );
    } finally {
      _busy = false;
    }
  }

  /// The button for today's visit, and the notes already written for this
  /// one.
  List<Widget> _scribe(CruColors c, {required bool today}) {
    final entry = _entry;
    final visit =
        _visit(ref) ?? (entry == null ? null : walkInVisit(entry, patient.id));
    if (visit == null) return const [];
    final status = (_viewing ?? visit).status;
    final canRecord =
        today &&
        status != VisitStatus.cancelled &&
        status != VisitStatus.missed &&
        (ref.watch(clinicAccessProvider).value?.allowsModule('ai_assistant') ??
            false);
    final notes = [
      ...?ref.watch(sessionDraftsProvider(patient.id)).value,
      ...?ref.watch(sessionHistoryProvider(patient.id)).value,
    ].where((n) => n.visitId == visit.id).toList();
    if (!canRecord && notes.isEmpty) return const [];
    // These open over the page, in the app's own colours.
    final outer = context;
    return [
      if (canRecord)
        CruButton(
          label: 'Record with AI Scribe',
          icon: CruIcons.mic,
          kind: CruButtonKind.inset,
          large: true,
          expand: true,
          onPressed: () => unawaited(_record(visit)),
        ),
      ...physioRows([
        for (final n in notes)
          PhysioLinkRow(
            label: sessionTitle(n),
            line: n.needsReview
                ? 'Check it and add it to their record'
                : 'In their record, ${DashFormat.time(n.createdAt)}',
            lineColor: n.needsReview ? c.amberText : null,
            onTap: () =>
                unawaited(openSessionNote(outer, note: n, patient: patient)),
          ),
      ]),
      const SizedBox(height: CruSpace.s20),
    ];
  }

  // ───────────────────────────── Finishing ─────────────────────────────

  Future<void> _finish() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await _keepPlans(used: true);
    } catch (_) {
      if (!mounted) return;
      setState(() => _busy = false);
      return recToast(context, 'Could not save. Try again.');
    }
    if (!mounted) return;
    final repo = ref.read(queueRepositoryProvider);
    final done = await mobileQueueAction(
      context,
      repo,
      () => repo.complete(widget.entryId),
      '${patient.firstName} done.',
      entryIds: [widget.entryId],
    );
    // The queue says so by itself and the screen goes; this is for a list
    // that never answers.
    if (done) await Future<void>.delayed(const Duration(seconds: 2));
    if (!mounted) return;
    setState(() => _busy = false);
    if (done) _leave();
  }

  // ───────────────────────────── Drawing ─────────────────────────────

  String get _tag => widget.homeVisit?.id ?? widget.entryId;

  /// The card's button, wherever it has travelled to.
  Widget _button(String label, VoidCallback? onPressed) => Builder(
    builder: (context) {
      final grown = Grown.of(context);
      final id = 'button:$_tag';
      final page =
          (widget.homeVisit != null ? InkPage.visit : InkPage.blue).colors;
      return Transform.translate(
        // Rides at the bottom of the growing box, not of the screen. While
        // its copy travels, it waits unseen where that will land.
        offset: grown.hidden.contains(id)
            ? Offset.zero
            : Offset(0, grown.box.height - MediaQuery.sizeOf(context).height),
        child: MorphTag(
          id: id,
          child: Opacity(
            opacity: onPressed == null ? 0.5 : 1,
            child: MobilePrimaryButton(
              label: label,
              fill: page.primaryButtonFill,
              ink: page.primaryButtonText,
              icon: _stage == _Stage.session || _stage == _Stage.next
                  ? CruIcons.check
                  : null,
              onPressed: onPressed,
            ),
          ),
        ),
      );
    },
  );

  /// Age and sex as just asked, and what they came for.
  String get _about {
    final p = patient;
    return [
      if (!missingDetails(p).contains('date of birth'))
        PatientFormat.ageSexLong(p)
      else
        ?PatientFormat.sexWord(p.gender),
      ?_reason,
    ].join(' · ');
  }

  String? get _reason => switch (widget.reason?.trim()) {
    final r? when r.isNotEmpty => r,
    _ => null,
  };

  @override
  Widget build(BuildContext context) {
    ref.listen(todaysQueueProvider, (_, next) {
      final e = next.value?.where((e) => e.id == widget.entryId).firstOrNull;
      final now = e?.status == QueueStatus.inConsultation;
      // Finished, undone or cancelled, here or anywhere else. A frame later
      // the card it goes back into shows who is next.
      if (_serving && !now) {
        WidgetsBinding.instance.addPostFrameCallback((_) => _leave());
      }
      if (now) _over = false;
      _serving = now;
    });
    if (_over && (ModalRoute.of(context)?.isCurrent ?? false)) {
      _over = false;
      WidgetsBinding.instance.addPostFrameCallback((_) => _leave());
    }
    final grown = Grown.of(context);
    final home = widget.homeVisit != null;
    final colors = home ? VisitInk.gradient : CruInkCard.gradient.colors;
    final page = home ? InkPage.visit : InkPage.blue;
    final c = page.colors;
    final known = _known();
    if (known != null && _stage == null) _begin(known);
    final keys = MediaQuery.viewInsetsOf(context).bottom;
    final foot = MediaQuery.paddingOf(context).bottom;
    // A small phone with the keyboard up: the name alone, so the field being
    // written in keeps its room.
    final tight = keys > foot && MediaQuery.sizeOf(context).height - keys < 560;

    return PopScope(
      onPopInvokedWithResult: (gone, _) {
        if (gone) unawaited(_keep());
      },
      child: Theme(
        data: Theme.of(context).copyWith(
          extensions: [c],
          // Day's highlight is nearly white, as are the words here.
          textSelectionTheme: TextSelectionThemeData(
            cursorColor: c.accent,
            selectionColor: c.accent.withValues(alpha: 0.35),
            selectionHandleColor: c.accent,
          ),
        ),
        child: Material(
          type: MaterialType.transparency,
          child: Stack(
            children: [
              // The card's own colours, deepening into the page's as it grows.
              Positioned(
                left: 0,
                top: 0,
                width: grown.box.width,
                height: grown.box.height,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: CruInkCard.gradient.begin,
                      end: CruInkCard.gradient.end,
                      colors: colors,
                    ),
                  ),
                  child: Opacity(
                    opacity: const Interval(0, 0.85).transform(grown.t),
                    child: page.wash(),
                  ),
                ),
              ),
              Positioned.fill(
                child: GrownPanel(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const GrowHandle(),
                      GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onVerticalDragUpdate: grown.onDrag,
                        onVerticalDragEnd: grown.onDragEnd,
                        child: Opacity(
                          opacity: const Interval(0.6, 0.95).transform(grown.t),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              _header(c, known, tight: tight),
                              if (_stage == _Stage.asking && !tight)
                                _progress(c),
                              SizedBox(
                                height: tight ? CruSpace.s12 : CruSpace.s20,
                              ),
                            ],
                          ),
                        ),
                      ),

                      Expanded(
                        child: Opacity(
                          opacity: const Interval(0.2, 0.7).transform(grown.t),
                          child: Padding(
                            padding: EdgeInsets.fromLTRB(
                              CruSpace.s20,
                              CruSpace.s8,
                              CruSpace.s20,
                              keys > foot ? keys + CruSpace.s8 : foot,
                            ),
                            child: known == null
                                // The button is already on its way here.
                                ? Align(
                                    alignment: Alignment.bottomCenter,
                                    child: Padding(
                                      padding: const EdgeInsets.only(
                                        bottom: CruSpace.s16,
                                      ),
                                      child: _button('', null),
                                    ),
                                  )
                                : _body(c, known),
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
      ),
    );
  }

  _Known? _known() {
    final summary = ref.watch(patientSummaryProvider(patient.id));
    if (!summary.hasValue && !summary.hasError) return null;
    ref.watch(todaysQueueProvider);
    final physio = ref.watch(isPhysiotherapyProvider);
    const none = <DentalRecord>[];
    final intake = physio ? _records(RecKind.physioIntake) : none;
    final goals = physio ? _records(RecKind.physioGoal) : none;
    final dentist = !physio && ref.watch(isDentistProvider);
    final known = {
      for (final kind in HealthCheck.kinds)
        kind: physio || dentist ? _records(kind) : none,
    };
    final body = physio ? _records(RecKind.physioSession) : none;
    final plans = _records(RecKind.sessionPlan);
    if (intake == null ||
        goals == null ||
        known.containsValue(null) ||
        body == null ||
        plans == null) {
      return null;
    }
    HomeopathyCaseSheet? sheet;
    final homeopath = ref.watch(isHomeopathyProvider);
    if (homeopath) {
      final s = ref.watch(homeopathyCaseSheetProvider(patient.id));
      if (!s.hasValue && !s.hasError && !_sheetLate) return null;
      // The newer of the two: the full sheet can be edited from here too.
      sheet = [?s.value, ?_sheet].fold(
        null,
        (a, b) => a == null || b.updatedAt.isAfter(a.updatedAt) ? b : a,
      );
    }
    final story = firstAssessments(intake).firstOrNull;
    final check = HealthCheck.of(
      patient,
      (kind) => known[kind]!,
      dentist: dentist,
    );
    final seen = summary.value;
    final now = DateTime.now();
    return _Known(
      plans: plans,
      body: body,
      story: story,
      goal: goals
          .map(PhysioGoal.fromRecord)
          .where((g) => g.isOpen && DateUtils.isSameDay(g.setOn, now))
          .firstOrNull,
      health: check,
      finished: seen?.completedCount ?? 0,
      lastSeen: seen?.lastVisit?.scheduledStart,
      next: switch (seen?.nextVisit) {
        final v? when v.id != _key => v,
        _ => null,
      },
      earlierSession: body.any(
        (r) =>
            r.recordedAt.isBefore(DateTime(now.year, now.month, now.day)) &&
            sessionHolds(r),
      ),
      gaps: consultGaps(
        patient: patient,
        physio: physio,
        story: story,
        health: check,
        homeopath: homeopath,
        sheet: sheet,
      ),
      sheet: sheet,
    );
  }

  /// The visit opened to read or change, as it is now.
  Visit? get _viewing => switch (widget.viewing) {
    null => null,
    final v =>
      ref
              .watch(visitsForPatientProvider(v.patientId))
              .value
              ?.where((e) => e.id == v.id)
              .firstOrNull ??
          v,
  };

  Widget _header(CruColors c, _Known? k, {required bool tight}) {
    final allergies = KnownAllergies.parse(
      ref.watch(isHomeopathyProvider)
          ? k?.sheet?.medicalHistory.allergies
          : _physio || ref.watch(isDentistProvider)
          ? k?.health.allergyText
          : null,
    );
    final viewing = _viewing;
    final red = k?.health.screening.hasRed ?? false;
    final undone = !_physio && ref.watch(isDentistProvider)
        ? ref.watch(patientUntreatedProvider(patient.id))
        : null;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: CruSpace.s20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (!tight) ...[
            Text(
              [
                viewing == null ? 'With you' : 'Appointment',
                if (widget.homeVisit != null)
                  'Home visit'
                else if (widget.token != null)
                  'Token ${widget.token}',
                if (viewing != null) ?_reason,
              ].join(' · '),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: MobileType.subhead.w600.tabular.tint(c.label2),
            ),
            const SizedBox(height: CruSpace.s4),
          ],
          // Beside the name; under it when the name needs the room.
          Wrap(
            spacing: CruSpace.s8,
            runSpacing: CruSpace.s8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              MorphTag.text(
                id: 'name:$_tag',
                text: widget.name,
                style: MobileType.title.tint(c.label),
              ),
              if (viewing != null && !tight)
                VisitPaymentIcon(visit: viewing, patient: patient),
            ],
          ),
          if (viewing == null && _about.isNotEmpty && !tight) ...[
            const SizedBox(height: CruSpace.s4),
            Text(
              _about,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: MobileType.subhead.w500.tabular.tint(c.label2),
            ),
          ],
          if (!tight && (red || (allergies != null && !allergies.none))) ...[
            const SizedBox(height: CruSpace.s12),
            Wrap(
              spacing: CruSpace.s8,
              runSpacing: CruSpace.s8,
              children: [
                if (red) const _Alert('Red flag: refer before treating'),
                if (allergies != null && !allergies.none)
                  _Alert('Allergy: ${allergies.text}'),
              ],
            ),
          ],
          if (!tight && !_physio && ref.watch(isDentistProvider))
            ProcedureHealth(
              patient: patient,
              procedure: widget.reason ?? '',
              padding: const EdgeInsets.only(top: CruSpace.s12),
            ),
          // They are in the chair: the best time to raise it.
          if (undone != null && !tight) ...[
            const SizedBox(height: CruSpace.s8),
            Text(
              'Still to do: ${untreatedStillOpen(undone, ref.watch(toothNumberingProvider).value ?? ToothNumbering.fdi)}',
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: MobileType.subhead.w500.tabular.tint(c.label2),
            ),
          ],
        ],
      ),
    );
  }

  /// One bar for each part, filling as its pages go by.
  Widget _progress(CruColors c) => Semantics(
    label: '${_parts[_at].label}, part ${_at + 1} of ${_parts.length}',
    child: Padding(
      padding: const EdgeInsets.fromLTRB(
        CruSpace.s20,
        CruSpace.s16,
        CruSpace.s20,
        0,
      ),
      child: Row(
        spacing: CruSpace.s4,
        children: [
          for (var i = 0; i < _parts.length; i++)
            Expanded(
              child: ClipPath(
                clipper: const ShapeBorderClipper(shape: StadiumBorder()),
                child: Container(
                  height: CruSpace.s4,
                  color: c.track,
                  alignment: Alignment.centerLeft,
                  child: AnimatedFractionallySizedBox(
                    duration: CruMotion.of(context),
                    curve: CruMotion.curve,
                    widthFactor: i < _at
                        ? 1
                        : i > _at
                        ? 0
                        // Never empty: this is the part you are in.
                        : 0.12 + 0.88 * _within,
                    heightFactor: 1,
                    child: ColoredBox(color: c.chosenFill),
                  ),
                ),
              ),
            ),
        ],
      ),
    ),
  );

  Widget _body(CruColors c, _Known k) => AnimatedSwitcher(
    duration: CruMotion.of(context),
    switchInCurve: CruMotion.curve,
    switchOutCurve: CruMotion.curve,
    layoutBuilder: (now, before) =>
        Stack(fit: StackFit.expand, children: [...before, ?now]),
    child: KeyedSubtree(
      key: ValueKey((_stage, _stage == _Stage.asking ? _at : 0)),
      child: switch (_stage!) {
        _Stage.asking => PhysioTalkScope(
          talk: _talk!,
          child: _form ??= _part(_parts[_at], k),
        ),
        _Stage.session => _session(c, k),
        _Stage.next => _next(c, k),
      },
    ),
  );

  Widget _page({
    required CruColors c,
    List<Widget> above = const [],
    required String title,
    String? line,
    required List<Widget> children,
    required Widget foot,
  }) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Expanded(
        child: PhysioFaded(
          child: SingleChildScrollView(
            padding: const EdgeInsets.only(bottom: CruSpace.s24),
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                ...above,
                Semantics(
                  header: true,
                  child: Text(title, style: CruType.title.tint(c.label)),
                ),
                if (line != null) ...[
                  const SizedBox(height: CruSpace.s4),
                  Text(line, style: CruType.text.tabular.tint(c.label2)),
                ],
                const SizedBox(height: CruSpace.s20),
                ...children,
              ],
            ),
          ),
        ),
      ),
      const SizedBox(height: CruSpace.s8),
      foot,
      const SizedBox(height: CruSpace.s16),
    ],
  );

  Widget _session(CruColors c, _Known k) {
    final p = _today.plan;
    final at = p.record?.recordedAt;
    final planned = !widget.over && !p.isEmpty && p.from != _key;
    final day = widget.viewing?.scheduledStart;
    final on = day == null || DateUtils.isSameDay(day, DateTime.now())
        ? null
        : DentalFormat.shortDate(day);
    // The patient comes first, then what is done for them today.
    return _page(
      c: c,
      above: [
        if (_viewing case final v?) ...[
          VisitStageControl(visit: v, outer: context),
          const SizedBox(height: CruSpace.s20),
          VisitDetailsCard(visit: v, patient: patient),
          const SizedBox(height: CruSpace.s20),
        ],
        ...physioRows(_aboutRows(k)),
        const SizedBox(height: CruSpace.s32),
      ],
      title: planned
          ? 'Planned for ${on ?? 'today'}'
          : on == null
          ? 'Today’s session'
          : 'Session on $on',
      line: planned && at != null && !DateUtils.isSameDay(at, DateTime.now())
          ? 'Written ${DentalFormat.date(at)}'
          : null,
      children: [
        ..._scribe(c, today: on == null),
        ..._today.fields(c, physio: _physio),
        // Written when it was finished, and not used yet.
        if (widget.over && !_after.plan.isEmpty) ...[
          const SizedBox(height: CruSpace.s32),
          Semantics(
            header: true,
            child: Text('Next session', style: CruType.title.tint(c.label)),
          ),
          const SizedBox(height: CruSpace.s20),
          ..._after.fields(c, physio: _physio),
        ],
        const SizedBox(height: CruSpace.s16),
        ...physioRows(_moreRows()),
      ],
      foot: widget.viewing != null
          ? _button(
              'Save',
              () => unawaited(
                _keep().then((ok) {
                  if (ok) _leave();
                }),
              ),
            )
          : _button(
              'Finish session',
              () => unawaited(
                _keep().then((ok) {
                  if (ok && mounted) setState(() => _stage = _Stage.next);
                }),
              ),
            ),
    );
  }

  Widget _next(CruColors c, _Known k) => _page(
    c: c,
    title: 'Next session',
    line: k.next == null
        ? 'What to do when they come again'
        : 'Booked for ${DentalFormat.date(k.next!.scheduledStart)}, '
              '${DashFormat.time(k.next!.scheduledStart)}',
    children: _after.fields(c, physio: _physio),
    foot: Row(
      children: [
        PhysioRoundButton(
          icon: CruIcons.chevronLeft,
          label: 'Back',
          size: 52,
          onTap: () => setState(() => _stage = _Stage.session),
        ),
        const SizedBox(width: CruSpace.s12),
        Expanded(
          child: _button(_busy ? 'Saving…' : 'Done', _busy ? null : _finish),
        ),
      ],
    ),
  );

  /// What to know about the patient before treating: first anything nobody has
  /// asked yet.
  List<Widget> _aboutRows(_Known k) {
    final now = DateTime.now();
    final files = _files(ref);
    final specialty = ref.watch(activeDoctorSpecialtyProvider).value?.type;
    // These open over the page, in the app's own colours.
    final outer = context;
    void ask(ConsultPart p) {
      unawaited(_keep());
      setState(() => _ask([p]));
    }

    final confirm =
        !widget.over &&
        !k.gaps.contains(ConsultPart.health) &&
        _physio &&
        healthNeedsConfirming(k.health, now);

    return [
      for (final g in k.gaps)
        PhysioLinkRow(
          label: g.label,
          line: switch (g) {
            ConsultPart.health when k.health.toReview =>
              'Filled in by the patient, not checked yet',
            ConsultPart.health when k.health.form?.waiting ?? false =>
              'Sent to the patient',
            _ => 'Not asked yet',
          },
          onTap: () => ask(g),
        ),
      if (confirm)
        PhysioLinkRow(
          label: 'Any change in their health?',
          line: 'Last asked ${DentalFormat.date(k.health.confirmedAt!)}',
          onTap: () => ask(ConsultPart.health),
          action: CruCapsuleButton(
            label: 'No change',
            onPressed: () => unawaited(confirmHealthCheck(ref, k.health)),
          ),
        ),
      if (specialty == DoctorSpecialtyType.dentist)
        PhysioLinkRow(
          label: 'Health questions',
          line: k.health.toReview
              ? 'Filled in by the patient, not checked yet'
              : k.health.form?.waiting ?? false
              ? 'Sent to the patient'
              : k.health.present.isNotEmpty
              ? dentalHealthLine(k.health)
              : k.health.started
              ? 'No health problems'
              : 'Not asked yet',
          onTap: () =>
              unawaited(showHealthCheck(outer, ref, patient, dentist: true)),
        ),
      if (specialty == DoctorSpecialtyType.dentist)
        if (omHistoryOf(_records(RecKind.omHistory) ?? const [])
            case final history)
          PhysioLinkRow(
            label: 'Medical history',
            line: omCardLine(history),
            onTap: () => unawaited(
              showOmHistoryDialog(outer, patient, existing: history),
            ),
          ),
      if (specialty == DoctorSpecialtyType.homeopathy)
        PhysioLinkRow(
          label: 'Case sheet',
          line: k.sheet == null ? 'Not taken yet' : null,
          onTap: () => unawaited(
            HomeopathyCaseTakingSheet.show(
              outer,
              patient: patient,
              initialCaseSheet: k.sheet,
            ),
          ),
        ),
      PhysioLinkRow(
        label: ConsultPart.papers.label,
        line: files.isEmpty
            ? 'Scan or add'
            : widget.viewing == null
            ? '${DashFormat.plural(files.length, 'file')} from today'
            : DashFormat.plural(files.length, 'file'),
        onTap: _addPapers,
      ),
    ];
  }

  /// Where the session is also written: the 3D body, and the chart.
  List<Widget> _moreRows() {
    final outer = context;
    final visitId = _visit(ref)?.id;
    return [
      if (_physio)
        PhysioLinkRow(
          label: 'Exercises and treatments',
          line: 'On the 3D body',
          onTap: () => unawaited(
            _keep().then((_) {
              if (outer.mounted) {
                return openBodyStudio(outer, patient, visitId: visitId);
              }
            }),
          ),
        ),
      PhysioLinkRow(
        label: 'Open chart',
        onTap: () => _physio
            ? unawaited(openPhysio(outer, patient))
            : openMobilePatient(outer, patient),
      ),
    ];
  }
}

/// What is known about the patient, all of it loaded.
class _Known {
  const _Known({
    required this.plans,
    required this.body,
    required this.story,
    required this.goal,
    required this.health,
    required this.finished,
    required this.lastSeen,
    required this.next,
    required this.earlierSession,
    required this.gaps,
    required this.sheet,
  });

  final List<DentalRecord> plans;
  final List<DentalRecord> body;
  final FirstAssessment? story;
  final PhysioGoal? goal;
  final HealthCheck health;
  final int finished;
  final DateTime? lastSeen;
  final Visit? next;
  final bool earlierSession;
  final List<ConsultPart> gaps;

  /// The homeopathy case sheet; null when there is none, or for others.
  final HomeopathyCaseSheet? sheet;
}

/// A plan being read and written, and as it was last saved.
class _PlanFields {
  SessionPlan plan = const SessionPlan();
  final _treatment = TextEditingController();
  final _exercises = TextEditingController();
  final _check = TextEditingController();

  void show(SessionPlan p) {
    plan = p;
    _treatment.text = p.treatment;
    _exercises.text = p.exercises;
    _check.text = p.check;
  }

  SessionPlan get now => SessionPlan(
    record: plan.record,
    treatment: _treatment.text.trim(),
    exercises: _exercises.text.trim(),
    check: _check.text.trim(),
  );

  List<Widget> fields(CruColors c, {required bool physio}) => [
    for (final (i, (label, field)) in [
      ('Treatment', _treatment),
      if (physio) ('Exercises', _exercises),
      ('Check again', _check),
    ].indexed) ...[
      if (i > 0) const SizedBox(height: CruSpace.s16),
      CruTextField(
        label: label,
        labelStyle: CruType.headline.tint(c.label),
        controller: field,
        maxLines: 2,
        textCapitalization: TextCapitalization.sentences,
      ),
    ],
  ];

  void dispose() {
    _treatment.dispose();
    _exercises.dispose();
    _check.dispose();
  }
}

/// Red is kept for allergies and safety, on its own white pill so it reads
/// on the ink.
class _Alert extends StatelessWidget {
  const _Alert(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: CruSpace.s10,
        vertical: CruSpace.s6,
      ),
      decoration: ShapeDecoration(
        color: c.allergyChipFill,
        shape: const StadiumBorder(),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          CruIcon(CruIcons.warning, size: 14, color: c.allergyChipText),
          const SizedBox(width: CruSpace.s6),
          Flexible(
            child: Text(
              text,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: MobileType.caption.w600.tint(c.allergyChipText),
            ),
          ),
        ],
      ),
    );
  }
}
