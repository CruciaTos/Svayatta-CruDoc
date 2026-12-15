import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' show lerpDouble;

import 'package:flutter/material.dart' hide showDialog;
import 'package:doctor_management_app/core/ui/adaptive_alerts.dart';
import 'package:doctor_management_app/features/scan/presentation/powered_by_sarvam.dart';
import 'package:doctor_management_app/core/ui/pop_from_below.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import 'package:doctor_management_app/core/clinic/clinic_permission.dart';
import 'package:doctor_management_app/core/clinic/clinic_session.dart';
import 'package:doctor_management_app/core/services/ai_consent.dart';
import 'package:doctor_management_app/features/appointments/data/model/visits_model.dart';
import 'package:doctor_management_app/features/appointments/data/providers/visit_providers.dart';
import 'package:doctor_management_app/features/appointments/presentation/patient_picker_dialog.dart';
import 'package:doctor_management_app/features/files/data/files_repository.dart';
import 'package:doctor_management_app/features/files/presentation/widgets/note_editing.dart';
import 'package:doctor_management_app/features/mobile/mobile_kit.dart';
import 'package:doctor_management_app/features/patients/data/models/patient.dart';
import 'package:doctor_management_app/features/patients/data/providers/patient_providers.dart';
import 'package:doctor_management_app/features/patients/data/providers/session_choices.dart';
import 'package:doctor_management_app/features/patients/data/providers/session_files_provider.dart';
import 'package:doctor_management_app/features/patients/presentation/quick_patient_dialog.dart';
import 'package:doctor_management_app/features/scan/data/sarvam/sarvam_scan_reader.dart';
import 'package:doctor_management_app/features/scan/data/scan_capture.dart';
import 'package:doctor_management_app/features/scan/data/scan_read_queue.dart';
import 'package:doctor_management_app/features/scan/data/suggest/patient_matcher.dart';
import 'package:doctor_management_app/features/scan/presentation/scan_crop_page.dart';
import 'package:doctor_management_app/features/scan/presentation/scan_extract_page.dart';
import 'package:doctor_management_app/features/scan/presentation/scan_flow.dart';
import 'package:doctor_management_app/features/scan/presentation/scan_suggestion_controller.dart';
import 'package:doctor_management_app/features/subscription/presentation/scan_credits_ui.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

/// The two round buttons at the top right of an open note, and the room the
/// writing leaves for them.
const double _noteActionSize = 40;
const double _noteActionsRoom =
    _noteActionSize * 2 + CruSpace.s4 + CruSpace.s6 * 2;

/// The suggested patient's chip, above the patient's own.
const double _hintHeight = 40;

/// The side padding and icon gap of the two pills on a photo; tighter when
/// "Suggested note" has to share a narrow phone with the patient.
double _pillInset(bool compact) => compact ? CruSpace.s12 : CruSpace.s16;
double _pillGap(bool compact) => compact ? CruSpace.s6 : CruSpace.s8;

/// [MobileType.subhead] as it is drawn on this page, for measuring: the
/// theme's own letter spacing comes with it.
TextStyle _drawn(BuildContext context) =>
    Theme.of(context).textTheme.bodyMedium?.merge(MobileType.subhead) ??
    MobileType.subhead;

/// One photo being reviewed.
class _Shot implements ScanPhoto {
  _Shot(this.page, this.patient);

  @override
  ScannedPage page;
  final TextEditingController note = TextEditingController();
  final FocusNode noteFocus = FocusNode();

  /// The note is being written.
  bool writing = false;
  Patient? patient;

  /// The session it also goes in; null: under the patient only, which is
  /// how every photo starts.
  Visit? visit;

  /// The note text last seen, to tell typing from moving the cursor.
  String lastText = '';

  /// The suggested note accepted last.
  String? accepted;

  /// The note as an accepted suggestion left it; null once it was added to
  /// other writing.
  String? taken;

  /// The note holds what Sarvam wrote, so it has the longer limit.
  bool longNote = false;

  /// A patient the page names whom the person turned down for this photo.
  String? kept;

  /// Asking before the photo is sent to Sarvam.
  bool asking = false;

  /// How it is shown: quarter turns clockwise (not wrapped, so the picture
  /// always turns the short way), then mirrored left to right.
  int turns = 0;
  bool mirrored = false;

  /// A note is being written or has been.
  bool get noted => writing || note.text.trim().isNotEmpty;

  bool get isTurned => turns % 4 != 0 || mirrored;

  /// The picture with the turns and mirroring written into it.
  @override
  Future<ScannedPage> finished() async =>
      isTurned ? await ScanCapture.turned(page, turns, mirrored) : page;
}

/// What an open note offers besides writing.
class _NoteAssist {
  const _NoteAssist({
    this.pending = false,
    this.preview,
    this.reading = false,
    this.sarvamBusy = false,
    this.sarvamRead = false,
  });

  /// A suggestion is waiting to be accepted.
  final bool pending;

  /// The suggestion shown in the note's place, not yet part of it.
  final String? preview;

  /// The page is still being read and has nothing to give yet.
  final bool reading;
  final bool sarvamBusy;
  final bool sarvamRead;
}

/// What happens after Done: the photos just taken, one at a time and swiped
/// through. Each has its own patient (tapped on the picture; held, it
/// becomes every photo's), note and session, and can be retaken, turned,
/// mirrored or removed. Saving puts them in those patients' files.
///
/// [patient] starts every photo on that patient. The AI uses of a scan
/// (session note, record, supplier bill) are behind "Use with AI".
class ScanReviewPage extends ConsumerStatefulWidget {
  const ScanReviewPage({
    super.key,
    required this.pages,
    this.patient,
    required this.inventory,
    required this.revenue,
  });

  final List<ScannedPage> pages;
  final Patient? patient;
  final bool inventory;
  final bool revenue;

  @override
  ConsumerState<ScanReviewPage> createState() => _ScanReviewPageState();
}

class _ScanReviewPageState extends ConsumerState<ScanReviewPage> {
  /// The session lines and Save under the photo.
  static const double _panelHeight = 154;

  /// The pager shows a sliver of the next photo, so a page — and the note
  /// card inside it — is narrower than the screen. The session lines and
  /// Save take the same margin, so the note and the lines read as one
  /// column. The photo itself is left out of it: its width follows the
  /// page it is a picture of.
  static const double _pagerFraction = 0.9;
  static double _columnInset(BuildContext context) =>
      MediaQuery.sizeOf(context).width * (1 - _pagerFraction) / 2 + _pagePad;

  late final List<_Shot> _shots = [
    for (final p in widget.pages) _Shot(p, widget.patient),
  ];

  /// How far the first photo has been pulled to the right. Past
  /// [_addPull] the camera opens for another page.
  double _pulled = 0;
  static const double _addPull = 90;
  bool _adding = false;

  /// Saved or removed; their text boxes are let go with the page.
  final List<_Shot> _gone = [];

  final PageController _pager = PageController(
    viewportFraction: _pagerFraction,
  );
  int _index = 0;

  /// Saving, or preparing the pictures.
  bool _busy = false;

  /// What is suggested for each photo. Nothing is applied until tapped.
  late final ScanSuggestionController _suggest;

  @override
  void initState() {
    super.initState();
    _suggest = ScanSuggestionController(
      reader: ref.read(scanReadQueueProvider),
      sarvam: () => ref.read(scanSarvamReaderProvider),
    );
    for (final s in _shots) {
      _suggest.add(s);
      s.note.addListener(() => _noteChanged(s));
    }
    if (_shots.isNotEmpty) _suggest.focus(_shots.first);
    ref.listenManual(
      scanOwnDetailsProvider,
      (_, own) => _suggest.setOwnDetails(own),
      fireImmediately: true,
    );
    // Patients still loading are matched when they arrive.
    ref.listenManual(patientsStreamProvider, (_, next) {
      final all = next.value;
      if (all == null) return;
      _suggest.setPatients(visiblePatients(all, ClinicSession.instance.access));
    }, fireImmediately: true);
    _suggest.addListener(_suggested);
  }

  void _suggested() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _suggest.dispose();
    _pager.dispose();
    for (final s in _shots.followedBy(_gone)) {
      s.note.dispose();
      s.noteFocus.dispose();
    }
    super.dispose();
  }

  // ---- Patient and session -----------------------------------------------

  /// The patient's recent sessions; null when they could not be read.
  Future<List<Visit>?> _sessionsOf(Patient patient) async {
    try {
      final all = await ref
          .read(visitRepositoryProvider)
          .watchVisitsForPatient(patient.id)
          .first
          .timeout(const Duration(seconds: 4));
      return sessionChoices(all, DateTime.now()).take(12).toList();
    } catch (e) {
      debugPrint('[ScanReview] visits unavailable: $e');
      return null;
    }
  }

  void _give(_Shot shot, Patient patient) {
    if (shot.patient?.id == patient.id) return;
    shot
      ..patient = patient
      ..visit = null;
  }

  Future<void> _assign(_Shot shot) async {
    if (_busy) return;
    FocusScope.of(context).unfocus();
    final patient = await showPatientPickerDialog(
      mobileRoot(context),
      title: 'Whose photo is this?',
    );
    if (patient == null || !mounted) return;
    setState(() => _give(shot, patient));
  }

  /// This photo's patient for every photo.
  void _useForAll(_Shot from) {
    final patient = from.patient;
    if (patient == null || _busy) return;
    MobileHaptics.commit();
    setState(() {
      for (final s in _shots) {
        _give(s, patient);
      }
    });
    mobileSay(context, 'All photos set to ${patient.fullName}.');
  }

  /// The suggested patient's chip was tapped.
  Future<void> _useHint(_Shot shot, ScanPatientHint hint) async {
    if (_busy) return;
    FocusScope.of(context).unfocus();
    void give(Patient patient) {
      // The photo may have been saved or removed while a sheet was open.
      if (!mounted || _busy || !_shots.contains(shot)) return;
      MobileHaptics.commit();
      setState(() => _give(shot, patient));
    }

    switch (hint.kind) {
      case ScanHintKind.confident || ScanHintKind.fromPhoto:
        give(hint.patient!);
      case ScanHintKind.choices:
        await showMobileActionSheet(
          context,
          title: 'Whose photo is this?',
          actions: [
            for (final candidate in hint.candidates)
              MobileSheetAction(
                label: candidate.patient.fullName.trim(),
                detail: scanCandidateDetail(candidate),
                icon: CruIcons.user,
                tone: MobileTone.blue,
                onTap: () => give(candidate.patient),
              ),
          ],
        );
      case ScanHintKind.add:
        final patient = await showQuickPatientDialog(
          mobileRoot(context),
          initialName: hint.name!,
        );
        if (patient != null) give(patient);
      case ScanHintKind.differs:
        final named = hint.patient!;
        final chosen = shot.patient;
        if (chosen == null) return;
        await showMobileActionSheet(
          context,
          title: hint.label,
          actions: [
            MobileSheetAction(
              label: 'Switch to ${named.fullName.trim()}',
              detail: scanCandidateDetail(hint.candidates.first),
              icon: CruIcons.userCheck,
              tone: MobileTone.amber,
              onTap: () => give(named),
            ),
            MobileSheetAction(
              label: 'Keep ${chosen.fullName.trim()}',
              icon: CruIcons.check,
              onTap: () {
                if (mounted) setState(() => shot.kept = named.id);
              },
            ),
          ],
        );
    }
  }

  /// "Yes": which of the patient's recent sessions the photo goes in.
  /// Backing out leaves it as it was.
  Future<void> _pickSession(_Shot shot) async {
    final patient = shot.patient;
    if (patient == null || _busy) return;
    FocusScope.of(context).unfocus();
    final choices = await _sessionsOf(patient);
    if (!mounted) return;
    if (choices == null || choices.isEmpty) {
      mobileSay(
        context,
        choices == null
            ? "Couldn't read the sessions. Try again."
            : '${patient.firstName} has no recent sessions.',
      );
      return;
    }
    final now = DateTime.now();
    await showMobileActionSheet(
      context,
      title: 'Which session?',
      subtitle: patient.fullName,
      actions: [
        for (final v in choices)
          MobileSheetAction(
            label: sessionLabel(v, now),
            icon: v.id == shot.visit?.id ? CruIcons.check : CruIcons.calendar,
            tone: v.id == shot.visit?.id ? MobileTone.blue : MobileTone.slate,
            onTap: () => setState(() => shot.visit = v),
          ),
      ],
    );
  }

  // ---- The note ----------------------------------------------------------

  /// Opens this photo's note under it, with the keyboard. A suggested note
  /// is read first, so the keyboard waits for a tap on it.
  void _writeNote(_Shot shot) {
    if (_busy || shot.writing) return;
    MobileHaptics.select();
    final suggested = _assistOf(shot).preview != null;
    setState(() => shot.writing = true);
    if (!suggested) _focusNote(shot);
  }

  void _focusNote(_Shot shot) {
    // The field is there once this frame is built.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && shot.writing) shot.noteFocus.requestFocus();
    });
  }

  /// A tap on the suggested text: on to writing.
  void _writeOver(_Shot shot) {
    if (_busy) return;
    // With writing under it, the suggestion makes way for it.
    if (shot.note.text.trim().isNotEmpty) _suggest.seen(shot);
    if (!shot.writing) setState(() => shot.writing = true);
    _focusNote(shot);
  }

  void _noteChanged(_Shot shot) {
    if (shot.note.text == shot.lastText) return;
    shot.lastText = shot.note.text;
    // Typed over: a new Sarvam note stops covering it.
    _suggest.seen(shot);
    if (mounted) setState(() {});
  }

  _NoteAssist _assistOf(_Shot shot) {
    final s = _suggest.of(shot);
    final text = shot.note.text;
    final pending = scanSuggestionPending(text, s.note, shot.accepted);
    return _NoteAssist(
      pending: pending,
      preview: pending && (text.trim().isEmpty || s.fresh) ? s.note : null,
      reading: !pending && s.reading,
      sarvamBusy: s.sarvamBusy,
      sarvamRead: s.sarvamRead,
    );
  }

  void _accept(_Shot shot) {
    if (_busy) return;
    final s = _suggest.of(shot);
    final offered = s.note;
    final text = shot.note.text;
    if (offered == null ||
        !scanSuggestionPending(text, offered, shot.accepted)) {
      return;
    }
    final long = shot.longNote || s.noteFromSarvam;
    final next = noteWithSuggestion(
      text,
      offered,
      earlier: shot.taken,
      limit: scanNoteLimit(text, sarvam: long),
    );
    if (next == text.trimRight()) {
      mobileSay(context, 'No room left in the note.');
      return;
    }
    MobileHaptics.commit();
    final whole = text.trim().isEmpty || text.trim() == shot.taken;
    shot
      ..accepted = offered
      ..taken = whole ? next : null
      ..longNote = long;
    shot.note.value = TextEditingValue(
      text: next,
      selection: TextSelection.collapsed(offset: next.length),
    );
    _suggest.seen(shot);
  }

  /// A second, paid reading of this photo, after asking the first time.
  Future<void> _readWithSarvam(_Shot shot) async {
    if (_busy || shot.asking) return;
    final now = _suggest.of(shot);
    if (now.sarvamBusy || now.sarvamRead) return;
    shot.asking = true;
    try {
      if (!await AiConsent.granted) throw const AiConsentRequired();
      if (!mounted) return;
      final credits = await readScanCredits(context);
      if (!mounted) return;
      if (credits < 1) {
        await showNoScanCredits(context);
        return;
      }
      if (!await SarvamConsent.granted) {
        if (!mounted) return;
        final yes = await _confirm(
          'Read this photo with Sarvam AI?',
          '1 page uses 1 credit. You have $credits '
              '${creditsWord(credits)}. The photo is sent to Sarvam AI. '
              'Check what comes back before saving.',
          'Send · 1 credit',
          footer: const PoweredBySarvam(),
        );
        if (!yes) return;
        await SarvamConsent.set(true);
      }
      if (!mounted || _busy || !_shots.contains(shot)) return;
      final clinic = ClinicSession.instance.tenantId;
      if (clinic == null) {
        mobileSay(context, 'Sign in again to continue.');
        return;
      }
      // The controller guards against a second send from here on, and a
      // retaken photo may be asked about while this one is still out.
      final reading = _suggest.readWithSarvam(shot, clinicId: clinic);
      shot.asking = false;
      await reading;
      if (mounted) {
        await sayIfCreditsLow(context, after: 1, before: credits);
      }
    } on AiConsentRequired catch (e) {
      if (mounted) mobileSay(context, e.toString());
    } on SarvamNoCreditsException {
      if (mounted) await showNoScanCredits(context);
    } on SarvamScanException catch (e) {
      if (mounted) mobileSay(context, e.message);
    } finally {
      shot.asking = false;
    }
  }

  void _noteDone(_Shot shot) {
    if (!shot.writing) return;
    shot.noteFocus.unfocus();
    setState(() => shot.writing = false);
  }

  /// The room a note has to be written in.
  double _writingHeight(BuildContext context) =>
      MediaQuery.textScalerOf(context).scale(19) * 4 + 60;

  /// How tall the note under a photo wants to be: room to write in while
  /// writing, more for a long note or suggestion (the photo's page caps it),
  /// and when done just what it says, up to three lines.
  double _noteHeight(BuildContext context, _Shot shot, _NoteAssist assist) {
    final scaler = MediaQuery.textScalerOf(context);
    final width = MediaQuery.sizeOf(context).width * _pagerFraction;
    double measure(String text, double room, {int? lines}) {
      final painter = TextPainter(
        text: TextSpan(text: text, style: _drawn(context)),
        textDirection: Directionality.of(context),
        textScaler: scaler,
        maxLines: lines,
      )..layout(maxWidth: math.max(40, room));
      final height = painter.height;
      painter.dispose();
      return height;
    }

    // The card less its left padding and the buttons' corner.
    final beside = width - CruSpace.s12 - CruSpace.s16 - _noteActionsRoom;
    final base = _writingHeight(context);
    // An empty note has no "done" card: it closes at the height it was
    // written at.
    final bar = shot.writing || shot.note.text.trim().isEmpty ? 40.0 : 0.0;
    final preview = assist.preview;
    if (preview != null) {
      final label = scaler.scale(16) + CruSpace.s4;
      return math.max(
        base,
        label + measure(preview, beside) + CruSpace.s24 + bar,
      );
    }
    final text = shot.note.text.trim();
    if (shot.writing) {
      if (text.isEmpty) return base;
      // A line to spare under the cursor.
      return math.max(
        base,
        measure(shot.note.text, beside) + scaler.scale(19) + CruSpace.s12 + bar,
      );
    }
    if (text.isEmpty) return base;
    final buttons = assist.pending || assist.sarvamBusy;
    final height = measure(text, buttons ? beside : width - 84, lines: 3);
    return math.max(52, height + 24);
  }

  /// The width of the button on the picture that opens the note.
  double _noteButtonWidth(BuildContext context, String label, bool compact) {
    final painter = TextPainter(
      text: TextSpan(text: label, style: MobileType.subhead),
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
      maxLines: 1,
    )..layout();
    final width =
        painter.width + 16 + _pillGap(compact) + _pillInset(compact) * 2 + 2;
    painter.dispose();
    return width;
  }

  // ---- The picture -------------------------------------------------------

  Future<void> _retake(_Shot shot) async {
    if (_busy) return;
    FocusScope.of(context).unfocus();
    final reader = ref.read(scanReadQueueProvider);
    final List<ScannedPage> pages;
    try {
      pages = await ScanCapture.capture(
        mobileRoot(context),
        maxPages: 1,
        reader: reader,
      );
    } on ScanCaptureException catch (e) {
      if (mounted) mobileSay(context, e.message);
      return;
    }
    // The photo may have been saved or removed meanwhile.
    if (pages.isEmpty || !mounted || !_shots.contains(shot)) {
      for (final p in pages) {
        reader.drop(p.jpeg);
      }
      return;
    }
    setState(() {
      shot
        ..page = pages.first
        ..turns = 0
        ..mirrored = false
        ..kept = null;
    });
    _suggest.changed(shot);
  }

  bool _cropping = false;

  /// Cuts the photo in view down to a rectangle. The cut picture takes the
  /// photo's place, like a retake: whatever was read from the old one (this
  /// device's reading, Sarvam's, the suggestions) is forgotten, and the
  /// next reading and the saved file are of the cut picture only. Turns and
  /// mirroring are written into it first, so it looks as it did.
  Future<void> _crop(_Shot shot) async {
    if (_busy || _cropping) return;
    _cropping = true;
    FocusScope.of(context).unfocus();
    try {
      final ScannedPage seen;
      try {
        seen = await shot.finished();
      } catch (e) {
        debugPrint('[ScanReview] crop could not open: ${e.runtimeType}');
        if (mounted) mobileSay(context, "Couldn't open this photo to crop.");
        return;
      }
      if (!mounted || _busy || !_shots.contains(shot)) return;
      final result = await ScanCropPage.open(
        context,
        display: seen.jpeg,
        width: seen.width,
        height: seen.height,
      );
      final cut = result?.page;
      // Backed out, nothing taken away, or the photo was saved meanwhile.
      if (cut == null || !mounted || _busy || !_shots.contains(shot)) return;
      setState(() {
        shot
          ..page = ScannedPage(
            jpeg: cut.jpeg,
            thumb: cut.thumb,
            width: cut.width,
            height: cut.height,
          )
          ..turns = 0
          ..mirrored = false
          ..kept = null;
      });
      _suggest.changed(shot);
    } finally {
      _cropping = false;
    }
  }

  void _rotate(_Shot shot) {
    if (_busy) return;
    MobileHaptics.select();
    // Anticlockwise as seen, whether or not the picture is mirrored.
    setState(() => shot.turns += shot.mirrored ? 1 : -1);
    _suggest.changed(shot);
  }

  void _mirror(_Shot shot) {
    if (_busy) return;
    MobileHaptics.select();
    setState(() => shot.mirrored = !shot.mirrored);
    _suggest.changed(shot);
  }

  Future<bool> _confirm(
    String title,
    String body,
    String yes, {
    Widget? footer,
  }) async {
    if (footer == null) {
      return showCruConfirm(
        context,
        title: title,
        message: body,
        confirmLabel: yes,
        destructive: true,
      );
    }
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(body),
            const SizedBox(height: CruSpace.s12),
            footer,
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(yes),
          ),
        ],
      ),
    );
    return ok ?? false;
  }

  Future<void> _remove(_Shot shot) async {
    if (_busy) return;
    FocusScope.of(context).unfocus();
    final yes = await _confirm(
      'Remove this photo?',
      'It has not been saved.',
      'Remove',
    );
    if (!yes || !mounted) return;
    setState(() {
      _shots.remove(shot);
      _gone.add(shot);
      if (_index >= _shots.length) _index = math.max(0, _shots.length - 1);
    });
    _suggest.remove(shot);
    if (_shots.isEmpty) {
      Navigator.of(context).pop();
    } else {
      _suggest.focus(_shots[_index]);
    }
  }

  /// A right swipe on the first photo: the camera again, and the new page
  /// lands at the end.
  Future<void> _addPhoto() async {
    if (_busy || _adding) return;
    _adding = true;
    FocusScope.of(context).unfocus();
    final reader = ref.read(scanReadQueueProvider);
    List<ScannedPage> pages = const [];
    try {
      pages = await ScanCapture.capture(
        mobileRoot(context),
        maxPages: 1,
        reader: reader,
      );
    } on ScanCaptureException catch (e) {
      if (mounted) mobileSay(context, e.message);
      return;
    } finally {
      _adding = false;
    }
    if (pages.isEmpty || !mounted) {
      for (final page in pages) {
        reader.drop(page.jpeg);
      }
      return;
    }
    final shot = _Shot(pages.first, widget.patient);
    _suggest.add(shot);
    shot.note.addListener(() => _noteChanged(shot));
    setState(() => _shots.add(shot));
    // The camera's route is still leaving, so the pager may not have laid
    // out the new page yet and a jump would land back on the first. Ask
    // each frame until it holds.
    for (var tries = 0; tries < 6; tries++) {
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted || !_pager.hasClients) return;
      final last = _shots.length - 1;
      if ((_pager.page ?? 0).round() == last) return;
      _pager.jumpToPage(last);
    }
  }

  /// Counts the pull on the first photo; a fling's settle is not a pull.
  bool _onPhotoScroll(ScrollNotification n) {
    if (n is OverscrollNotification &&
        n.overscroll < 0 &&
        n.dragDetails != null) {
      _pulled -= n.overscroll;
      if (_pulled >= _addPull) {
        _pulled = 0;
        MobileHaptics.commit();
        _addPhoto();
      }
    } else if (n is ScrollStartNotification || n is ScrollEndNotification) {
      _pulled = 0;
    }
    return false;
  }

  Future<List<ScannedPage>?> _finishedPages() async {
    try {
      return [for (final s in _shots) await s.finished()];
    } catch (e) {
      debugPrint('[ScanReview] could not prepare a picture: $e');
      if (mounted) mobileSay(context, "Couldn't prepare the photo. Try again.");
      return null;
    }
  }

  Future<void> _open(int index) async {
    if (_busy) return;
    FocusScope.of(context).unfocus();
    final pages = await _finishedPages();
    if (pages != null && mounted) openScanPages(context, pages, index);
  }

  // ---- Leaving -----------------------------------------------------------

  Future<void> _leave() async {
    if (_busy) return;
    final yes = await _confirm(
      'Discard the photos?',
      'They have not been saved to any patient.',
      'Discard',
    );
    if (yes && mounted) Navigator.of(context).pop();
  }

  /// "Just extract text": reads the photo in view with Sarvam (consent and
  /// credits as ever) unless it has been read, then opens the text on its
  /// own page. Nothing is saved.
  Future<void> _extractOnly() async {
    if (_busy || _shots.isEmpty) return;
    FocusScope.of(context).unfocus();
    final shot = _shots[math.min(_index, _shots.length - 1)];
    if (!_suggest.of(shot).sarvamRead) await _readWithSarvam(shot);
    if (!mounted || !_shots.contains(shot)) return;
    final read = _suggest.of(shot);
    if (!read.sarvamRead) return;
    if (scanSuggestionPending(shot.note.text, read.note, shot.accepted)) {
      _accept(shot);
    }
    if (shot.note.text.trim().isEmpty) {
      mobileSay(context, 'No text found on this photo.');
      return;
    }
    final page = await _finishedShot(shot);
    if (page == null || !mounted) return;
    shot.longNote = true;
    await pushMobile<void>(
      context,
      ScanExtractPage(
        page: page,
        text: shot.note,
        onUseForPatient: () {
          // Only for a single photo: its text is the whole of the pages.
          if (mounted) {
            _useWithAi(
              extract: false,
              text: _shots.length == 1 ? shot.note.text : null,
            );
          }
        },
      ),
    );
  }

  Future<ScannedPage?> _finishedShot(_Shot shot) async {
    try {
      return await shot.finished();
    } catch (e) {
      debugPrint('[ScanReview] could not prepare a picture: $e');
      if (mounted) mobileSay(context, "Couldn't prepare the photo. Try again.");
      return null;
    }
  }

  Future<void> _useWithAi({bool extract = true, String? text}) async {
    if (_busy) return;
    FocusScope.of(context).unfocus();
    final navigator = Navigator.of(context);
    final root = mobileRoot(context);
    final pages = await _finishedPages();
    if (pages == null || !root.mounted) return;
    await showScanUses(
      root,
      pages: pages,
      patient: widget.patient,
      clinical: true,
      inventory: widget.inventory,
      revenue: widget.revenue,
      leaving: navigator.pop,
      onExtract: extract ? _extractOnly : null,
      text: text,
    );
  }

  Future<void> _save() async {
    if (_busy) return;
    final missing = _shots.indexWhere((s) => s.patient == null);
    if (missing >= 0) {
      // Show the photo that still needs someone, and ask.
      FocusScope.of(context).unfocus();
      if (missing != _index) {
        await _pager.animateToPage(
          missing,
          duration: CruMotion.standard,
          curve: CruMotion.curve,
        );
      }
      if (mounted) await _assign(_shots[missing]);
      return;
    }
    FocusScope.of(context).unfocus();
    setState(() => _busy = true);
    final root = mobileRoot(context);
    final day = DateFormat('d MMM yyyy').format(DateTime.now());
    final total = _shots.length;
    final names = <String>{};
    var unlinked = false;
    try {
      while (_shots.isNotEmpty) {
        final first = _shots.first;
        final patient = first.patient!;
        final visit = first.visit;
        // Photos going to the same place are saved together.
        final batch = _shots
            .where(
              (s) => s.patient!.id == patient.id && s.visit?.id == visit?.id,
            )
            .toList();
        names.add(patient.firstName);
        final sources = <FileSource>[];
        for (var i = 0; i < batch.length; i++) {
          final page = await batch[i].finished();
          sources.add(
            FileSource(
              name: batch.length == 1
                  ? 'Photo $day.jpg'
                  : 'Photo $day (${i + 1} of ${batch.length}).jpg',
              sizeBytes: page.jpeg.lengthInBytes,
              bytes: page.jpeg,
              note: batch[i].note.text,
            ),
          );
        }
        final ids = await FilesRepository.instance.addFilesWithIds(
          sources,
          patientId: patient.id,
        );
        // They are kept from here on: a second try must not add them again.
        _shots.removeWhere(batch.contains);
        _gone.addAll(batch);
        batch.forEach(_suggest.remove);
        // A suggestion arriving now redraws the page with fewer photos.
        _index = math.max(0, math.min(_index, _shots.length - 1));
        try {
          await setFilesVisit(ref, patient.id, ids, visit);
        } catch (e) {
          debugPrint('[ScanReview] session link failed: $e');
          unlinked = true;
        }
      }
      if (!mounted) return;
      Navigator.of(context).pop();
      if (root.mounted) {
        final count = total == 1 ? '1 photo' : '$total photos';
        final whom = names.length == 1
            ? "${names.single}'s files"
            : '${names.length} patients’ files';
        mobileSay(
          root,
          unlinked
              ? 'Saved $count to $whom, but the session could not be set.'
              : 'Saved $count to $whom.',
        );
      }
    } catch (e) {
      debugPrint('[ScanReview] save failed: $e');
      if (!mounted) return;
      setState(() {
        _busy = false;
        _index = 0;
      });
      if (_pager.hasClients) _pager.jumpToPage(0);
      if (_shots.isNotEmpty) _suggest.focus(_shots.first);
      mobileSay(context, "Couldn't save the photos. Try again.");
    }
  }

  // ---- UI ----------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    // A dark room for looking at photos, in the app's own evening colours.
    return Theme(
      data: CruTheme.evening(),
      child: Builder(builder: _body),
    );
  }

  Widget _body(BuildContext context) {
    final count = _shots.length;
    final unassigned = _shots.where((s) => s.patient == null).length;
    // The session and Save sit where the keyboard comes up. They give their
    // room to it exactly as it rises, so the photo moves once and smoothly.
    final keyboard = MediaQuery.viewInsetsOf(context).bottom;
    final foot = MediaQuery.viewPaddingOf(context).bottom;
    final below = math.max(_panelHeight + foot, keyboard);
    final visible = (1 - keyboard / _panelHeight).clamp(0.0, 1.0);
    final batch = [for (final s in _shots) (photo: s, patient: s.patient)];
    final access = ClinicSession.instance.access;
    final canAdd = access?.can(ClinicPermission.patientsEdit) ?? true;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _leave();
      },
      child: AnnotatedRegion<SystemUiOverlayStyle>(
        value: SystemUiOverlayStyle.light,
        child: Scaffold(
          backgroundColor: Colors.black,
          resizeToAvoidBottomInset: false,
          body: SafeArea(
            bottom: false,
            child: count == 0
                ? const SizedBox.shrink()
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _topBar(context),
                      _toolRow(context, _shots[_index], count),
                      Expanded(
                        child: NotificationListener<ScrollNotification>(
                          onNotification: _onPhotoScroll,
                          child: PageView.builder(
                            controller: _pager,
                            // A lone photo would refuse the drag, and the
                            // pull that asks for another page would go
                            // nowhere. Clamping underneath so the pull is
                            // reported rather than scrolled away.
                            physics: const AlwaysScrollableScrollPhysics(
                              parent: PageScrollPhysics(
                                parent: ClampingScrollPhysics(),
                              ),
                            ),
                            // The neighbours are ready before they are swiped
                            // to.
                            allowImplicitScrolling: true,
                            itemCount: count,
                            onPageChanged: (i) {
                              for (final s in _shots) {
                                _noteDone(s);
                              }
                              MobileHaptics.select();
                              setState(() => _index = i);
                              _suggest.focus(_shots[i]);
                            },
                            itemBuilder: (context, i) {
                              final s = _shots[i];
                              final assist = _assistOf(s);
                              final compact =
                                  assist.pending &&
                                  MediaQuery.sizeOf(context).width < 400;
                              final hint = _suggest.patientHint(
                                batch,
                                i,
                                canAdd: canAdd,
                                kept: s.kept,
                              );
                              return _PhotoPage(
                                key: ObjectKey(s),
                                shot: s,
                                number: i + 1,
                                // Holding the patient only means something
                                // when a photo has someone else, or no one.
                                others: _shots.any(
                                  (o) => o.patient?.id != s.patient?.id,
                                ),
                                enabled: !_busy,
                                presence: s.noted ? 1 : 0,
                                noteHeight: _noteHeight(context, s, assist),
                                writingHeight: _writingHeight(context),
                                buttonWidth: _noteButtonWidth(
                                  context,
                                  assist.pending
                                      ? 'Suggested note'
                                      : 'Add note',
                                  compact,
                                ),
                                compact: compact,
                                assist: assist,
                                hint: hint,
                                onHint: () {
                                  if (hint != null) _useHint(s, hint);
                                },
                                onAccept: () => _accept(s),
                                onSarvam: () => _readWithSarvam(s),
                                onSuggestion: () => _writeOver(s),
                                turns: s.turns.toDouble(),
                                flip: s.mirrored ? -1 : 1,
                                duration: CruMotion.of(
                                  context,
                                  CruMotion.standard,
                                ),
                                // Closing is the same motion backwards.
                                curve: s.noted
                                    ? CruMotion.curve
                                    : CruMotion.curve.flipped,
                                onOpen: () =>
                                    s.writing ? _noteDone(s) : _open(i),
                                onRemove: () => _remove(s),
                                onPatient: () => _assign(s),
                                onUseForAll: () => _useForAll(s),
                                onNote: () => _writeNote(s),
                                onNoteDone: () => _noteDone(s),
                              );
                            },
                          ),
                        ),
                      ),
                      SizedBox(
                        height: below,
                        child: ClipRect(
                          child: OverflowBox(
                            alignment: Alignment.topCenter,
                            minHeight: _panelHeight,
                            maxHeight: _panelHeight,
                            child: IgnorePointer(
                              ignoring: visible < 0.5,
                              child: Opacity(
                                opacity: visible,
                                child: Column(
                                  crossAxisAlignment:
                                      CrossAxisAlignment.stretch,
                                  children: [
                                    _sessionPanel(context, _shots[_index]),
                                    Padding(
                                      padding: EdgeInsets.fromLTRB(
                                        _columnInset(context),
                                        CruSpace.s8,
                                        _columnInset(context),
                                        CruSpace.s12,
                                      ),
                                      child: MobilePrimaryButton(
                                        label: _busy
                                            ? 'Saving…'
                                            : unassigned > 0
                                            ? 'Assign a patient to save'
                                            : count == 1
                                            ? 'Save 1 photo'
                                            : 'Save $count photos',
                                        icon: unassigned > 0
                                            ? null
                                            : CruIcons.check,
                                        onPressed: _busy ? null : _save,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
          ),
        ),
      ),
    );
  }

  Widget _topBar(BuildContext context) {
    return SizedBox(
      height: 56,
      child: Row(
        children: [
          const SizedBox(width: CruSpace.s8),
          IconButton(
            onPressed: _leave,
            tooltip: 'Close',
            icon: const CruIcon(CruIcons.close, color: Colors.white),
          ),
          const SizedBox(width: CruSpace.s4),
          Expanded(
            child: Text(
              'Review photos',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: MobileType.headline.tint(Colors.white),
            ),
          ),
          CruPressable(
            onTap: _useWithAi,
            semanticLabel: widget.inventory
                ? 'Use for a session note, a record or a bill'
                : 'Use for a session note or a record',
            builder: (context, _) => Container(
              height: 36,
              padding: const EdgeInsets.symmetric(horizontal: CruSpace.s12),
              decoration: const ShapeDecoration(
                color: Colors.white,
                shape: StadiumBorder(),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    'Use for',
                    style: MobileType.subhead
                        .tint(MobileBlue.neon)
                        .copyWith(fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(width: CruSpace.s2),
                  const CruIcon(
                    CruIcons.chevronDown,
                    size: 14,
                    color: MobileBlue.neon,
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(width: CruSpace.s16),
        ],
      ),
    );
  }

  /// Which photo this is, and what can be done to the picture.
  Widget _toolRow(BuildContext context, _Shot shot, int count) {
    Widget tool(IconData icon, String label, VoidCallback onTap) => IconButton(
      onPressed: _busy ? null : onTap,
      tooltip: label,
      icon: Icon(icon, size: 22, color: Colors.white),
    );
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: CruSpace.s12),
      child: Row(
        children: [
          const SizedBox(width: CruSpace.s8),
          // The count, and whether this device has read the photo in view.
          // They shrink before they would push the buttons.
          Expanded(
            child: Padding(
              padding: const EdgeInsets.only(right: CruSpace.s8),
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      '${_index + 1} / $count',
                      style: MobileType.headline
                          .tint(Colors.white)
                          .copyWith(fontFeatures: CruType.tabular),
                    ),
                    if (_suggest.of(shot).status case final status?) ...[
                      const SizedBox(width: CruSpace.s12),
                      _ReadStatus(status),
                    ],
                  ],
                ),
              ),
            ),
          ),
          tool(Icons.crop_rounded, 'Crop photo', () => _crop(shot)),
          tool(Icons.photo_camera_outlined, 'Retake', () => _retake(shot)),
          tool(
            Icons.rotate_90_degrees_ccw_outlined,
            'Rotate',
            () => _rotate(shot),
          ),
          tool(Icons.flip_rounded, 'Mirror', () => _mirror(shot)),
        ],
      ),
    );
  }

  /// The session of the photo in view, for its patient: none unless "Yes"
  /// and a session is chosen. Always the same height, so nothing jumps while
  /// swiping.
  Widget _sessionPanel(BuildContext context, _Shot shot) {
    final c = context.cru;
    final patient = shot.patient;
    final visit = shot.visit;
    final Widget content;
    if (patient == null) {
      content = Center(
        child: Text(
          'Assign a patient to add this photo to a session',
          textAlign: TextAlign.center,
          style: MobileType.subhead.tint(c.label3),
        ),
      );
    } else {
      content = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            height: 44,
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    "Add to ${patient.firstName}'s session?",
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: MobileType.row.tint(c.label),
                  ),
                ),
                const SizedBox(width: CruSpace.s12),
                CruSegmentedControl<bool>(
                  semanticLabel: 'Add to a session',
                  segments: const [
                    CruSegment(true, 'Yes'),
                    CruSegment(false, 'No'),
                  ],
                  selected: visit != null,
                  onChanged: (yes) {
                    if (_busy) return;
                    if (yes) {
                      _pickSession(shot);
                    } else {
                      setState(() => shot.visit = null);
                    }
                  },
                ),
              ],
            ),
          ),
          if (visit != null)
            CruPressable(
              onTap: () => _pickSession(shot),
              scaleOnPress: false,
              semanticLabel: 'Change the session',
              builder: (context, _) => SizedBox(
                height: 36,
                child: Row(
                  children: [
                    CruIcon(CruIcons.calendar, size: 16, color: c.label3),
                    const SizedBox(width: CruSpace.s8),
                    Expanded(
                      child: Text(
                        sessionLabel(visit, DateTime.now()),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: MobileType.subhead
                            .tint(c.label2)
                            .copyWith(fontFeatures: CruType.tabular),
                      ),
                    ),
                    CruIcon(CruIcons.chevronRight, size: 16, color: c.label3),
                  ],
                ),
              ),
            )
          else
            SizedBox(
              height: 36,
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  'Saved under ${patient.firstName} only',
                  style: MobileType.subhead.tint(c.label3),
                ),
              ),
            ),
        ],
      );
    }
    final side = _columnInset(context);
    return Padding(
      padding: EdgeInsets.fromLTRB(side, CruSpace.s4, side, 0),
      child: SizedBox(height: 80, child: content),
    );
  }
}

/// A photo page's own margin inside the pager, which the note card sits
/// within and the session lines below have to match.
const double _pagePad = CruSpace.s6;

/// How this device's reading of a photo stands.
class _ReadStatus extends StatelessWidget {
  const _ReadStatus(this.status);

  final ScanReadStatus status;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    final (label, said) = switch (status) {
      ScanReadStatus.reading => ('Reading', 'Reading the text on this photo'),
      ScanReadStatus.read => ('Read', 'The text on this photo has been read'),
      ScanReadStatus.noText => ('No text', 'No text found on this photo'),
      ScanReadStatus.failed => (
        'Not read',
        "This photo's text could not be read",
      ),
    };
    final Widget? mark = switch (status) {
      ScanReadStatus.reading => SizedBox.square(
        dimension: CruSpace.s12,
        child: CircularProgressIndicator(strokeWidth: 1.5, color: c.label2),
      ),
      ScanReadStatus.read => CruIcon(CruIcons.check, size: 16, color: c.green),
      ScanReadStatus.noText || ScanReadStatus.failed => null,
    };
    return Semantics(
      container: true,
      label: said,
      excludeSemantics: true,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (mark != null) ...[mark, const SizedBox(width: CruSpace.s6)],
          Text(label, style: MobileType.subhead.tint(c.label2)),
        ],
      ),
    );
  }
}

/// One photo filling the page: its remove button, whose it is on the lower
/// left, and its note.
///
/// The note is "the same box" (design/motion-transitions.md): the "Add note"
/// button on the picture grows into the card under it while the picture
/// makes room, and shrinks back into the button. [presence] is how far that
/// has gone.
class _PhotoPage extends ImplicitlyAnimatedWidget {
  const _PhotoPage({
    super.key,
    required this.shot,
    required this.number,
    required this.others,
    required this.enabled,
    required this.presence,
    required this.noteHeight,
    required this.writingHeight,
    required this.buttonWidth,
    required this.compact,
    required this.assist,
    required this.hint,
    required this.onHint,
    required this.onAccept,
    required this.onSarvam,
    required this.onSuggestion,
    required this.turns,
    required this.flip,
    required this.onOpen,
    required this.onRemove,
    required this.onPatient,
    required this.onUseForAll,
    required this.onNote,
    required this.onNoteDone,
    required super.duration,
    super.curve,
  });

  final _Shot shot;
  final int number;
  final bool others;
  final bool enabled;
  final double presence;
  final double noteHeight;

  /// The note's usual room, which it never has to give up to the photo.
  final double writingHeight;

  /// The note button's width on the picture.
  final double buttonWidth;
  final bool compact;
  final _NoteAssist assist;
  final ScanPatientHint? hint;
  final VoidCallback onHint;
  final VoidCallback onAccept;
  final VoidCallback onSarvam;
  final VoidCallback onSuggestion;
  final double turns;
  final double flip;
  final VoidCallback onOpen;
  final VoidCallback onRemove;
  final VoidCallback onPatient;
  final VoidCallback onUseForAll;
  final VoidCallback onNote;
  final VoidCallback onNoteDone;

  @override
  ImplicitlyAnimatedWidgetState<_PhotoPage> createState() => _PhotoPageState();
}

class _PhotoPageState extends AnimatedWidgetBaseState<_PhotoPage> {
  Tween<double>? _presence;
  Tween<double>? _height;
  Tween<double>? _button;
  Tween<double>? _turns;
  Tween<double>? _flip;

  @override
  void forEachTween(TweenVisitor<dynamic> visitor) {
    Tween<double> make(dynamic v) => Tween<double>(begin: v as double);
    _presence = visitor(_presence, widget.presence, make) as Tween<double>?;
    _height = visitor(_height, widget.noteHeight, make) as Tween<double>?;
    _button = visitor(_button, widget.buttonWidth, make) as Tween<double>?;
    _turns = visitor(_turns, widget.turns, make) as Tween<double>?;
    _flip = visitor(_flip, widget.flip, make) as Tween<double>?;
  }

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    final shot = widget.shot;
    final patient = shot.patient;
    final p = _presence!.evaluate(animation).clamp(0.0, 1.0);
    final wanted = _height!.evaluate(animation);
    final buttonWidth = _button!.evaluate(animation);
    final turn = _turns!.evaluate(animation);
    final flip = _flip!.evaluate(animation);
    final width = shot.page.width.toDouble();
    final height = shot.page.height.toDouble();

    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: _pagePad,
        vertical: CruSpace.s8,
      ),
      child: LayoutBuilder(
        builder: (context, box) {
          final all = box.biggest;
          // A long note grows into the photo's room only so far, and gives
          // it back when the keyboard needs it.
          final noteHeight = math.min(
            wanted,
            math.min(
              all.height,
              math.max(widget.writingHeight, all.height * 0.55),
            ),
          );
          // The picture gives the note its room as the note takes shape.
          final area = Size(
            all.width,
            math.max(40, all.height - (noteHeight + CruSpace.s8) * p),
          );
          final angle = turn * math.pi / 2;
          final onSide = math.pow(math.sin(angle), 2).toDouble();
          // Fitted upright, fitted on its side, and between while turning.
          final size = lerpDouble(
            math.min(area.width / width, area.height / height),
            math.min(area.width / height, area.height / width),
            onSide,
          )!;
          final rect = Rect.fromCenter(
            center: area.center(Offset.zero),
            width: lerpDouble(width, height, onSide)! * size,
            height: lerpDouble(height, width, onSide)! * size,
          );
          // On a narrow photo the note button moves out into the margin
          // rather than squeeze or cover the patient's chip.
          final chipLeft = rect.left + CruSpace.s8;
          double chipWidth(String name) {
            final painter = TextPainter(
              text: TextSpan(text: name, style: _drawn(context)),
              textDirection: Directionality.of(context),
              textScaler: MediaQuery.textScalerOf(context),
              maxLines: 1,
            )..layout();
            final width = painter.width;
            painter.dispose();
            // The icon, its gap, the sides and the outline.
            return width +
                16 +
                _pillGap(widget.compact) +
                _pillInset(widget.compact) * 2 +
                2;
          }

          // Enough for "Assign patient", or a shorter name.
          const unassigned = 'Assign patient';
          final keep = math.min(
            chipWidth(unassigned),
            chipWidth(patient?.fullName ?? unassigned),
          );
          final buttonRight = math.min(
            all.width,
            math.max(
              rect.right - CruSpace.s8,
              chipLeft + keep + CruSpace.s8 + buttonWidth,
            ),
          );
          // Beside the button the chip moves out the other way if that is
          // still not enough; with the note open it is alone, and may reach
          // past a small photo.
          final besideLeft = math.max(
            0.0,
            math.min(chipLeft, buttonRight - buttonWidth - CruSpace.s8 - keep),
          );
          final beside = math.max(
            96.0,
            buttonRight - buttonWidth - CruSpace.s8 - besideLeft,
          );
          final alone = math.max(
            96.0,
            math.min(
              all.width - chipLeft,
              math.max(rect.width - CruSpace.s16, 240),
            ),
          );
          final button = Rect.fromLTWH(
            buttonRight - buttonWidth,
            rect.bottom - CruSpace.s8 - 44,
            buttonWidth,
            44,
          );
          final card = Rect.fromLTWH(
            0,
            all.height - noteHeight,
            all.width,
            noteHeight,
          );
          // The suggested patient sits above the patient's chip, clear of
          // the remove button, and only where the photo's room allows.
          final hint = widget.hint;
          final hintBottom = rect.bottom - CruSpace.s8 * 2 - 44;
          final hintTop = hintBottom - _hintHeight;
          final removeLeft = math.max(0.0, rect.left - 4);
          final removeTop = math.max(0.0, rect.top - 4);
          final besideRemove = hintTop < removeTop + 36 + CruSpace.s4;
          final hintLeft = besideRemove
              ? math.max(rect.left + CruSpace.s8, removeLeft + 36 + CruSpace.s8)
              : rect.left + CruSpace.s8;
          final hinted =
              hint != null && hintTop >= 0 && all.width - hintLeft >= 120;
          return Stack(
            clipBehavior: Clip.none,
            children: [
              Positioned(
                left: 0,
                top: 0,
                width: area.width,
                height: area.height,
                child: Semantics(
                  label: 'Photo ${widget.number}. Tap to see it full screen.',
                  image: true,
                  child: GestureDetector(
                    onTap: widget.onOpen,
                    child: Transform.scale(
                      scaleX: flip,
                      scaleY: 1,
                      child: Transform.rotate(
                        angle: angle,
                        child: OverflowBox(
                          minWidth: width * size,
                          maxWidth: width * size,
                          minHeight: height * size,
                          maxHeight: height * size,
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(
                              CruRadius.control,
                            ),
                            child: Image.memory(
                              shot.page.jpeg,
                              fit: BoxFit.fill,
                              cacheWidth: 1200,
                              gaplessPlayback: true,
                              filterQuality: FilterQuality.medium,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              Positioned(
                left: math.max(0, rect.left - 4),
                top: math.max(0, rect.top - 4),
                child: CruPressable(
                  onTap: widget.onRemove,
                  semanticLabel: 'Remove photo ${widget.number}',
                  builder: (context, _) => Container(
                    width: 36,
                    height: 36,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: Colors.black.withValues(alpha: 0.65),
                      border: Border.all(
                        color: Colors.white.withValues(alpha: 0.35),
                      ),
                    ),
                    child: const CruIcon(
                      CruIcons.close,
                      size: 16,
                      color: Colors.white,
                    ),
                  ),
                ),
              ),
              Positioned(
                left: lerpDouble(besideLeft, chipLeft, p),
                bottom: all.height - rect.bottom + CruSpace.s8,
                child: ConstrainedBox(
                  constraints: BoxConstraints(
                    maxWidth: lerpDouble(beside, alone, p)!,
                  ),
                  child: _PatientChip(
                    compact: widget.compact,
                    patient: patient,
                    number: widget.number,
                    holdable: patient != null && widget.others,
                    fill: patient == null
                        ? c.accent
                        : Colors.black.withValues(alpha: 0.7),
                    onTap: widget.onPatient,
                    onHeld: widget.onUseForAll,
                  ),
                ),
              ),
              Positioned(
                left: 0,
                right: 0,
                bottom: all.height - hintBottom,
                height: _hintHeight,
                child: CustomSingleChildLayout(
                  delegate: _HintPlace(
                    left: hintLeft,
                    least: besideRemove ? removeLeft + 36 + CruSpace.s8 : 0,
                  ),
                  child: AnimatedSwitcher(
                    duration: CruMotion.of(context, CruMotion.fast),
                    switchInCurve: CruMotion.curve,
                    switchOutCurve: CruMotion.curve.flipped,
                    layoutBuilder: (current, previous) => Stack(
                      alignment: Alignment.bottomLeft,
                      children: [...previous, ?current],
                    ),
                    child: hinted
                        ? _HintChip(
                            key: ValueKey(
                              '${hint.kind.name} ${hint.label} ${hint.suffix}',
                            ),
                            hint: hint,
                            onTap: widget.onHint,
                          )
                        : const SizedBox.shrink(),
                  ),
                ),
              ),
              Positioned.fromRect(
                rect: Rect.lerp(button, card, p)!,
                child: _NoteBox(
                  shot: shot,
                  number: widget.number,
                  enabled: widget.enabled,
                  presence: p,
                  cardSize: card.size,
                  compact: widget.compact,
                  assist: widget.assist,
                  onTap: widget.onNote,
                  onDone: widget.onNoteDone,
                  onAccept: widget.onAccept,
                  onSarvam: widget.onSarvam,
                  onSuggestion: widget.onSuggestion,
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

/// Starts the suggestion at [left], sliding back (never past [least], the
/// remove button) when its words need the width.
class _HintPlace extends SingleChildLayoutDelegate {
  const _HintPlace({required this.left, required this.least});

  final double left;
  final double least;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) =>
      BoxConstraints(
        maxWidth: math.max(0, constraints.maxWidth - least),
        maxHeight: constraints.maxHeight,
      );

  @override
  Offset getPositionForChild(Size size, Size childSize) => Offset(
    math.max(least, math.min(left, size.width - childSize.width)),
    size.height - childSize.height,
  );

  @override
  bool shouldRelayout(_HintPlace old) => old.left != left || old.least != least;
}

/// Whose photo it is. A tap chooses; held for three and a half seconds,
/// this patient becomes every photo's.
class _PatientChip extends StatefulWidget {
  const _PatientChip({
    required this.compact,
    required this.patient,
    required this.number,
    required this.holdable,
    required this.fill,
    required this.onTap,
    required this.onHeld,
  });

  final bool compact;
  final Patient? patient;
  final int number;
  final bool holdable;
  final Color fill;
  final VoidCallback onTap;
  final VoidCallback onHeld;

  @override
  State<_PatientChip> createState() => _PatientChipState();
}

class _PatientChipState extends State<_PatientChip>
    with SingleTickerProviderStateMixin {
  static const _hold = Duration(milliseconds: 3500);

  /// Let go sooner than this and it was a tap.
  static const _tap = 0.15;

  late final AnimationController _held =
      AnimationController(vsync: this, duration: _hold)
        ..addStatusListener((status) {
          if (status != AnimationStatus.completed) return;
          _done = true;
          widget.onHeld();
        });
  bool _done = false;

  @override
  void dispose() {
    _held.dispose();
    super.dispose();
  }

  void _down(TapDownDetails _) {
    _done = false;
    if (widget.holdable) _held.forward(from: 0);
  }

  void _up(TapUpDetails _) {
    final far = _held.value;
    _held.reset();
    // Held to the end it has done its work; given up halfway, nothing.
    if (!_done && (!widget.holdable || far < _tap)) widget.onTap();
  }

  void _cancel() {
    if (!_done) _held.reverse();
  }

  @override
  Widget build(BuildContext context) {
    final patient = widget.patient;
    return Semantics(
      button: true,
      label: patient == null
          ? 'Assign a patient to photo ${widget.number}'
          : 'Patient: ${patient.fullName}. Change.',
      onTap: widget.onTap,
      onLongPressHint: widget.holdable ? 'use for all photos' : null,
      onLongPress: widget.holdable ? widget.onHeld : null,
      excludeSemantics: true,
      child: GestureDetector(
        onTapDown: _down,
        onTapUp: _up,
        onTapCancel: _cancel,
        child: AnimatedBuilder(
          animation: _held,
          builder: (context, _) {
            final holding = _held.value >= _tap;
            return Container(
              height: 44,
              clipBehavior: Clip.antiAlias,
              decoration: ShapeDecoration(
                color: widget.fill,
                shape: StadiumBorder(
                  side: BorderSide(color: Colors.white.withValues(alpha: 0.35)),
                ),
              ),
              child: Stack(
                children: [
                  // Fills while held: how far there is to go.
                  Positioned.fill(
                    child: FractionallySizedBox(
                      alignment: Alignment.centerLeft,
                      widthFactor: _held.value,
                      child: ColoredBox(
                        color: Colors.white.withValues(alpha: 0.28),
                      ),
                    ),
                  ),
                  Padding(
                    padding: EdgeInsets.symmetric(
                      horizontal: _pillInset(widget.compact),
                    ),
                    child: SizedBox(
                      height: 44,
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const CruIcon(
                            CruIcons.user,
                            size: 16,
                            color: Colors.white,
                          ),
                          SizedBox(width: _pillGap(widget.compact)),
                          Flexible(
                            child: Text(
                              holding
                                  ? 'Hold for all photos'
                                  : patient?.fullName ?? 'Assign patient',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: MobileType.subhead.tint(Colors.white),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }
}

/// The note's box at any point between the button on the picture
/// ([presence] 0) and the card under it (1).
class _NoteBox extends StatelessWidget {
  const _NoteBox({
    required this.shot,
    required this.number,
    required this.enabled,
    required this.presence,
    required this.cardSize,
    required this.compact,
    required this.assist,
    required this.onTap,
    required this.onDone,
    required this.onAccept,
    required this.onSarvam,
    required this.onSuggestion,
  });

  final _Shot shot;
  final int number;
  final bool enabled;
  final double presence;
  final Size cardSize;
  final bool compact;
  final _NoteAssist assist;
  final VoidCallback onTap;
  final VoidCallback onDone;
  final VoidCallback onAccept;
  final VoidCallback onSarvam;
  final VoidCallback onSuggestion;

  @override
  Widget build(BuildContext context) {
    final p = presence;
    final text = shot.note.text.trim();
    final preview = assist.preview;
    final buttons = shot.writing || assist.pending || assist.sarvamBusy;
    final box = Container(
      clipBehavior: Clip.antiAlias,
      decoration: ShapeDecoration(
        color: Color.lerp(Colors.black.withValues(alpha: 0.7), Colors.white, p),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(
            lerpDouble(22, CruRadius.control, p)!,
          ),
          side: BorderSide(
            color: Colors.white.withValues(alpha: 0.35 * (1 - p)),
          ),
        ),
      ),
      child: Stack(
        fit: StackFit.expand,
        children: [
          // The button's own face leaves as the box opens...
          if (p < 1)
            Opacity(
              opacity: (1 - p / 0.4).clamp(0.0, 1.0),
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: AnimatedSwitcher(
                  duration: CruMotion.of(context, CruMotion.fast),
                  switchInCurve: CruMotion.curve,
                  child: Row(
                    key: ValueKey(assist.pending),
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      CruIcon(
                        assist.pending ? CruIcons.sparkle : CruIcons.pen,
                        size: 16,
                        color: assist.pending ? context.cru.ai : Colors.white,
                      ),
                      SizedBox(width: _pillGap(compact)),
                      Text(
                        assist.pending ? 'Suggested note' : 'Add note',
                        style: MobileType.subhead.tint(Colors.white),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          // ...and the card, laid out full size and scaled with the box,
          // arrives once it is mostly open.
          if (p > 0 || shot.writing)
            Opacity(
              opacity: ((p - 0.35) / 0.5).clamp(0.0, 1.0),
              child: FittedBox(
                child: SizedBox(
                  width: cardSize.width,
                  height: cardSize.height,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      AnimatedSwitcher(
                        duration: CruMotion.of(context, CruMotion.fast),
                        switchInCurve: CruMotion.curve,
                        child: shot.writing
                            ? _NoteEditor(
                                key: const ValueKey('writing'),
                                shot: shot,
                                enabled: enabled,
                                suggestion: preview,
                                onSuggestion: onSuggestion,
                                onDone: onDone,
                              )
                            : _NoteText(
                                key: const ValueKey('written'),
                                text: text,
                                buttons: buttons,
                                suggestion: preview,
                                onSuggestion: onSuggestion,
                              ),
                      ),
                      // The same corner whether writing or done.
                      Positioned(
                        top: CruSpace.s6,
                        right: CruSpace.s6,
                        child: AnimatedSwitcher(
                          duration: CruMotion.of(context, CruMotion.fast),
                          switchInCurve: CruMotion.curve,
                          switchOutCurve: CruMotion.curve.flipped,
                          child: buttons
                              ? _NoteActions(
                                  assist: assist,
                                  enabled: enabled,
                                  onAccept: onAccept,
                                  onSarvam: onSarvam,
                                )
                              : const SizedBox.shrink(),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    );
    if (shot.writing) return box;
    return CruPressable(
      onTap: onTap,
      scaleOnPress: false,
      semanticLabel: text.isNotEmpty
          ? 'Note on photo $number: $text. Change it.'
          : assist.pending
          ? 'Suggested note for photo $number. Read it.'
          : 'Add a note to photo $number',
      builder: (context, _) => box,
    );
  }
}

/// A written note, read at a glance.
class _NoteText extends StatelessWidget {
  const _NoteText({
    super.key,
    required this.text,
    required this.buttons,
    required this.suggestion,
    required this.onSuggestion,
  });

  final String text;

  /// The note's buttons have its top right corner.
  final bool buttons;
  final String? suggestion;
  final VoidCallback onSuggestion;

  @override
  Widget build(BuildContext context) {
    final offered = suggestion;
    final padding = EdgeInsets.fromLTRB(
      CruSpace.s16,
      CruSpace.s12,
      buttons ? _noteActionsRoom : CruSpace.s12,
      CruSpace.s12,
    );
    if (offered != null) {
      return Padding(
        padding: padding,
        child: _Suggested(text: offered, onTap: onSuggestion),
      );
    }
    // While the box is still the editor's height, keep to the top.
    return Align(
      alignment: Alignment.topCenter,
      child: Padding(
        padding: padding,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Text(
                text,
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                style: MobileType.subhead.tint(Colors.black),
              ),
            ),
            if (!buttons) ...[
              const SizedBox(width: CruSpace.s8),
              const CruIcon(CruIcons.pen, size: 16, color: Colors.black54),
            ],
          ],
        ),
      ),
    );
  }
}

/// A suggested note: shown where the note goes, marked as not yet part of it.
class _Suggested extends StatelessWidget {
  const _Suggested({required this.text, required this.onTap});

  final String text;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    const c = CruColors.day;
    return TextFieldTapRegion(
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: SizedBox.expand(
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    CruIcon(CruIcons.sparkle, size: 14, color: c.ai),
                    const SizedBox(width: CruSpace.s4),
                    Text('Suggested', style: MobileType.micro.tint(c.ai)),
                  ],
                ),
                const SizedBox(height: CruSpace.s4),
                Text(
                  text,
                  style: MobileType.subhead
                      .tint(c.label2)
                      .copyWith(fontFeatures: CruType.tabular),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Accept the suggested note, or have Sarvam read the page.
class _NoteActions extends StatelessWidget {
  const _NoteActions({
    required this.assist,
    required this.enabled,
    required this.onAccept,
    required this.onSarvam,
  });

  final _NoteAssist assist;
  final bool enabled;
  final VoidCallback onAccept;
  final VoidCallback onSarvam;

  @override
  Widget build(BuildContext context) {
    const c = CruColors.day;
    final accept = enabled && assist.pending;
    final sarvam = enabled && !assist.sarvamBusy && !assist.sarvamRead;
    final spent = c.label3.withValues(alpha: 0.5);
    // Pressing them leaves the keyboard where it is.
    return TextFieldTapRegion(
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _NoteAction(
            icon: CruIcons.check,
            label: 'Accept suggestion',
            fill: accept ? c.label : c.inset,
            ink: accept ? c.surface : spent,
            busy: assist.reading,
            onTap: accept ? onAccept : null,
          ),
          const SizedBox(width: CruSpace.s4),
          _NoteAction(
            logo: 'assets/images/sarvam/sarvam_black.png',
            label: assist.sarvamRead
                ? 'Already read with Sarvam'
                : 'Read with Sarvam',
            fill: Colors.white,
            ink: Colors.black,
            busy: assist.sarvamBusy,
            onTap: sarvam ? onSarvam : null,
          ),
        ],
      ),
    );
  }
}

/// One round button in a note's corner.
class _NoteAction extends StatelessWidget {
  const _NoteAction({
    this.icon,
    this.logo,
    required this.label,
    required this.fill,
    required this.ink,
    required this.busy,
    required this.onTap,
  });

  final CruIconData? icon;

  /// An image asset shown in place of [icon] (the Sarvam logo).
  final String? logo;
  final String label;
  final Color fill;
  final Color ink;
  final bool busy;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final button = CruPressable(
      onTap: onTap,
      semanticLabel: busy ? '$label, reading' : label,
      tooltip: label,
      builder: (context, _) => SizedBox.square(
        dimension: _noteActionSize,
        child: Center(
          child: AnimatedContainer(
            duration: CruMotion.of(context, CruMotion.fast),
            curve: CruMotion.curve,
            width: CruSize.profileCapsule,
            height: CruSize.profileCapsule,
            alignment: Alignment.center,
            decoration: ShapeDecoration(
              color: fill,
              shape: const CircleBorder(),
            ),
            child: busy
                ? SizedBox.square(
                    dimension: 16,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: CruColors.day.ai,
                    ),
                  )
                : logo != null
                ? Opacity(
                    opacity: onTap == null ? 0.4 : 1,
                    child: Image.asset(
                      logo!,
                      width: 20,
                      height: 20,
                      fit: BoxFit.contain,
                      semanticLabel: 'Sarvam AI',
                    ),
                  )
                : CruIcon(icon!, size: 18, color: ink),
          ),
        ),
      ),
    );
    if (onTap != null) return button;
    // A button that is off takes its tap rather than passing it to the note.
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      excludeFromSemantics: true,
      onTap: () {},
      child: button,
    );
  }
}

/// The suggested patient: violet as read by machine, amber when the page
/// names someone else than the one chosen.
class _HintChip extends StatelessWidget {
  const _HintChip({super.key, required this.hint, required this.onTap});

  final ScanPatientHint hint;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    const c = CruColors.day;
    final differs = hint.kind == ScanHintKind.differs;
    final ink = differs ? c.amberText : c.ai;
    final style = MobileType.subhead
        .tint(ink)
        .copyWith(fontWeight: FontWeight.w600, fontFeatures: CruType.tabular);
    final suffix = hint.suffix;
    return CruPressable(
      onTap: onTap,
      semanticLabel: switch (hint.kind) {
        ScanHintKind.confident || ScanHintKind.fromPhoto =>
          'Suggested patient: ${hint.label}${suffix ?? ''} Tap to assign.',
        _ => hint.label,
      },
      builder: (context, _) => Container(
        height: _hintHeight,
        padding: const EdgeInsets.symmetric(horizontal: CruSpace.s12),
        decoration: ShapeDecoration(
          color: differs ? c.amberTint : c.surface,
          shape: StadiumBorder(
            side: BorderSide(color: ink.withValues(alpha: 0.35)),
          ),
          shadows: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.28),
              blurRadius: 10,
              offset: const Offset(0, 3),
            ),
          ],
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            CruIcon(
              switch (hint.kind) {
                ScanHintKind.confident ||
                ScanHintKind.fromPhoto => CruIcons.check,
                ScanHintKind.choices => CruIcons.userCheck,
                ScanHintKind.add => CruIcons.userPlus,
                ScanHintKind.differs => CruIcons.warning,
              },
              size: 16,
              color: ink,
            ),
            const SizedBox(width: CruSpace.s8),
            Flexible(
              child: Text(
                hint.label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: style,
              ),
            ),
            if (suffix != null)
              Text(
                suffix,
                maxLines: 1,
                style: style.copyWith(fontWeight: FontWeight.w400),
              ),
          ],
        ),
      ),
    );
  }
}

/// Writing the note: the keyboard's key starts a new line, lines can be
/// bulleted, and it holds [kFileNoteLimit] letters ([kSarvamNoteLimit] once
/// it has what Sarvam wrote).
class _NoteEditor extends StatelessWidget {
  const _NoteEditor({
    super.key,
    required this.shot,
    required this.enabled,
    required this.suggestion,
    required this.onSuggestion,
    required this.onDone,
  });

  final _Shot shot;
  final bool enabled;

  /// Shown over the writing until accepted or typed past.
  final String? suggestion;
  final VoidCallback onSuggestion;
  final VoidCallback onDone;

  int get _limit => scanNoteLimit(shot.note.text, sarvam: shot.longNote);

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(
              CruSpace.s16,
              CruSpace.s12,
              _noteActionsRoom,
              0,
            ),
            child: Stack(
              fit: StackFit.expand,
              children: [
                // Out of sight, but still there to type into, while a
                // suggestion has its place.
                Opacity(
                  opacity: suggestion == null ? 1 : 0,
                  child: ListenableBuilder(
                    listenable: shot.note,
                    builder: (context, _) => TextField(
                      controller: shot.note,
                      focusNode: shot.noteFocus,
                      enabled: enabled,
                      expands: true,
                      minLines: null,
                      maxLines: null,
                      maxLength: _limit,
                      inputFormatters: const [NoteListFormatter()],
                      keyboardType: TextInputType.multiline,
                      textInputAction: TextInputAction.newline,
                      textCapitalization: TextCapitalization.sentences,
                      textAlignVertical: TextAlignVertical.top,
                      cursorColor: Colors.black,
                      style: MobileType.subhead.tint(Colors.black),
                      decoration: InputDecoration.collapsed(
                        hintText: 'e.g. Mouth cleanup done',
                        hintStyle: MobileType.subhead.tint(Colors.black45),
                      ).copyWith(counterText: ''),
                    ),
                  ),
                ),
                if (suggestion != null)
                  _Suggested(text: suggestion!, onTap: onSuggestion),
              ],
            ),
          ),
        ),
        SizedBox(
          height: 40,
          child: Row(
            children: [
              const SizedBox(width: CruSpace.s8),
              CruPressable(
                onTap: () => shot.note.value = NoteListFormatter.toggle(
                  shot.note.value,
                  limit: _limit,
                ),
                semanticLabel: 'Bulleted list',
                builder: (context, _) => const SizedBox.square(
                  dimension: 40,
                  child: Icon(
                    Icons.format_list_bulleted_rounded,
                    size: 20,
                    color: Colors.black87,
                  ),
                ),
              ),
              const SizedBox(width: CruSpace.s8),
              ListenableBuilder(
                listenable: shot.note,
                builder: (context, _) => Text(
                  '${shot.note.text.characters.length} / $_limit',
                  style: MobileType.caption
                      .tint(Colors.black54)
                      .copyWith(fontFeatures: CruType.tabular),
                ),
              ),
              // What Sarvam wrote carries its credit.
              if (shot.longNote) ...[
                const SizedBox(width: CruSpace.s12),
                const Flexible(
                  child: PoweredBySarvam(
                    label: 'Read by Sarvam AI',
                    color: Colors.black54,
                  ),
                ),
              ],
              const Spacer(),
              CruPressable(
                onTap: onDone,
                semanticLabel: 'Finish the note',
                builder: (context, _) => Container(
                  height: 40,
                  alignment: Alignment.center,
                  padding: const EdgeInsets.symmetric(horizontal: CruSpace.s16),
                  child: Text(
                    'Done',
                    style: MobileType.subhead
                        .tint(MobileBlue.neon)
                        .copyWith(fontWeight: FontWeight.w600),
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
