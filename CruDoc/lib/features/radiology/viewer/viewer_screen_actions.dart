part of 'viewer_screen.dart';

extension _RadViewerActions on _RadViewerScreenState {
  // ───────────────────────────── Prefs & tools ─────────────────────────────

  void _savePrefs(Map<String, dynamic> values) {
    _pendingPrefs.addAll(values);
    _prefsTimer?.cancel();
    _prefsTimer = Timer(const Duration(milliseconds: 800), _flushPrefs);
  }

  void _flushPrefs() {
    _prefsTimer?.cancel();
    if (_pendingPrefs.isEmpty) return;
    final values = Map<String, dynamic>.of(_pendingPrefs);
    _pendingPrefs.clear();
    unawaited(_ctl.saveViewerPrefs(values));
  }

  /// Remembers layout, tool, link, tab and filters for this study type.
  void _rememberState() {
    final s = _study;
    if (s == null || !_started || _panes.isEmpty) return;
    final state = <String, dynamic>{
      'layout': _layout.name,
      'tool': (_tool == RadTool.calibrate ? _toolBeforeCalibrate : _tool).name,
      'link': _link,
      'sliceLock': _sliceLock,
      'tab': _tab.name,
      'filters': _pane.filters.toJson(),
    };
    _prefs = _prefs.copyWith(
      states: {..._prefs.states, s.modality.name: state},
    );
    _savePrefs({RadViewerPrefs.stateKey(s.modality): state});
  }

  void _setTool(RadTool t) {
    // Marking is for those who may write clinical records.
    if (!_mayEdit && (t == RadTool.finding || t == RadTool.boneLevel)) {
      t = RadTool.select;
    }
    if (t == RadTool.calibrate && _tool != RadTool.calibrate) {
      _toolBeforeCalibrate = _tool;
    }
    const measuringTools = {
      RadTool.length,
      RadTool.angle,
      RadTool.polygon,
      RadTool.ellipse,
      RadTool.rect,
      RadTool.polyline,
      RadTool.finding,
      RadTool.boneLevel,
      RadTool.calibrate,
    };
    if (measuringTools.contains(t)) {
      final previewIds = [
        for (final p in _panes)
          if (p.px?.isPreview == true &&
              p.imageId.isNotEmpty &&
              !_fullQualityIds.contains(p.imageId))
            p.imageId,
      ];
      if (previewIds.isNotEmpty) {
        _upgradeToFull(previewIds);
      }
    }
    for (final p in _panes) {
      if (p.draft != null) {
        p.draft = null;
        p.draftHover = null;
        p.touch();
      }
    }
    final group = _DeskGroup.of(t);
    if (t != RadTool.calibrate) _lastTool[group] = t;
    _set(() {
      _tool = t;
      if (t != RadTool.select) {
        _deskGroup = group;
        // On a phone the panel covers the image it is drawn on.
        _phonePanel = false;
      }
    });
    _rememberState();
  }

  /// Opens [g] on the desktop bar and picks its tool: the one last used
  /// there, else its first.
  void _openGroup(_DeskGroup g) {
    _set(() => _deskGroup = g);
    final tools = g.tools;
    // View has no drawing tools: a drag there moves the image rather than
    // drawing with whatever was picked before.
    if (tools.isEmpty) return _setTool(RadTool.select);
    if (tools.contains(_tool)) return;
    final last = _lastTool[g];
    _setTool(last != null && last != RadTool.calibrate ? last : tools.first);
  }

  /// The side panel on [t], opening it if it's closed.
  void _showPanelTab(RadPanelTab t) {
    if (!_prefs.panelOpen) _togglePanel();
    _setTab(t);
  }

  /// The last tooth number on [imageId], newest first.
  RadAnnotation? _lastTooth(String imageId) {
    final list = _annos[imageId] ?? const <RadAnnotation>[];
    for (final a in list.reversed) {
      if (a.kind == RadAnnoKind.toothLabel &&
          a.text.isNotEmpty &&
          a.points.isNotEmpty) {
        return a;
      }
    }
    return null;
  }

  /// Tooth numbers follow on: clicked beside the last numbered tooth on the
  /// same arch (mostly sideways), the new label takes the neighbouring
  /// number in that direction. Null when it can't tell (first tooth, a jump
  /// to the other arch, the end of the arch): then the picker opens.
  String? _followOnTooth(String imageId, RadAnnotation a) {
    final last = _lastTooth(imageId);
    if (last == null || a.points.isEmpty) return null;
    final dx = a.points.first.x - last.points.first.x;
    final dy = a.points.first.y - last.points.first.y;
    if (dx.abs() < 8 || dy.abs() > dx.abs()) return null;
    return radNextTooth(last.text, dx.sign.toInt());
  }

  /// What the hint at the foot of the image says for the current tool;
  /// null when there's nothing to say (just looking).
  ({String text, String? action, VoidCallback? onAction})? _toolHint() {
    final t = _tool;
    if (t == RadTool.select || !_pane.hasImage) return null;
    if (t == RadTool.tooth) {
      final last = _lastTooth(_pane.imageId);
      if (last != null) {
        return (
          text:
              'Click the next tooth: numbers follow on from ${last.text} · '
              'Shift-click to choose',
          action: null,
          onAction: null,
        );
      }
    }
    const scaled = {
      RadTool.length,
      RadTool.polygon,
      RadTool.ellipse,
      RadTool.rect,
      RadTool.polyline,
    };
    final own = _pane.studyId == _study?.id;
    // The side panel's Measure tab already says so, with its own button.
    final panelSays = _prefs.panelOpen && _tab == RadPanelTab.measure;
    if (scaled.contains(t) && own && !panelSays && _mmPerPxFor(_pane) == null) {
      return (
        text: '${t.mouseHint} · reads in pixels until you calibrate',
        action: 'Calibrate',
        onAction: startCalibration,
      );
    }
    return (text: t.mouseHint, action: null, onAction: null);
  }

  void _setTab(RadPanelTab t) {
    _set(() => _tab = t);
    _rememberState();
  }

  void _togglePanel() {
    if (cruIsPhone(context)) {
      _set(() => _phonePanel = !_phonePanel);
      return;
    }
    _prefs = _prefs.copyWith(panelOpen: !_prefs.panelOpen);
    _set(() {});
    _savePrefs({RadViewerPrefs.panelOpenKey: _prefs.panelOpen});
  }

  void _toggleThumbs() {
    _prefs = _prefs.copyWith(thumbs: !_prefs.thumbs);
    _set(() {});
    _savePrefs({RadViewerPrefs.thumbsKey: _prefs.thumbs});
  }

  void _toggleCursorOffset() {
    final next = !_prefs.cursorOffset;
    _prefs = _prefs.copyWith(cursorOffset: next);
    _set(() {});
    _savePrefs({RadViewerPrefs.cursorOffsetKey: next});
    radToast(
      context,
      next ? 'Cursor offset enabled' : 'Cursor offset disabled',
    );
  }

  void _setCursorOffsetDistance(double v) {
    _set(() => _prefs = _prefs.copyWith(cursorOffsetDistance: v));
    _savePrefs({RadViewerPrefs.cursorOffsetDistKey: v});
  }

  /// Drops the start or end of a length at the crosshair. Needs a finger
  /// down (the other thumb aims), so it does nothing without a crosshair.
  void _registerPoint() {
    final p = _pane;
    final cur = p.cursor;
    if (cur == null || !p.hasImage) return;
    final img = p.toImage(cur);
    final pt = RadPoint(img.dx, img.dy);
    final d = p.draft;
    if (d == null || d.kind != RadAnnoKind.length) {
      _set(() {
        p.draft = RadAnnotation(
          id: radId('ann_'),
          kind: RadAnnoKind.length,
          points: [pt, pt],
        );
        p.touch();
      });
    } else {
      final fin = d.copyWith(points: [d.points.first, pt]);
      _set(() {
        p.draft = null;
        p.draftHover = null;
        p.touch();
      });
      commitDraft(p, fin, RadTool.length);
    }
  }

  /// Abandons a half-placed length.
  void _clearRegister() {
    if (_pane.draft == null) return;
    _set(() {
      _pane.draft = null;
      _pane.draftHover = null;
      _pane.touch();
    });
  }

  Future<void> _openShortcuts() => showRadShortcuts(
    context,
    prefs: _prefs,
    onChanged: (next, save) {
      _set(() => _prefs = next);
      _savePrefs(save);
    },
  );

  // ───────────────────────────── Host helpers ─────────────────────────────

  Future<void> _commitDraftImpl(
    RadPane pane,
    RadAnnotation draft,
    RadTool tool,
  ) async {
    final s = _study;
    if (s == null || pane.studyId != s.id || pane.imageId.isEmpty) return;
    final imageId = pane.imageId;
    var a = draft;
    if (tool == RadTool.calibrate) {
      if (a.points.length < 2) return;
      final pixels =
          (Offset(a.points[0].x, a.points[0].y) -
                  Offset(a.points[1].x, a.points[1].y))
              .distance;
      if (pixels < 2) return;
      final mm = await askRadCalibration(context, pixels: pixels);
      if (mm == null || !mounted) return;
      _mutate(() => _cal[imageId] = mm / pixels);
      _setTool(_toolBeforeCalibrate);
      radToast(
        context,
        'Calibrated: ${(mm / pixels).toStringAsFixed(4)} mm per pixel',
      );
      return;
    }
    if (tool == RadTool.finding) {
      final px = pane.px;
      if (px == null || a.points.length < 2) return;
      final box = Rect.fromPoints(
        Offset(a.points[0].x / px.width, a.points[0].y / px.height),
        Offset(a.points[1].x / px.width, a.points[1].y / px.height),
      ).intersect(const Rect.fromLTWH(0, 0, 1, 1));
      if (box.width <= 0 || box.height <= 0) return;
      final drawn = RadAiFinding(
        id: radId('mark_'),
        kind: RadAiKind.caries,
        label: '',
        confidence: 1,
        box: box,
        tooth: _toothNear(imageId, a),
        status: 'accepted',
      );
      _set(
        () => _draftMark = RadToothMark(
          imageId: imageId,
          source: RadMarkSource.hand,
          finding: drawn.copyWith(id: kDraftMarkId),
        ),
      );
      try {
        final found = await askRadFinding(context, drawn, isNew: true);
        if (found == null || !mounted) return;
        // Not left picked, which would fade every other box.
        _undo.add(_Snapshot.mark((imageId: imageId, finding: found)));
        _redo.clear();
        await changeStudy(
          (s) => radWithHandMark(s, imageId, found),
          audit: 'Marked a finding',
          detail: '${found.tooth} ${found.kind.label}'.trim(),
        );
      } finally {
        if (mounted) _set(() => _draftMark = null);
      }
      return;
    }
    if (a.kind == RadAnnoKind.text) {
      final t = await askRadText(
        context,
        title: 'Add a note',
        label: 'Note',
        action: 'Add',
      );
      if (t == null || !mounted) return;
      a = a.copyWith(text: t);
    } else if (a.kind == RadAnnoKind.toothLabel) {
      // Beside the last one: number it straight away. Shift-click asks.
      final follow = HardwareKeyboard.instance.isShiftPressed
          ? null
          : _followOnTooth(imageId, a);
      final t =
          follow ??
          await pickRadTooth(context, initial: _lastTooth(imageId)?.text ?? '');
      if (t == null || !mounted) return;
      a = a.copyWith(text: t);
    } else if (a.kind == RadAnnoKind.boneLevel) {
      final t = await pickRadTooth(context, initial: _toothNear(imageId, a));
      if (!mounted) return;
      // Closed without a tooth: the measurement still stands.
      a = a.copyWith(text: t ?? '');
      // What was just measured is not left out of the list.
      final level = RadMeasure.boneLevel(a.points);
      if (level != null &&
          level.part >= kBoneLossFrom &&
          ref.read(radAreaProvider) != RadArea.perio) {
        ref.read(radAreaProvider.notifier).state = null;
      }
    }
    _mutate(() {
      _annos[imageId] = [...?_annos[imageId], a];
      _selectedId = a.id;
    });
  }

  /// The numbered tooth nearest to [a] on its image; '' when no tooth is
  /// numbered close by.
  String _toothNear(String imageId, RadAnnotation a) {
    var c = Offset.zero;
    for (final p in a.points) {
      c += Offset(p.x, p.y) / a.points.length.toDouble();
    }
    final width = _pane.px?.width ?? 0;
    var best = '';
    // Further than a tooth's width away it would be a guess.
    var dist = width * 0.06;
    for (final n in _annos[imageId] ?? const <RadAnnotation>[]) {
      if (n.kind != RadAnnoKind.toothLabel || n.points.isEmpty) continue;
      final d = (Offset(n.points.first.x, n.points.first.y) - c).distance;
      if (d < dist) (best, dist) = (n.text, d);
    }
    return best;
  }

  void _checkZoomUpgrade() {
    final toUpgrade = <String>[];
    for (final p in _panes) {
      if (p.hasImage &&
          p.px?.isPreview == true &&
          p.zoom > 0.5 &&
          !_fullQualityIds.contains(p.imageId)) {
        toUpgrade.add(p.imageId);
      }
    }
    if (toUpgrade.isNotEmpty) {
      _upgradeToFull(toUpgrade);
    }
  }

  void _stepImage(RadPane pane, int delta) {
    final s = _studies[pane.studyId];
    if (s == null) return;
    final slots = _slots(s);
    final i = slots.indexWhere((id) => _paneShows(pane, id));
    final next = i + delta;
    if (next < 0 || next >= slots.length) return;
    _set(() {
      unawaited(_show(pane, s.id, slots[next]));
    });
  }

  Future<void> _markKeyImageImpl() async {
    final s = _study;
    final p = _pane;
    if (s == null || !p.hasImage || _busy || !_mayEdit) return;
    if (p.studyId != s.id) {
      radToast(context, 'Key images come from the study being read');
      return;
    }
    if (p.px?.isPreview == true) {
      _set(() => _busy = true);
      try {
        await _upgradeToFull([p.imageId]);
      } finally {
        if (mounted) _set(() => _busy = false);
      }
      if (!mounted) return;
    }
    _set(() => _busy = true);
    try {
      final k = await radWriteKeyImage(
        _ctl,
        s,
        p,
        annotations: _annotationsFor(p),
        mmPerPx: _mmPerPxFor(p),
        roi: _roi,
      );
      if (k == null || !mounted) return;
      await _saveStudy(
        // Safe to run again if the save has to be tried again.
        (st) => st.copyWith(
          keyImages: [
            for (final x in st.keyImages)
              if (x.id != k.id) x,
            k,
          ],
        ),
        audit: 'Marked key image',
      );
      if (mounted) radToast(context, 'Key image saved');
    } catch (_) {
      if (mounted) radToast(context, "Couldn't save the key image");
    } finally {
      if (mounted) _set(() => _busy = false);
    }
  }

  Future<void> _deleteKeyImageImpl(RadKeyImage k) async {
    final s = _study;
    if (s == null) return;
    final ok = await confirmDental(
      context,
      title: 'Remove this key image?',
      body:
          'It is also taken out of the report. You can mark the view again at any time.',
      action: 'Remove',
    );
    if (!ok || !mounted) return;
    await _saveStudy(
      (st) => st.copyWith(
        keyImages: [
          for (final x in st.keyImages)
            if (x.id != k.id) x,
        ],
      ),
      audit: 'Removed key image',
    );
    try {
      final f = await _ctl.fileOf(s, k.pngPath);
      if (await f.exists()) await f.delete();
    } catch (_) {
      // The record is gone; a stray file does no harm.
    }
  }

  Future<void> _saveCurrentPresetImpl() async {
    final p = _pane;
    final px = p.px;
    if (px == null) return;
    final name = await askRadText(
      context,
      title: 'Save window preset',
      label: 'Name',
      hint: 'Periapical bone',
    );
    if (name == null || !mounted) return;
    final preset = RadWindowPreset.fromWindow(name, px, p.center, p.width);
    final list = [..._prefs.presets.where((x) => x.name != name), preset];
    _set(() => _prefs = _prefs.copyWith(presets: list));
    _savePrefs({
      RadViewerPrefs.presetsKey: [for (final x in list) x.toJson()],
    });
  }

  /// Picks [t], or goes back to Move when [t] is already the tool: tapping
  /// a highlighted tool switches it off. Not while a phone's panel covers the
  /// image: then it brings the image back.
  void _toggleTool(RadTool t) => _setTool(
    _tool == t && t != RadTool.select && !_phonePanel ? RadTool.select : t,
  );

  // ───────────────────────────── Actions ─────────────────────────────

  void _run(RadViewerAction a) {
    final tool = a.tool;
    if (tool != null) {
      if (tool == RadTool.calibrate) {
        startCalibration();
      } else {
        _setTool(tool);
      }
      return;
    }
    final p = _pane;
    switch (a) {
      case RadViewerAction.magnifier:
        _set(() => _loupe = !_loupe);
      case RadViewerAction.fit:
        p.fit();
        viewChanged(p);
      case RadViewerAction.invert:
        toggleInvert();
      case RadViewerAction.rotate:
        p.rotate();
      case RadViewerAction.flipH:
        p.flip();
      case RadViewerAction.flipV:
        p.flip(horizontal: false);
      case RadViewerAction.reset:
        p.resetView();
        viewChanged(p);
      case RadViewerAction.readingMode:
        _set(() => _reading = !_reading);
      case RadViewerAction.keyImage:
        markKeyImage();
      case RadViewerAction.nextImage:
        _stepImage(p, 1);
      case RadViewerAction.prevImage:
        _stepImage(p, -1);
      case RadViewerAction.nextFrame:
        step(p, 1);
      case RadViewerAction.prevFrame:
        step(p, -1);
      case RadViewerAction.thumbnails:
        _toggleThumbs();
      case RadViewerAction.panel:
        _togglePanel();
      case RadViewerAction.cursorOffset:
        _toggleCursorOffset();
      case RadViewerAction.shortcuts:
        _openShortcuts();
      default:
        break;
    }
  }

  bool get _typing {
    final ctx = FocusManager.instance.primaryFocus?.context;
    return ctx != null &&
        (ctx.widget is EditableText ||
            ctx.findAncestorStateOfType<EditableTextState>() != null);
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent e) {
    if (_typing || _panes.isEmpty) return KeyEventResult.ignored;
    final key = e.logicalKey;
    // Space is held to pan; don't let it press a focused button.
    if (key == LogicalKeyboardKey.space) return KeyEventResult.handled;

    if (e is KeyUpEvent) {
      // Holding the magnifier key shows the loupe only while held.
      if (key == _loupeKey) {
        final down = _loupeDownAt;
        if (down != null &&
            DateTime.now().difference(down) >
                const Duration(milliseconds: 300)) {
          _set(() => _loupe = false);
        }
        _loupeKey = null;
        _loupeDownAt = null;
      }
      return KeyEventResult.ignored;
    }
    if (e is KeyRepeatEvent) return KeyEventResult.ignored;

    final ctrl =
        HardwareKeyboard.instance.isControlPressed ||
        HardwareKeyboard.instance.isMetaPressed;
    if (ctrl) {
      if (key == LogicalKeyboardKey.keyZ) {
        HardwareKeyboard.instance.isShiftPressed ? _redoStep() : _undoStep();
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.keyY) {
        _redoStep();
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    }

    final p = _pane;
    final draft = p.draft;
    if (key == LogicalKeyboardKey.escape) {
      if (draft != null) {
        p.draft = null;
        p.draftHover = null;
        p.touch();
      } else if (_selectedId != null) {
        _set(() => _selectedId = null);
      } else if (_reading) {
        _set(() => _reading = false);
      } else if (_loupe) {
        _set(() => _loupe = false);
      } else {
        return KeyEventResult.ignored;
      }
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.enter ||
        key == LogicalKeyboardKey.numpadEnter) {
      if (draft == null) return KeyEventResult.ignored;
      final min = draft.kind == RadAnnoKind.polygon ? 3 : 2;
      p.draft = null;
      p.draftHover = null;
      p.touch();
      if ((draft.kind == RadAnnoKind.polygon ||
              draft.kind == RadAnnoKind.polyline) &&
          draft.points.length >= min) {
        commitDraft(p, draft, _tool);
      }
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.delete ||
        key == LogicalKeyboardKey.backspace) {
      if (draft != null &&
          key == LogicalKeyboardKey.backspace &&
          draft.points.length > 1) {
        p.draft = draft.copyWith(
          points: draft.points.sublist(0, draft.points.length - 1),
        );
        p.touch();
        return KeyEventResult.handled;
      }
      final id = _selectedId;
      final a = id == null
          ? null
          : _annotationsFor(p).where((x) => x.id == id).firstOrNull;
      if (a == null || p.studyId != _study?.id || !_mayEdit) {
        return KeyEventResult.ignored;
      }
      deleteAnnotation(a);
      return KeyEventResult.handled;
    }

    final name = radKeyName(e);
    if (name == null) return KeyEventResult.ignored;
    final action = _prefs.actionFor(name);
    if (action == null) return KeyEventResult.ignored;
    if (action == RadViewerAction.magnifier) {
      if (_loupe) {
        _set(() => _loupe = false);
      } else {
        _set(() => _loupe = true);
        _loupeKey = key;
        _loupeDownAt = DateTime.now();
      }
      return KeyEventResult.handled;
    }
    _run(action);
    return KeyEventResult.handled;
  }

  // ───────────────────────────── Export and other screens ─────────────────────────────

  /// The selected rectangle or ellipse ROI's bounds, in image pixels.
  Rect? _selectedBox(RadPane p) {
    final id = _selectedId;
    if (id == null) return null;
    for (final a in _annotationsFor(p)) {
      if (a.id != id) continue;
      if ((a.kind != RadAnnoKind.rect && a.kind != RadAnnoKind.ellipse) ||
          a.points.length < 2) {
        return null;
      }
      final xs = a.points.map((q) => q.x), ys = a.points.map((q) => q.y);
      return Rect.fromLTRB(
        xs.reduce(math.min),
        ys.reduce(math.min),
        xs.reduce(math.max),
        ys.reduce(math.max),
      );
    }
    return null;
  }

  Future<void> _export(_ExportKind kind) async {
    final p = _pane;
    final s = _studies[p.studyId];
    final image = _imageRef(p);
    if (s == null || image == null || !p.hasImage || _busy) return;
    final index = _slots(s).indexWhere((id) => _paneShows(p, id)) + 1;
    _set(() => _busy = true);
    try {
      if (kind == _ExportKind.dicom) {
        final bytes = await radAnonymisedDicom(
          await _ctl.fileOf(s, image.path),
        );
        if (!mounted) return;
        if (bytes == null) {
          radToast(
            context,
            "This DICOM file can't be anonymised (big-endian encoding)",
          );
          return;
        }
        final path = await radSaveBytes(
          dialogTitle: 'Save anonymised DICOM',
          fileName: radSafeName(
            'anonymised ${s.modality.short} ${DateFormat('yyyy-MM-dd').format(s.studyDate)}.dcm',
          ),
          extension: 'dcm',
          bytes: bytes,
        );
        if (path == null) return;
        await _ctl.log(
          'Exported',
          targetKind: 'study',
          targetId: s.id,
          detail: 'Anonymised DICOM of image $index',
        );
        if (mounted) radToast(context, 'Saved an anonymised copy');
        return;
      }
      if (kind == _ExportKind.area) {
        // The selected rectangle or ellipse ROI, at full resolution, as
        // the doctor sees it (window and filters), without marks.
        final box = _selectedBox(p);
        final px = p.px;
        final full = box == null || px == null ? null : await p.renderFull();
        if (box == null || px == null || full == null) return;
        final sx = full.width / px.width, sy = full.height / px.height;
        final r =
            Rect.fromLTRB(
              box.left * sx,
              box.top * sy,
              box.right * sx,
              box.bottom * sy,
            ).intersect(
              Rect.fromLTWH(
                0,
                0,
                full.width.toDouble(),
                full.height.toDouble(),
              ),
            );
        if (r.width < 2 || r.height < 2) {
          full.dispose();
          return;
        }
        final rec = ui.PictureRecorder();
        Canvas(rec).drawImageRect(full, r, Offset.zero & r.size, Paint());
        final picture = rec.endRecording();
        final crop = await picture.toImage(r.width.round(), r.height.round());
        picture.dispose();
        full.dispose();
        final bytes = await radEncodePng(crop);
        crop.dispose();
        if (bytes == null || !mounted) return;
        final path = await radSaveBytes(
          dialogTitle: 'Save selected area',
          fileName: '${radExportName(s)}_${index}_area.png',
          extension: 'png',
          bytes: bytes,
        );
        if (path == null) return;
        await _ctl.log(
          'Exported',
          targetKind: 'study',
          targetId: s.id,
          detail: 'PNG of an area of image $index',
        );
        if (mounted) radToast(context, 'Area saved');
        return;
      }
      if (kind == _ExportKind.toFiles) {
        await _saveToPatientFiles(s, p, index);
        return;
      }
      final marks =
          kind == _ExportKind.pngMarks || kind == _ExportKind.jpgMarks;
      final jpg = kind == _ExportKind.jpg || kind == _ExportKind.jpgMarks;
      final view = await radRenderPaneView(
        p,
        annotations: _annotationsFor(p),
        mmPerPx: _mmPerPxFor(p),
        withAnnotations: marks,
        roi: _roi,
      );
      if (view == null) return;
      final bytes = jpg ? await radEncodeJpg(view) : await radEncodePng(view);
      view.dispose();
      if (bytes == null || !mounted) return;
      final ext = jpg ? 'jpg' : 'png';
      final path = await radSaveBytes(
        dialogTitle: 'Save image',
        fileName: '${radExportName(s)}_$index.$ext',
        extension: ext,
        bytes: bytes,
      );
      if (path == null) return;
      await _ctl.log(
        'Exported',
        targetKind: 'study',
        targetId: s.id,
        detail:
            '${ext.toUpperCase()} of image $index${marks ? ', with marks' : ''}',
      );
      if (mounted) radToast(context, 'Image saved');
    } catch (_) {
      if (mounted) radToast(context, "Couldn't export the image");
    } finally {
      if (mounted) _set(() => _busy = false);
    }
  }

  /// The image as the doctor sees it, marks included, added to the
  /// patient's Files (and from there uploaded) instead of saved to a
  /// folder on this device.
  Future<void> _saveToPatientFiles(RadStudy s, RadPane p, int index) async {
    if (s.patientId.isEmpty) {
      radToast(context, 'Link this study to a patient first');
      return;
    }
    final view = await radRenderPaneView(
      p,
      annotations: _annotationsFor(p),
      mmPerPx: _mmPerPxFor(p),
      withAnnotations: true,
      roi: _roi,
    );
    if (view == null) return;
    final bytes = await radEncodePng(view);
    view.dispose();
    if (bytes == null || !mounted) return;
    final added = await FilesRepository.instance.addFiles([
      FileSource(
        name: '${radExportName(s)}_${index}_marked.png',
        sizeBytes: bytes.lengthInBytes,
        bytes: bytes,
      ),
    ], patientId: s.patientId);
    if (!mounted) return;
    if (added == 0) {
      radToast(context, "Couldn't add it to the patient's files");
      return;
    }
    await _ctl.log(
      'Saved to patient files',
      targetKind: 'study',
      targetId: s.id,
      detail: 'PNG of image $index, with marks',
    );
    if (mounted) radToast(context, "Added to the patient's files");
  }

  Future<void> _push(Widget page) async {
    await _flush();
    if (!mounted) return;
    await Navigator.of(context).push(radRoute<void>(page));
    if (mounted) _focus.requestFocus();
  }

  Future<void> _openReport() async {
    final s = _study;
    if (s == null) return;
    await _flush();
    if (!mounted) return;
    await openRadReport(context, s);
    if (mounted) _focus.requestFocus();
  }

  Future<void> _open3d() async {
    final s = _study;
    if (s == null) return;
    await _flush();
    if (!mounted) return;
    await openRadCbct3d(context, s);
    if (mounted) _focus.requestFocus();
  }

  Future<void> _back() async {
    await _flush();
    _flushPrefs();
    if (mounted) Navigator.of(context).maybePop();
  }

  Widget _moveToScreen(RadStudy s, RadPane shown) {
    final studyId = s.id;
    final imageId = shown.studyId == s.id && shown.imageId.isNotEmpty
        ? shown.imageId
        : null;
    return MoveToScreenButton(
      id: 'xray:$studyId',
      title: 'X-ray: ${s.patientName}',
      size: CruSize.control,
      page: (_) => RadViewerScreen(studyId: studyId, initialImageId: imageId),
      leave: () async {
        await _flush();
        await _saving;
        // Not saved yet: stay, so nothing is lost (the viewer says so).
        if (!mounted || (_mayEdit && (_dirty || _lookEdits.isNotEmpty))) {
          return false;
        }
        _flushPrefs();
        return leaveRoute(context);
      },
    );
  }
}
