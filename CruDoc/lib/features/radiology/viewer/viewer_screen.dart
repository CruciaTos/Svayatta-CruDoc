import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:doctor_management_app/core/screens/move_to_screen.dart';
import 'package:doctor_management_app/core/ui/cru_route.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import 'package:doctor_management_app/core/clinic/clinic_permission.dart';
import 'package:doctor_management_app/core/clinic/clinic_session.dart';
import 'package:doctor_management_app/core/utils/app_notice.dart';
import 'package:doctor_management_app/features/dental/domain/tooth_numbering.dart';
import 'package:doctor_management_app/features/dental/presentation/desktop/dental_ui.dart';
import 'package:doctor_management_app/features/dental/presentation/providers/dental_providers.dart';
import 'package:doctor_management_app/features/files/data/files_repository.dart'
    show FileSource, FilesRepository;
import 'package:doctor_management_app/features/radiology/ai/rad_ai.dart';
import 'package:doctor_management_app/features/radiology/cbct/cbct_device.dart';
import 'package:doctor_management_app/features/radiology/cbct/cbct_viewer_screen.dart';
import 'package:doctor_management_app/features/radiology/data/tooth_marks.dart';
import 'package:doctor_management_app/features/radiology/viewer/finding_dialog.dart';
import 'package:doctor_management_app/features/radiology/data/radiology_models.dart';
import 'package:doctor_management_app/features/radiology/data/radiology_providers.dart';
import 'package:doctor_management_app/features/radiology/data/radiology_repository.dart';
import 'package:doctor_management_app/features/radiology/dicom/dicom_file.dart';
import 'package:doctor_management_app/features/radiology/imaging/rad_pixels.dart';
import 'package:doctor_management_app/features/radiology/open_study.dart';
import 'package:doctor_management_app/features/radiology/presentation/radiology_ui.dart';
import 'package:doctor_management_app/features/radiology/viewer/annotation_merge.dart';
import 'package:doctor_management_app/features/radiology/viewer/annotation_painter.dart';
import 'package:doctor_management_app/features/radiology/viewer/image_look.dart';
import 'package:doctor_management_app/features/radiology/viewer/image_render.dart';
import 'package:doctor_management_app/features/radiology/viewer/mark_motion.dart';
import 'package:doctor_management_app/features/radiology/viewer/measure.dart';
import 'package:doctor_management_app/features/radiology/viewer/save_status.dart';
import 'package:doctor_management_app/features/radiology/viewer/side_panel.dart';
import 'package:doctor_management_app/features/radiology/viewer_plus/ai/teeth_panel.dart'
    show radAreaProvider;
import 'package:doctor_management_app/features/radiology/viewer/slice_layers_panel.dart';
import 'package:doctor_management_app/features/radiology/viewer/thumbnail_strip.dart';
import 'package:doctor_management_app/features/radiology/viewer/viewer_dialogs.dart';
import 'package:doctor_management_app/features/radiology/viewer/viewer_export.dart';
import 'package:doctor_management_app/features/radiology/viewer/viewer_icons.dart';
import 'package:doctor_management_app/features/radiology/viewer/viewer_pane.dart';
import 'package:doctor_management_app/features/radiology/viewer/viewer_phone_bar.dart';
import 'package:doctor_management_app/features/radiology/viewer/viewer_prefs.dart';
import 'package:doctor_management_app/features/radiology/viewer/viewer_shortcuts_dialog.dart';
import 'package:doctor_management_app/features/radiology/viewer/viewer_toolbar.dart';
import 'package:doctor_management_app/features/radiology/viewer/viewport.dart';
import 'package:doctor_management_app/features/radiology/viewer_plus/ceph/ceph_screen.dart';
import 'package:doctor_management_app/features/radiology/viewer_plus/image_filters.dart';
import 'package:doctor_management_app/features/radiology/viewer_plus/subtraction/subtraction_screen.dart';
import 'package:doctor_management_app/features/voice/presentation/voice_hold.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

part 'viewer_screen_actions.dart';
part 'viewer_screen_bars.dart';
part 'viewer_screen_study.dart';

/// The 2D reading page: thumbnails on the left, one to four dark image
/// panes, and a side panel with measurements, key images, image info,
/// adjustments and the AI second read. CBCT slice series page through as
/// one stack. Annotations save to the study as the doctor works.
class RadViewerScreen extends ConsumerStatefulWidget {
  const RadViewerScreen({
    super.key,
    required this.studyId,
    this.initialStudy,
    this.initialImageId,
  });

  final String studyId;
  final RadStudy? initialStudy;
  final String? initialImageId;

  @override
  ConsumerState<RadViewerScreen> createState() => _RadViewerScreenState();
}

class _RadViewerScreenState extends ConsumerState<RadViewerScreen>
    with WidgetsBindingObserver
    implements RadViewportHost, RadSidePanelHost {
  final _focus = FocusNode(debugLabel: 'Radiology viewer');
  late final RadiologyController _ctl;
  late final RadiologyRepository _repo;
  late final RadPixelCache _cache;

  /// Starts background loading of nearby slices once paging pauses.
  Timer? _prefetchTimer;

  /// Decoded images kept in memory: the whole of most stacks on a computer,
  /// a good stretch of one on a phone or tablet.
  static int get _cacheBytes {
    switch (defaultTargetPlatform) {
      case TargetPlatform.windows:
      case TargetPlatform.macOS:
      case TargetPlatform.linux:
        return 640 << 20;
      default:
        return 220 << 20;
    }
  }

  late final RadThumbCache _thumbs;
  final _roi = RadRoiCache();
  final _headers = RadHeaderCache();

  RadStudy? _study;
  RadStudy? _compare;
  final _studies = <String, RadStudy>{};
  final _stackCache = <String, (RadStudy, Map<String, List<String>>)>{};
  bool _started = false;
  String? _studyDir;

  // Working copy of the study's annotations and ruler calibration.
  Map<String, List<RadAnnotation>> _annos = {};
  Map<String, double> _cal = {};
  final _undo = <_Snapshot>[];
  final _redo = <_Snapshot>[];
  Timer? _saveTimer;
  bool _dirty = false;

  /// Changes a save could not write, made again by the next one.
  final _unsaved = <_Change>[];

  /// The annotations and calibration as last loaded or saved: the base the
  /// working copy is merged from when the study changed elsewhere.
  Map<String, List<RadAnnotation>> _savedAnnos = {};
  Map<String, double> _savedCal = {};

  /// Looks changed since the last save, by image (or stack) key; null
  /// means the image is back to how it opens.
  final _lookEdits = <String, RadImageLook?>{};

  /// Saves run one after another, each merging onto the one before.
  Future<void> _saving = Future.value();

  /// An annotation is being dragged: another device's copy waits.
  bool _editing = false;

  /// A save is being written: its own copy may come back first.
  bool _writing = false;
  RadStudy? _lastFresh;
  final _saveState = ValueNotifier(RadSaveState.none);
  Timer? _syncTimer;

  RadViewerPrefs _prefs = const RadViewerPrefs();
  final _pendingPrefs = <String, dynamic>{};
  Timer? _prefsTimer;
  double _panelWidth = RadViewerPrefs.defaultPanelWidth;

  /// Phone: the side panel opens over the image only when asked for.
  bool _phonePanel = false;

  RadLayout _layout = RadLayout.one;
  final _panes = <RadPane>[];
  int _active = 0;

  /// The finding picked in the side panel.
  String? _selectedMark;

  /// The image the AI is reading; its pane shows the reading line.
  ({String studyId, String imageId})? _aiReading;

  /// How the last read of an image ended, when there is nothing on the image
  /// to show for it; the Teeth panel says it.
  final _aiNotes =
      <({String studyId, String imageId}), ({String text, bool failed})>{};

  /// Whether this person may write clinical records; without it they look.
  bool _mayEdit = true;

  /// A hand mark whose dialog is open, so its box stays in view.
  RadToothMark? _draftMark;
  RadTool _tool = RadTool.select;
  RadTool _toolBeforeCalibrate = RadTool.select;
  bool _link = false;
  bool _loupe = false;

  /// Phone: locked, a one-finger swipe pages between slices and touches
  /// don't draw; unlocked, touches draw and edit.
  bool _sliceLock = true;

  /// Phone: the panel listing the slices that have marks is open.
  bool _sliceLayersOpen = false;

  /// The phone bar's open group, if any.
  _PhoneGroup? _phoneGroup;

  /// The desktop toolbar's open group, and the tool last used in each, so
  /// opening a group picks up where the doctor left it.
  _DeskGroup _deskGroup = _DeskGroup.move;
  final Map<_DeskGroup, RadTool> _lastTool = {};
  LogicalKeyboardKey? _loupeKey;
  DateTime? _loupeDownAt;
  bool _reading = false;
  RadPanelTab _tab = RadPanelTab.measure;
  String? _selectedId;
  bool _busy = false;
  final Set<String> _fullQualityIds = {};

  RadPane get _pane => _panes[_active.clamp(0, _panes.length - 1)];

  void _set(VoidCallback fn) => setState(fn);

  @override
  void initState() {
    super.initState();
    _ctl = ref.read(radiologyProvider);
    _repo = ref.read(radiologyRepositoryProvider);
    WidgetsBinding.instance.addObserver(this);
    _cache = RadPixelCache(
      _loadPixels,
      capacity: 600,
      maxBytes: _cacheBytes,
      maxLoads: kIsWeb ? 1 : 2,
    );
    _thumbs = RadThumbCache(_ctl.thumbSourceOf);
    final init = widget.initialStudy;
    if (init != null) {
      _study = init;
      _studies[init.id] = init;
      _start(init);
    }
    _loadPrefs();
    _ctl.studyDir(widget.studyId).then((d) {
      if (mounted) setState(() => _studyDir = d.path);
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _saveTimer?.cancel();
    _syncTimer?.cancel();
    _prefetchTimer?.cancel();
    if (_dirty || _lookEdits.isNotEmpty) unawaited(_saveStudy(_asIs));
    _flushPrefs();
    for (final p in _panes) {
      p.dispose();
    }
    _thumbs.dispose();
    _focus.dispose();
    _saveState.dispose();
    super.dispose();
  }

  /// Leaving the app (switching away, locking the phone) saves at once:
  /// the app may not come back.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) return;
    unawaited(_flush());
    _flushPrefs();
  }

  // ───────────────────────────── Viewport host ─────────────────────────────

  @override
  RadViewerPrefs get prefs => _prefs;

  @override
  RadRoiCache get roi => _roi;

  @override
  void upgradeToFull(String imageId) => _upgradeToFull([imageId]);

  @override
  void activatePane(RadPane pane) {
    final i = _panes.indexOf(pane);
    if (i >= 0 && i != _active) {
      setState(() {
        _active = i;
        _selectedId = null;
      });
    }
    if (!_focus.hasPrimaryFocus) _focus.requestFocus();
  }

  @override
  void select(String? id) => setState(() => _selectedId = id);

  @override
  Future<void> commitDraft(RadPane pane, RadAnnotation draft, RadTool tool) =>
      _commitDraftImpl(pane, draft, tool);

  @override
  void beginEdit() {
    _editing = true;
    _snapshot();
  }

  @override
  void updateAnnotation(RadPane pane, RadAnnotation a) {
    final list = _annos[pane.imageId];
    if (list == null) return;
    setState(
      () => _annos[pane.imageId] = [for (final x in list) x.id == a.id ? a : x],
    );
  }

  @override
  void endEdit() {
    _editing = false;
    _scheduleSave();
  }

  @override
  void viewChanged(RadPane pane) {
    if (_link) {
      for (final p in _panes) {
        if (identical(p, pane) || !p.hasImage) continue;
        p.scale = pane.scale;
        p.pan = pane.pan;
        p.touch();
      }
    }
    _checkZoomUpgrade();
  }

  @override
  void dropImage(RadPane pane, RadImageDrag drag) {
    setState(() {
      unawaited(_show(pane, drag.studyId, drag.imageId));
    });
    activatePane(pane);
  }

  @override
  bool get sliceLock => _sliceLock;

  @override
  void step(RadPane pane, int delta) {
    if (pane.sliceCount > 1) {
      setFrame(pane, (pane.sliceIndex + delta).clamp(0, pane.sliceCount - 1));
      return;
    }
    _stepImage(pane, delta);
  }

  @override
  void setFrame(RadPane pane, int index) {
    final st = pane.stack;
    if (st != null) {
      if (index < 0 || index >= st.length || st[index] == pane.imageId) return;
      setState(() {
        unawaited(
          _show(pane, pane.studyId, st[index], keepView: true).then((_) {
            if (mounted) _rememberSlice(pane);
          }),
        );
      });
      return;
    }
    if (index == pane.frame || index < 0 || index >= pane.frames) return;
    unawaited(
      pane
          .show(
            pane.studyId,
            pane.imageId,
            _cache,
            frame: index,
            keepView: true,
          )
          .then((_) => _schedulePrefetch(pane)),
    );
  }

  // ───────────────────────────── Side panel host ─────────────────────────────

  @override
  void renameAnnotation(RadAnnotation a, String text) =>
      _update(a.id, (x) => x.copyWith(text: text));

  @override
  void recolorAnnotation(RadAnnotation a, Color color) =>
      _update(a.id, (x) => x.copyWith(colorHex: RadInk.hex(color)));

  @override
  void deleteAnnotation(RadAnnotation a) {
    final image = _imageOf(a.id);
    if (image == null) return;
    _mutate(() {
      _annos[image] = [
        for (final x in _annos[image]!)
          if (x.id != a.id) x,
      ];
      if (_selectedId == a.id) _selectedId = null;
    });
  }

  @override
  Future<void> includeInReport(RadAnnotation a, bool include) async {
    final r = ref.read(radReportForStudyProvider(widget.studyId));
    if (r == null || r.isSigned) return;
    await _flush();
    final ids = [...r.measurementIds]..remove(a.id);
    if (include) ids.add(a.id);
    await _ctl.saveReport(r.copyWith(measurementIds: ids));
  }

  @override
  void startCalibration() {
    if (!_pane.hasImage || _pane.studyId != _study?.id || !_mayEdit) return;
    _setTool(RadTool.calibrate);
    radToast(context, 'Draw a line along something of known length');
  }

  @override
  void clearCalibration() => _mutate(() => _cal.remove(_pane.imageId));

  @override
  Future<void> markKeyImage() => _markKeyImageImpl();

  @override
  void openKeyImage(RadKeyImage k) {
    final s = _study;
    if (s == null) return;
    setState(() {
      unawaited(_show(_pane, s.id, k.imageId));
    });
  }

  @override
  Future<void> changeStudy(
    RadStudy Function(RadStudy s) change, {
    String? audit,
    String detail = '',
  }) async {
    final before = _study;
    await _saveStudy(change, audit: audit, detail: detail);
    if (!mounted) return;
    // A new finding, or one moved to another area, is never left hidden.
    final area = ref.read(radAreaProvider);
    final after = _study;
    if (area != null && before != null && after != null) {
      final beforeMarks = radToothMarks(before).where(radShowsMark);
      if (radActiveArea(beforeMarks, area) == null ||
          radHidesNew(before, after, area)) {
        ref.read(radAreaProvider.notifier).state = null;
      }
    }
    setState(() {});
  }

  @override
  String? get selectedMark => _selectedMark;

  @override
  ({String studyId, String imageId})? get aiReading => _aiReading;

  @override
  void setAiReading(({String studyId, String imageId})? image) {
    if (!mounted) return;
    setState(() {
      _aiReading = image;
      if (image == null) return;
      _aiNotes.remove(image);
      // A phone's panel covers the picture: with motion on, it makes way for
      // the reading line and the boxes as they arrive.
      if (cruIsPhone(context) && CruMotion.of(context) != Duration.zero) {
        _phonePanel = false;
      }
    });
  }

  @override
  void aiReadEnded(
    ({String studyId, String imageId}) image, {
    required String message,
    int suggestions = 0,
    bool failed = false,
  }) {
    if (!mounted) return;
    setState(() {
      if (failed || suggestions == 0) {
        _aiNotes[image] = (text: message, failed: failed);
      } else {
        _aiNotes.remove(image);
      }
    });
    if (suggestions == 0 || !cruIsPhone(context) || _phonePanel) {
      radToast(context, message);
      return;
    }
    ScaffoldMessenger.maybeOf(context)
      ?..hideCurrentSnackBar()
      ..showIsland(
        SnackBar(
          content: Text(message),
          behavior: SnackBarBehavior.floating,
          duration: const Duration(seconds: 8),
          persist: false,
          action: SnackBarAction(
            label: 'See them',
            onPressed: () => _seeFindings(image),
          ),
        ),
      );
  }

  @override
  ({String text, bool failed})? aiNote(String studyId, String imageId) =>
      _aiNotes[(studyId: studyId, imageId: imageId)];

  /// Opens the panel on the Teeth tab, on the image that was read.
  void _seeFindings(({String studyId, String imageId}) image) {
    if (!mounted) return;
    setState(() {
      if (_pane.studyId == image.studyId && !_paneShows(_pane, image.imageId)) {
        unawaited(_show(_pane, image.studyId, image.imageId));
      }
      _reading = false;
      _phonePanel = true;
    });
    _setTab(RadPanelTab.teeth);
  }

  @override
  void openMark(RadToothMark m, {bool stay = false}) {
    final elsewhere = m.imageId.isNotEmpty && _pane.imageId != m.imageId;
    // Again lets go of it, but not when its image has to be brought back: that
    // is what was asked for, and on a phone a row tap always shows the image.
    final letGo =
        _selectedMark == m.id && !elsewhere && (stay || !cruIsPhone(context));
    final area = ref.read(radAreaProvider);
    if (area != null && m.finding.kind.area != area) {
      ref.read(radAreaProvider.notifier).state = null;
    }
    setState(() {
      _selectedMark = letGo ? null : m.id;
      if (letGo) return;
      if (elsewhere) unawaited(_show(_pane, _pane.studyId, m.imageId));
      // On a phone the panel covers the image.
      if (!stay) _phonePanel = false;
    });
  }

  @override
  void startMarking() {
    _setTool(RadTool.finding);
    if (cruIsPhone(context)) {
      setState(() {
        _phonePanel = false;
        _phoneGroup = _PhoneGroup.tooth;
      });
    }
  }

  @override
  void captionKeyImage(RadKeyImage k, String caption) {
    _saveStudy(
      (st) => st.copyWith(
        keyImages: [
          for (final x in st.keyImages)
            x.id == k.id
                ? RadKeyImage(
                    id: x.id,
                    imageId: x.imageId,
                    pngPath: x.pngPath,
                    caption: caption,
                    createdAt: x.createdAt,
                  )
                : x,
        ],
      ),
    );
  }

  @override
  Future<void> deleteKeyImage(RadKeyImage k) => _deleteKeyImageImpl(k);

  @override
  void applyPreset(RadWindowPreset? preset) {
    final p = _pane;
    final px = p.px;
    if (px == null) return;
    if (preset == null) {
      p.resetWindow();
    } else {
      final (c, w) = preset.resolve(px);
      p.setWindow(c, w);
    }
  }

  @override
  Future<void> saveCurrentPreset() => _saveCurrentPresetImpl();

  @override
  void deletePreset(RadWindowPreset preset) {
    final list = [..._prefs.presets.where((x) => x.name != preset.name)];
    setState(() => _prefs = _prefs.copyWith(presets: list));
    _savePrefs({
      RadViewerPrefs.presetsKey: [for (final x in list) x.toJson()],
    });
  }

  @override
  Future<void> setFilters(RadFilterSettings f) async {
    await _pane.setFilters(f);
    _pane.touch();
    _rememberState();
  }

  @override
  void toggleInvert() {
    // setState too, so the Invert button's highlight follows.
    setState(_pane.toggleInvert);
    _pane.touch();
  }

  @override
  Future<void> resetAdjustments() async {
    final p = _pane;
    p.userInvert = false;
    await p.setFilters(const RadFilterSettings());
    p.resetWindow();
    p.touch();
    _rememberState();
    // Invert's highlight follows the reset.
    if (mounted) setState(() {});
  }

  // ───────────────────────────── Build ─────────────────────────────

  /// Cursor offset is for fingers; a Windows touch screen draws directly.
  bool get _aims =>
      _prefs.cursorOffset &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS);

  /// The ring and its controls are up as soon as the offset is on, whatever
  /// the tool; the full-screen view keeps them only while drawing.
  bool get _showsOffset => _aims && (_tool.draws || !_reading);

  /// How far the ring is above the finger, and Register, which presses the
  /// tool down there. Just above the phone tool bar.
  Widget _offsetControls() {
    final c = context.cru;
    return Container(
      decoration: BoxDecoration(
        color: c.surface,
        border: Border(top: BorderSide(color: c.separator)),
      ),
      padding: const EdgeInsets.symmetric(
        horizontal: CruSpace.s16,
        vertical: CruSpace.s8,
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Cursor offset · ${_prefs.cursorOffsetDistance.round()} px',
                  style: CruType.caption.tabular.tint(c.label2),
                ),
                SliderTheme(
                  data: SliderTheme.of(context).copyWith(
                    trackHeight: 2,
                    activeTrackColor: c.label2,
                    inactiveTrackColor: c.separator,
                    thumbColor: c.label,
                    overlayShape: SliderComponentShape.noOverlay,
                    thumbShape: const RoundSliderThumbShape(
                      enabledThumbRadius: 8,
                    ),
                  ),
                  child: Slider(
                    value: _prefs.cursorOffsetDistance.clamp(16.0, 160.0),
                    min: 16,
                    max: 160,
                    onChanged: _setCursorOffsetDistance,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: CruSpace.s16),
          _RegisterButton(
            pane: _pane,
            enabled: _tool.draws && _pane.studyId == _study?.id && _mayEdit,
          ),
        ],
      ),
    );
  }

  String _paneTitle(RadPane p) {
    final s = _studies[p.studyId];
    if (s == null || p.imageId.isEmpty) return '';
    final prefix = p.studyId == _study?.id
        ? s.modality.short
        : 'Compare · ${s.modality.short} · ${RadFormat.date(s.studyDate)}';
    final st = p.stack;
    if (st != null) {
      return '$prefix · Slice ${p.sliceIndex + 1} of ${st.length}';
    }
    final slots = _slots(s);
    final i = slots.indexOf(p.imageId);
    final series = _imageRef(p)?.seriesDescription ?? '';
    return [
      prefix,
      if (i >= 0 && slots.length > 1) 'Image ${i + 1} of ${slots.length}',
      if (series.isNotEmpty) series,
    ].join(' · ');
  }

  Widget _cell(int i) {
    final p = _panes[i];
    return RadViewport(
      key: ObjectKey(p),
      pane: p,
      host: this,
      tool: _tool,
      aims: _showsOffset,
      annotations: _annotationsFor(p),
      selectedId: i == _active ? _selectedId : null,
      mmPerPx: _mmPerPxFor(p),
      canAnnotate: p.studyId == _study?.id && _mayEdit,
      active: i == _active,
      showActive: _panes.length > 1,
      loupe: _loupe,
      title: _paneTitle(p),
      marks: _marksFor(p),
      selectedMark: _selectedMark,
      showMarks: ref.watch(radShowMarksProvider),
      reading: _aiReading == (studyId: p.studyId, imageId: p.imageId),
      numbering: ref.watch(toothNumberingProvider).value ?? ToothNumbering.fdi,
    );
  }

  /// Slices of [p]'s stack that have marks, in stack order.
  List<RadLayerEntry> _layerEntries(RadPane p) {
    final st = p.stack;
    if (st == null) return const [];
    return [
      for (var i = 0; i < st.length; i++)
        if (_annos[st[i]]?.isNotEmpty ?? false)
          RadLayerEntry(
            sliceIndex: i,
            imageId: st[i],
            markCount: _annos[st[i]]!.length,
            current: st[i] == p.imageId,
          ),
    ];
  }

  /// Phone: top-right of the image, under the W · L read-out. The layers
  /// button (stacks only), the swipe/draw lock, and the layers panel. It
  /// sits outside the viewport's pointer listener, so taps never draw.
  /// Undo and redo on the image, on a phone.
  Widget _undoControls(RadPane p) => ListenableBuilder(
    listenable: p,
    builder: (context, _) => Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        _SliceChip(
          icon: RadViewerIcons.undo,
          label: 'Undo',
          onTap: _undo.isEmpty && p.draft == null ? null : _undoStep,
        ),
        const SizedBox(width: CruSpace.s8),
        _SliceChip(
          icon: RadViewerIcons.redo,
          label: 'Redo',
          onTap: _redo.isEmpty ? null : _redoStep,
        ),
      ],
    ),
  );

  Widget _sliceControls(RadPane p) {
    final hasStack = p.stack != null;
    final layers = _sliceLayersOpen && hasStack;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        if (hasStack) ...[
          _SliceChip(
            icon: RadSliceIcons.layers,
            label: 'Layers',
            active: layers,
            onTap: () => setState(() => _sliceLayersOpen = !_sliceLayersOpen),
          ),
          const SizedBox(height: CruSpace.s8),
        ],
        _SliceChip(
          icon: _sliceLock ? RadSliceIcons.lock : RadSliceIcons.unlock,
          label: _sliceLock
              ? 'Locked: swipe to change slice. Tap to draw.'
              : 'Unlocked: touch to draw. Tap to swipe slices.',
          active: _sliceLock,
          onTap: () {
            setState(() => _sliceLock = !_sliceLock);
            _rememberState();
          },
        ),
        Flexible(
          child: AnimatedSwitcher(
            duration: CruMotion.of(context, CruMotion.fast),
            switchInCurve: CruMotion.curve,
            switchOutCurve: CruMotion.curve,
            transitionBuilder: (child, animation) =>
                FadeTransition(opacity: animation, child: child),
            child: layers
                ? Padding(
                    key: const ValueKey('layers'),
                    padding: const EdgeInsets.only(top: CruSpace.s8),
                    child: RadSliceLayers(
                      entries: _layerEntries(p),
                      onJump: (id) {
                        final i = p.stack?.indexOf(id) ?? -1;
                        if (i >= 0) setFrame(p, i);
                      },
                      onClose: () => setState(() => _sliceLayersOpen = false),
                    ),
                  )
                : const SizedBox.shrink(key: ValueKey('none')),
          ),
        ),
      ],
    );
  }

  Widget _grid() {
    const gap = SizedBox(width: 2, height: 2);
    Widget row(List<int> ids) => Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var k = 0; k < ids.length; k++) ...[
          if (k > 0) gap,
          Expanded(child: _cell(ids[k])),
        ],
      ],
    );
    Widget col(List<Widget> children) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var k = 0; k < children.length; k++) ...[
          if (k > 0) gap,
          Expanded(child: children[k]),
        ],
      ],
    );
    final grid = switch (_layout) {
      RadLayout.one => _cell(0),
      RadLayout.sideBySide => row([0, 1]),
      RadLayout.stacked => col([_cell(0), _cell(1)]),
      RadLayout.grid => col([
        row([0, 1]),
        row([2, 3]),
      ]),
      RadLayout.onePlusThree => Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(flex: 2, child: _cell(0)),
          gap,
          Expanded(child: col([_cell(1), _cell(2), _cell(3)])),
        ],
      ),
    };
    return ColoredBox(color: RadInk.gutter, child: grid);
  }

  Widget _panel(RadStudy s, RadReport? report, {double? width}) {
    final p = _pane;
    final own = p.studyId == s.id;
    final paneStudy = own
        ? s.copyWith(annotations: _annos, calibration: _cal)
        : (_studies[p.studyId] ?? s);
    final image = _imageRef(p);
    final header = image != null && image.kind == RadFileKind.dicom
        ? _headers.get(
            '${p.studyId}/${image.id}',
            () async =>
                radDicomHeader(await _ctl.fileOf(paneStudy, image.path)),
          )
        : null;
    return Row(
      children: [
        // Phone: no resize handle; the panel takes the width it is given.
        if (width == null)
          MouseRegion(
            cursor: SystemMouseCursors.resizeColumn,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onHorizontalDragUpdate: (d) => setState(() {
                _panelWidth = (_panelWidth - d.delta.dx).clamp(
                  RadViewerPrefs.minPanelWidth,
                  RadViewerPrefs.maxPanelWidth,
                );
              }),
              onHorizontalDragEnd: (_) {
                _prefs = _prefs.copyWith(panelWidth: _panelWidth);
                _savePrefs({RadViewerPrefs.panelWidthKey: _panelWidth});
              },
              child: SizedBox(
                width: CruSpace.s6,
                child: ColoredBox(color: context.cru.surface),
              ),
            ),
          ),
        RadViewerSidePanel(
          host: this,
          width: width ?? _panelWidth,
          tab: _tab,
          onTab: _setTab,
          study: s,
          paneStudy: paneStudy,
          pane: p,
          annotations: _annotationsFor(p),
          readOnly: !own || !_mayEdit,
          viewOnly: !_mayEdit,
          selectedId: _selectedId,
          report: report,
          mmPerPx: _mmPerPxFor(p),
          roi: _roi,
          studyDir: _studyDir,
          header: header,
          presets: _prefs.presets,
          keyForKeyImage: _prefs.keyFor(RadViewerAction.keyImage),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    // The server refuses their changes, so none are offered.
    _mayEdit = ref.watch(clinicCanProvider(ClinicPermission.clinicalEdit));
    final async = ref.watch(radStudyProvider(widget.studyId));
    final fresh = async.value;
    if (fresh != null) _accept(fresh);
    final s = _study;
    if (s == null) {
      final gone = !async.isLoading && fresh == null && !async.hasError;
      return Scaffold(
        backgroundColor: c.canvas,
        body: Center(
          child: gone
              ? Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      'This study is no longer here',
                      style: CruType.title2.tint(c.label),
                    ),
                    const SizedBox(height: CruSpace.s12),
                    CruButton(
                      label: 'Back',
                      kind: CruButtonKind.secondary,
                      onPressed: () => Navigator.of(context).maybePop(),
                    ),
                  ],
                )
              : Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    SizedBox(
                      width: 28,
                      height: 28,
                      child: CircularProgressIndicator(
                        strokeWidth: 2.5,
                        valueColor: AlwaysStoppedAnimation<Color>(c.accent),
                      ),
                    ),
                    const SizedBox(height: CruSpace.s16),
                    Text('Opening study…', style: CruType.text.tint(c.label2)),
                    const SizedBox(height: CruSpace.s16),
                    CruButton(
                      label: 'Cancel',
                      kind: CruButtonKind.secondary,
                      onPressed: () => Navigator.of(context).maybePop(),
                    ),
                  ],
                ),
        ),
      );
    }
    if (!_started) _start(s);

    final all = ref.watch(radStudiesProvider).value ?? const <RadStudy>[];
    final others = [
      for (final o in all)
        if (o.id != s.id && _samePatient(o, s)) o,
    ]..sort((a, b) => b.studyDate.compareTo(a.studyDate));
    final cmp = _compare;
    if (cmp != null) {
      final latest = others.where((o) => o.id == cmp.id).firstOrNull;
      if (latest != null) {
        _compare = latest;
        _studies[latest.id] = latest;
      }
    }
    final report = ref.watch(radReportForStudyProvider(s.id));
    final referrer = ref.watch(radReferrerByIdProvider)[s.referrerId];
    final p = _pane;

    final phone = cruIsPhone(context);
    return Scaffold(
      backgroundColor: c.canvas,
      body: SafeArea(
        // Phones in landscape have a status bar too (zero on desktop).
        bottom: false,
        left: false,
        right: false,
        child: Focus(
          focusNode: _focus,
          autofocus: true,
          onKeyEvent: _onKey,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (!_reading) ...[
                RadViewerTopBar(
                  study: s,
                  referrer: referrer?.display,
                  report: report,
                  onBack: _back,
                  onReport: _openReport,
                  onShortcuts: _openShortcuts,
                  shortcutsKey: _prefs.keyFor(RadViewerAction.shortcuts),
                  onOpen3d: radIsVolume(s) && CbctDevice.canOpen3d(context)
                      ? _open3d
                      : null,
                  saveState: _saveState,
                  moveToScreen: MoveToScreenButton.shownIn(context)
                      ? _moveToScreen(s, p)
                      : null,
                ),
                if (!phone) _toolbar(s, others),
              ],
              Expanded(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (!_reading && _prefs.thumbs && !phone)
                      RadThumbnailStrip(
                        study: s,
                        compare: _compare,
                        cache: _thumbs,
                        shown: {
                          for (final q in _panes)
                            if (q.imageId.isNotEmpty)
                              '${q.studyId}/${q.imageId}',
                        },
                        active: '${p.studyId}/${p.imageId}',
                        onOpen: (studyId, imageId) {
                          setState(() {
                            unawaited(_show(_pane, studyId, imageId));
                          });
                          _focus.requestFocus();
                        },
                      ),
                    Expanded(
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          // Behind a phone's panel nothing moves: it could
                          // not be seen.
                          TickerMode(
                            enabled: !(phone && _phonePanel && !_reading),
                            child: _grid(),
                          ),
                          if (s.images.isEmpty)
                            ColoredBox(
                              color: RadInk.viewport,
                              child: Center(
                                child: Text(
                                  'This study has no images yet',
                                  style: CruType.text.tint(RadInk.overlayQuiet),
                                ),
                              ),
                            ),
                          if (phone && !_reading)
                            Positioned(
                              // Below the W · L read-out the viewport draws.
                              top: CruSpace.s10 + CruSpace.s20,
                              right: CruSpace.s12,
                              bottom: CruSpace.s12,
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.end,
                                children: [
                                  _undoControls(p),
                                  if (p.sliceCount > 1) ...[
                                    const SizedBox(height: CruSpace.s8),
                                    Expanded(child: _sliceControls(p)),
                                  ],
                                ],
                              ),
                            ),
                          if (_reading)
                            Positioned(
                              top: CruSpace.s12,
                              right: CruSpace.s12,
                              child: _OverlayPill(
                                icon: CruIcons.close,
                                label:
                                    _prefs
                                        .keyFor(RadViewerAction.readingMode)
                                        .isEmpty
                                    ? 'Leave reading mode'
                                    : 'Leave reading mode · ${_prefs.keyFor(RadViewerAction.readingMode)}',
                                onTap: () => setState(() => _reading = false),
                              ),
                            ),
                          if (_busy)
                            const Positioned(
                              left: 0,
                              right: 0,
                              bottom: CruSpace.s16,
                              child: Center(
                                child: _OverlayPill(label: 'Working…'),
                              ),
                            )
                          else if (!phone && !_reading)
                            Positioned(
                              left: CruSpace.s16,
                              right: CruSpace.s16,
                              bottom: CruSpace.s16,
                              child: Center(
                                child: _ToolHint(hint: _toolHint()),
                              ),
                            ),
                          if (phone && _phonePanel && !_reading)
                            Positioned.fill(
                              child: LayoutBuilder(
                                builder: (context, box) =>
                                    _panel(s, report, width: box.maxWidth),
                              ),
                            ),
                        ],
                      ),
                    ),
                    if (!_reading && !phone && _prefs.panelOpen)
                      _panel(s, report),
                  ],
                ),
              ),
              if (_showsOffset) _offsetControls(),
              if (!_reading && phone) _phoneBar(s, others),
            ],
          ),
        ),
      ),
    );
  }
}
