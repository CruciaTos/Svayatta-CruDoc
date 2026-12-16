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

import 'package:doctor_management_app/features/voice/domain/early_action.dart';
import 'package:doctor_management_app/features/voice/domain/fast_intent_gate.dart';
import 'package:doctor_management_app/features/voice/domain/name_matcher.dart';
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

  /// Quick-lane partials only arrive when the text changes, so a keyword
  /// said last never gets a second one. 250 ms with nothing newer counts as
  /// the same words, settled (phone only; the end of the utterance sends the
  /// same).
  Timer? _settle;

  /// The accurate final words came: the quick lane has nothing more to say.
  bool _utteranceDone = false;

  void _armSettle(VoiceTranscript t) {
    _settle?.cancel();
    if (!SpeechEngine.onPhone || t.settled || t.isFinal) return;
    _settle = Timer(const Duration(milliseconds: 250), () {
      if (_utteranceDone) return;
      unawaited(
        onTranscript(
          VoiceTranscript(
            t.text,
            isFinal: false,
            source: 'fast',
            settled: true,
          ),
        ),
      );
    });
  }

  /// Call on talk-key down.
  Future<void> beginUtterance() async {
    _acted = false;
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
    try {
      _patients = await _ref.read(patientsStreamProvider.future);
    } catch (_) {
      _patients = _ref.read(patientsStreamProvider).value ?? const [];
    }
    _policy.patients = _patients;
    SpeechEngine.instance.hints = [
      for (final p in _patients) p.fullName.trim(),
    ];
    _prepareGate();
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
    // A consultation the scribe is writing down, not a command.
    if (t.dictation || VoiceBus.perioListening.value) return;
    // An inventory item, payment or invoice form: everything said goes
    // into it, read once the doctor stops.
    final form = _fieldsForm;
    if (form != null) {
      await _onFieldsTranscript(form, t);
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
      }
      await _onAccurateTranscript(t);
    }
  }

  /// FAST STREAM (base.en, ~60ms):
  /// High-speed intent detection, navigation, and immediate form opening.
  Future<void> _onFastTranscript(VoiceTranscript t) async {
    final cmd = VoiceCommand.parse(t.text, DateTime.now());

    // A voice-ready form the doctor opened by hand: adopt it.
    final kind = VoiceBus.openKind.value;
    if (_open == null && kind != null) _adopt(kind);

    // With a form open, a question on the pill (a spelling) is answered first.
    final pendingAsk = asking.value;
    if (_open != null && pendingAsk != null) {
      final i = _matchChoice(pendingAsk, cmd, t.text);
      if (i != null) return;
    }

    if (_open != null) {
      if (_switchTo != null) return;
      if (!_switchedPatient(cmd, false)) {
        // Fast stream only signals live speech / field mentions for UI dissolution.
        // Field values (names, phones, etc.) are populated by the accurate stream.
        VoiceBus.emit(VoiceFill(isFinal: false, rawText: t.text));
      }
      return;
    }

    // Any other dialog or sheet with inputs: what's said goes into it once
    // the accurate pass is final, so nothing opens behind it meanwhile.
    if (_otherForm()?.inPopup ?? false) return;

    if (_acted) return;

    // An answer to the question on the pill ("this month", "the second one", "yes").
    final question = asking.value;
    if (question != null) {
      const newCommand = {
        VoiceIntent.addPatient,
        VoiceIntent.addAppointment,
        VoiceIntent.reschedule,
        VoiceIntent.editPatient,
        VoiceIntent.openPatient,
      };
      final i = newCommand.contains(cmd.intent)
          ? null
          : _matchChoice(question, cmd, t.text);
      if (i != null) return;
    }

    if (_tryNavigate(t, cmd)) return;

    // The phone's quick model is weaker: a patient only opens from a sure
    // name said on two partials in a row; anything else waits for Sarvam's
    // words (see [EarlyActionPolicy]).
    if (SpeechEngine.onPhone && !_decide(t).acts) return;

    // "Rahul Patel tomorrow at 5" with no verb is a booking.
    var intent = cmd.intent;
    if (intent == VoiceIntent.none &&
        cmd.name.isNotEmpty &&
        (cmd.date != null || cmd.time != null) &&
        EarlyActionPolicy.nameStartsUtterance(t.text, cmd.name)) {
      intent = VoiceIntent.addAppointment;
    }
    // "The last patient", "the next patient" on their own: open them.
    if (intent == VoiceIntent.none && _patientRef(t.text) != null) {
      intent = (cmd.date != null || cmd.time != null)
          ? VoiceIntent.addAppointment
          : VoiceIntent.openPatient;
    }

    // "Nah, make it today 6 pm", "book his appointment to Friday" right after a booking.
    final recent = _recent;
    if (recent != null && _changesRecent(cmd, intent, t.text, recent)) {
      _acted = true;
      _focus = recent.patient;
      _formOpenedNow = true;
      _start(VoiceIntent.reschedule, recent.patient);
      await _openReschedule(recent.patient, visitId: recent.visitId, cmd: cmd);
      return;
    }

    // "His email is …", "her phone number is …" about the patient in focus.
    if (intent == VoiceIntent.none &&
        cmd.name.isEmpty &&
        _focus != null &&
        _refersBack(t.text, VoiceIntent.editPatient) &&
        (cmd.phone != null ||
            cmd.email != null ||
            cmd.dateOfBirth != null ||
            cmd.age != null ||
            cmd.notes != null ||
            cmd.conditions.isNotEmpty)) {
      intent = VoiceIntent.editPatient;
    }

    switch (intent) {
      case VoiceIntent.none:
      case VoiceIntent.confirm:
      case VoiceIntent.cancel:
        return;
      case VoiceIntent.cancelAppointment:
        await _askCancel(cmd, t);
      case VoiceIntent.markDone:
      case VoiceIntent.markMissed:
      case VoiceIntent.recordPayment:
      case VoiceIntent.addNote:
        await _withPatient(cmd, intent, false, t.text);
      case VoiceIntent.deletePatient:
      case VoiceIntent.deleteFile:
        return;
      case VoiceIntent.startConsultation:
        await _startConsultationVoice(cmd, t);
      case VoiceIntent.editPatient:
        await _withPatient(cmd, intent, false, t.text);
      case VoiceIntent.addPatient:
        _acted = true;
        _start(VoiceIntent.addPatient, null);
        _fill(cmd, isFinal: false, rawText: t.text);
        _track(
          showDesktopAddEditPatientDialog(
            _context(),
            repository: _ref.read(patientRepositoryProvider),
          ).then((saved) => saved == true),
        );
      case VoiceIntent.openPatient:
        await _withPatient(cmd, intent, false, t.text);
      case VoiceIntent.addAppointment:
      case VoiceIntent.reschedule:
        await _withPatient(cmd, intent, false, t.text);
    }
  }

  /// ACCURATE STREAM (large-v3-turbo, ~260ms partials + final pass):
  /// High-precision field values (name, phone, date, time, reason) and final saving.
  Future<void> _onAccurateTranscript(VoiceTranscript t) async {
    final cmd = VoiceCommand.parse(t.text, DateTime.now());
    _finalText = t.isFinal ? t.text : null;

    // "Stop listening" turns hands-free off.
    if (RegExp(
      r'\b(stop listening|turn off hands ?free|hands ?free off|go to sleep|stop hands ?free)\b',
    ).hasMatch(t.text.toLowerCase())) {
      if (t.isFinal) {
        await SpeechEngine.instance.setHandsFree(false);
        understood.value = 'Hands-free off';
      }
      return;
    }

    // A voice-ready form the doctor opened by hand: adopt it.
    final kind = VoiceBus.openKind.value;
    if (_open == null && kind != null) _adopt(kind);

    // With a question or ask-card showing on the pill:
    final pendingAsk = asking.value;
    if (pendingAsk != null) {
      // If the ask-card was for a name disambiguation tie, check if the cleaner
      // accurate transcription resolves it automatically without requiring tap:
      if (cmd.name.isNotEmpty) {
        final match = matchPatient(cmd.name, _patients);
        if (match.isSure) {
          asking.value = null;
          if (_open != null) {
            if (_patient?.id != match.best!.id) {
              _patient = match.best;
              _focus = match.best;
              understood.value = '${_label(_open!)} · ${match.best!.fullName}';
            }
          } else {
            var intent = cmd.intent;
            if (intent == VoiceIntent.none &&
                (cmd.date != null || cmd.time != null)) {
              intent = VoiceIntent.addAppointment;
            } else if (intent == VoiceIntent.none) {
              intent = VoiceIntent.openPatient;
            }
            final opened = await _actOn(cmd, intent, match.best!, t.isFinal);
            if (opened &&
                t.isFinal &&
                intent != VoiceIntent.openPatient &&
                cmd.confirmAtEnd) {
              unawaited(_confirmWhenReady());
            }
            return;
          }
        }
      }

      // Check if user answered the question ("the second one", "yes", etc.)
      final i = _matchChoice(pendingAsk, cmd, t.text);
      if (i != null) {
        if (t.isFinal ||
            (pendingAsk.early && _pickStable.confirm('pick|$i', fast: false))) {
          await pickChoice(i);
        }
        return;
      }
      if (t.isFinal) asking.value = null;
    }

    if (_open != null) {
      if (_switchTo != null) return;
      final early = _decide(t, formOpen: true);
      if (t.isFinal && cmd.intent == VoiceIntent.confirm) {
        _confirm();
      } else if (t.isFinal && cmd.intent == VoiceIntent.cancel) {
        VoiceBus.emit(const VoiceCancel());
      } else if (!_switchedPatient(
        cmd,
        t.isFinal,
        to: early.kind == EarlyKind.switchPatient ? early.patient : null,
      )) {
        // High accuracy progressive field fill
        _fill(cmd, isFinal: t.isFinal, rawText: t.text);
        if (t.isFinal) {
          if (cmd.confirmAtEnd) {
            unawaited(_confirmWhenReady());
          }
          _askSpelling();
        }
      }
      return;
    }

    // Fields tucked behind "+" aren't built, so voice couldn't fill them.
    if (t.isFinal && !_acted && CruMoreFields.openAll()) {
      await WidgetsBinding.instance.endOfFrame;
    }
    final form = _otherForm();
    if (form != null &&
        (form.inPopup ||
            (_isUndo(t.text) && _forms.canUndo) ||
            form.fields.any(
              (f) => VoiceFormFiller.mentions(t.text, f.label),
            ))) {
      if (t.isFinal && !_acted) {
        _acted = true;
        await _fillOtherForm(form, t.text, cmd);
      }
      return;
    }

    if (!_acted && _isUndo(t.text)) {
      if (t.isFinal) {
        _acted = true;
        await _undo();
      }
      return;
    }

    if (_acted) {
      // The accurate final pass heard a different patient than the quick
      // live pass that opened this one: open the right one.
      // Later words (a partial heard twice on the phone, or the final)
      // resolved to someone else: open them instead. The final wins.
      final opened = _openedNow;
      final early = _decide(t);
      var to = early.kind == EarlyKind.switchPatient ? early.patient : null;
      if (to == null && t.isFinal && cmd.name.isNotEmpty) {
        final m = matchPatient(cmd.name, _patients);
        if (m.isSure) to = m.best;
      }
      if (opened != null && to != null && to.id != opened.id) {
        _openedNow = to;
        _focus = to;
        understood.value = t.isFinal
            ? 'Opened ${to.fullName}'
            : 'Opening ${to.fullName}…';
        DashboardActions.openPatient(_context(), to);
      }
      return;
    }

    // Fast stream didn't act: fall back to executing from accurate stream
    final question = asking.value;
    if (question != null) {
      const newCommand = {
        VoiceIntent.addPatient,
        VoiceIntent.addAppointment,
        VoiceIntent.reschedule,
        VoiceIntent.editPatient,
        VoiceIntent.openPatient,
      };
      final i = newCommand.contains(cmd.intent)
          ? null
          : _matchChoice(question, cmd, t.text);
      if (i != null) {
        if (t.isFinal ||
            (question.early && _pickStable.confirm('pick|$i', fast: false))) {
          await pickChoice(i);
        }
        return;
      }
      if (t.isFinal) asking.value = null;
    }

    if (_tryNavigate(t, cmd)) return;

    var intent = cmd.intent;
    if (intent == VoiceIntent.none &&
        cmd.name.isNotEmpty &&
        (cmd.date != null || cmd.time != null) &&
        EarlyActionPolicy.nameStartsUtterance(t.text, cmd.name)) {
      intent = VoiceIntent.addAppointment;
    }
    if (intent == VoiceIntent.none && _patientRef(t.text) != null) {
      intent = (cmd.date != null || cmd.time != null)
          ? VoiceIntent.addAppointment
          : VoiceIntent.openPatient;
    }

    final recent = _recent;
    if (recent != null && _changesRecent(cmd, intent, t.text, recent)) {
      _acted = true;
      _focus = recent.patient;
      _formOpenedNow = true;
      _start(VoiceIntent.reschedule, recent.patient);
      final opened = await _openReschedule(
        recent.patient,
        visitId: recent.visitId,
        cmd: cmd,
      );
      if (opened && t.isFinal && cmd.confirmAtEnd) {
        unawaited(_confirmWhenReady());
      }
      return;
    }

    if (intent == VoiceIntent.none &&
        cmd.name.isEmpty &&
        _focus != null &&
        _refersBack(t.text, VoiceIntent.editPatient) &&
        (cmd.phone != null ||
            cmd.email != null ||
            cmd.dateOfBirth != null ||
            cmd.age != null ||
            cmd.notes != null ||
            cmd.conditions.isNotEmpty)) {
      intent = VoiceIntent.editPatient;
    }

    switch (intent) {
      case VoiceIntent.none:
        final knownName =
            cmd.name.isNotEmpty &&
            matchPatient(cmd.name, _patients).score >= 0.6;
        if (t.isFinal && !knownName) {
          _acted = true;
          if (!await _semanticNavigate(t.text)) {
            unawaited(_aiAgent.handle(t.text));
          }
        }
        return;
      case VoiceIntent.confirm:
      case VoiceIntent.cancel:
        return;
      case VoiceIntent.cancelAppointment:
        await _askCancel(cmd, t);
      case VoiceIntent.markDone:
      case VoiceIntent.markMissed:
      case VoiceIntent.recordPayment:
      case VoiceIntent.addNote:
        await _withPatient(cmd, intent, t.isFinal, t.text);
      case VoiceIntent.deletePatient:
        await _deletePatientVoice(cmd, t);
      case VoiceIntent.deleteFile:
        await _deleteFileVoice(cmd, t);
      case VoiceIntent.startConsultation:
        await _startConsultationVoice(cmd, t);
      case VoiceIntent.editPatient:
        final opened = await _withPatient(cmd, intent, t.isFinal, t.text);
        if (opened && t.isFinal && cmd.confirmAtEnd) {
          unawaited(_confirmWhenReady());
        }
      case VoiceIntent.addPatient:
        _acted = true;
        _start(VoiceIntent.addPatient, null);
        _fill(cmd, isFinal: t.isFinal, rawText: t.text);
        _track(
          showDesktopAddEditPatientDialog(
            _context(),
            repository: _ref.read(patientRepositoryProvider),
          ).then((saved) => saved == true),
        );
        if (t.isFinal) {
          if (cmd.confirmAtEnd) {
            unawaited(_confirmWhenReady());
          }
          _askSpelling();
        }
      case VoiceIntent.openPatient:
        await _withPatient(cmd, intent, t.isFinal, t.text);
      case VoiceIntent.addAppointment:
      case VoiceIntent.reschedule:
        final opened = await _withPatient(cmd, intent, t.isFinal, t.text);
        if (opened && t.isFinal && cmd.confirmAtEnd) {
          unawaited(_confirmWhenReady());
        }
    }
  }

  /// "...no, Rahul Shah" while a booking for someone else is open: reopen
  /// the same form for the right patient, keeping what was said.
  Patient? _switchTo;

  /// [to]: [EarlyActionPolicy] saw later words resolve to someone else than
  /// the patient this form was opened for (also for Edit patient).
  bool _switchedPatient(VoiceCommand cmd, bool isFinal, {Patient? to}) {
    final booking =
        _open == VoiceIntent.addAppointment || _open == VoiceIntent.reschedule;
    if (!booking && !(to != null && _open == VoiceIntent.editPatient)) {
      return false;
    }
    var next = to;
    if (next == null) {
      final selfCorrect = isFinal && _formOpenedNow;
      if (!(cmd.corrected || selfCorrect) || cmd.name.isEmpty) return false;
      final m = matchPatient(cmd.name, _patients);
      if (!m.isSure) return false;
      next = m.best;
    }
    if (next == null || next.id == _patient?.id) return false;
    _date = cmd.date ?? _date;
    _time = cmd.time ?? _time;
    _switchTo = next;
    _focus = next;
    understood.value = '${_label(_open!)} · ${next.fullName}';
    VoiceBus.emit(const VoiceCancel());
    return true;
  }

  /// Saves once the form is on screen and has taken what was said.
  Future<void> _confirmWhenReady() async {
    for (var i = 0; i < 60 && !VoiceBus.formReady.value; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 25));
    }
    await Future<void>.delayed(const Duration(milliseconds: 50));
    if (_open != null) _confirm();
  }

  // ── Careful reading ──────────────────────────────────────────────────

  final _ai = VoiceFormAi.instance;

  /// The careful reading of the last utterance, while it runs. Saving
  /// waits for it, so "…and confirm" saves the corrected values.
  Future<void>? _reading;
  int _readingId = 0;

  /// The accurate final words of the utterance being handled.
  String? _finalText;

  /// Reads [text] for the open patient or appointment form and sends the
  /// result as a corrected fill. [rule] is what the keyword rules made of
  /// it; Gemini's values win, the rules' fill the gaps, and if Gemini
  /// can't answer the rules' fill is re-sent as final.
  void _readCarefully(VoiceCommand rule, String text) {
    final open = _open;
    final form = switch (open) {
      VoiceIntent.addPatient || VoiceIntent.editPatient => VoiceForm.patient,
      VoiceIntent.addAppointment ||
      VoiceIntent.reschedule => VoiceForm.appointment,
      _ => null,
    };
    if (open == null || form == null || text.trim().isEmpty) return;
    final id = ++_readingId;
    final run = () async {
      final ai = await _ai.read(
        form,
        text,
        now: DateTime.now(),
        current: VoiceBus.formValues?.call() ?? const {},
      );
      if (id != _readingId || _open != open) return;
      final cmd = ai == null ? rule : _withAi(rule, ai, form);
      _fill(cmd, isFinal: true, rawText: text, corrected: true);
    }();
    _reading = run.whenComplete(() {
      if (id == _readingId) _reading = null;
    });
  }

  /// [rule] with Gemini's reading laid over it.
  VoiceCommand _withAi(
    VoiceCommand rule,
    Map<String, dynamic> ai,
    VoiceForm form,
  ) {
    final patient = form == VoiceForm.patient;
    final time = AiValue.time(ai['time']);
    final first = AiValue.str(ai['firstName']);
    final last = AiValue.str(ai['lastName']);
    return VoiceCommand(
      intent: rule.intent,
      // Left-over words are only a name when Gemini found none: "her
      // phone is…" mustn't rename anyone.
      name: patient ? '' : rule.name,
      corrected: rule.corrected,
      confirmAtEnd: rule.confirmAtEnd,
      otherNames: rule.otherNames,
      firstName: patient ? first : rule.firstName,
      lastName: patient ? last : rule.lastName,
      date: AiValue.date(ai['date']) ?? rule.date,
      time: time == null
          ? rule.time
          : TimeOfDay(hour: time.$1, minute: time.$2),
      age: AiValue.integer(ai['age']) ?? rule.age,
      dateOfBirth: AiValue.date(ai['dateOfBirth']) ?? rule.dateOfBirth,
      gender: AiValue.str(ai['gender']) ?? rule.gender,
      phone: _digits(AiValue.str(ai['phone'])) ?? rule.phone,
      email: AiValue.str(ai['email']) ?? rule.email,
      conditions: patient ? AiValue.strings(ai['conditions']) : const [],
      notes: switch (AiValue.str(ai['notes'])) {
        final n? => n.startsWith('•') ? n : '• $n',
        null => rule.notes,
      },
      balance: AiValue.number(ai['balance']) ?? rule.balance,
      reason:
          AiValue.str(ai['reason']) ??
          rule.reason ??
          (patient || rule.conditions.isEmpty
              ? null
              : rule.conditions.join(', ')),
      durationMinutes:
          AiValue.integer(ai['durationMinutes']) ?? rule.durationMinutes,
      homeVisit: AiValue.boolean(ai['homeVisit']) ?? rule.homeVisit,
      address: AiValue.str(ai['address']) ?? rule.address,
      sendWhatsApp: AiValue.boolean(ai['sendWhatsApp']) ?? rule.sendWhatsApp,
      addToQueue: AiValue.boolean(ai['addToQueue']) ?? rule.addToQueue,
      slot: time != null ? null : AiValue.str(ai['slot']) ?? rule.slot,
      phoneEnding: rule.phoneEnding,
      shiftMinutes: AiValue.integer(ai['shiftMinutes']) ?? rule.shiftMinutes,
      payment: rule.payment,
    );
  }

  static String? _digits(String? phone) {
    if (phone == null) return null;
    var d = phone.replaceAll(RegExp(r'\D'), '');
    if (d.length == 12 && d.startsWith('91')) d = d.substring(2);
    if (d.length == 11 && d.startsWith('0')) d = d.substring(1);
    return d.length >= 10 ? d : null;
  }

  // ── Forms filled by reading: inventory item, payment, invoice ─────────

  static const _fieldsKinds = {'item', 'transaction', 'invoice'};

  VoiceForm? get _fieldsForm {
    final kind = VoiceBus.openKind.value;
    return _fieldsKinds.contains(kind) ? VoiceForm.ofKind(kind) : null;
  }

  Future<void> _onFieldsTranscript(VoiceForm form, VoiceTranscript t) async {
    // Live words only show that it's listening; the form fills from the
    // accurate final words.
    if (!t.isFinal || t.source == 'fast') return;
    final s = t.text.toLowerCase();
    if (RegExp(
      r'\b(stop listening|turn off hands ?free|hands ?free off|go to sleep|stop hands ?free)\b',
    ).hasMatch(s)) {
      await SpeechEngine.instance.setHandsFree(false);
      understood.value = 'Hands-free off';
      return;
    }
    final cmd = VoiceCommand.parse(t.text, DateTime.now());
    switch (cmd.intent) {
      case VoiceIntent.confirm:
        _confirmFields();
      case VoiceIntent.cancel:
        VoiceBus.emit(const VoiceCancel());
        understood.value = null;
      default:
        _fillFields(form, t.text, thenSave: cmd.confirmAtEnd);
    }
  }

  /// Reads [text] into the [form] on screen (or about to open).
  void _fillFields(VoiceForm form, String text, {bool thenSave = false}) {
    final id = ++_readingId;
    final label = _formLabel(form);
    understood.value = '$label · reading…';
    final run = () async {
      // Opened by this utterance: let it come up, so its lists and
      // values go along with the words.
      for (var i = 0; i < 40 && _fieldsForm != form; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 25));
      }
      final ai = await _ai.read(
        form,
        text,
        now: DateTime.now(),
        current: VoiceBus.formValues?.call() ?? const {},
        choices: VoiceBus.formChoices?.call() ?? const {},
      );
      if (id != _readingId) return;
      if (ai == null) {
        understood.value = "$label · couldn't read that, try again or type it";
        return;
      }
      final values = {
        for (final e in ai.entries)
          if (_isSaid(e.value)) e.key: e.value,
      };
      if (values.isEmpty) {
        understood.value = '$label · no details heard';
        return;
      }
      VoiceBus.emit(VoiceFields(values));
      understood.value = [label, ..._summary(values)].join(' · ');
      if (thenSave) {
        await Future<void>.delayed(const Duration(milliseconds: 100));
        _reading = null;
        _confirmFields();
      }
    }();
    _reading = run.whenComplete(() {
      if (id == _readingId) _reading = null;
    });
  }

  static bool _isSaid(Object? v) => switch (v) {
    null => false,
    String() => v.trim().isNotEmpty && v.trim().toLowerCase() != 'null',
    List() => v.isNotEmpty,
    _ => true,
  };

  void _confirmFields() {
    final reading = _reading;
    if (reading != null) {
      understood.value = 'Saving after reading…';
      unawaited(reading.then((_) => _confirmFields()));
      return;
    }
    if (_fieldsForm == null) return;
    if (VoiceBus.missing.value.isNotEmpty) {
      understood.value =
          "Can't save yet · say the ${VoiceBus.missing.value.join(', ')}";
      return;
    }
    understood.value = 'Saving…';
    VoiceBus.emit(const VoiceConfirm());
  }

  static String _formLabel(VoiceForm form) => switch (form) {
    VoiceForm.item => 'Add item',
    VoiceForm.transaction => 'Payment',
    VoiceForm.invoice => 'Invoice',
    VoiceForm.patient => 'Patient',
    VoiceForm.appointment => 'Appointment',
  };

  static const _money = {'amount', 'unitPrice', 'discount'};

  /// "Paracetamol 500mg · 100 · ₹2", for the strip.
  static List<String> _summary(Map<String, dynamic> values) => [
    for (final MapEntry(:key, :value) in values.entries)
      switch (value) {
        List() => '${value.length} $key',
        num() when _money.contains(key) =>
          '₹${value % 1 == 0 ? value.toInt() : value}',
        num() => key == 'stock' ? '$value in stock' : '$key $value',
        _ => '$value',
      },
  ];

  /// Returns whether a form was opened.
  Future<bool> _withPatient(
    VoiceCommand cmd,
    VoiceIntent intent,
    bool isFinal,
    String text,
  ) async {
    final label = _label(intent);
    if (cmd.name.isEmpty) {
      // "The last patient", "the next patient", "the newest patient".
      final kind = _patientRef(text);
      if (kind != null) {
        _acted = true;
        final p = await _resolveRef(kind);
        if (p != null) return _actOn(cmd, intent, p, isFinal);
        _acted = false;
        if (isFinal) {
          understood.value = switch (kind) {
            'next' => 'Nobody is booked next',
            'newest' => 'No patients yet',
            _ => 'No patient seen yet',
          };
        }
        return false;
      }
      // "Book him tomorrow", "move her appointment to Friday".
      final focus = _focus;
      if (focus != null && _refersBack(text, intent)) {
        return _actOn(cmd, intent, focus, isFinal);
      }
      // "The patient ending 3210", "number 98765 43210" (not a number
      // being put into their record).
      final ending =
          cmd.phoneEnding ??
          (intent == VoiceIntent.editPatient ? null : cmd.phone);
      if (ending != null) {
        String digits(String s) => s.replaceAll(RegExp(r'\D'), '');
        final hits = _patients
            .where((p) => digits(p.phone).endsWith(ending))
            .toList();
        if (hits.length == 1) return _actOn(cmd, intent, hits.first, isFinal);
        if (isFinal) {
          if (hits.isEmpty) {
            understood.value = 'No patient with a number ending $ending';
          } else {
            _askPatient(hits.take(4).toList(), (p) async {
              await _actOn(cmd, intent, p, true);
            }, early: EarlyActionPolicy.reversible.contains(intent));
          }
        }
        return false;
      }
      // "Mark as done", "paid 500": about whoever was just dealt with.
      const quick = {
        VoiceIntent.markDone,
        VoiceIntent.markMissed,
        VoiceIntent.recordPayment,
        VoiceIntent.addNote,
      };
      if (focus != null && quick.contains(intent)) {
        return _actOn(cmd, intent, focus, isFinal);
      }
      // "New appointment", "book an appointment" with nobody named: the
      // same booking as the New appointment button, starting with who.
      if (intent == VoiceIntent.addAppointment && isFinal) {
        _acted = true;
        understood.value = 'New appointment';
        unawaited(ApptActions.newAppointment(_context(), _ref, day: cmd.date));
        return false;
      }
      understood.value = '$label…';
      return false;
    }
    final match = matchPatient(cmd.name, _patients);
    if (!match.isSure && match.runnerUp != null) {
      // Several fit. Said which ("the 34-year-old", "ending 3210"), or one
      // of them is who the doctor was just dealing with: go ahead.
      final tied = match.tied.take(4).toList();
      final chosen =
          _pickDetail(cmd, text, tied, inline: true) ??
          tied.where((p) => p.id == _focus?.id).firstOrNull;
      if (chosen != null) return _actOn(cmd, intent, chosen, isFinal);
    }
    if (!match.isSure) {
      // Keep listening; only ask once the doctor has finished.
      final q = cmd.name.toLowerCase();
      final hits = _patients
          .where((p) => p.fullName.toLowerCase().contains(q))
          .length;
      if (!isFinal) {
        understood.value = '$label…';
      } else if (intent == VoiceIntent.openPatient && hits > 2) {
        await _showPatientSearch(q, hits);
      } else if (match.runnerUp != null) {
        final tied = match.tied.take(4).toList();
        _askPatient(
          tied,
          (p) async {
            final opened = await _actOn(cmd, intent, p, true);
            if (opened &&
                intent != VoiceIntent.openPatient &&
                cmd.confirmAtEnd) {
              unawaited(_confirmWhenReady());
            }
          },
          // Picking only opens a form; a save after it waits for the final.
          early:
              EarlyActionPolicy.reversible.contains(intent) &&
              !cmd.confirmAtEnd,
        );
      } else if (intent == VoiceIntent.openPatient &&
          await _semanticNavigate(text)) {
        // "Show me who owes me money": a place, not a patient.
      } else {
        understood.value = 'No patient called "${cmd.name}"';
      }
      return false;
    }
    return _actOn(cmd, intent, match.best!, isFinal);
  }

  /// Which patient "the last / next / newest patient" means, if said:
  /// 'last' (last seen), 'next' (next booked) or 'newest' (last added).
  static String? _patientRef(String text) => EarlyActionPolicy.patientRef(text);

  Patient? _byId(String id) => _patients.where((p) => p.id == id).firstOrNull;

  /// The patient seen most recently, with when; falls back to the one
  /// added or updated most recently when nobody has been seen yet.
  Future<({Patient patient, DateTime? seen})?> _lastSeen() async {
    try {
      final last = await _ref.read(lastVisitPerPatientProvider.future);
      final seen = last.entries
          .where((e) => _byId(e.key) != null)
          .fold<MapEntry<String, Visit>?>(
            null,
            (best, e) =>
                best == null ||
                    e.value.scheduledStart.isAfter(best.value.scheduledStart)
                ? e
                : best,
          );
      if (seen != null) {
        return (patient: _byId(seen.key)!, seen: seen.value.scheduledStart);
      }
    } catch (_) {}
    if (_patients.isEmpty) return null;
    final p = _patients.reduce(
      (a, b) => a.updatedAt.isAfter(b.updatedAt) ? a : b,
    );
    return (patient: p, seen: null);
  }

  Future<Patient?> _resolveRef(String kind) async {
    switch (kind) {
      case 'newest':
        return _patients.isEmpty
            ? null
            : _patients.reduce(
                (a, b) => a.createdAt.isAfter(b.createdAt) ? a : b,
              );
      case 'next':
        final now = DateTime.now();
        final v = _upcoming
            .where(
              (v) =>
                  v.status == VisitStatus.scheduled &&
                  v.scheduledStart.isAfter(now),
            )
            .firstOrNull;
        return v == null ? null : _byId(v.patientId);
      default:
        return (await _lastSeen())?.patient;
    }
  }

  static final _pronoun = RegExp(
    r'\b(him|her|his|them|their|this patient|that patient|same patient)\b',
  );

  bool _refersBack(String text, VoiceIntent intent) {
    final s = text.toLowerCase();
    return _pronoun.hasMatch(s) ||
        (intent == VoiceIntent.reschedule && RegExp(r'\bit\b').hasMatch(s));
  }

  /// "Shah", "Rahul Shah", "the first one", "the other one".
  /// Puts a question on the pill; it expands with [options].
  void _ask(
    String prompt,
    List<VoiceChoice> options,
    Future<void> Function(int index) onPick, {
    int? Function(VoiceCommand cmd, String text)? match,
    bool early = false,
  }) {
    hint.value = null;
    ready.value = false;
    understood.value = prompt;
    asking.value = VoiceAsk(
      prompt: prompt,
      options: options,
      onPick: onPick,
      match: match,
      early: early,
    );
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

  int? _matchChoice(VoiceAsk q, VoiceCommand cmd, String text) {
    final custom = q.match?.call(cmd, text);
    if (custom != null) return custom;
    // The words as said, plus the parsed name, so a spelled-out answer
    // ("S A M E E R") matches "Sameer".
    final s =
        ' ${text.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), ' ')} ${cmd.name} ';
    for (var i = 0; i < q.options.length; i++) {
      final o = q.options[i];
      for (final w in [o.label.toLowerCase(), ...o.words]) {
        if (s.contains(' $w ')) return i;
      }
    }
    const ordinals = [
      ['first', '1st'],
      ['second', '2nd'],
      ['third', '3rd'],
      ['fourth', '4th'],
    ];
    for (var i = 0; i < q.options.length && i < ordinals.length; i++) {
      if (ordinals[i].any((o) => s.contains(' $o '))) return i;
    }
    return null;
  }

  /// "Which Rahul Patel?" with what tells them apart; [then] runs for the
  /// one said or tapped.
  void _askPatient(
    List<Patient> tied,
    Future<void> Function(Patient) then, {
    bool early = false,
  }) {
    final sameName =
        tied.map((p) => p.fullName.trim().toLowerCase()).toSet().length == 1;
    _ask(
      sameName ? 'Which ${tied.first.fullName}?' : 'Which patient?',
      [for (final p in tied) VoiceChoice(p.fullName, detail: _describe(p))],
      (i) => then(tied[i]),
      match: (cmd, text) {
        final p = _pickDetail(cmd, text, tied);
        return p == null ? null : tied.indexOf(p);
      },
      early: early,
    );
  }

  /// Which of [choices] was meant: "the first one", "the 34-year-old",
  /// "ending 3210", "the older one", "the female one", "the one coming
  /// Friday", or the rest of the name. [inline] is the original command
  /// ("book Rahul Patel, the 34-year-old, …"): only details said on
  /// purpose count there, not stray numbers or dates.
  Patient? _pickDetail(
    VoiceCommand cmd,
    String text,
    List<Patient> choices, {
    bool inline = false,
  }) {
    if (choices.isEmpty) return null;
    Patient? only(Iterable<Patient> it) => it.length == 1 ? it.first : null;
    String digits(String s) => s.replaceAll(RegExp(r'\D'), '');
    final s = ' ${text.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), ' ')} ';

    if (!inline) {
      if (choices.length > 2 && RegExp(r' (third|3rd) ').hasMatch(s)) {
        return choices[2];
      }
      if (RegExp(r' (second|2nd|latter) ').hasMatch(s)) return choices[1];
      if (RegExp(r' (first|1st|former|top) ').hasMatch(s)) return choices.first;
      if (RegExp(r' (last|bottom) ').hasMatch(s)) return choices.last;
      if (choices.length == 2 && RegExp(r' other ').hasMatch(s)) {
        return choices.last;
      }
    }
    final ending =
        cmd.phoneEnding ??
        (inline ? null : RegExp(r' (\d{3,}) ').firstMatch(s)?.group(1));
    if (ending != null) {
      final p = only(choices.where((c) => digits(c.phone).endsWith(ending)));
      if (p != null) return p;
    }
    final age =
        cmd.age ??
        (inline
            ? null
            : int.tryParse(
                RegExp(r' (\d{1,3}) ').firstMatch(s)?.group(1) ?? '',
              ));
    if (age != null) {
      final p = only(choices.where((c) => c.age == age));
      if (p != null) return p;
    }
    if (RegExp(r' (older|elder|oldest|senior) ').hasMatch(s)) {
      return choices.reduce((a, b) => a.age >= b.age ? a : b);
    }
    if (RegExp(r' (younger|youngest|junior) ').hasMatch(s)) {
      return choices.reduce((a, b) => a.age <= b.age ? a : b);
    }
    final gender = cmd.gender;
    if (gender != null) {
      final p = only(
        choices.where((c) => c.gender.toLowerCase() == gender.toLowerCase()),
      );
      if (p != null) return p;
    }
    if (inline) return null;
    final day = cmd.date;
    if (day != null) {
      final p = only(
        choices.where(
          (c) => _upcoming.any(
            (v) =>
                v.patientId == c.id &&
                ApptsBuilder.sameDay(v.scheduledStart, day),
          ),
        ),
      );
      if (p != null) return p;
    }
    if (cmd.name.isEmpty) return null;
    final m = matchPatient(cmd.name, choices);
    return m.best != null && m.score >= 0.5 && m.runnerUp == null
        ? m.best
        : null;
  }

  /// "34 M · ···3210 · next Fri 2 Oct": what tells same-named patients
  /// apart.
  String _describe(Patient p) {
    final phone = p.phone.replaceAll(RegExp(r'\D'), '');
    final next = _upcoming
        .where((v) => v.patientId == p.id && v.status == VisitStatus.scheduled)
        .firstOrNull;
    return [
      [
        '${p.age}',
        if (p.gender.isNotEmpty) p.gender[0].toUpperCase(),
      ].join(' '),
      if (phone.length >= 4) '···${phone.substring(phone.length - 4)}',
      if (next != null)
        'next ${DateFormat('EEE d MMM').format(next.scheduledStart)}',
    ].join(' · ');
  }

  /// Does [intent] for patient [p]. Returns whether a form was opened.
  Future<bool> _actOn(
    VoiceCommand cmd,
    VoiceIntent intent,
    Patient p,
    bool isFinal,
  ) async {
    _acted = true;
    _focus = p;
    switch (intent) {
      case VoiceIntent.openPatient:
        understood.value = isFinal
            ? 'Opened ${p.fullName}'
            : 'Opening ${p.fullName}…';
        _openedNow = p;
        _history.add(_ref.read(shellCurrentTabProvider));
        DashboardActions.openPatient(_context(), p);
        return false;
      case VoiceIntent.addAppointment:
        _formOpenedNow = true;
        _start(VoiceIntent.addAppointment, p);
        _fill(cmd, isFinal: isFinal);
        _openAppointment(p);
        return true;
      case VoiceIntent.reschedule:
        _formOpenedNow = true;
        _start(VoiceIntent.reschedule, p);
        return _openReschedule(p, cmd: cmd);
      case VoiceIntent.editPatient:
        _formOpenedNow = true;
        _start(VoiceIntent.editPatient, p);
        _fill(cmd, isFinal: isFinal);
        _track(
          showDesktopAddEditPatientDialog(
            _context(),
            patient: p,
            repository: _ref.read(patientRepositoryProvider),
          ).then((saved) => saved == true),
        );
        return true;
      case VoiceIntent.markDone:
      case VoiceIntent.markMissed:
      case VoiceIntent.recordPayment:
      case VoiceIntent.addNote:
        // These change records: act on the final words only.
        if (!isFinal) {
          _acted = false;
          understood.value = '${_label(intent)} · ${p.fullName}';
          return false;
        }
        switch (intent) {
          case VoiceIntent.markDone:
            await _setStatus(p, VisitStatus.completed);
          case VoiceIntent.markMissed:
            await _setStatus(p, VisitStatus.missed);
          case VoiceIntent.recordPayment:
            await _askPayment(p, cmd.payment ?? 0);
          default:
            await _addNote(p, cmd.notes ?? '');
        }
        return false;
      default:
        return false;
    }
  }

  // ── Start a consultation ─────────────────────────────────────────────

  /// "Start the session", "start consultation with Rahul", "consulting
  /// with the patient". Runs the same queue steps as the Start consult
  /// button, so the scribe opens just as it does from there.
  Future<void> _startConsultationVoice(
    VoiceCommand cmd,
    VoiceTranscript t,
  ) async {
    // It calls a patient in: only on the final words.
    if (!t.isFinal) {
      understood.value = cmd.name.isEmpty
          ? 'Start consultation…'
          : 'Start consultation · ${cmd.name}';
      return;
    }
    _acted = true;
    if (cmd.name.isNotEmpty) {
      final m = matchPatient(cmd.name, _patients);
      if (m.isSure) return _beginConsultation(m.best!);
      if (m.runnerUp != null) {
        _askPatient(m.tied.take(4).toList(), _beginConsultation);
      } else {
        understood.value = 'No patient called "${cmd.name}"';
      }
      return;
    }
    // "Start his session": whoever voice was just dealing with.
    final focus = _focus;
    if (focus != null && _refersBack(t.text, VoiceIntent.startConsultation)) {
      return _beginConsultation(focus);
    }
    // "Consulting with the patient", "start this session": the patient
    // open on screen, if one is.
    final s = t.text.toLowerCase();
    final detailsId = _ref.read(patientsListControllerProvider).detailsId;
    final onScreen = detailsId == null ? null : _byId(detailsId);
    if (onScreen != null &&
        RegExp(r'\b(the|this|current) patient\b').hasMatch(s)) {
      return _beginConsultation(onScreen);
    }
    // No one named: whoever the queue says is next.
    await _beginConsultation(null);
  }

  /// Calls [p]'s token in (checking them in first if they have none today)
  /// and starts the consultation. With no patient, starts whoever has been
  /// called in, or calls the next in line.
  Future<void> _beginConsultation(Patient? p) async {
    final repo = _ref.read(queueRepositoryProvider);
    // Physiotherapists run several sessions side by side.
    final concurrent = _ref.read(isPhysiotherapyProvider);
    String who(QueueEntry e) =>
        _byId(e.patientId ?? '')?.fullName ?? e.walkInName ?? 'the patient';
    try {
      final today = (await repo.getTodaysQueue())
          .where((e) => !e.isDeleted)
          .toList();

      if (p == null) {
        final called = today
            .where((e) => e.status == QueueStatus.called)
            .firstOrNull;
        if (called != null) {
          await repo.startConsultation(called.id);
          _said('Started consultation · ${who(called)}', called);
          return;
        }
        final inSession = today
            .where((e) => e.status == QueueStatus.inConsultation)
            .toList();
        if (inSession.isNotEmpty && !concurrent) {
          QueueRepository.reannounceConsultation(inSession.first);
          understood.value = 'In consultation · ${who(inSession.first)}';
          return;
        }
        final next = await repo.callNext(allowConcurrent: concurrent);
        await repo.startConsultation(next.id);
        _said('Started consultation · ${who(next)}', next);
        return;
      }

      _focus = p;
      var entry = today
          .where(
            (e) =>
                e.patientId == p.id &&
                (e.status == QueueStatus.waiting || e.isActiveServing),
          )
          .firstOrNull;
      if (entry == null) {
        // Booked for today but not in the queue yet: their visit's token.
        final visits = await _ref.read(todaysVisitsProvider.future);
        final booked = visits
            .where(
              (v) =>
                  v.patientId == p.id &&
                  v.visitType == VisitType.clinic &&
                  v.status == VisitStatus.scheduled,
            )
            .firstOrNull;
        entry = booked != null
            ? await repo.checkInVisit(booked)
            : await repo.checkIn(patientId: p.id);
      }
      switch (entry.status) {
        case QueueStatus.inConsultation:
          QueueRepository.reannounceConsultation(entry);
          understood.value = 'In consultation · ${p.fullName}';
          return;
        case QueueStatus.called:
          break;
        default:
          entry = await repo.callEntry(entry.id, allowConcurrent: concurrent);
      }
      await repo.startConsultation(entry.id);
      _said('Started consultation · ${p.fullName}', entry);
    } on QueueAlreadyServingException catch (e) {
      understood.value =
          'Finish the consultation with ${who(e.activeEntry)} first';
    } on QueueEmptyException {
      understood.value = 'Nobody is waiting in the queue';
    } on QueueException catch (e) {
      understood.value = e.message;
    } catch (e) {
      understood.value = "Couldn't start the consultation: $e";
    }
  }

  void _said(String message, QueueEntry entry) {
    understood.value = message;
    final p = _byId(entry.patientId ?? '');
    if (p != null) _focus = p;
  }

  // ── Quick actions: status, payment, note ─────────────────────────────

  /// Old status or old notes, for undoing 'status' and 'note'.
  String? _undoText;

  Future<void> _setStatus(Patient p, VisitStatus status) async {
    final today = await _ref.read(todaysVisitsProvider.future);
    final visit = today
        .where((v) => v.patientId == p.id && v.status != VisitStatus.cancelled)
        .firstOrNull;
    if (visit == null) {
      understood.value = 'No visit today for ${p.fullName}';
      return;
    }
    final old = visit.status;
    try {
      await _ref.read(visitRepositoryProvider).updateStatus(visit.id, status);
    } catch (e) {
      understood.value = "Couldn't update: $e";
      return;
    }
    _undoText = old.name;
    _lastAction = (
      kind: 'status',
      who: p.fullName,
      visitId: visit.id,
      patientId: p.id,
      oldStart: null,
    );
    understood.value = status == VisitStatus.completed
        ? 'Marked done · ${p.fullName}'
        : 'Marked no-show · ${p.fullName}';
  }

  /// "Rahul paid 500": asks first, then records it on today's visit (or
  /// the last unpaid one).
  Future<void> _askPayment(Patient p, double amount) async {
    if (amount <= 0) {
      understood.value = 'How much did ${p.fullName} pay?';
      return;
    }
    final today = await _ref.read(todaysVisitsProvider.future);
    Visit? visit = today
        .where(
          (v) =>
              v.patientId == p.id &&
              !v.isPaid &&
              v.status != VisitStatus.cancelled,
        )
        .firstOrNull;
    if (visit == null) {
      final last = await _ref.read(lastVisitPerPatientProvider.future);
      final v = last[p.id];
      if (v != null && !v.isPaid) visit = v;
    }
    if (visit == null) {
      understood.value = 'No unpaid visit for ${p.fullName}';
      return;
    }
    final v = visit;
    final money =
        '₹${NumberFormat.decimalPattern('en_IN').format(amount.round())}';
    try {
      await _ref
          .read(visitRepositoryProvider)
          .recordPayment(v.id, amount: amount);
      understood.value = '$money recorded · ${p.fullName}';
    } catch (e) {
      understood.value = "Couldn't record: $e";
    }
  }

  /// "Add a note to his file: allergic to penicillin".
  Future<void> _addNote(Patient p, String note) async {
    if (note.trim().isEmpty) {
      understood.value = 'What should the note say?';
      return;
    }
    final old = (_byId(p.id) ?? p).notes;
    final text = [
      old.trim(),
      note.trim(),
    ].where((s) => s.isNotEmpty).join('\n');
    try {
      await _ref.read(patientRepositoryProvider).updateDoctorsNote(p.id, text);
    } catch (e) {
      understood.value = "Couldn't add the note: $e";
      return;
    }
    _undoText = old;
    _lastAction = (
      kind: 'note',
      who: p.fullName,
      visitId: null,
      patientId: p.id,
      oldStart: null,
    );
    understood.value = 'Note added · ${p.fullName}';
  }

  // ── Spelling of a new patient's name ─────────────────────────────────

  /// Name parts already asked about, so each is asked once.
  final _spellAsked = <String>{};

  /// Ways [word] could be written: as heard, as another patient writes a
  /// name that sounds the same, and the common Indian variants (Samir /
  /// Sameer, Puja / Pooja, Preeti / Priti). Heard first; at most three.
  List<String> _spellings(String word) {
    final w = word.toLowerCase();
    final out = <String>[w];
    void add(String v) {
      if (v != w && v.length > 2 && !out.contains(v)) out.add(v);
    }

    for (final p in _patients) {
      for (final part in p.fullName.toLowerCase().split(' ')) {
        if (soundsAlike(part, w) && part != w) add(part);
      }
    }
    if (w.contains('ee')) add(w.replaceFirst('ee', 'i'));
    if (w.contains('oo')) add(w.replaceFirst('oo', 'u'));
    if (w.contains('aa')) add(w.replaceFirst('aa', 'a'));
    // Preethi / Preeti; not Smith / Smit.
    if (RegExp('th[aeiou]').hasMatch(w)) add(w.replaceFirst('th', 't'));
    // "samir" → "sameer", "sunil" → "suneel": an i before the last
    // consonant; "puja" → "pooja": a u before the last syllable.
    final i = RegExp(r'[^aeiou]i[^aeiou]$').firstMatch(w);
    if (i != null) {
      add('${w.substring(0, i.start + 1)}ee${w.substring(i.start + 2)}');
    }
    final u = RegExp(r'[^aeiou]u[^aeiou]a$').firstMatch(w);
    if (u != null) {
      add('${w.substring(0, u.start + 1)}oo${w.substring(u.start + 2)}');
    }
    return out.take(3).toList();
  }

  /// After a new patient's name is heard, asks how an ambiguous part is
  /// spelled: first name, then surname.
  void _askSpelling() {
    final name = _newName;
    if (_open != VoiceIntent.addPatient || name == null) return;
    if (asking.value != null) return;
    final parts = name.split(' ');
    for (var k = 0; k < parts.length && k < 2; k++) {
      final part = k == 0 ? parts.first : parts.sublist(1).join(' ');
      if (part.contains(' ') || _spellAsked.contains(part.toLowerCase())) {
        continue;
      }
      final options = _spellings(part);
      _spellAsked.add(part.toLowerCase());
      if (options.length < 2) continue;
      final taken = {
        for (final p in _patients)
          for (final w in p.fullName.toLowerCase().split(' ')) w,
      };
      _ask(
        'How is "${_title(part)}" spelled?',
        [
          for (var i = 0; i < options.length; i++)
            VoiceChoice(
              _title(options[i]),
              detail: i == 0
                  ? 'as heard'
                  : taken.contains(options[i])
                  ? 'as another patient writes it'
                  : null,
              words: [options[i]],
            ),
        ],
        (i) async {
          final chosen = _title(options[i]);
          final now = (_newName ?? name).split(' ');
          if (k == 0) {
            now[0] = chosen;
          } else {
            now
              ..removeRange(1, now.length)
              ..add(chosen);
          }
          _newName = now.join(' ');
          VoiceBus.emit(
            VoiceFill(
              firstName: k == 0 ? chosen : null,
              lastName: k == 0 ? null : chosen,
            ),
          );
          understood.value = 'Add patient · $_newName';
          _askSpelling();
        },
      );
      return;
    }
  }

  // ── Forms opened by hand ─────────────────────────────────────────────

  /// Voice is filling a form it didn't open.
  bool _adopted = false;

  void _adopt(String kind) {
    final intent = switch (kind) {
      'addPatient' => VoiceIntent.addPatient,
      'editPatient' => VoiceIntent.editPatient,
      'reschedule' => VoiceIntent.reschedule,
      'appointment' => VoiceIntent.addAppointment,
      // The scribe isn't a form voice fills: it writes down the
      // consultation itself.
      _ => null,
    };
    if (intent == null) return;
    _start(intent, null);
    _adopted = true;
  }

  void _onFormKind() {
    if (VoiceBus.openKind.value != null || !_adopted) return;
    _adopted = false;
    _open = null;
    _patient = null;
    ready.value = false;
    hint.value = null;
  }

  static final _changeCue = RegExp(
    r'\b(nah|no|nope|actually|instead|rather|change|make it|move|shift|'
    r'switch|one thing|wait|sorry|update|put it|keep it)\b',
  );
  static final _bookingRef = RegExp(
    r'\b(his|her|their|that|the|this|same) (appointment|booking|visit|slot)\b',
  );
  static final _another = RegExp(
    r'\b(another|one more|also|second|additional|extra|as well|too|new appointment)\b',
  );

  /// Is [text] changing the booking just made, rather than a new one?
  bool _changesRecent(
    VoiceCommand cmd,
    VoiceIntent intent,
    String text,
    ({Patient patient, String visitId, DateTime at}) r,
  ) {
    if (DateTime.now().difference(r.at) > const Duration(minutes: 15)) {
      return false;
    }
    final s = text.toLowerCase();
    if (_another.hasMatch(s)) return false;
    final changing = _changeCue.hasMatch(s) || _bookingRef.hasMatch(s);
    final timed =
        cmd.date != null ||
        cmd.time != null ||
        cmd.shiftMinutes != null ||
        cmd.slot != null;
    final fits = switch (intent) {
      VoiceIntent.addAppointment => changing,
      VoiceIntent.reschedule => true,
      VoiceIntent.none => changing && timed,
      _ => false,
    };
    if (!fits) return false;
    if (cmd.name.isEmpty) return true;
    final m = matchPatient(cmd.name, _patients);
    return (m.isSure && m.best!.id == r.patient.id) ||
        (m.score >= 0.7 && m.tied.any((p) => p.id == r.patient.id));
  }

  /// "Cancel Rahul's appointment", "nah, cancel it": asks first.
  Future<void> _askCancel(
    VoiceCommand cmd,
    VoiceTranscript t, {
    Patient? chosen,
  }) async {
    if (!t.isFinal) {
      understood.value = 'Cancel appointment…';
      return;
    }
    Patient? p;
    String? visitId;
    final recent = _recent;
    if (chosen != null) {
      p = chosen;
      if (recent != null && recent.patient.id == p.id) {
        visitId = recent.visitId;
      }
    } else if (cmd.name.isNotEmpty) {
      final m = matchPatient(cmd.name, _patients);
      if (!m.isSure) {
        if (m.runnerUp == null) {
          understood.value = 'No patient called "${cmd.name}"';
          return;
        }
        final tied = m.tied.take(4).toList();
        final pick =
            _pickDetail(cmd, t.text, tied, inline: true) ??
            tied.where((c) => c.id == recent?.patient.id).firstOrNull ??
            tied.where((c) => c.id == _focus?.id).firstOrNull;
        if (pick == null) {
          _askPatient(tied, (c) => _askCancel(cmd, t, chosen: c));
          return;
        }
        p = pick;
      } else {
        p = m.best;
      }
      if (recent != null && recent.patient.id == p!.id) {
        visitId = recent.visitId;
      }
    } else if (recent != null) {
      p = recent.patient;
      visitId = recent.visitId;
    } else {
      p = _focus;
    }
    if (p == null) {
      understood.value = 'Whose appointment?';
      return;
    }
    final visits = await _ref.read(upcomingVisitsProvider.future);
    final mine = visits.where((v) => v.patientId == p!.id);
    final visit =
        (visitId == null
            ? null
            : mine.where((v) => v.id == visitId).firstOrNull) ??
        mine.firstOrNull;
    if (visit == null) {
      understood.value = '${p.fullName} has no upcoming appointment';
      return;
    }
    _acted = true;
    _focus = p;
    final who = p;
    _ask(
      'Cancel ${who.fullName}, ${_when(visit.scheduledStart)}?',
      const [
        VoiceChoice(
          'Yes, cancel it',
          words: [
            'yes',
            'yeah',
            'confirm',
            'sure',
            'do it',
            'go ahead',
            'cancel it',
          ],
        ),
        VoiceChoice(
          'No, keep it',
          words: [
            'no',
            'nope',
            'nah',
            'keep',
            'dont',
            'leave',
            'never',
            'cancel',
          ],
        ),
      ],
      (i) async {
        if (i == 1) {
          understood.value = 'Kept the appointment';
          return;
        }
        await _ref.read(visitRepositoryProvider).cancelVisit(visit.id);
        if (_recent?.visitId == visit.id) _recent = null;
        _lastAction = (
          kind: 'cancelled',
          who: who.fullName,
          visitId: visit.id,
          patientId: who.id,
          oldStart: visit.scheduledStart,
        );
        understood.value =
            'Cancelled · ${who.fullName}, ${_when(visit.scheduledStart)}';
      },
    );
  }

  /// Voice command to delete a patient record (guarded with confirmation).
  Future<void> _deletePatientVoice(VoiceCommand cmd, VoiceTranscript t) async {
    if (!t.isFinal) {
      understood.value = 'Delete patient…';
      return;
    }
    Patient? p;
    if (cmd.name.isNotEmpty) {
      final m = matchPatient(cmd.name, _patients);
      if (!m.isSure) {
        if (m.runnerUp == null) {
          understood.value = 'No patient called "${cmd.name}"';
          return;
        }
        final tied = m.tied.take(4).toList();
        final pick =
            _pickDetail(cmd, t.text, tied, inline: true) ??
            tied.where((c) => c.id == _focus?.id).firstOrNull;
        if (pick == null) {
          _askPatient(tied, (c) => _confirmDeletePatient(c));
          return;
        }
        p = pick;
      } else {
        p = m.best;
      }
    } else {
      p = _focus ?? _recent?.patient;
    }
    if (p == null) {
      understood.value = 'Which patient to delete?';
      return;
    }
    await _confirmDeletePatient(p);
  }

  Future<void> _confirmDeletePatient(Patient p) async {
    _acted = true;
    _focus = p;
    _ask(
      'Delete ${p.fullName}? Their record and visits will be removed.',
      const [
        VoiceChoice(
          'Yes, delete patient',
          words: [
            'yes',
            'yeah',
            'confirm',
            'sure',
            'delete',
            'remove',
            'do it',
            'delete patient',
          ],
        ),
        VoiceChoice(
          'No, keep patient',
          words: [
            'no',
            'nope',
            'nah',
            'keep',
            'dont',
            'leave',
            'cancel',
            'never mind',
          ],
        ),
      ],
      (i) async {
        if (i == 1) {
          understood.value = 'Kept ${p.fullName}';
          return;
        }
        try {
          await _ref.read(patientRepositoryProvider).deletePatient(p.id);
          if (_focus?.id == p.id) _focus = null;
          understood.value = 'Deleted ${p.fullName}';
        } catch (e) {
          understood.value = "Couldn't delete ${p.fullName}: $e";
        }
      },
    );
  }

  /// Voice command to delete a medical document / file (guarded with confirmation).
  Future<void> _deleteFileVoice(VoiceCommand cmd, VoiceTranscript t) async {
    if (!t.isFinal) {
      understood.value = 'Delete file…';
      return;
    }
    final p = _focus ?? _recent?.patient;
    if (p == null) {
      understood.value = 'Open a patient to delete their file';
      return;
    }
    // Only files this person may delete (their own, or in their folders).
    final repo = FilesRepository.instance;
    final folders = await repo.folders();
    final docs = [
      for (final d in await repo.files(patientId: p.id))
        if (repo.canManage(d.ownerUid, d.rootId, folders)) d,
    ];
    if (docs.isEmpty) {
      understood.value = 'No files found for ${p.fullName}';
      return;
    }
    PatientFile? target;
    if (cmd.name.isNotEmpty) {
      final q = cmd.name.toLowerCase();
      target = docs.where((d) => d.name.toLowerCase().contains(q)).firstOrNull;
    }
    target ??= docs.first;
    final file = target;
    _acted = true;
    _ask(
      'Delete "${file.name}" for ${p.fullName}?',
      const [
        VoiceChoice(
          'Yes, delete file',
          words: [
            'yes',
            'yeah',
            'confirm',
            'sure',
            'delete',
            'remove',
            'do it',
            'delete file',
          ],
        ),
        VoiceChoice(
          'No, keep file',
          words: [
            'no',
            'nope',
            'nah',
            'keep',
            'dont',
            'leave',
            'cancel',
            'never mind',
          ],
        ),
      ],
      (i) async {
        if (i == 1) {
          understood.value = 'Kept "${file.name}"';
          return;
        }
        try {
          await repo.deleteFile(file.id);
          understood.value = 'Deleted "${file.name}"';
        } catch (e) {
          understood.value = "Couldn't delete file: $e";
        }
      },
    );
  }

  /// Remembers the visit a voice booking just created (the newest one).
  Future<void> _rememberBooking(Patient p) async {
    final visits = await _ref
        .read(visitRepositoryProvider)
        .watchUpcomingVisits()
        .first;
    final mine = visits.where((v) => v.patientId == p.id).toList()
      ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
    if (mine.isEmpty) return;
    _recent = (patient: p, visitId: mine.first.id, at: DateTime.now());
    _lastAction = (
      kind: 'booked',
      who: p.fullName,
      visitId: mine.first.id,
      patientId: p.id,
      oldStart: null,
    );
  }

  String _when(DateTime start) {
    final now = DateTime.now();
    final day = ApptsBuilder.sameDay(start, now)
        ? 'today'
        : ApptsBuilder.sameDay(start, now.add(const Duration(days: 1)))
        ? 'tomorrow'
        : DateFormat('EEE d MMM').format(start);
    return '$day ${_fmtTime(TimeOfDay.fromDateTime(start))}';
  }

  void _openAppointment(Patient p) {
    _track(
      showDesktopScheduleVisitDialog(
        _context(),
        patient: p,
        visitRepository: _ref.read(visitRepositoryProvider),
        initialStart: _startTime,
      ),
    );
  }

  Future<bool> _openReschedule(
    Patient p, {
    String? visitId,
    VoiceCommand? cmd,
  }) async {
    final visits = await _ref.read(upcomingVisitsProvider.future);
    final mine = visits.where((v) => v.patientId == p.id);
    final visit =
        (visitId == null
            ? null
            : mine.where((v) => v.id == visitId).firstOrNull) ??
        mine.firstOrNull;
    if (visit == null) {
      understood.value = '${p.fullName} has no upcoming appointment';
      _open = null;
      _patient = null;
      return false;
    }
    _openVisitId = visit.id;
    _openVisitStart = visit.scheduledStart;
    if (cmd != null) _fill(cmd);
    final item = ApptsBuilder.items(
      visits: [visit],
      patients: [p],
      todaysQueue: const [],
      now: DateTime.now(),
    ).first;
    final ctx = _context();
    if (!ctx.mounted) return false;
    _track(
      showRescheduleVisitDialog(
        ctx,
        item: item,
        initialStart: _startTime,
      ).then((moved) => moved != null),
    );
    return true;
  }

  // ── Moving around the app ──────────────────────────────────────────

  /// The question already answered live in this utterance.
  String? _answeredLive;

  /// Tabs visited by voice, for "go back".
  final _history = <int>[];

  List<({int tab, String label})> _visibleTabs() => [
    ...sidebarTabs(
      dental: _ref.read(dentalFeaturesProvider),
      access: _ref.read(clinicAccessProvider).value,
    ),
    (tab: DesktopTab.settings, label: 'Settings'),
  ];

  /// Screens, "go back", "help" and quick questions. Returns true when
  /// the utterance was about those rather than a patient or a form.
  bool _tryNavigate(VoiceTranscript t, VoiceCommand cmd) {
    const forms = {
      VoiceIntent.addPatient,
      VoiceIntent.reschedule,
      VoiceIntent.confirm,
      VoiceIntent.editPatient,
      VoiceIntent.cancelAppointment,
      VoiceIntent.deletePatient,
      VoiceIntent.deleteFile,
      // "Start scribe" starts a consultation, not the Scribe screen.
      VoiceIntent.startConsultation,
    };
    final result = resolveNavigation(t.text, _visibleTabs(), DateTime.now());
    // What opens now, if anything: the quick model's gate, the partials seen
    // so far and the screen already opened this utterance (EarlyActionPolicy).
    final early = _decide(t);
    _noteFastMiss(t, result);
    // Questions first: "when is Rahul's next appointment?" names a patient.
    if (result is NavAsk) {
      // Answered live, while still talking, once the words already make a
      // whole question; each distinct question once per utterance. Ones
      // that might need the choice card wait for the final words.
      final needsCard =
          result.question == VoiceQuestion.patientNext ||
          (result.question == VoiceQuestion.revenue && result.period == null);
      final key =
          '${result.question}|${result.date}|${result.period}|${result.slot}';
      if (t.isFinal
          ? key != _answeredLive
          : !needsCard && key != _answeredLive) {
        _answeredLive = t.isFinal ? null : key;
        unawaited(_answer(result));
      }
      return true;
    }
    // "Open the last patient" is a patient, not the Patients screen.
    if (_patientRef(t.text) != null) return false;
    if (forms.contains(cmd.intent)) return false;
    // "Paid 500", "record payment of 500 from Rahul": the quick payment.
    if (cmd.intent == VoiceIntent.recordPayment &&
        (cmd.name.isNotEmpty || _focus != null)) {
      return false;
    }
    // The policy read the words the way they were meant (the quick model's
    // habitual mishearings, a "no, patients" correction) and says what, if
    // anything, opens now.
    if (early.why == 'sentence') return false;
    final nav = early.nav;
    if (nav != null) {
      final action = early.spot;
      switch (early.kind) {
        case EarlyKind.suggest:
          understood.value = '${_gateLabel(nav, action)}?';
        case EarlyKind.waitForFinal:
          // A form waits for the last word: "record payment" may still go
          // on "…for Rahul".
          if (action != null) understood.value = '${_spotLabel(action)}…';
        case EarlyKind.navigate:
        case EarlyKind.openForm:
        case EarlyKind.fillForm:
          // The quick model's pass; Sarvam's words redirect it (the
          // policy sends a different target) or add to the form.
          if (t.source == 'fast' && !t.isFinal) _fastTook = nav;
          _bumpUsage(navTargetId(nav));
          // "Add Paracetamol 500mg, 100 tablets": the details go into the
          // form that opens, once the cursor has landed and it has.
          final form = _actionForms[action];
          final opened = _navigate(
            nav,
            who: early.patient,
            amount: cmd.payment,
          );
          if (form != null && _hasDetails(t.text, action!)) {
            unawaited(
              opened.then(
                (_) => _fillFields(form, t.text, thenSave: cmd.confirmAtEnd),
              ),
            );
          }
        default:
      }
      return true;
    }
    // A screen's name said alone that is still waiting for more words, or
    // the gate holding back: consumed, nothing opens yet.
    if (early.kind == EarlyKind.none && early.target != null) return true;
    switch (result) {
      case NavNone():
        if (t.isFinal && cmd.intent == VoiceIntent.cancel) {
          final dialog = Navigator.of(_context(), rootNavigator: true);
          if (dialog.canPop()) {
            dialog.pop();
          } else if (_recent != null) {
            // Nothing to close: "cancel it" means the booking just made.
            unawaited(_askCancel(cmd, t));
          }
          return true;
        }
        return false;
      case NavUnavailable(:final tab):
        understood.value = "${DesktopTab.label(tab)} isn't in your sidebar";
        return true;
      case NavHelp():
        understood.value =
            'Try: "book Rahul tomorrow at 5 and confirm" · "add patient…" · '
            '"move Priya to Friday" · "open Rahul" · "show low stock" · '
            '"record payment" · "add item" · "new invoice" · '
            '"who owes me money?" · "dark mode" · "who\'s next?"';
        return true;
      case NavBack():
        if (t.isFinal) _goBack();
        return true;
      case NavAsk():
        if (t.isFinal) unawaited(_answer(result));
        return true;
      case NavScreen():
        // The policy took it for a patient's or form's words.
        return false;
    }
  }

  // ── The fast lane's confidence gate ────────────────────────────────

  String _gateKey = '';
  List<String>? _screenHotwords;
  final _usage = <String, int>{};
  bool _usageLoaded = false;

  /// Where the quick pass took this utterance, so Sarvam's final can be
  /// checked against it.
  NavTarget? _fastTook;

  /// Builds the gate for the screens this login has (again if they change)
  /// and gives the phone's quick model the names to listen for: the screens
  /// and commands, then the patients' names (on the device only), refreshed
  /// each utterance.
  void _prepareGate() {
    final visible = _visibleTabs();
    final key = visible.map((v) => v.tab).join(',');
    if (_screenHotwords == null || key != _gateKey) {
      _gateKey = key;
      _policy.configure(visible: visible, usage: _usage);
      _screenHotwords = voiceHotwords(visible);
    }
    if (SpeechEngine.onPhone) {
      SpeechEngine.instance.hotwords = [
        ..._screenHotwords!,
        ...patientHotwords(_patients),
      ];
    }
    if (!_usageLoaded) {
      _usageLoaded = true;
      unawaited(_loadUsage());
    }
  }

  static const _usageKey = 'voice.gate.usage.v1';

  Future<void> _loadUsage() async {
    try {
      final raw = (await SharedPreferences.getInstance()).getString(_usageKey);
      if (raw == null) return;
      (jsonDecode(raw) as Map<String, dynamic>).forEach((k, v) {
        if (v is int) _usage[k] = (_usage[k] ?? 0) + v;
      });
    } catch (e) {
      debugPrint('[FastGate] usage not loaded: $e');
    }
  }

  /// A count of how often each place is opened, only to break ties between
  /// near matches.
  void _bumpUsage(String? id) {
    if (id == null) return;
    _usage[id] = (_usage[id] ?? 0) + 1;
    unawaited(() async {
      try {
        (await SharedPreferences.getInstance()).setString(
          _usageKey,
          jsonEncode(_usage),
        );
      } catch (_) {}
    }());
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

  String _gateLabel(NavTarget target, String? action) {
    if (action != null) return _spotLabel(action) ?? 'Open';
    final spot = target.spots.firstOrNull;
    if (spot != null) return _spotLabel(spot) ?? 'Open';
    final tab = target.tab;
    if (tab == null) return 'Open';
    return tab == DesktopTab.queue ? 'Queue' : DesktopTab.label(tab);
  }

  /// Sarvam's final disagrees with where the quick pass went: the policy has
  /// already sent the screen to Sarvam's target (see [_tryNavigate]); this
  /// only says so in the log. Ids only, no words.
  void _noteFastMiss(VoiceTranscript t, NavResult result) {
    final took = _fastTook;
    if (took == null || t.source == 'fast' || !t.isFinal) return;
    _fastTook = null;
    if (result is NavScreen && result.target.sameAs(took)) return;
    debugPrint(
      '[FastGate] miss: fast=${navTargetId(took)} '
      'final=${result is NavScreen ? navTargetId(result.target) : result.runtimeType}',
    );
  }

  static const _actionForms = {
    'action.addItem': VoiceForm.item,
    'action.recordPayment': VoiceForm.transaction,
    'action.recordExpense': VoiceForm.transaction,
    'action.newInvoice': VoiceForm.invoice,
  };

  /// Whether [text] says more than the command that opens [spot]'s form.
  static bool _hasDetails(String text, String spot) =>
      EarlyActionPolicy.hasDetails(text, spot);

  static String? _spotLabel(String id) =>
      voiceSpots.where((s) => s.id == id).firstOrNull?.label;

  /// Opens [target]. When a sidebar item or nav tab leads there, the live
  /// cursor glides to it and taps it first; the screen changes as it lands.
  /// Completes once the screen has changed (at once without a cursor).
  Future<void> _navigate(NavTarget target, {Patient? who, double? amount}) {
    final done = Completer<void>();
    void go() {
      try {
        _navigateNow(target, who: who, amount: amount);
        done.complete();
      } catch (e, st) {
        done.completeError(e, st);
      }
    }

    final cursor = _cursorTargetFor(target.tab);
    if (cursor == null) {
      go();
    } else {
      unawaited(LiveCursor.pressOn(cursor, go));
    }
    return done.future;
  }

  /// The id of the nav item the cursor should press to reach [tab], or null
  /// when it is already showing or has no button on this layout.
  String? _cursorTargetFor(int? tab) {
    if (tab == null) return null;
    if (_ref.read(shellNavigatorProvider) != null) {
      final shown = tab == DesktopTab.queue ? DesktopTab.appointments : tab;
      if (_ref.read(shellCurrentTabProvider) == shown) return null;
      return LiveCursorIds.desktopTab(shown);
    }
    final phone = _phoneTabFor(tab);
    if (phone == null || _ref.read(mobileTabSwitcherProvider) == null) {
      return null;
    }
    final here = _ref.read(mobileCurrentTabProvider);
    if (phone == here && tab != DesktopTab.revenue) return null;
    return LiveCursorIds.mobileTab(phone);
  }

  void _navigateNow(NavTarget target, {Patient? who, double? amount}) {
    VoiceTiming.action('nav:${navTargetId(target)}');
    final tab = target.tab;
    String? name;
    if (tab != null) {
      final go = _ref.read(shellNavigatorProvider);
      if (go != null) {
        // Close any page or dialog on top first.
        Navigator.of(
          _context(),
          rootNavigator: true,
        ).popUntil((r) => r.isFirst);
        final from = _ref.read(shellCurrentTabProvider);
        if (from != tab && (_history.isEmpty || _history.last != from)) {
          _history.add(from);
        }
        go(tab);
      } else if (!_navigatePhone(tab)) {
        understood.value = "Can't switch screens here";
        return;
      }
      final appts = _ref.read(apptsControllerProvider.notifier);
      if (target.view != null) appts.setView(target.view!);
      if (target.date != null) appts.goTo(target.date!);
      name = tab == DesktopTab.queue ? 'Queue' : DesktopTab.label(tab);
    }
    final spots = [
      for (final id in target.spots) ?_applySpot(id, who: who, amount: amount),
    ];
    if (who != null) spots.add(who.fullName);

    understood.value = [
      ?name,
      ...spots,
      if (target.view != null && target.date == null)
        '${target.view!.label} view',
      if (target.date != null) DateFormat('EEE d MMM').format(target.date!),
    ].join(' · ');
  }

  /// The phone tab that shows [tab], if it has one of its own.
  static int? _phoneTabFor(int tab) => switch (tab) {
    DesktopTab.dashboard => MobileTab.home,
    DesktopTab.appointments || DesktopTab.queue => MobileTab.schedule,
    DesktopTab.patients => MobileTab.patients,
    // Revenue opens in place inside More.
    DesktopTab.revenue => MobileTab.more,
    _ => null,
  };

  /// The phone: its own tabs, and the rest as pages over them, as More
  /// opens them. False when the phone shell isn't up or has no such page.
  bool _navigatePhone(int tab) {
    final switchTab = _ref.read(mobileTabSwitcherProvider);
    if (switchTab == null) return false;
    final phoneTab = _phoneTabFor(tab);
    if (phoneTab == null && mobileDestinationScreen(tab) == null) {
      return false;
    }
    Navigator.of(_context(), rootNavigator: true).popUntil((r) => r.isFirst);
    _ref.read(mobileRevenueOpenProvider.notifier).state =
        tab == DesktopTab.revenue;
    if (phoneTab != null) {
      switchTab(phoneTab);
    } else {
      openMobileDestination(_context(), tab);
    }
    return true;
  }

  /// Opens one in-screen spot; returns its name for the pill.
  String? _applySpot(String id, {Patient? who, double? amount}) {
    void section(SettingsSection s) =>
        _ref.read(settingsSectionProvider.notifier).state = s;
    void theme(AppearanceMode m) =>
        unawaited(_ref.read(appearanceModeProvider.notifier).select(m));
    final inventory = _ref.read(inventoryControllerProvider.notifier);
    final revenue = _ref.read(revenueViewControllerProvider.notifier);
    final patients = _ref.read(patientsListControllerProvider.notifier);
    void patientFilter(PatientFilter f) {
      patients.closeDetails();
      patients.setQuery('');
      patients.setFilter(f);
    }

    switch (id) {
      case 'settings.profile':
        section(SettingsSection.profile);
      case 'settings.clinic':
        section(SettingsSection.clinic);
      case 'settings.accounts':
        section(SettingsSection.accounts);
      case 'settings.appearance':
        section(SettingsSection.appearance);
      case 'settings.dental':
        section(SettingsSection.dental);
      case 'settings.radiology':
        section(SettingsSection.radiology);
      case 'settings.about':
        section(SettingsSection.about);
      case 'settings.plan':
        section(SettingsSection.plan);
      case 'theme.evening':
        theme(AppearanceMode.evening);
      case 'theme.day':
        theme(AppearanceMode.day);
      case 'theme.auto':
        theme(AppearanceMode.auto);
      case 'inventory.items':
        inventory.setTab(InventoryTab.items);
        inventory.setFilter(InventoryFilter.all);
      case 'inventory.orders':
        inventory.setTab(InventoryTab.orders);
      case 'inventory.vendors':
        inventory.setTab(InventoryTab.vendors);
      case 'inventory.usage':
        inventory.setTab(InventoryTab.usage);
      case 'inventory.low':
        inventory.setTab(InventoryTab.items);
        inventory.setFilter(InventoryFilter.low);
      case 'inventory.expiring':
        inventory.setTab(InventoryTab.items);
        inventory.setFilter(InventoryFilter.expiring);
      case 'revenue.overview':
        revenue.setTab(RevenueTab.overview);
      case 'revenue.invoices':
        revenue.setTab(RevenueTab.invoices);
      case 'revenue.in':
        revenue.setFilter(TxnFilter.moneyIn);
      case 'revenue.out':
        revenue.setFilter(TxnFilter.moneyOut);
      case 'revenue.period.today':
        revenue.setPeriod(RevenuePeriod.today);
        return 'Today';
      case 'revenue.period.week':
        revenue.setPeriod(RevenuePeriod.week);
        return 'This week';
      case 'revenue.period.month':
        revenue.setPeriod(RevenuePeriod.month);
        return 'This month';
      case 'revenue.period.year':
        revenue.setPeriod(RevenuePeriod.year);
        return 'This year';
      case 'patients.overdue':
        patientFilter(PatientFilter.followUpOverdue);
      case 'patients.balance':
        patientFilter(PatientFilter.balanceDue);
      case 'patients.treatment':
        patientFilter(PatientFilter.inTreatment);
      case 'patients.new':
        patientFilter(PatientFilter.newThisMonth);
      case 'patients.recent':
        patientFilter(PatientFilter.last7Days);
      case 'patients.all':
        patientFilter(PatientFilter.all);
      case 'action.newVisit':
        unawaited(DashboardActions.newVisit(_context()));
      case 'action.recordPayment':
        unawaited(
          showDesktopAddTransactionDialog(
            _context(),
            initialKind: TransactionKind.income,
            initialPayer: who?.fullName,
            initialAmount: amount,
          ),
        );
      case 'action.recordExpense':
        unawaited(
          showDesktopAddTransactionDialog(
            _context(),
            initialKind: TransactionKind.expense,
            initialAmount: amount,
          ),
        );
      case 'action.newInvoice':
        revenue.setTab(RevenueTab.invoices);
        unawaited(
          showDesktopCreateInvoiceDialog(_context(), initialPatient: who),
        );
      case 'action.addItem':
        inventory.setTab(InventoryTab.items);
        unawaited(InventoryActions.addItem(_context(), _ref));
      case 'action.newCampaign':
        unawaited(PostCampaignModal.show(_context()));
      case 'action.addFiles' || 'action.newFolder':
        if (!_ref.read(clinicCanProvider(ClinicPermission.clinicalEdit))) {
          return "You can't add files";
        }
        final files = _ref.read(filesControllerProvider);
        final folder = files.folderId;
        unawaited(
          id == 'action.newFolder'
              ? FilesActions.newFolder(_context(), parentId: folder)
              : FilesActions.pickAndAdd(
                  _context(),
                  patientId: who?.id ?? files.patientId,
                  folderId: folder,
                ),
        );
    }
    return _spotLabel(id);
  }

  /// "Find Sharma" with several Sharmas: the Patients list, searched.
  Future<void> _showPatientSearch(String query, int count) async {
    await _navigate(const NavTarget(tab: DesktopTab.patients));
    final patients = _ref.read(patientsListControllerProvider.notifier);
    patients.closeDetails();
    patients.setFilter(PatientFilter.all);
    patients.setQuery(query);
    understood.value = '$count patients match "$query"';
  }

  /// Phrasings the rules don't know ("who hasn't paid me yet"): the
  /// meaning-matcher picks the closest place, if it is close enough.
  Future<bool> _semanticNavigate(String text) async {
    if (text.trim().split(RegExp(r'\s+')).length < 2) return false;
    final hit = await SpeechEngine.instance.closestMeaning(
      text,
      semanticOptions(_visibleTabs()),
    );
    if (hit == null || hit.$2 < 0.5) return false;
    final target = targetFromOption(hit.$1);
    if (target == null) return false;
    await _navigate(target);
    return true;
  }

  void _goBack() {
    final nav = Navigator.of(_context(), rootNavigator: true);
    if (nav.canPop()) {
      nav.pop();
      understood.value = 'Back';
      return;
    }
    final go = _ref.read(shellNavigatorProvider);
    if (go == null) {
      // The phone: Back from a tab goes Home, like the system gesture.
      final switchTab = _ref.read(mobileTabSwitcherProvider);
      if (switchTab == null) return;
      void home() {
        _ref.read(mobileRevenueOpenProvider.notifier).state = false;
        switchTab(MobileTab.home);
      }

      if (_ref.read(mobileCurrentTabProvider) == MobileTab.home) {
        home();
      } else {
        unawaited(
          LiveCursor.pressOn(LiveCursorIds.mobileTab(MobileTab.home), home),
        );
      }
      understood.value = 'Back to Home';
      return;
    }
    final tab = _history.isEmpty ? DesktopTab.dashboard : _history.removeLast();
    if (_ref.read(shellCurrentTabProvider) == tab) {
      go(tab);
    } else {
      unawaited(
        LiveCursor.pressOn(LiveCursorIds.desktopTab(tab), () => go(tab)),
      );
    }
    understood.value = 'Back to ${DesktopTab.label(tab)}';
  }

  /// Answers in the pill from what the app already has on hand.
  Future<void> _answer(NavAsk ask) async {
    String name(String patientId) =>
        _patients.where((p) => p.id == patientId).firstOrNull?.fullName ??
        'a patient';
    final now = DateTime.now();
    switch (ask.question) {
      case VoiceQuestion.countPatients:
        understood.value = 'You have ${_patients.length} patients';
      case VoiceQuestion.lastPatient:
        final last = await _lastSeen();
        if (last == null) {
          understood.value = 'No patient seen yet';
        } else {
          _focus = last.patient;
          understood.value = last.seen == null
              ? 'Last: ${last.patient.fullName}'
              : 'Last seen: ${last.patient.fullName} · ${_when(last.seen!)}';
        }
      case VoiceQuestion.nextPatient:
        final visits = await _ref.read(upcomingVisitsProvider.future);
        final next = visits
            .where(
              (v) =>
                  v.status == VisitStatus.scheduled &&
                  v.scheduledStart.isAfter(now),
            )
            .firstOrNull;
        understood.value = next == null
            ? 'Nobody else is booked'
            : 'Next: ${name(next.patientId)} at '
                  '${_fmtTime(TimeOfDay.fromDateTime(next.scheduledStart))}'
                  '${ApptsBuilder.sameDay(next.scheduledStart, now) ? '' : ', ${DateFormat('EEE d MMM').format(next.scheduledStart)}'}';
      case VoiceQuestion.countAppointments:
        final day = ask.date ?? now;
        final isToday = ApptsBuilder.sameDay(day, now);
        final visits = isToday
            ? await _ref.read(todaysVisitsProvider.future)
            : await _ref.read(upcomingVisitsProvider.future);
        final count = visits
            .where(
              (v) =>
                  ApptsBuilder.sameDay(v.scheduledStart, day) &&
                  v.status != VisitStatus.cancelled,
            )
            .length;
        final when = isToday
            ? 'today'
            : ApptsBuilder.sameDay(day, now.add(const Duration(days: 1)))
            ? 'tomorrow'
            : 'on ${DateFormat('EEE d MMM').format(day)}';
        understood.value = count == 0
            ? 'No appointments $when'
            : '$count appointment${count == 1 ? '' : 's'} $when';
      case VoiceQuestion.waiting:
        final n = _ref.read(waitingNowCountProvider);
        understood.value = n == 0
            ? 'Nobody is waiting'
            : '$n waiting${n == 1 ? '' : ' now'}';
      case VoiceQuestion.patientNext:
        Patient? p;
        if (ask.name.isNotEmpty) {
          final m = matchPatient(ask.name, _patients);
          if (m.isSure) {
            p = m.best;
          } else if (m.runnerUp != null) {
            final tied = m.tied.take(4).toList();
            p = tied.where((c) => c.id == _focus?.id).firstOrNull;
            if (p == null) {
              _askPatient(tied, (c) async {
                _focus = c;
                await _answer(const NavAsk(VoiceQuestion.patientNext));
              });
              return;
            }
          }
        } else {
          p = _focus;
        }
        if (p == null) {
          understood.value = ask.name.isEmpty
              ? 'Whose appointment?'
              : 'No patient called "${ask.name}"';
          return;
        }
        _focus = p;
        final visits = await _ref.read(upcomingVisitsProvider.future);
        final next = visits
            .where(
              (v) => v.patientId == p!.id && v.status == VisitStatus.scheduled,
            )
            .firstOrNull;
        understood.value = next == null
            ? '${p.fullName} has no upcoming appointment'
            : '${p.fullName} · ${_when(next.scheduledStart)}';
      case VoiceQuestion.freeSlot:
        final slot = _findSlot(ask.date, ask.slot ?? 'any');
        understood.value = slot == null
            ? 'No free slot ${ask.date == null ? 'this week' : 'that day'}'
            : 'First free slot: ${_when(slot)}';
      case VoiceQuestion.revenue:
        if (ask.period == null) {
          const periods = ['today', 'week', 'month', 'year'];
          _ask('Collected over which period?', const [
            VoiceChoice('Today', words: ['today', 'daily', 'day']),
            VoiceChoice('This week', words: ['week', 'weekly']),
            VoiceChoice('This month', words: ['month', 'monthly']),
            VoiceChoice('This year', words: ['year', 'yearly', 'annual']),
          ], (i) => _answer(NavAsk(VoiceQuestion.revenue, period: periods[i])));
          return;
        }
        final period = switch (ask.period) {
          'week' => RevenuePeriod.week,
          'month' => RevenuePeriod.month,
          'year' => RevenuePeriod.year,
          _ => RevenuePeriod.today,
        };
        _ref.read(revenueViewControllerProvider.notifier).setPeriod(period);
        RevenueOverview? o;
        for (var i = 0; i < 60; i++) {
          o = _ref.read(revenueOverviewProvider);
          if (o != null) break;
          await Future<void>.delayed(const Duration(milliseconds: 25));
        }
        final label = switch (period) {
          RevenuePeriod.today => 'today',
          RevenuePeriod.week => 'this week',
          RevenuePeriod.month => 'this month',
          RevenuePeriod.year => 'this year',
        };
        understood.value = o == null
            ? "Revenue isn't loaded yet"
            : '₹${NumberFormat.decimalPattern('en_IN').format(o.collected.round())}'
                  ' collected $label';
    }
  }

  // ── Free slots and undo ──────────────────────────────────────────────

  /// The first free [minutes]-long start in [part] of [day] ('morning' 9–12,
  /// 'afternoon' 12–5, 'evening' 5–9, 'any' 9–9), on the 15-minute grid,
  /// not before now. With no [day], looks through the next week.
  DateTime? _findSlot(
    DateTime? day,
    String part, {
    int minutes = 30,
    String? excludeVisitId,
  }) {
    final (from, to) = switch (part) {
      'morning' => (9, 12),
      'afternoon' => (12, 17),
      'evening' => (17, 21),
      _ => (9, 21),
    };
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final days = day == null
        ? [for (var i = 0; i < 7; i++) today.add(Duration(days: i))]
        : [ApptsBuilder.dateOnly(day)];
    for (final d in days) {
      var t = DateTime(d.year, d.month, d.day, from);
      final end = DateTime(d.year, d.month, d.day, to);
      if (t.isBefore(now)) {
        final q = now.minute % 15 == 0
            ? now.minute
            : now.minute + 15 - now.minute % 15;
        t = DateTime(
          now.year,
          now.month,
          now.day,
          now.hour,
        ).add(Duration(minutes: q));
      }
      final busy = [
        for (final v in _upcoming)
          if (v.id != excludeVisitId &&
              v.status == VisitStatus.scheduled &&
              ApptsBuilder.sameDay(v.scheduledStart, d))
            (
              v.scheduledStart,
              v.scheduledStart.add(Duration(minutes: v.durationMinutes)),
            ),
      ];
      while (!t.add(Duration(minutes: minutes)).isAfter(end)) {
        final e = t.add(Duration(minutes: minutes));
        if (!busy.any((b) => t.isBefore(b.$2) && e.isAfter(b.$1))) return t;
        t = t.add(const Duration(minutes: 15));
      }
    }
    return null;
  }

  /// The form on screen that isn't one of voice's own (patient,
  /// appointment) forms, if it has inputs voice can fill — or one voice
  /// won't fill, so it can say why.
  VoiceFormScan? _otherForm() {
    if (_open != null || VoiceBus.openKind.value != null) return null;
    try {
      final scan = VoiceFormScan.of(_context());
      return scan.isEmpty ? null : scan;
    } catch (e) {
      debugPrint('[Voice] Form scan failed: $e');
      return null;
    }
  }

  Future<void> _fillOtherForm(
    VoiceFormScan form,
    String text,
    VoiceCommand cmd,
  ) async {
    if (_isUndo(text)) {
      final n = _forms.undo();
      understood.value = n == 0
          ? 'Nothing to undo'
          : 'Put back ${n == 1 ? '1 field' : '$n fields'}';
      return;
    }
    final words = text.trim().split(RegExp(r'\s+')).length;
    if (form.inPopup && cmd.intent == VoiceIntent.cancel && words <= 4) {
      // The form's own close: it still asks before discarding edits.
      await form.route?.navigator?.maybePop();
      understood.value = 'Closed';
      return;
    }
    if (cmd.intent == VoiceIntent.confirm && words <= 4) {
      understood.value =
          "Voice doesn't save this form · check it, then tap Save";
      return;
    }
    if (form.blockedReason != null) {
      understood.value = form.blockedReason;
      return;
    }
    understood.value = 'Filling the form…';
    final result = await _forms.fill(text, form);
    understood.value = result.summary;
  }

  static bool _isUndo(String text) {
    final s = text.toLowerCase();
    return RegExp(r'\b(undo|revert)\b').hasMatch(s) ||
        s.contains('take that back') ||
        s.contains('reverse that');
  }

  /// Reverses the last change voice made.
  Future<void> _undo() async {
    final a = _lastAction;
    if (a == null) {
      understood.value = 'Nothing to undo';
      return;
    }
    _lastAction = null;
    final visits = _ref.read(visitRepositoryProvider);
    try {
      switch (a.kind) {
        case 'booked':
          await visits.cancelVisit(a.visitId!);
          _recent = null;
          understood.value = 'Undone · ${a.who}\'s booking removed';
        case 'moved':
          await visits.rescheduleVisit(
            a.visitId!,
            newStart: a.oldStart!,
            acknowledgeOverlap: true,
          );
          understood.value = 'Undone · ${a.who} back to ${_when(a.oldStart!)}';
        case 'cancelled':
          await visits.updateStatus(a.visitId!, VisitStatus.scheduled);
          understood.value = 'Undone · ${a.who}\'s appointment restored';
        case 'status':
          await visits.updateStatus(
            a.visitId!,
            VisitStatus.values.byName(_undoText ?? 'scheduled'),
          );
          understood.value = 'Undone · ${a.who}\'s visit status restored';
        case 'note':
          await _ref
              .read(patientRepositoryProvider)
              .updateDoctorsNote(a.patientId!, _undoText ?? '');
          understood.value = 'Undone · ${a.who}\'s note removed';
        case 'added':
          await _ref
              .read(patientRepositoryProvider)
              .deletePatient(a.patientId!);
          if (_focus?.id == a.patientId) _focus = null;
          understood.value = 'Undone · ${a.who} removed';
      }
    } catch (e) {
      understood.value = "Couldn't undo: $e";
    }
  }

  void _start(VoiceIntent intent, Patient? p) {
    _open = intent;
    _patient = p;
    _date = null;
    _time = null;
    _newName = null;
    _spellAsked.clear();
    _notesBefore = '';
    _notesNow = null;
    VoiceBus.last = null;
    VoiceBus.missing.value = const [];
  }

  /// Sends what was heard to the open form and updates the strip.
  void _fill(
    VoiceCommand cmd, {
    bool isFinal = false,
    String? rawText,
    bool corrected = false,
  }) {
    final open = _open!;
    var date = cmd.date;
    var time = cmd.time;
    String? slotNote;
    final booking =
        open == VoiceIntent.addAppointment || open == VoiceIntent.reschedule;
    final shift = cmd.shiftMinutes;
    final base = _shiftBase ?? _openVisitStart;
    if (open == VoiceIntent.reschedule &&
        shift != null &&
        time == null &&
        base != null) {
      final moved = base.add(Duration(minutes: shift));
      date = ApptsBuilder.dateOnly(moved);
      time = TimeOfDay.fromDateTime(moved);
      slotNote = '${shift > 0 ? '+' : '−'}${shift.abs()} min';
    }
    if (booking && time == null && cmd.slot != null) {
      final found = _findSlot(
        date ?? _date,
        cmd.slot!,
        excludeVisitId: open == VoiceIntent.reschedule ? _openVisitId : null,
      );
      if (found != null) {
        date = ApptsBuilder.dateOnly(found);
        time = TimeOfDay.fromDateTime(found);
        slotNote = 'first free slot';
      }
    }
    _date = date ?? _date;
    _time = time ?? _time;

    // New patient's name: said explicitly ("surname Shah"), or the
    // left-over words of the utterance that asked to add them. Left-over
    // words later on ("…born in 1990") must not overwrite the name.
    String? first = cmd.firstName, last = cmd.lastName;
    if (open == VoiceIntent.addPatient &&
        first == null &&
        last == null &&
        cmd.name.isNotEmpty &&
        (cmd.intent == VoiceIntent.addPatient ||
            cmd.corrected ||
            _newName == null)) {
      final words = cmd.name.split(' ').map(_title).toList();
      first = words.first;
      last = words.length > 1 ? words.sublist(1).join(' ') : null;
    }
    // A later "S A M I R" (or a re-said "Sameer") fixes the part of the
    // name it sounds like, instead of being ignored or added.
    final said = cmd.name.trim();
    if (open == VoiceIntent.addPatient &&
        first == null &&
        last == null &&
        _newName != null &&
        said.isNotEmpty &&
        !said.contains(' ')) {
      final parts = _newName!.split(' ');
      final lastPart = parts.length > 1 ? parts.sublist(1).join(' ') : '';
      if (soundsAlike(parts.first.toLowerCase(), said)) {
        first = _title(said);
      } else if (lastPart.isNotEmpty &&
          soundsAlike(lastPart.toLowerCase(), said)) {
        last = _title(said);
      }
    }
    if (open == VoiceIntent.addPatient && (first != null || last != null)) {
      final parts = (_newName ?? '').split(' ');
      final f = first ?? (parts.first.isEmpty ? null : parts.first);
      final l = last ?? (parts.length > 1 ? parts.sublist(1).join(' ') : null);
      _newName = [f, l].whereType<String>().join(' ');
    }

    if (cmd.notes != null) _notesNow = cmd.notes;
    final notes = _notesNow == null
        ? null
        : _joinNotes(_notesBefore, _notesNow!);

    // Other patients booked together, for a new appointment.
    final others = <Patient>[];
    if (open == VoiceIntent.addAppointment) {
      for (final n in [cmd.name, ...cmd.otherNames]) {
        if (n.length < 3) continue;
        final m = matchPatient(n, _patients);
        if (m.isSure && m.best!.id != _patient?.id) others.add(m.best!);
      }
    }
    // "Suffering from tooth pain" is the visit reason on an appointment.
    final reason =
        cmd.reason ??
        (open != VoiceIntent.addPatient && cmd.conditions.isNotEmpty
            ? cmd.conditions.join(', ')
            : null);

    VoiceBus.emit(
      VoiceFill(
        rawText: rawText,
        isFinal: isFinal,
        date: date,
        time: time,
        firstName: first,
        lastName: last,
        age: cmd.age,
        dateOfBirth: cmd.dateOfBirth,
        gender: cmd.gender,
        phone: cmd.phone,
        email: cmd.email,
        conditions: cmd.conditions,
        notes: notes,
        balance: cmd.balance,
        reason: reason,
        durationMinutes: cmd.durationMinutes,
        homeVisit: cmd.homeVisit,
        address: cmd.address,
        sendWhatsApp: cmd.sendWhatsApp,
        addToQueue: cmd.addToQueue,
        others: others,
        corrected: corrected,
      ),
    );
    // Once the doctor stops, read the whole sentence again, carefully.
    final words = rawText ?? _finalText;
    if (isFinal && !corrected && words != null) _readCarefully(cmd, words);

    // The strip: who, when, then what this utterance just added.
    final dupes = open == VoiceIntent.addPatient && _newName != null
        ? _patients
              .where(
                (p) =>
                    p.fullName.trim().toLowerCase() ==
                    _newName!.trim().toLowerCase(),
              )
              .toList()
        : const <Patient>[];
    final heard = <String>[
      if (dupes.isNotEmpty)
        'already have ${dupes.length == 1 ? 'a' : dupes.length} $_newName '
            '(${_describe(dupes.first)})',
      ?slotNote,
      if (cmd.dateOfBirth != null)
        'born ${DateFormat('d MMM y').format(cmd.dateOfBirth!)}'
      else if (cmd.age != null)
        '${cmd.age} yrs',
      ?cmd.gender,
      ?cmd.phone,
      ?cmd.email,
      ...cmd.conditions,
      if (cmd.notes != null) 'note added',
      if (cmd.balance != null) '₹${cmd.balance!.toStringAsFixed(0)}',
      if (cmd.durationMinutes != null) '${cmd.durationMinutes} min',
      ?reason,
      if (cmd.homeVisit != null) cmd.homeVisit! ? 'home visit' : 'in clinic',
      if (cmd.address != null) 'address set',
      if (cmd.sendWhatsApp != null)
        cmd.sendWhatsApp! ? 'WhatsApp on' : 'no WhatsApp',
      if (cmd.addToQueue != null) cmd.addToQueue! ? 'add to queue' : 'no queue',
      for (final o in others) '+ ${o.fullName}',
    ];
    understood.value = [
      _label(open),
      if (_patient != null) _patient!.fullName,
      ?_newName,
      if (_date != null) DateFormat('EEE d MMM').format(_date!),
      if (_time != null) _fmtTime(_time!),
      ...heard,
    ].join(' · ');
    _updateReady();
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
    if (_open == null && kind != null) _adopt(kind);
    if (_open != null) {
      _confirm();
    }
  }

  void _confirm() {
    final reading = _reading;
    if (reading != null) {
      understood.value = 'Checking what was said…';
      unawaited(
        reading.then((_) {
          if (_open != null) _confirm();
        }),
      );
      return;
    }
    if (VoiceBus.missing.value.isNotEmpty) {
      _onRefused();
      return;
    }
    understood.value = 'Saving…';
    VoiceBus.emit(const VoiceConfirm());
    // Still open a moment later: a field failed the form's own checks.
    _saveCheck?.cancel();
    _saveCheck = Timer(const Duration(milliseconds: 2500), () {
      if (_open != null && understood.value == 'Saving…') {
        understood.value = "Couldn't save yet · check the highlighted field";
      }
    });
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

  /// Clears voice state once the form closes, however it closed.
  void _track(Future<bool> closed) {
    final who = _patient?.fullName ?? _newName;
    closed
        .then((saved) {
          if (_switchTo != null) return;
          if (saved && _open == VoiceIntent.addPatient) _focusName = _newName;
          final booked = _patient;
          if (saved && booked != null) {
            if (_open == VoiceIntent.addAppointment) {
              unawaited(_rememberBooking(booked));
            } else if (_open == VoiceIntent.reschedule &&
                _openVisitId != null) {
              _recent = (
                patient: booked,
                visitId: _openVisitId!,
                at: DateTime.now(),
              );
              _lastAction = (
                kind: 'moved',
                who: booked.fullName,
                visitId: _openVisitId,
                patientId: booked.id,
                oldStart: _openVisitStart,
              );
            }
          }
          understood.value = saved ? ['Saved', ?who].join(' · ') : 'Cancelled';
        })
        .whenComplete(() {
          final next = _switchTo;
          if (next != null) {
            _switchTo = null;
            _patient = next;
            if (_open == VoiceIntent.reschedule) {
              unawaited(_openReschedule(next));
            } else if (_open == VoiceIntent.editPatient) {
              _track(
                showDesktopAddEditPatientDialog(
                  _context(),
                  patient: next,
                  repository: _ref.read(patientRepositoryProvider),
                ).then((saved) => saved == true),
              );
            } else {
              _openAppointment(next);
            }
            return;
          }
          _saveCheck?.cancel();
          ready.value = false;
          hint.value = null;
          _open = null;
          _patient = null;
          _notesBefore = '';
          _notesNow = null;
          VoiceBus.last = null;
        });
  }

  DateTime? get _startTime {
    if (_date == null && _time == null) return null;
    final d = _date ?? DateTime.now().add(const Duration(days: 1));
    final t = _time ?? const TimeOfDay(hour: 10, minute: 0);
    return DateTime(d.year, d.month, d.day, t.hour, t.minute);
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
