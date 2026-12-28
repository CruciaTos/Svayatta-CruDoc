import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' show lerpDouble;

import 'package:flutter/material.dart' hide Dialog, showDialog;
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

part 'scan_review_actions.dart';
part 'scan_review_note_box.dart';
part 'scan_review_photo_page.dart';

/// The two round buttons at the top right of an open note, and the room the
/// writing leaves for them.
const double _noteActionSize = 40;
const double _noteActionsRoom =
    _noteActionSize * 2 + CruSpace.s4 + CruSpace.s6 * 2;

/// The suggested patient's chip, above the patient's own.
const double _hintHeight = 40;

/// A photo page's own margin inside the pager, which the note card sits
/// within and the session lines below have to match.
const double _pagePad = CruSpace.s6;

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
  bool _cropping = false;

  /// Each patient's sessions, read as soon as they get a photo, so the
  /// picker does not wait for them.
  final Map<String, Future<List<Visit>?>> _sessions = {};

  /// What is suggested for each photo. Nothing is applied until tapped.
  late final ScanSuggestionController _suggest;

  void _set(VoidCallback fn) => setState(fn);

  @override
  void initState() {
    super.initState();
    final opened = widget.patient;
    if (opened != null) _loadSessions(opened);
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
          tool(PhosphorIconsRegular.crop, 'Crop photo', () => _crop(shot)),
          tool(PhosphorIconsRegular.camera, 'Retake', () => _retake(shot)),
          tool(
            PhosphorIconsRegular.arrowCounterClockwise,
            'Rotate',
            () => _rotate(shot),
          ),
          tool(PhosphorIconsRegular.flipHorizontal, 'Mirror', () => _mirror(shot)),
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
