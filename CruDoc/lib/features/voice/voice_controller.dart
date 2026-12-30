import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:doctor_management_app/core/providers/specialty_provider.dart';
import 'package:doctor_management_app/features/appointments/data/model/visits_model.dart';
import 'package:doctor_management_app/features/appointments/data/providers/appointments_providers.dart';
import 'package:doctor_management_app/features/appointments/data/providers/visit_providers.dart';
import 'package:doctor_management_app/features/appointments/domain/appointments_builder.dart';
import 'package:doctor_management_app/features/appointments/presentation/appointment_actions.dart';
import 'package:doctor_management_app/features/appointments/presentation/desktop_schedule_visit_dialog.dart';
import 'package:doctor_management_app/features/appointments/presentation/reschedule_visit_dialog.dart';
import 'package:doctor_management_app/features/dashboard/data/providers/dashboard_providers.dart';
import 'package:doctor_management_app/features/dashboard/presentation/dashboard_actions.dart';
import 'package:doctor_management_app/features/inventory/data/providers/inventory_view_providers.dart';
import 'package:doctor_management_app/features/inventory/domain/inventory_models.dart';
import 'package:doctor_management_app/features/mobile/mobile_kit.dart';
import 'package:doctor_management_app/features/mobile/mobile_more.dart';
import 'package:doctor_management_app/features/files/data/file_models.dart';
import 'package:doctor_management_app/features/files/data/files_providers.dart';
import 'package:doctor_management_app/features/files/presentation/files_actions.dart';
import 'package:doctor_management_app/features/campaigns/presentation/post_campaign_modal.dart';
import 'package:doctor_management_app/features/inventory/presentation/widgets/inventory_actions.dart';
import 'package:doctor_management_app/features/patients/data/models/patient.dart';
import 'package:doctor_management_app/features/patients/data/providers/patient_providers.dart';
import 'package:doctor_management_app/features/patients/data/providers/patients_list_providers.dart';
import 'package:doctor_management_app/features/files/data/files_repository.dart';
import 'package:doctor_management_app/features/patients/domain/patients_models.dart';
import 'package:doctor_management_app/features/patients/presentation/desktop_add_edit_patient_dialog.dart';
import 'package:doctor_management_app/core/errors/queue_exceptions.dart';
import 'package:doctor_management_app/features/queue/data/model/queue_entry_model.dart';
import 'package:doctor_management_app/features/queue/data/provider/queue_providers.dart';
import 'package:doctor_management_app/features/queue/data/repo/queue_repository.dart';
import 'package:doctor_management_app/features/revenue/data/providers/revenue_view_providers.dart';
import 'package:doctor_management_app/features/revenue/domain/revenue_models.dart';
import 'package:doctor_management_app/features/revenue/data/models/revenue_entry.dart';
import 'package:doctor_management_app/features/revenue/presentation/desktop_add_transaction_dialog.dart';
import 'package:doctor_management_app/features/revenue/presentation/desktop_create_invoice_dialog.dart';
import 'package:doctor_management_app/features/settings/data/appearance_preferences.dart';
import 'package:doctor_management_app/features/settings/data/appearance_provider.dart';
import 'package:doctor_management_app/features/settings/presentation/desktop_settings_screen.dart';
import 'package:doctor_management_app/features/shell/components/cru_sidebar.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';
import 'package:doctor_management_app/shared/widgets/live_cursor/live_cursor.dart';

import 'package:doctor_management_app/core/utils/app_notice.dart';
import 'package:doctor_management_app/features/therapy/data/spoken_supplies.dart';
import 'package:doctor_management_app/features/therapy/data/supplies_used.dart';
import 'package:doctor_management_app/features/todos/data/todo.dart';
import 'package:doctor_management_app/features/todos/data/todo_repository.dart';
import 'package:doctor_management_app/features/todos/presentation/todo_dialog.dart';
import 'package:doctor_management_app/features/voice/domain/early_action.dart';
import 'package:doctor_management_app/features/voice/domain/fast_intent_gate.dart';
import 'package:doctor_management_app/features/voice/domain/name_matcher.dart';
import 'package:doctor_management_app/features/voice/domain/spoken_fields.dart';
import 'package:doctor_management_app/features/voice/domain/spoken_task.dart';
import 'package:doctor_management_app/features/voice/domain/spoken_words.dart';
import 'package:doctor_management_app/features/voice/domain/voice_command.dart';
import 'package:doctor_management_app/features/voice/domain/voice_navigation.dart';
import 'package:doctor_management_app/features/voice/forms/voice_form_filler.dart';
import 'package:doctor_management_app/features/voice/forms/voice_form_scan.dart';
import 'package:doctor_management_app/features/voice/presentation/voice_dialog_hook.dart';
import 'package:doctor_management_app/features/voice/services/speech_engine.dart';
import 'package:doctor_management_app/features/voice/services/voice_timing.dart';
import 'package:doctor_management_app/features/voice/services/voice_form_ai.dart';
import 'package:doctor_management_app/core/clinic/clinic_permission.dart';
import 'package:doctor_management_app/core/clinic/clinic_session.dart';
import 'package:doctor_management_app/features/ai_tools/voice/voice_ai_bridge.dart';

part 'voice_controller_actions.dart';
part 'voice_controller_forms.dart';
part 'voice_controller_navigation.dart';
part 'voice_controller_patient.dart';
part 'voice_controller_supplies.dart';
part 'voice_controller_tasks.dart';
part 'voice_controller_transcript.dart';

/// One answer the pill offers: said or tapped.
class VoiceChoice {
  const VoiceChoice(this.label, {this.detail, this.words = const []});

  final String label;

  /// Second line ("34 M · ···3210 · next Fri").
  final String? detail;

  /// Other ways to say it ("monthly", "this month").
  final List<String> words;
}

/// A question the pill is asking. It expands into a card of [options]
/// until one is said or tapped.
class VoiceAsk {
  const VoiceAsk({
    required this.prompt,
    required this.options,
    required this.onPick,
    this.match,
    this.early = false,
  });

  final String prompt;
  final List<VoiceChoice> options;
  final Future<void> Function(int index) onPick;

  /// Understands answers beyond the options' words ("the 34-year-old").
  final int? Function(VoiceCommand cmd, String text)? match;

  /// Picking only opens a form (nothing is saved or sent), so an answer
  /// heard twice on live partials is taken without waiting for the final.
  final bool early;
}

/// Turns live transcripts into app actions. Opening a screen or a form
/// happens while the doctor is still talking; saving waits for "confirm"
/// (or a tap on the form's own Save).
///
/// What acts on a partial and what waits for the final words (the decision
/// itself lives in [EarlyActionPolicy], which tests replay):
/// - REVERSIBLE, on a confident partial: navigate, open a patient's page,
///   open a form, fill or refill its fields, pick the patient for a form
///   (ask-card), switch patient or screen when later words say otherwise,
///   show an answer. The phone's quick model needs a sure name said on two
///   partials in a row; the final words always win.
/// - IRREVERSIBLE, final words + the confirm flow: save / confirm, delete,
///   cancel an appointment, mark done or missed, record a payment, add a
///   note, send a message, start a consultation, undo, "go back", closing a
///   dialog, hands-free off, the AI agent, and the one-shot AI reads of
///   other forms and the careful reading of a booking.
class VoiceController {
  VoiceController(this._ref, this._context) {
    VoiceBus.missing.addListener(_onMissing);
    VoiceBus.refused.addListener(_onRefused);
    VoiceBus.openKind.addListener(_onFormKind);
  }

  final WidgetRef _ref;
  final BuildContext Function() _context;

  /// Speech the keyword rules and the meaning-matcher don't understand goes
  /// to the AI tool agent.
  late final _aiAgent = VoiceAiBridge(
    ref: _ref,
    context: _context,
    say: (text) => understood.value = text,
    askYesNo: _askYesNo,
    openTarget: (target) => unawaited(_navigate(target)),
    onPatientOpened: (p) => _focus = p,
  );

  /// A Yes / No card on the pill for the AI agent's confirm step. False
  /// after 30 seconds without an answer.
  Future<bool> _askYesNo(String text) {
    final answer = Completer<bool>();
    _ask(
      text,
      const [
        VoiceChoice('Yes', words: ['yeah', 'yep', 'confirm', 'okay', 'ok']),
        VoiceChoice('No', words: ['nope', 'cancel', 'dont', 'stop']),
      ],
      (i) async {
        if (!answer.isCompleted) answer.complete(i == 0);
      },
    );
    final card = asking.value;
    return answer.future.timeout(
      const Duration(seconds: 30),
      onTimeout: () {
        if (card != null && identical(asking.value, card)) asking.value = null;
        return false;
      },
    );
  }

  /// What the app understood, for the on-screen strip. Shown instead of
  /// the raw transcript so mishearings don't distract.
  final understood = ValueNotifier<String?>(null);

  /// Everything the open form needs has been heard: prompt for "confirm".
  final ready = ValueNotifier<bool>(false);

  /// What the open form still needs ("Still need: sex, mobile").
  final hint = ValueNotifier<String?>(null);

  /// The form voice opened and is still driving, if any.
  VoiceIntent? _open;

  /// This utterance already opened something; later partials only fill.
  bool __acted = false;
  bool get _acted => __acted;
  set _acted(bool v) {
    if (v && !__acted) VoiceTiming.action('act');
    __acted = v;
  }

  List<Patient> _patients = const [];
  Patient? _patient;
  DateTime? _date;
  TimeOfDay? _time;

  /// New patient's name as heard so far (Add patient only).
  String? _newName;

  /// The patient the doctor was last dealing with, for "book him…",
  /// "move her appointment…". Set when voice opens or books a patient.
  Patient? _focus;

  /// A patient added by voice, found by name once the list refreshes.
  String? _focusName;

  /// Opened by voice during this utterance, so the final (more accurate)
  /// pass can correct the quick live pass.
  Patient? _openedNow;
  bool __formOpenedNow = false;
  bool get _formOpenedNow => __formOpenedNow;
  set _formOpenedNow(bool v) {
    if (v && !__formOpenedNow) VoiceTiming.action('form');
    __formOpenedNow = v;
  }

  /// The last booking voice saved or moved, so "nah, make it today 6 pm"
  /// changes that booking instead of making a second one.
  ({Patient patient, String visitId, DateTime at})? _recent;

  /// The visit the open Reschedule form is moving, and where it was.
  String? _openVisitId;
  DateTime? _openVisitStart;

  /// The last change voice made, for "undo": 'booked', 'moved',
  /// 'cancelled' or 'added'.
  ({
    String kind,
    String who,
    String? visitId,
    String? patientId,
    DateTime? oldStart,
  })?
  _lastAction;

  /// Where the open Reschedule form stood when this utterance began, so
  /// "push it by an hour" moves from there once, not again on every
  /// partial.
  DateTime? _shiftBase;

  /// Upcoming visits, for finding free slots without waiting.
  List<Visit> _upcoming = const [];

  /// The question the pill is asking, if any.
  final asking = ValueNotifier<VoiceAsk?>(null);

  /// Notes dictated in earlier utterances, and in the current one. Kept
  /// apart because every partial re-sends the current utterance's notes.
  String _notesBefore = '';
  String? _notesNow;
  Timer? _saveCheck;

  /// Fills any other form on screen (see [VoiceFormFiller]).
  final _forms = VoiceFormFiller();

  /// Decides what opens while the doctor is still talking.
  late final _policy = EarlyActionPolicy(
    const [],
    onPhone: SpeechEngine.onPhone,
    screen: _gateScreen,
  );

  /// An ask-card answer needs to be heard twice before an early pick.
  final _pickStable = PartialStability();

  VoiceTranscript? _earlyFor;
  EarlyDecision _early = const EarlyDecision(EarlyKind.none);

  /// Partials only arrive when the text changes, so a keyword said last never
  /// gets a second one. 450 ms with nothing newer counts as the same words,
  /// settled (phone only), so "schedule" opens without waiting for the final.
  Timer? _settle;

  /// The accurate final words came: the quick lane has nothing more to say.
  bool _utteranceDone = false;

  /// "...no, Rahul Shah" while a booking for someone else is open: reopen
  /// the same form for the right patient, keeping what was said.
  Patient? _switchTo;

  final _ai = VoiceFormAi.instance;

  /// The careful reading of the last utterance, while it runs. Saving
  /// waits for it, so "…and confirm" saves the corrected values.
  Future<void>? _reading;
  int _readingId = 0;

  /// The accurate final words of the utterance being handled.
  String? _finalText;

  /// Old status or old notes, for undoing 'status' and 'note'.
  String? _undoText;

  /// What the clinic uses up, by name; null when this login may not write.
  SupplyCatalog? _catalog;

  /// Takes back the supplies just recorded.
  Future<void> Function()? _undoSupplies;

  /// Puts back the task just ticked off.
  Future<void> Function()? _undoTask;

  /// Name parts already asked about, so each is asked once.
  final _spellAsked = <String>{};

  /// Voice is filling a form it didn't open.
  bool _adopted = false;

  /// The item or payment form's values before this utterance, and what the
  /// rules last read into it.
  Map<String, Object?>? _fieldsBefore;
  String? _fieldsSent;

  /// The question already answered live in this utterance.
  String? _answeredLive;

  /// Tabs visited by voice, for "go back".
  final _history = <int>[];

  String? _gateKey;

  /// [_patients] for [plainSpeech], built when a sentence first needs it.
  Map<String, String>? _nameSounds;
  final _usage = <String, int>{};
  bool _usageLoaded = false;

  /// Where the quick pass took this utterance, so Sarvam's final can be
  /// checked against it.
  NavTarget? _fastTook;

  /// The policy's decision for [t], worked out once however many places ask.
  EarlyDecision _decide(VoiceTranscript t, {bool formOpen = false}) {
    if (identical(_earlyFor, t)) return _early;
    _earlyFor = t;
    _policy.focus = _focus;
    return _early = _policy.onTranscript(
      t.text,
      source: t.source,
      isFinal: t.isFinal,
      settled: t.settled,
      formOpen: formOpen,
    );
  }

  void _armSettle(VoiceTranscript t) {
    _settle?.cancel();
    if (!SpeechEngine.onPhone || t.settled || t.isFinal) return;
    _settle = Timer(const Duration(milliseconds: 450), () {
      if (_utteranceDone) return;
      unawaited(
        onTranscript(
          VoiceTranscript(
            t.text,
            isFinal: false,
            source: t.source,
            settled: true,
          ),
        ),
      );
    });
  }

  /// Call on talk-key down.
  Future<void> beginUtterance() async {
    _acted = false;
    _fieldsBefore = null;
    _fieldsSent = null;
    _answeredLive = null;
    // A fresh command starts with a clean response line; with a form or a
    // question open, what's been understood so far stays as context.
    if (_open == null && asking.value == null) understood.value = null;
    _shiftBase =
        _open == VoiceIntent.reschedule && _date != null && _time != null
        ? DateTime(
            _date!.year,
            _date!.month,
            _date!.day,
            _time!.hour,
            _time!.minute,
          )
        : null;
    _fastTook = null;
    _policy.reset();
    _pickStable.reset();
    _earlyFor = null;
    _settle?.cancel();
    _utteranceDone = false;
    _openedNow = null;
    _formOpenedNow = false;
    if (_notesNow != null) {
      _notesBefore = _joinNotes(_notesBefore, _notesNow!);
      _notesNow = null;
    }
    // Before anything is waited for: a screen's name may be the first word.
    _prepareGate();
    try {
      _patients = await _ref.read(patientsStreamProvider.future);
    } catch (_) {
      _patients = _ref.read(patientsStreamProvider).value ?? const [];
    }
    _nameSounds = null;
    _policy.patients = _patients;
    SpeechEngine.instance.hints = [
      for (final p in _patients) p.fullName.trim(),
    ];
    unawaited(_prepareSupplies());
    final added = _focusName?.toLowerCase();
    if (added != null) {
      final p = _patients
          .where((p) => p.fullName.trim().toLowerCase() == added)
          .firstOrNull;
      if (p != null) {
        _focus = p;
        _lastAction = (
          kind: 'added',
          who: p.fullName,
          visitId: null,
          patientId: p.id,
          oldStart: null,
        );
      }
      _focusName = null;
    }
    try {
      _upcoming = await _ref.read(upcomingVisitsProvider.future);
    } catch (_) {}
  }

  Future<void> onTranscript(VoiceTranscript t) async {
    VoiceTiming.transcript(t);
    SpeechEngine.instance.finishSoon = false;
    // A consultation the scribe is writing down, not a command.
    if (t.dictation || VoiceBus.perioListening.value) return;
    // Hindi, Tamil, Marathi… or a mix: from here on in the parsers' words.
    final said = plainSpeech(
      t.text,
      names: () => _nameSounds ??= nameSounds(_patients.map((p) => p.fullName)),
    );
    if (said != t.text) t = t.withText(said);
    // An inventory item, payment or invoice form: everything said goes
    // into it, read once the doctor stops.
    final form = _fieldsForm;
    if (form != null) {
      await _onFieldsTranscript(form, t);
      return;
    }
    if (VoiceBus.openKind.value == _taskKind) {
      _onTaskTranscript(t);
      return;
    }
    if (t.source == 'fast') {
      // Nothing from the quick lane after the final words.
      if (_utteranceDone) return;
      _armSettle(t);
      await _onFastTranscript(t);
    } else {
      if (t.isFinal) {
        _utteranceDone = true;
        _settle?.cancel();
      } else {
        if (_utteranceDone) return;
        _armSettle(t);
      }
      await _onAccurateTranscript(t);
    }
  }

  /// Answers the open question with option [index] (said or tapped).
  Future<void> pickChoice(int index) async {
    final q = asking.value;
    if (q == null || index < 0 || index >= q.options.length) return;
    asking.value = null;
    _acted = true;
    understood.value = q.options[index].label;
    await q.onPick(index);
  }

  /// Whether an open form or dialog can be confirmed right now.
  bool get canConfirm => _open != null || VoiceBus.openKind.value != null;

  /// Confirms the active form or action (called when doctor says "confirm"
  /// or presses the Enter key).
  void confirm() {
    if (_fieldsForm != null) {
      _confirmFields();
      return;
    }
    final kind = VoiceBus.openKind.value;
    if (kind == _taskKind) return _confirmTask();
    if (_open == null && kind != null) _adopt(kind);
    if (_open != null) {
      _confirm();
    }
  }

  /// The screen showing, for the gate: a tab, or a patient's page.
  int? _gateScreen() {
    if (_ref.read(shellNavigatorProvider) != null) {
      final tab = _ref.read(shellCurrentTabProvider);
      return tab == DesktopTab.patients &&
              _ref.read(patientsListControllerProvider).detailsId != null
          ? kGatePatientPage
          : tab;
    }
    return switch (_ref.read(mobileCurrentTabProvider)) {
      MobileTab.home => DesktopTab.dashboard,
      MobileTab.schedule => DesktopTab.appointments,
      MobileTab.patients => DesktopTab.patients,
      MobileTab.more =>
        _ref.read(mobileRevenueOpenProvider) ? DesktopTab.revenue : null,
      _ => null,
    };
  }

  void _onFormKind() {
    if (VoiceBus.openKind.value != null || !_adopted) return;
    _adopted = false;
    _open = null;
    _patient = null;
    ready.value = false;
    hint.value = null;
  }

  void _onMissing() {
    final missing = VoiceBus.missing.value;
    hint.value = (_open == null && _fieldsForm == null) || missing.isEmpty
        ? null
        : 'Still need: ${missing.join(', ')}';
    _updateReady();
  }

  void _onRefused() {
    final missing = VoiceBus.missing.value;
    if (_open == null || missing.isEmpty) return;
    understood.value = "Can't save yet · say the ${missing.join(', ')}";
  }

  void _updateReady() {
    final complete = VoiceBus.missing.value.isEmpty;
    ready.value = switch (_open) {
      VoiceIntent.addPatient => complete && _newName != null,
      VoiceIntent.addAppointment => complete && _date != null && _time != null,
      VoiceIntent.reschedule => _date != null || _time != null,
      VoiceIntent.editPatient => complete,
      _ => false,
    };
  }

  DateTime? get _startTime {
    if (_date == null && _time == null) return null;
    final d = _date ?? DateTime.now().add(const Duration(days: 1));
    final t = _time ?? const TimeOfDay(hour: 10, minute: 0);
    return DateTime(d.year, d.month, d.day, t.hour, t.minute);
  }

  static String? _digits(String? phone) {
    if (phone == null) return null;
    var d = phone.replaceAll(RegExp(r'\D'), '');
    if (d.length == 12 && d.startsWith('91')) d = d.substring(2);
    if (d.length == 11 && d.startsWith('0')) d = d.substring(1);
    return d.length >= 10 ? d : null;
  }

  /// Which patient "the last / next / newest patient" means, if said:
  /// 'last' (last seen), 'next' (next booked) or 'newest' (last added).
  static String? _patientRef(String text) => EarlyActionPolicy.patientRef(text);

  static bool _isUndo(String text) {
    final s = text.toLowerCase();
    return RegExp(r'\b(undo|revert)\b').hasMatch(s) ||
        s.contains('take that back') ||
        s.contains('reverse that');
  }

  static String _joinNotes(String a, String b) => joinBulletNotes(a, b);

  static String _label(VoiceIntent i) => switch (i) {
    VoiceIntent.openPatient => 'Open patient',
    VoiceIntent.addPatient => 'Add patient',
    VoiceIntent.addAppointment => 'Add appointment',
    VoiceIntent.reschedule => 'Reschedule',
    VoiceIntent.editPatient => 'Edit patient',
    VoiceIntent.cancelAppointment => 'Cancel appointment',
    VoiceIntent.markDone => 'Mark done',
    VoiceIntent.markMissed => 'Mark no-show',
    VoiceIntent.recordPayment => 'Record payment',
    VoiceIntent.addNote => 'Add note',
    VoiceIntent.deletePatient => 'Delete patient',
    VoiceIntent.deleteFile => 'Delete file',
    VoiceIntent.startConsultation => 'Start consultation',
    _ => '',
  };

  static String _fmtTime(TimeOfDay t) =>
      DateFormat('h:mm a').format(DateTime(2000, 1, 1, t.hour, t.minute));

  static String _title(String w) =>
      w.isEmpty ? w : w[0].toUpperCase() + w.substring(1);

  void dispose() {
    _aiAgent.dispose();
    asking.dispose();
    VoiceBus.missing.removeListener(_onMissing);
    VoiceBus.refused.removeListener(_onRefused);
    VoiceBus.openKind.removeListener(_onFormKind);
    _saveCheck?.cancel();
    _settle?.cancel();
    understood.dispose();
    ready.dispose();
    hint.dispose();
  }
}
