import 'package:doctor_management_app/core/utils/app_notice.dart';
import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart' hide Dialog, showDialog;
import 'package:flutter/services.dart';
import 'package:doctor_management_app/core/ui/pop_from_below.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import 'package:doctor_management_app/core/clinic/clinic_permission.dart';
import 'package:doctor_management_app/core/clinic/clinic_session.dart';
import 'package:doctor_management_app/core/providers/specialty_provider.dart';
import 'package:doctor_management_app/core/services/ai_consent.dart';
import 'package:doctor_management_app/core/utils/doctor_profile_helper.dart';
import 'package:doctor_management_app/features/appointments/data/model/visits_model.dart';
import 'package:doctor_management_app/features/appointments/data/providers/visit_providers.dart';
import 'package:doctor_management_app/features/appointments/data/followup_ask_service.dart';
import 'package:doctor_management_app/features/appointments/data/repo/visits_repo.dart';
import 'package:doctor_management_app/features/dashboard/data/providers/dashboard_providers.dart';
import 'package:doctor_management_app/features/dashboard/data/providers/doctor_identity_provider.dart';
import 'package:doctor_management_app/features/dental/presentation/desktop/dental_ui.dart'
    show DentalPanelDialog;
import 'package:doctor_management_app/features/files/data/file_models.dart';
import 'package:doctor_management_app/features/files/data/file_types.dart';
import 'package:doctor_management_app/features/files/data/files_repository.dart';
import 'package:doctor_management_app/features/files/presentation/files_actions.dart';
import 'package:doctor_management_app/features/files/presentation/widgets/file_thumb.dart';
import 'package:doctor_management_app/features/files/presentation/widgets/files_style.dart';
import 'package:doctor_management_app/features/patients/data/models/patient.dart';
import 'package:doctor_management_app/features/patients/data/providers/patients_list_providers.dart';
import 'package:doctor_management_app/features/patients/data/providers/session_files_provider.dart';
import 'package:doctor_management_app/features/patients/domain/patients_builder.dart';
import 'package:doctor_management_app/features/patients/presentation/widgets/details/patient_note_tab.dart';
import 'package:doctor_management_app/features/patients/presentation/widgets/details/vitals_trend.dart';
import 'package:doctor_management_app/features/scan/data/sarvam/sarvam_scan_reader.dart';
import 'package:doctor_management_app/features/scribe/domain/session_note_sections.dart';
import 'package:doctor_management_app/features/scan/presentation/sarvam_note_reading.dart';
import 'package:doctor_management_app/features/subscription/presentation/scan_credits_ui.dart';
import 'package:doctor_management_app/features/patients/domain/patients_models.dart';
import 'package:doctor_management_app/features/appointments/presentation/appointment_actions.dart';
import 'package:doctor_management_app/features/patients/presentation/widgets/details/visits_card.dart';
import 'package:doctor_management_app/features/revenue/presentation/desktop_create_invoice_dialog.dart';
import 'package:doctor_management_app/features/scribe/data/models/consultation_note.dart';
import 'package:doctor_management_app/features/scribe/data/providers/scribe_providers.dart';
import 'package:doctor_management_app/features/dental/presentation/providers/dental_desktop_providers.dart'
    show dentalDoctorIdProvider;
import 'package:doctor_management_app/features/dental/records/dental_records_repo.dart';
import 'package:doctor_management_app/features/therapy/data/body_sessions.dart';
import 'package:doctor_management_app/features/therapy/data/session_machines.dart';
import 'package:doctor_management_app/features/therapy/data/session_note_draft.dart';
import 'package:doctor_management_app/features/therapy/data/session_supplies.dart';
import 'package:doctor_management_app/features/therapy/data/supplies_used.dart';
import 'package:doctor_management_app/features/therapy/presentation/supplies_dialog.dart';
import 'package:doctor_management_app/features/therapy/domain/modality_models.dart';
import 'package:doctor_management_app/features/therapy/presentation/widgets/modality_card.dart';
import 'package:doctor_management_app/features/therapy/data/physio_providers.dart';
import 'package:doctor_management_app/features/therapy/presentation/body_studio_screen.dart';
import 'package:doctor_management_app/features/therapy/presentation/send_session_dialog.dart';
import 'package:doctor_management_app/features/scribe/presentation/prescription_generation_sheet.dart';
import 'package:doctor_management_app/features/scribe/presentation/scribe_recording_sheet.dart';
import 'package:doctor_management_app/features/scribe/presentation/session_note_screen.dart';
import 'package:doctor_management_app/features/therapy/presentation/physio_photos_dialog.dart';
import 'package:doctor_management_app/features/therapy/presentation/widgets/physio_form.dart'
    show PhysioRoundButton;
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';
import 'package:doctor_management_app/features/therapy/presentation/package_no_show.dart';

/// One column: notes and files read best at this width.
const double _dialogWidth = 600;

/// Typing pauses this long before the session note saves itself.
const Duration _autosaveDelay = Duration(milliseconds: 900);

/// Opens one visit of the patient: how it went, the session note (typed
/// or transcribed with Scribe), Scribe's notes, the files added for it,
/// and the prescription, bill and photos for this session.
Future<void> showVisitSessionDialog(
  BuildContext context, {
  required Visit visit,
  required Patient patient,
}) => showDialog<void>(
  context: context,
  builder: (_) => VisitSessionDialog(visit: visit, patient: patient),
);

class VisitSessionDialog extends ConsumerStatefulWidget {
  const VisitSessionDialog({
    super.key,
    required this.visit,
    required this.patient,
  });

  /// The visit as it was when opened; the dialog follows its updates.
  final Visit visit;
  final Patient patient;

  @override
  ConsumerState<VisitSessionDialog> createState() => _VisitSessionDialogState();
}

class _VisitSessionDialogState extends ConsumerState<VisitSessionDialog> {
  late final VisitRepository _repo;
  late final TextEditingController _note = TextEditingController(
    text: widget.visit.therapistNotes ?? '',
  );

  /// The note as last saved, trimmed.
  late String _savedNote = (widget.visit.therapistNotes ?? '').trim();
  Timer? _autosave;
  bool _savingNote = false;
  bool _saveFailed = false;
  bool _updatingStatus = false;
  bool _addingFiles = false;
  bool _reading = false;

  /// When this dialog last saved the note, until the visit catches up.
  DateTime? _wroteAt;

  /// Typed in since opening: only then is "Saved" worth saying.
  bool _edited = false;

  @override
  void initState() {
    super.initState();
    // Read now: the note may still need saving in dispose, after ref is gone.
    _repo = ref.read(visitRepositoryProvider);
    unawaited(_initAsk());
  }

  /// The WhatsApp ask for the note's follow-up date (see [_syncAsk]).
  bool _askOn = true;
  bool _askBusy = false;

  /// The follow-up day the server was last told to ask about (on).
  DateTime? _askSent;

  Future<void> _initAsk() async {
    try {
      final last = await FollowUpAskService.lastSent(widget.visit.id);
      if (!mounted) return;
      final target = _followUpTarget();
      final sentOn = await FollowUpAskService.lastOnDate(widget.visit.id);
      if (!mounted) return;
      setState(() {
        _askSent = sentOn;
        // Turned off earlier for this very date: it stays off.
        if (last != null &&
            last.endsWith('|off') &&
            target != null &&
            last.startsWith(_ymd(target))) {
          _askOn = false;
        }
      });
      await _syncAsk();
    } catch (_) {}
  }

  static String _ymd(DateTime d) => DateFormat('yyyy-MM-dd').format(d);

  /// The note's follow-up day, when it is far enough off to ask about:
  /// at least 2 days from today, the visit not cancelled, a phone number
  /// to ask on, and the user allowed to write.
  DateTime? _followUpTarget({String? text}) {
    if (widget.patient.phone.trim().isEmpty) return null;
    if (!ref.read(clinicCanProvider(ClinicPermission.clinicalEdit))) {
      return null;
    }
    final summary = ref.read(patientSummaryProvider(widget.patient.id)).value;
    var status = widget.visit.status;
    for (final v in summary?.visits ?? const <Visit>[]) {
      if (v.id == widget.visit.id) status = v.status;
    }
    if (status == VisitStatus.cancelled) return null;
    final f = SessionNoteSections.parse(
      text ?? _note.text,
    ).followUpDate(widget.visit.scheduledStart);
    if (f == null) return null;
    final now = ref.read(dashboardNowProvider);
    final today = DateTime(now.year, now.month, now.day);
    return f.difference(today).inDays >= 2 ? f : null;
  }

  /// Tells the server about the ask once the note is saved: on for the
  /// follow-up day while the switch is on, off for a day that no longer
  /// applies. Silent unless [silent] is false (a tap on the switch).
  Future<void> _syncAsk({bool silent = true}) async {
    if (!mounted || _noteDirty) return;
    final target = _followUpTarget(text: _savedNote);
    final wanted = _askOn ? target : null;
    try {
      final old = _askSent;
      if (old != null && old != wanted) {
        await setFollowUpAsk(
          patientId: widget.patient.id,
          visitId: widget.visit.id,
          targetDate: old,
          enabled: false,
        );
        _askSent = null;
      }
      if (wanted != null && wanted != _askSent) {
        await setFollowUpAsk(
          patientId: widget.patient.id,
          visitId: widget.visit.id,
          targetDate: wanted,
          enabled: true,
        );
        _askSent = wanted;
      }
    } catch (_) {
      if (!silent) rethrow;
    }
  }

  Future<void> _toggleAsk() async {
    if (_askBusy) return;
    final next = !_askOn;
    setState(() {
      _askOn = next;
      _askBusy = true;
    });
    try {
      if (_noteDirty) await _saveNote();
      await _syncAsk(silent: false);
    } catch (_) {
      if (mounted) {
        setState(() => _askOn = !next);
        _say("Couldn't set the WhatsApp ask. Try again.");
      }
    } finally {
      if (mounted) setState(() => _askBusy = false);
    }
  }

  /// The patient's readings of [label] across visits, in a small sheet.
  Future<void> _openTrend(String label) async {
    var visits = <Visit>[widget.visit];
    try {
      visits = await ref.read(
        visitsForPatientProvider(widget.patient.id).future,
      );
    } catch (_) {}
    if (!mounted) return;
    final readings = vitalHistory(
      label: label,
      visits: visits,
      openVisit: _live(),
      liveText: _note.text,
    );
    await showVitalTrend(context, label: label, readings: readings);
  }

  bool get _noteDirty => _note.text.trim() != _savedNote;

  @override
  void dispose() {
    _autosave?.cancel();
    // Closed mid-pause: keep what was typed.
    if (_noteDirty) unawaited(_writeNote(_note.text.trim()));
    _note.dispose();
    super.dispose();
  }

  /// The visit as it is now (status, note), from the patient's summary.
  Visit _live() {
    final s = ref.watch(patientSummaryProvider(widget.patient.id)).value;
    if (s != null) {
      for (final v in s.visits) {
        if (v.id == widget.visit.id) return v;
      }
    }
    return widget.visit;
  }

  Future<void> _writeNote(String text) => _repo.updateVisit(widget.visit.id, {
    'therapistNotes': text.isEmpty ? null : text,
  });

  void _noteChanged(String _) {
    setState(() {
      _saveFailed = false;
      _edited = true;
    });
    _autosave?.cancel();
    _autosave = Timer(_autosaveDelay, _saveNote);
  }

  Future<void> _saveNote() async {
    _autosave?.cancel();
    if (!_noteDirty || _savingNote) return;
    final text = _note.text.trim();
    setState(() => _savingNote = true);
    try {
      await _writeNote(text);
      _savedNote = text;
      _wroteAt = DateTime.now();
    } catch (_) {
      _saveFailed = true;
    }
    if (!mounted) return;
    setState(() => _savingNote = false);
    // More was typed while saving.
    if (_noteDirty && !_saveFailed) {
      _autosave = Timer(_autosaveDelay, _saveNote);
    } else if (!_saveFailed) {
      unawaited(_syncAsk());
    }
  }

  /// Records the consultation with Scribe. A confirmed Scribe note is
  /// added to the session note, so the field reloads afterwards.
  Future<void> _transcribe(Visit visit) async {
    await _saveNote();
    if (!mounted) return;
    final saved = await showScribeFlow(
      context,
      visit: visit,
      patient: widget.patient,
    );
    if (!saved || !mounted) return;
    final refreshed = await _repo.getVisit(visit.id);
    if (!mounted || refreshed == null || _noteDirty) return;
    final text = refreshed.therapistNotes ?? '';
    setState(() {
      _note.text = text;
      _savedNote = text.trim();
    });
    unawaited(_syncAsk());
  }

  void _say(String text, {SnackBarAction? action}) =>
      ScaffoldMessenger.maybeOf(context)
        ?..hideCurrentSnackBar()
        ..showIsland(
          SnackBar(
            content: Text(text),
            behavior: SnackBarBehavior.floating,
            action: action,
            duration: Duration(seconds: action == null ? 4 : 10),
          ),
        );

  Future<void> _copyNote() async {
    await Clipboard.setData(ClipboardData(text: _note.text));
    if (mounted) _say('Note copied');
  }

  /// A heading on its own line at the cursor, as session notes are written.
  void _insertHeading(String heading) {
    final text = _note.text;
    final sel = _note.selection;
    final start = sel.isValid ? sel.start : text.length;
    final end = sel.isValid ? sel.end : text.length;
    final before = text.substring(0, start);
    final lead = before.isEmpty || before.endsWith('\n\n')
        ? ''
        : (before.endsWith('\n') ? '\n' : '\n\n');
    final block = '$heading\n';
    _note.value = TextEditingValue(
      text: '$before$lead$block${text.substring(end)}',
      selection: TextSelection.collapsed(
        offset: before.length + lead.length + block.length,
      ),
    );
    _noteChanged(_note.text);
  }

  /// Sarvam reads this visit's pictures more accurately than the phone
  /// did. Everything it read goes into the session note; its English
  /// write-up goes under the text already on the patient note.
  /// Retry id of the Sarvam read in progress; kept after a failure so a
  /// retry is not charged twice, dropped once a read succeeds.
  String? _sarvamRequestId;

  Future<void> _readWithSarvam(List<PatientFile> pictures) async {
    if (_reading) return;
    await _saveNote();
    if (!mounted) return;
    setState(() => _reading = true);
    try {
      if (!mounted) return;
      final creditsBefore = await readScanCredits(context);
      if (!mounted) return;
      final id = _sarvamRequestId ??= newSarvamRequestId();
      final read = await readPicturesWithSarvam(
        context,
        pictures,
        requestId: id,
      );
      if (read == null || !mounted) return;
      _sarvamRequestId = null;
      final container = ProviderScope.containerOf(context, listen: false);
      await sayIfCreditsLow(
        context,
        after: pictures.length,
        before: creditsBefore,
      );
      if (!mounted) return;
      final before = _note.text;
      final text = sarvamSessionNoteText(read);
      final current = _note.text.trimRight();
      if (!current.contains(text)) {
        _note.text = current.isEmpty ? text : '$current\n\n$text';
        _noteChanged(_note.text);
      }
      final english = sarvamEnglishWriteUp(read);
      Future<void> Function()? undoPatient;
      if (english.isNotEmpty) {
        final day = DateFormat('d MMM y').format(widget.visit.scheduledStart);
        undoPatient = await appendToPatientNote(
          container,
          patient: widget.patient,
          dental: ref.read(isDentistProvider),
          text: '$day\n$english',
        );
      }
      if (!mounted) return;
      _say(
        undoPatient != null
            ? 'Read by Sarvam AI: in the session note, and the write-up on '
                  "${widget.patient.firstName}'s note."
            : 'Read by Sarvam AI: added to the session note.',
        action: SnackBarAction(
          label: 'Undo',
          onPressed: () => unawaited(_undoSarvam(before, undoPatient)),
        ),
      );
    } on AiConsentRequired catch (e) {
      if (mounted) _say(e.toString());
    } on SarvamNoCreditsException {
      if (mounted) await showNoScanCredits(context);
    } on SarvamScanException catch (e) {
      if (mounted) _say(e.message);
    } catch (_) {
      if (mounted) _say("Couldn't read the pictures. Try again.");
    } finally {
      if (mounted) setState(() => _reading = false);
    }
  }

  /// Puts the session note, and the patient note, back as they were before
  /// Sarvam added to them. Works after this pop-up is closed too.
  Future<void> _undoSarvam(
    String before,
    Future<void> Function()? undoPatient,
  ) async {
    final text = before.trim();
    _autosave?.cancel();
    if (mounted) {
      setState(() {
        _note.text = before;
        _savedNote = text;
      });
    }
    try {
      await _repo.updateVisit(widget.visit.id, {
        'therapistNotes': text.isEmpty ? null : text,
      });
      await undoPatient?.call();
    } catch (_) {
      if (mounted) _say("Couldn't undo. Try again.");
    }
  }

  Future<void> _setStatus(VisitStatus status) async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    setState(() => _updatingStatus = true);
    try {
      await _repo.updateStatus(widget.visit.id, status);
      if (status == VisitStatus.missed && mounted) {
        // Does nothing unless this patient has a live session package.
        await askPackageDeduction(
          context,
          ref,
          patientId: widget.visit.patientId,
          at: widget.visit.scheduledStart,
        );
      }
    } catch (e) {
      debugPrint('Couldnt change the visit. Try again.: $e');
      messenger?.showIsland(
        SnackBar(
          content: Text("Couldn't change the visit. Try again."),
          behavior: SnackBarBehavior.floating,
        ),
      );
    } finally {
      if (mounted) setState(() => _updatingStatus = false);
    }
  }

  /// Adds files for the patient and links the new ones to this visit.
  Future<void> _addFiles(Visit visit) async {
    final patientId = widget.patient.id;
    setState(() => _addingFiles = true);
    try {
      final before = {
        for (final f in await FilesRepository.instance.files(
          patientId: patientId,
        ))
          f.id,
      };
      if (!mounted) return;
      await FilesActions.pickAndAdd(context, patientId: patientId);
      final after = await FilesRepository.instance.files(patientId: patientId);
      final added = [
        for (final f in after)
          if (!before.contains(f.id)) f.id,
      ];
      if (added.isNotEmpty && mounted) {
        await linkFilesToVisit(ref, visit, added);
      }
    } finally {
      if (mounted) setState(() => _addingFiles = false);
    }
  }

  void _prescription(Visit visit) {
    final note = SessionNoteSections.parse(_note.text);
    final cfg = DoctorLetterheadConfig.fromProfileData(
      ref.read(doctorProfileProvider).value,
      FirebaseAuth.instance.currentUser,
    );
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => PrescriptionGenerationSheet(
        letterheadConfig: cfg,
        initialVisit: visit,
        initialPatient: widget.patient,
        prefill: note.isEmpty ? null : note,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    final visit = _live();
    final now = ref.watch(dashboardNowProvider);
    final clinical = ref.watch(
      clinicCanProvider(ClinicPermission.clinicalView),
    );
    final canWrite = ref.watch(
      clinicCanProvider(ClinicPermission.clinicalEdit),
    );
    final canSchedule = ref.watch(clinicCanProvider(ClinicPermission.schedule));
    final canBill = ref.watch(clinicCanProvider(ClinicPermission.billing));
    final isPhysio =
        clinical &&
        (ref.watch(isPhysiotherapyProvider) ||
            ref.watch(patientHasPhysioProvider(widget.patient.id)));

    final scribeNotes = clinical
        ? [
            for (final n
                in ref.watch(notesForVisitProvider(visit.id)).value ??
                    const <ConsultationNote>[])
              if (n.status != ConsultationNoteStatus.discarded) n,
          ]
        : const <ConsultationNote>[];
    final files = clinical
        ? ref
              .watch(sessionFilesProvider(widget.patient.id))
              .forVisit(
                visit,
                extraIds: [for (final n in scribeNotes) ...n.scanFileIds],
              )
        : const <PatientFile>[];

    final draft = isPhysio && canWrite
        ? sessionNoteDraft(
            _givenIn(ref, widget.patient.id, visit.id),
            machines: _machines(ref, widget.patient.id),
            note: _note.text,
          )
        : '';

    final t = visit.scheduledStart;
    final upcoming = t.isAfter(now);
    final status = PatientsBuilder.visitStatus(visit, now);
    final subtitle = [
      DateFormat('EEE, d MMM y').format(t),
      DateFormat('h:mm a').format(t),
      '${visit.durationMinutes} min',
      if (visit.visitType == VisitType.home) 'Home visit',
    ].join(' · ');

    final pictures = [
      for (final f in files)
        if (PatientFileTypes.isViewableImage(f.contentType)) f,
    ];

    final sections = <Widget>[
      if (canWrite || canBill || isPhysio)
        Padding(
          padding: _Section._inset,
          child: Builder(
            builder: (context) {
              // The note's own follow-up date, when it names one.
              final next = SessionNoteSections.parse(
                _note.text,
              ).followUpDate(visit.scheduledStart);
              final actions = <(String, CruIconData, VoidCallback)>[
                if (canWrite)
                  (
                    'Prescription',
                    CruIcons.fileText,
                    () => _prescription(visit),
                  ),
                if (canBill)
                  (
                    'Bill',
                    CruIcons.rupee,
                    () => showDesktopCreateInvoiceDialog(
                      context,
                      initialPatient: widget.patient,
                      attendingDoctorUid: visit.attendingDoctorUid.isNotEmpty
                          ? visit.attendingDoctorUid
                          : null,
                    ),
                  ),
                (
                  next == null
                      ? 'Follow-up'
                      : DateFormat('EEE d MMM').format(next),
                  CruIcons.calendar,
                  () => ApptActions.newAppointment(
                    context,
                    ref,
                    patient: widget.patient,
                    day:
                        next ??
                        visit.scheduledStart.add(const Duration(days: 7)),
                  ),
                ),
                if (isPhysio)
                  (
                    'Photos',
                    FileIcons.image,
                    () => showDialog<void>(
                      context: context,
                      builder: (_) => PhysioPhotosDialog(
                        patient: widget.patient,
                        initialVisitId: visit.id,
                      ),
                    ),
                  ),
              ];
              return Row(
                children: [
                  for (var i = 0; i < actions.length; i++) ...[
                    if (i > 0) const SizedBox(width: CruSpace.s8),
                    Expanded(
                      child: _VisitActionTile(
                        label: actions[i].$1,
                        icon: actions[i].$2,
                        onTap: actions[i].$3,
                      ),
                    ),
                  ],
                ],
              );
            },
          ),
        ),
      if (isPhysio)
        _GivenInSession(
          patient: widget.patient,
          visitId: visit.id,
          canEdit: canWrite,
        ),
      if (clinical)
        if (_givenIn(ref, widget.patient.id, visit.id).supplies[treatmentKey(
              kOtherUse,
            )]
            case final used? when used.isNotEmpty)
          _AlsoUsed(
            patient: widget.patient,
            visitId: visit.id,
            used: used,
            canEdit: canWrite,
          ),
      if (canSchedule)
        _Section(
          label: 'How it went',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (status == VisitRowStatus.notRecorded) ...[
                Text(
                  'Not recorded yet. Mark how the visit went.',
                  style: CruType.subhead.tint(c.amberText),
                ),
                const SizedBox(height: CruSpace.s8),
              ],
              Opacity(
                opacity: _updatingStatus ? 0.6 : 1,
                child: CruSegmentedControl<VisitStatus>(
                  semanticLabel: 'Visit status',
                  segments: [
                    const CruSegment(VisitStatus.scheduled, 'Booked'),
                    const CruSegment(VisitStatus.completed, 'Done'),
                    if (!upcoming || visit.status == VisitStatus.missed)
                      const CruSegment(VisitStatus.missed, 'Missed'),
                    const CruSegment(VisitStatus.cancelled, 'Cancelled'),
                  ],
                  selected: visit.status,
                  onChanged: (s) {
                    if (_updatingStatus || s == visit.status) return;
                    _setStatus(s);
                  },
                ),
              ),
            ],
          ),
        ),
      // The visit's files, as pictures, right above the note they belong to.
      if (clinical && (files.isNotEmpty || canWrite))
        _FilesStrip(
          files: files,
          adding: _addingFiles,
          onAdd: canWrite ? () => _addFiles(visit) : null,
          onOpen: (f) => FilesActions.open(
            context,
            f,
            patientName: widget.patient.fullName,
          ),
        ),
      if (clinical)
        _Section(
          label: 'Session note',
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (_edited)
                _SaveState(
                  saving: _savingNote,
                  failed: _saveFailed,
                  dirty: _noteDirty,
                  hasNote: _savedNote.isNotEmpty,
                  onRetry: _saveNote,
                ),
              const SizedBox(width: CruSpace.s8),
              PhysioRoundButton(
                icon: noteCopyIcon,
                label: 'Copy note',
                size: CruSize.control,
                onTap: _copyNote,
              ),
              if (canWrite) ...[
                const SizedBox(width: CruSpace.s8),
                NoteMenu(
                  label: 'Headings',
                  icon: CruIcons.queue,
                  items: () => [
                    for (final h in _sessionHeadings)
                      (label: h, on: false, onTap: () => _insertHeading(h)),
                  ],
                ),
              ],
            ],
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (_savedNote.isNotEmpty &&
                  (_wroteAt ?? visit.therapistNotesAt) != null)
                Padding(
                  padding: const EdgeInsets.only(bottom: CruSpace.s8),
                  child: Align(
                    alignment: Alignment.centerRight,
                    child: Text(
                      'Updated ${PatientFormat.weekdayDate(_wroteAt ?? visit.therapistNotesAt!)}',
                      style: CruType.caption.tabular.tint(c.label3),
                    ),
                  ),
                ),
              if (canWrite && draft.isNotEmpty)
                _NoteDraft(
                  text: draft,
                  onAdd: () {
                    final had = _note.text.trimRight();
                    _note.text = had.isEmpty ? draft : '$had\n\n$draft';
                    _noteChanged(_note.text);
                  },
                ),
              _NoteField(
                controller: _note,
                readOnly: !canWrite,
                onChanged: _noteChanged,
              ),
              if (canWrite) ...[
                const SizedBox(height: CruSpace.s12),
                Wrap(
                  spacing: CruSpace.s8,
                  runSpacing: CruSpace.s8,
                  children: [
                    _AiButton(
                      label: 'Transcribe',
                      icon: CruIcons.mic,
                      semanticLabel: 'Transcribe this visit with Scribe',
                      onPressed: () => _transcribe(visit),
                    ),
                    if (pictures.isNotEmpty)
                      _SarvamButton(
                        reading: _reading,
                        onPressed: () => _readWithSarvam(pictures),
                      ),
                  ],
                ),
              ],
            ],
          ),
        ),
      if (scribeNotes.isNotEmpty)
        _Section(
          label: 'Scribe notes',
          rows: true,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final n in scribeNotes)
                _ScribeNoteRow(
                  note: n,
                  onOpen: () => openSessionNote(
                    context,
                    note: n,
                    patient: widget.patient,
                  ),
                ),
            ],
          ),
        ),
    ];

    return DentalPanelDialog(
      title: visitTitle(visit),
      subtitle: subtitle,
      leading: CruDateTile(
        month: PatientFormat.month(t),
        day: PatientFormat.dayOfMonth(t),
        upcoming: upcoming,
      ),
      width: _dialogWidth,
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (!canSchedule) ...[
            const SizedBox(height: CruSpace.s12),
            Padding(
              padding: _Section._inset,
              child: Align(
                alignment: Alignment.centerLeft,
                child: VisitStatusText(status: status),
              ),
            ),
          ],
          // The vitals in the note, at a glance; no room when there are none.
          if (clinical)
            ListenableBuilder(
              listenable: _note,
              builder: (context, _) {
                final parsed = SessionNoteSections.parse(_note.text);
                final vitals = parsed.vitals;
                final next = parsed.followUpDate(visit.scheduledStart);
                final today = DateTime(now.year, now.month, now.day);
                final showAsk =
                    next != null &&
                    next.difference(today).inDays >= 2 &&
                    visit.status != VisitStatus.cancelled &&
                    widget.patient.phone.trim().isNotEmpty &&
                    canWrite;
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (vitals.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: CruSpace.s16),
                        child: _VitalChips(vitals: vitals, onOpen: _openTrend),
                      ),
                    if (showAsk)
                      Padding(
                        padding: const EdgeInsets.only(top: CruSpace.s16),
                        child: _FollowUpAskRow(
                          followUp: next,
                          askOn: FollowUpAskService.askDate(next, now),
                          on: _askOn,
                          busy: _askBusy,
                          onToggle: _toggleAsk,
                        ),
                      ),
                  ],
                );
              },
            ),
          for (final s in sections) ...[
            const SizedBox(height: CruSpace.s16),
            s,
          ],
          const SizedBox(height: CruSpace.s8),
        ],
      ),
    );
  }
}

/// A group label ("Session note") with an optional action on the right,
/// then its content. Content lines up with the dialog title; [rows] lets
/// pressable rows run 8 px wider so their hover fill has room and their
/// text still lines up.
/// What the 3D body recorded for a visit; empty when nothing was.
BodySession _givenIn(WidgetRef ref, String patientId, String visitId) =>
    BodySession(
      visitId: visitId,
      at: DateTime.now(),
      label: '',
      record:
          (ref
                      .watch(
                        patientRecordsProvider((
                          patientId: patientId,
                          kind: RecKind.physioSession,
                        )),
                      )
                      .value ??
                  const <DentalRecord>[])
              .where((r) => r.str('visitId') == visitId)
              .fold<DentalRecord?>(
                null,
                (a, b) => a == null || b.updatedAt.isAfter(a.updatedAt) ? b : a,
              ),
    );

List<ModalityApplication> _machines(WidgetRef ref, String patientId) =>
    modalityApplications(
      ref
              .watch(
                patientRecordsProvider((
                  patientId: patientId,
                  kind: RecKind.physioModality,
                )),
              )
              .value ??
          const <DentalRecord>[],
    );

/// What the session would add to the note, ready to read and add.
class _NoteDraft extends StatelessWidget {
  const _NoteDraft({required this.text, required this.onAdd});

  final String text;
  final VoidCallback onAdd;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    return Container(
      margin: const EdgeInsets.only(bottom: CruSpace.s12),
      padding: const EdgeInsets.all(CruSpace.s12),
      decoration: BoxDecoration(
        color: c.inset,
        borderRadius: BorderRadius.circular(CruRadius.control),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('From this session', style: CruType.groupLabel.tint(c.label3)),
          const SizedBox(height: CruSpace.s6),
          Text(text, style: CruType.subhead.tint(c.label2)),
          const SizedBox(height: CruSpace.s8),
          CruCapsuleButton(
            label: 'Add to note',
            semanticLabel: 'Add what was done in this session to the note',
            onPressed: onAdd,
          ),
        ],
      ),
    );
  }
}

/// Supplies used in this session without a treatment they belong to, as said
/// to the microphone.
class _AlsoUsed extends ConsumerWidget {
  const _AlsoUsed({
    required this.patient,
    required this.visitId,
    required this.used,
    required this.canEdit,
  });

  final Patient patient;
  final String visitId;
  final List<Supply> used;
  final bool canEdit;

  Future<void> _edit(BuildContext context, WidgetRef ref) async {
    final store = ref.read(supplyStoreProvider);
    final book = BodySessionBook(
      repo: ref.read(dentalRecordsRepoProvider),
      doctorId: ref.read(dentalDoctorIdProvider),
      patientId: patient.id,
      clock: DateTime.now,
      visits:
          ref.read(patientSummaryProvider(patient.id)).value?.visits ??
          const [],
      supplies: store,
      onError: (_) {
        if (context.mounted) recToast(context, 'Could not save. Try again.');
      },
    );
    await book.load();
    if (!context.mounted) return;
    final key = treatmentKey(kOtherUse);
    final session = book.byKey(visitId);
    final next = await showSuppliesDialog(
      context,
      store: store,
      treatment: const SessionTreatment(kOtherUse),
      supplies: session.supplies[key] ?? const [],
    );
    if (next == null) return;
    book.setSupplies(session, key, next);
    await book.saved;
    sessionChanged.add(patient.id);
    if (!context.mounted) return;
    ref.invalidate(
      patientRecordsProvider((
        patientId: patient.id,
        kind: RecKind.physioSession,
      )),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) => _Section(
    label: 'Also used',
    trailing: canEdit
        ? CruCapsuleButton(
            label: 'Edit',
            semanticLabel: 'Edit the supplies used',
            onPressed: () => _edit(context, ref),
          )
        : null,
    child: Text(
      suppliesLine(used),
      style: CruType.text.w600.tabular.tint(context.cru.label),
    ),
  );
}

/// The exercises and treatments given in this session, from the 3D body.
class _GivenInSession extends ConsumerWidget {
  const _GivenInSession({
    required this.patient,
    required this.visitId,
    required this.canEdit,
  });

  final Patient patient;
  final String visitId;
  final bool canEdit;

  /// Reads the session afresh, so what goes out is what is saved.
  Future<void> _send(BuildContext context, WidgetRef ref) async {
    final book = BodySessionBook(
      repo: ref.read(dentalRecordsRepoProvider),
      doctorId: ref.read(dentalDoctorIdProvider),
      patientId: patient.id,
      clock: DateTime.now,
      visits:
          ref.read(patientSummaryProvider(patient.id)).value?.visits ??
          const [],
    );
    await book.load();
    final session = book.byKey(visitId);
    if (!context.mounted || session.isEmpty) return;
    await showSendSession(
      context,
      patient: patient,
      session: session,
      onSent: (at) => book.setSent(session, at),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.cru;
    final session = _givenIn(ref, patient.id, visitId);
    final machines = _machines(ref, patient.id);
    final rows = [
      for (final e in session.exercises) (e.name, e.doseText, null),
      for (final t in session.treatments)
        (
          t.name,
          [
            t.where,
            suppliesLine(session.supplies[t.key] ?? const []),
          ].where((s) => s.isNotEmpty).join('\n'),
          machines
              .where(
                (a) =>
                    a.record.str('sessionId') == session.record?.id &&
                    a.record.str('treatmentKey') == t.key,
              )
              .firstOrNull,
        ),
    ];
    if (rows.isEmpty && !canEdit) return const SizedBox.shrink();
    return _Section(
      label: 'Exercises and treatments',
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (rows.isNotEmpty && canEdit) ...[
            CruCapsuleButton(
              label: 'Send',
              semanticLabel: 'Send this session to the patient',
              onPressed: () => _send(context, ref),
            ),
            const SizedBox(width: CruSpace.s8),
          ],
          CruCapsuleButton(
            label: rows.isEmpty ? 'Add' : 'Open',
            semanticLabel: 'Open this session on the 3D body',
            onPressed: () => openBodyStudio(context, patient, visitId: visitId),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (rows.isEmpty)
            Text('None yet.', style: CruType.subhead.tint(c.label2)),
          for (final (name, detail, machine) in rows)
            Padding(
              padding: const EdgeInsets.only(bottom: CruSpace.s8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(name, style: CruType.text.w600.tint(c.label)),
                  Text(detail, style: CruType.caption.tint(c.label2)),
                  if (machine != null) ...[
                    if (settingsText(machine) case final s when s.isNotEmpty)
                      Text(s, style: CruType.caption.tabular.tint(c.label2)),
                    if (canEdit)
                      LastSettingsButton(application: machine, all: machines),
                  ],
                ],
              ),
            ),
        ],
      ),
    );
  }
}

class _Section extends StatelessWidget {
  const _Section({
    required this.label,
    required this.child,
    this.trailing,
    this.rows = false,
  });

  final String label;
  final Widget child;
  final Widget? trailing;
  final bool rows;

  static const _inset = EdgeInsets.symmetric(horizontal: CruSpace.s8);

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: _inset,
          child: SizedBox(
            height: CruSize.rowCapsule,
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    label,
                    style: CruType.groupLabel.tabular.tint(c.label3),
                  ),
                ),
                ?trailing,
              ],
            ),
          ),
        ),
        const SizedBox(height: CruSpace.s8),
        if (rows) child else Padding(padding: _inset, child: child),
      ],
    );
  }
}

/// The session note, written the way the patient note is: plain text, no
/// box, growing with what is written.
class _NoteField extends StatelessWidget {
  const _NoteField({
    required this.controller,
    required this.readOnly,
    required this.onChanged,
  });

  final TextEditingController controller;
  final bool readOnly;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    return TextField(
      controller: controller,
      readOnly: readOnly,
      onChanged: onChanged,
      minLines: 6,
      maxLines: null,
      keyboardType: TextInputType.multiline,
      textCapitalization: TextCapitalization.sentences,
      cursorColor: c.accent,
      style: CruType.body.tint(c.label),
      decoration: InputDecoration.collapsed(
        hintText: readOnly ? 'No note for this visit' : 'Write a note…',
        hintStyle: CruType.body.tint(c.label3),
      ),
    );
  }
}

/// The headings a session note is written under: what Sarvam reads a
/// scanned note into, so a typed note and a scanned one match.
const _sessionHeadings = [
  'Vitals',
  'Symptoms',
  'Examination',
  "Doctor's impression",
  'Medicines',
  'Tests advised',
  'Advice',
  'Follow-up',
];

/// "Saving…", "Saved", or "Not saved · Retry" beside the note label.
class _SaveState extends StatelessWidget {
  const _SaveState({
    required this.saving,
    required this.failed,
    required this.dirty,
    required this.hasNote,
    required this.onRetry,
  });

  final bool saving;
  final bool failed;
  final bool dirty;
  final bool hasNote;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    if (failed) {
      return CruLink(
        label: 'Not saved · Retry',
        color: c.amberText,
        onPressed: onRetry,
      );
    }
    final text = saving || dirty ? 'Saving…' : (hasNote ? 'Saved' : null);
    if (text == null) return const SizedBox.shrink();
    return Text(text, style: CruType.caption.tint(c.label3));
  }
}

/// An AI action in violet (Transcribe, Read with Sarvam).
class _AiButton extends StatelessWidget {
  const _AiButton({
    required this.label,
    required this.icon,
    required this.semanticLabel,
    required this.onPressed,
  });

  final String label;
  final CruIconData icon;
  final String semanticLabel;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    return CruPressable(
      onTap: onPressed,
      semanticLabel: semanticLabel,
      builder: (context, hovered) => AnimatedContainer(
        duration: CruMotion.of(context, CruMotion.fast),
        curve: CruMotion.curve,
        height: CruSize.rowCapsule,
        padding: const EdgeInsets.symmetric(horizontal: CruSpace.s12),
        decoration: ShapeDecoration(
          color: hovered ? c.aiTint : c.surface,
          shape: StadiumBorder(side: BorderSide(color: c.hairline)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            CruIcon(icon, size: 14, strokeWidth: 2, color: c.ai),
            const SizedBox(width: CruSpace.s6),
            Text(label, style: CruType.subhead.w500.tint(c.ai)),
          ],
        ),
      ),
    );
  }
}

/// The vitals from the session note as small pills: "BP 138/88". BP, HR,
/// Temp and SpO₂ open their trend; a reading outside the general range
/// gets a small grey arrow.
class _VitalChips extends StatelessWidget {
  const _VitalChips({required this.vitals, required this.onOpen});

  final List<({String name, String value})> vitals;
  final ValueChanged<String> onOpen;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: _Section._inset,
      child: Row(
        children: [
          for (final v in vitals) ...[
            _pill(c, v),
            const SizedBox(width: CruSpace.s8),
          ],
        ],
      ),
    );
  }

  Widget _pill(CruColors c, ({String name, String value}) v) {
    final label = v.name.isEmpty ? '' : SessionNoteSections.vitalLabel(v.name);
    final hint = label.isEmpty ? null : vitalHint(label, v.value);
    final tappable = isTrendVital(label);
    Widget content(bool hovered) => Container(
      padding: const EdgeInsets.symmetric(
        horizontal: CruSpace.s12,
        vertical: CruSpace.s4,
      ),
      decoration: ShapeDecoration(
        color: hovered ? c.hoverFill : c.inset,
        shape: const StadiumBorder(),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text.rich(
            TextSpan(
              children: [
                if (v.name.isNotEmpty)
                  TextSpan(
                    text: '$label  ',
                    style: CruType.subhead.tabular.tint(c.label2),
                  ),
                TextSpan(
                  text: v.value,
                  style: CruType.subhead.tabular.w500.tint(c.label),
                ),
              ],
            ),
          ),
          if (hint != null) ...[
            const SizedBox(width: CruSpace.s4),
            VitalHintGlyph(up: hint.up),
          ],
        ],
      ),
    );
    if (!tappable) return content(false);
    return CruPressable(
      onTap: () => onOpen(label),
      semanticLabel: 'Show the $label readings over time',
      builder: (context, hovered) => content(hovered),
    );
  }
}

/// "Follow-up  Tue 21 Dec" and the switch for the WhatsApp ask that goes
/// out a few days before it.
class _FollowUpAskRow extends StatelessWidget {
  const _FollowUpAskRow({
    required this.followUp,
    required this.askOn,
    required this.on,
    required this.busy,
    required this.onToggle,
  });

  final DateTime followUp;
  final DateTime askOn;
  final bool on;
  final bool busy;
  final VoidCallback onToggle;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    final fmt = DateFormat('EEE d MMM');
    return Padding(
      padding: _Section._inset,
      child: Row(
        children: [
          Expanded(
            child: Text.rich(
              TextSpan(
                children: [
                  TextSpan(
                    text: 'Follow-up  ',
                    style: CruType.subhead.tint(c.label2),
                  ),
                  TextSpan(
                    text: fmt.format(followUp),
                    style: CruType.subhead.tabular.w500.tint(c.label),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(width: CruSpace.s12),
          Flexible(
            child: CruPressable(
              onTap: busy ? null : onToggle,
              semanticLabel: 'Ask on WhatsApp, ${on ? 'on' : 'off'}',
              builder: (context, hovered) => Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Flexible(
                    child: Text(
                      'Ask on WhatsApp ${fmt.format(askOn)}',
                      style: CruType.subhead.tabular.tint(c.label2),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  const SizedBox(width: CruSpace.s8),
                  CruSwitch(value: on, enabled: !busy, hovered: hovered),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Sarvam AI's own mark as the button that reads the visit's pictures with
/// Sarvam: black on light, white on dark. Dimmed while it is reading.
class _SarvamButton extends StatelessWidget {
  const _SarvamButton({required this.reading, required this.onPressed});

  final bool reading;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    return CruPressable(
      onTap: reading ? null : onPressed,
      semanticLabel: reading
          ? 'Reading with Sarvam AI'
          : 'Read this visit’s pictures with Sarvam AI',
      tooltip: 'Read with Sarvam AI',
      builder: (context, _) => AnimatedOpacity(
        duration: CruMotion.of(context, CruMotion.fast),
        opacity: reading ? 0.4 : 1,
        child: SizedBox(
          width: CruSize.rowCapsule,
          height: CruSize.rowCapsule,
          child: Padding(
            padding: const EdgeInsets.all(CruSpace.s4),
            child: Image.asset(
              dark
                  ? 'assets/images/sarvam/sarvam_white.png'
                  : 'assets/images/sarvam/sarvam_black.png',
              fit: BoxFit.contain,
              semanticLabel: 'Sarvam AI',
            ),
          ),
        ),
      ),
    );
  }
}

/// The visit's files as a row of pictures that scrolls sideways, with an
/// Add tile at the end.
class _FilesStrip extends StatelessWidget {
  const _FilesStrip({
    required this.files,
    required this.adding,
    required this.onAdd,
    required this.onOpen,
  });

  final List<PatientFile> files;
  final bool adding;
  final VoidCallback? onAdd;
  final ValueChanged<PatientFile> onOpen;

  static const _w = 88.0;
  static const _h = 104.0;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    return SizedBox(
      height: _h,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: _Section._inset,
        children: [
          for (final f in files) ...[
            CruPressable(
              onTap: () => onOpen(f),
              semanticLabel: 'Open ${f.name}',
              builder: (context, _) => FileThumb(
                file: f,
                width: _w,
                height: _h,
                radius: CruRadius.control,
              ),
            ),
            const SizedBox(width: CruSpace.s8),
          ],
          if (onAdd != null)
            CruPressable(
              onTap: adding ? null : onAdd,
              semanticLabel: 'Add files to this visit',
              builder: (context, hovered) => Container(
                width: _w,
                height: _h,
                alignment: Alignment.center,
                decoration: ShapeDecoration(
                  color: hovered ? c.hoverFill : c.inset,
                  shape: cruShape(CruRadius.control),
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    CruIcon(FileIcons.upload, size: 20, color: c.label2),
                    const SizedBox(height: CruSpace.s4),
                    Text(
                      adding ? 'Adding…' : 'Add',
                      style: CruType.subhead.tint(c.label2),
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// A note Scribe wrote for this visit: its title and time. Opens it.
class _ScribeNoteRow extends StatelessWidget {
  const _ScribeNoteRow({required this.note, required this.onOpen});

  final ConsultationNote note;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    final sub = [
      DateFormat('h:mm a').format(note.createdAt),
      if (note.status == ConsultationNoteStatus.draft) 'Needs review',
      if (note.isEdited) 'Edited',
    ].join(' · ');
    return _HoverRow(
      onTap: onOpen,
      semanticLabel: 'Open the Scribe note ${sessionTitle(note)}',
      leading: Container(
        width: CruSize.iconTile,
        height: CruSize.iconTile,
        alignment: Alignment.center,
        decoration: ShapeDecoration(
          color: c.aiTint,
          shape: cruShape(CruRadius.iconTile),
        ),
        child: CruIcon(
          CruIcons.sparkleSingle,
          size: 16,
          strokeWidth: 2,
          color: c.ai,
        ),
      ),
      title: sessionTitle(note),
      subtitle: sub,
      trailing: CruIcon(CruIcons.chevronRight, size: 18, color: c.label3),
    );
  }
}

/// A pressable row with a hover fill: 36 px leading, title and subtitle.
class _HoverRow extends StatelessWidget {
  const _HoverRow({
    required this.onTap,
    required this.semanticLabel,
    required this.leading,
    required this.title,
    required this.subtitle,
    this.trailing,
  });

  final VoidCallback onTap;
  final String semanticLabel;
  final Widget leading;
  final String title;
  final String subtitle;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    return CruPressable(
      onTap: onTap,
      scaleOnPress: false,
      semanticLabel: semanticLabel,
      builder: (context, hovered) => AnimatedContainer(
        duration: CruMotion.of(context, CruMotion.fast),
        curve: CruMotion.curve,
        padding: const EdgeInsets.symmetric(
          horizontal: CruSpace.s8,
          vertical: CruSpace.s8,
        ),
        decoration: ShapeDecoration(
          color: hovered ? c.hoverFill : c.hoverFill.withValues(alpha: 0),
          shape: cruShape(CruRadius.control),
        ),
        child: Row(
          children: [
            leading,
            const SizedBox(width: CruSpace.s12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    title,
                    style: CruType.row.tint(c.label),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  Text(
                    subtitle,
                    style: CruType.subhead.tabular.tint(c.label2),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ),
            ),
            if (trailing != null) ...[
              const SizedBox(width: CruSpace.s12),
              trailing!,
            ],
          ],
        ),
      ),
    );
  }
}

/// One of the visit's quick actions: icon over a short label.
class _VisitActionTile extends StatelessWidget {
  const _VisitActionTile({
    required this.label,
    required this.icon,
    required this.onTap,
  });

  final String label;
  final CruIconData icon;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: CruSpace.s12),
        decoration: BoxDecoration(
          color: c.inset,
          borderRadius: BorderRadius.circular(CruRadius.control),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            CruIcon(icon, size: 20, color: c.accent),
            const SizedBox(height: CruSpace.s4),
            Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: CruType.caption.w600.tint(c.accent),
            ),
          ],
        ),
      ),
    );
  }
}
