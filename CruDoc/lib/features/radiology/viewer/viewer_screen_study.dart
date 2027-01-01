part of 'viewer_screen.dart';

/// Annotations and calibration at one moment (an undo step), or a finding
/// marked by hand, which is kept apart from them.
class _Snapshot {
  const _Snapshot(this.annos, this.cal) : mark = null;
  const _Snapshot.mark(this.mark) : annos = const {}, cal = const {};
  final Map<String, List<RadAnnotation>> annos;
  final Map<String, double> cal;
  final ({String imageId, RadAiFinding finding})? mark;
}

/// No change of its own: a save of the working copy.
RadStudy _asIs(RadStudy s) => s;

/// A change to the study, and its words for the audit.
typedef _Change = ({
  RadStudy Function(RadStudy s) apply,
  String? audit,
  String detail,
});

Map<String, List<RadAnnotation>> _copyOf(Map<String, List<RadAnnotation>> m) =>
    {
      for (final e in m.entries) e.key: [...e.value],
    };

/// Images of one slice stack share a look (by the stack's first slice).
String _lookKey(RadPane p) => p.stack?.first ?? p.imageId;

bool _samePatient(RadStudy a, RadStudy b) =>
    (a.patientId.isNotEmpty && a.patientId == b.patientId) ||
    (a.patientExternalId.isNotEmpty &&
        a.patientExternalId == b.patientExternalId);

extension _RadViewerStudy on _RadViewerScreenState {
  Future<void> _loadPrefs() async {
    RadSettings? settings;
    // Listened to, not just read: a refresh while loading would otherwise
    // leave the read waiting, and the saved settings ignored.
    final sub = ref.listenManual(radSettingsProvider.future, (_, _) {});
    try {
      settings = await sub.read().timeout(const Duration(seconds: 2));
    } catch (_) {
      // Defaults are fine when settings can't be read.
    } finally {
      sub.close();
    }
    if (!mounted) return;
    _set(() {
      _prefs = RadViewerPrefs.from(settings?.viewer ?? const {});
      _panelWidth = _prefs.panelWidth;
    });
  }

  Future<RadPixels> _loadPixels(
    String studyId,
    String imageId,
    int frame,
  ) async {
    final s = _studies[studyId];
    final i = s?.images.where((x) => x.id == imageId).firstOrNull;
    if (s == null || i == null) throw StateError('Image not found');
    return _ctl.pixelsOf(
      s,
      i,
      frame,
      full: _prefs.fullQuality || _fullQualityIds.contains(imageId),
    );
  }

  /// Takes the provider's copy unless ours is newer (just saved).
  void _accept(RadStudy fresh) {
    if (identical(fresh, _lastFresh)) return;
    _lastFresh = fresh;
    final cur = _study;
    if (cur == null ||
        fresh.updatedAt.millisecondsSinceEpoch >=
            cur.updatedAt.millisecondsSinceEpoch) {
      _study = _withUnsaved(fresh);
      _studies[fresh.id] = _study!;
    }
    // Another device's annotations show at once while nothing here is
    // waiting to save (otherwise the save merges them in).
    if (_started &&
        !_dirty &&
        !_editing &&
        !_writing &&
        _lookEdits.isEmpty &&
        (!radSameAnnotations(fresh.annotations, _savedAnnos) ||
            !mapEquals(fresh.calibration, _savedCal))) {
      _annos = _copyOf(fresh.annotations);
      _cal = {...fresh.calibration};
      _savedAnnos = _copyOf(fresh.annotations);
      _savedCal = {...fresh.calibration};
      _undo.clear();
      _redo.clear();
    }
  }

  // ───────────────────────────── Images and stacks ─────────────────────────────

  Map<String, List<String>> _stacksOf(RadStudy s) {
    final hit = _stackCache[s.id];
    if (hit != null && identical(hit.$1, s)) return hit.$2;
    final m = radStacks(s);
    _stackCache[s.id] = (s, m);
    return m;
  }

  List<String>? _stackFor(String studyId, String imageId) {
    final s = _studies[studyId];
    if (s == null) return null;
    for (final st in _stacksOf(s).values) {
      if (st.contains(imageId)) return st;
    }
    return null;
  }

  /// What paging through images steps over, in thumbnail order: every
  /// image, with a slice stack counted once (by its middle slice).
  List<String> _slots(RadStudy s) {
    final stacks = _stacksOf(s);
    final bySeries = <String, List<RadImageRef>>{};
    for (final i in s.images) {
      (bySeries[i.seriesUid] ??= []).add(i);
    }
    final out = <String>[];
    for (final e in bySeries.entries) {
      final st = stacks[e.key];
      if (st != null) {
        final last = _lastSliceOf(s, st);
        out.add(last ?? st[st.length ~/ 2]);
        continue;
      }
      final list = [...e.value]
        ..sort((a, b) => a.instanceNumber.compareTo(b.instanceNumber));
      out.addAll(list.map((i) => i.id));
    }
    return out;
  }

  /// The slice of stack [st] the doctor last looked at (unsaved change
  /// first), if it is still in the stack.
  String? _lastSliceOf(RadStudy s, List<String> st) {
    final key = st.first;
    final RadImageLook? look;
    if (s.id == _study?.id && _lookEdits.containsKey(key)) {
      look = _lookEdits[key];
    } else {
      final all = s.extras[RadImageLook.extrasKey];
      look = all is Map ? RadImageLook.fromJson(all[key]) : null;
    }
    final last = look?.lastSlice;
    return last != null && st.contains(last) ? last : null;
  }

  RadImageRef? _imageRef(RadPane p) =>
      _studies[p.studyId]?.images.where((i) => i.id == p.imageId).firstOrNull;

  bool _paneShows(RadPane p, String id) =>
      p.imageId == id || (p.stack?.contains(id) ?? false);

  /// Opens an image in [p] (a slice of a stack brings the whole stack).
  Future<void> _show(
    RadPane p,
    String studyId,
    String imageId, {
    bool keepView = false,
  }) async {
    final s = _studies[studyId];
    final img = s?.images.where((i) => i.id == imageId).firstOrNull;
    if (s == null || img == null) {
      p.clear();
      return;
    }
    if (_panes.isNotEmpty && identical(p, _pane) && p.imageId != imageId) {
      _selectedId = null;
    }
    p.stack = _stackFor(studyId, imageId);
    // Background loads that haven't started wait: this image goes first.
    _cache.cancelPrefetch();
    final unsupported = img.compressed
        ? '${img.transferSyntax.isEmpty ? 'Compressed' : DicomSyntax.name(img.transferSyntax)} '
              'DICOM images are not supported yet'
        : null;
    final thumb = _thumbs.image(studyId, imageId);
    // Paging a stack keeps the last slice on screen until the next one is
    // ready, so no preview is made for it (that decoded every slice twice).
    final paging = keepView && p.stack != null && p.image != null;
    if (thumb == null && !img.compressed && !paging) {
      _thumbs.request(s, img, priority: true);
    }
    await p.show(
      studyId,
      imageId,
      _cache,
      keepView: keepView,
      unsupported: unsupported,
      placeholder: thumb,
      nominalWidth: img.width,
      nominalHeight: img.height,
      onThumbArrived: (cb) {
        void listener() {
          final t = _thumbs.image(studyId, imageId);
          if (t != null) cb(t);
        }

        _thumbs.addListener(listener);
        return () => _thumbs.removeListener(listener);
      },
    );
    if (!mounted) return;
    if (!keepView && p.hasImage) {
      final look = _lookFor(studyId, p);
      if (look != null) {
        await p.applyLook(look);
      } else if (!mapEquals(p.filters.toJson(), p.baseFilters.toJson())) {
        // The last image's filters stay with it; this one opens plain.
        await p.applyLook(
          RadImageLook(
            center: p.center,
            width: p.width,
            filters: p.baseFilters,
          ),
        );
      }
      if (!mounted) return;
    }
    if (_link && !keepView && _panes.isNotEmpty && !identical(p, _pane)) {
      p.scale = _pane.scale;
      p.pan = _pane.pan;
      p.touch();
    }
    _checkZoomUpgrade();
    _schedulePrefetch(p);
  }

  /// Loads the slices (or frames) around what [p] shows in the background,
  /// nearest first, as many as fit in memory, so paging feels instant.
  /// Paging cancels what hasn't started, so the slice asked for goes first.
  void _schedulePrefetch(RadPane p) {
    _cache.cancelPrefetch();
    _prefetchTimer?.cancel();
    final st = p.stack;
    if ((st == null || st.length < 2) && p.frames < 2) return;
    _prefetchTimer = Timer(const Duration(milliseconds: 150), () {
      final px = p.px;
      if (!mounted || px == null || !_panes.contains(p)) return;
      final slice = px.values.lengthInBytes + (px.rgba?.lengthInBytes ?? 0);
      final count = st?.length ?? p.frames;
      final room = slice <= 0 ? 0 : _cache.maxBytes ~/ slice - 4;
      final want = math.min(count - 1, room);
      final at = p.sliceIndex;
      var n = 0;
      for (var d = 1; d < count && n < want; d++) {
        for (final i in [at + d, at - d]) {
          if (i < 0 || i >= count || n >= want) continue;
          n++;
          if (st != null) {
            _cache.prefetch(p.studyId, st[i], 0);
          } else {
            _cache.prefetch(p.studyId, p.imageId, i);
          }
        }
      }
    });
  }

  /// The look [p]'s image was left with: an unsaved change first.
  RadImageLook? _lookFor(String studyId, RadPane p) {
    final key = _lookKey(p);
    if (studyId == _study?.id && _lookEdits.containsKey(key)) {
      return _lookEdits[key];
    }
    final s = _studies[studyId];
    return s == null ? null : radLooksOf(s)[key];
  }

  /// The doctor changed how [p]'s image looks: kept for it, saved shortly.
  void _lookChanged(RadPane p) {
    final s = _study;
    if (s == null || p.studyId != s.id || !p.hasImage) return;
    final look = p.look;
    final st = p.stack;
    // A stack's look keeps the slice it was left on.
    _lookEdits[_lookKey(p)] = st == null
        ? look
        : (look ?? _plainLook(p))?.copyWith(lastSlice: p.imageId);
    _scheduleSave();
  }

  /// [p]'s image as it opens (no changes), or null before it has loaded.
  RadImageLook? _plainLook(RadPane p) {
    final px = p.px;
    if (px == null) return null;
    final (c, w) = px.defaultWindow;
    return RadImageLook(center: c, width: w, filters: p.baseFilters);
  }

  /// A stack slice was shown: reopen on it next time, without touching the
  /// window and filters kept for the stack.
  void _rememberSlice(RadPane p) {
    final s = _study;
    if (s == null || p.studyId != s.id || p.stack == null || !p.hasImage) {
      return;
    }
    final base = _lookFor(s.id, p) ?? p.look ?? _plainLook(p);
    if (base == null) return;
    _lookEdits[_lookKey(p)] = base.copyWith(lastSlice: p.imageId);
    _scheduleSave();
  }

  RadPane _newPane(String studyId, RadFilterSettings filters) {
    final p = RadPane(studyId: studyId, imageId: '')
      ..filters = filters
      ..baseFilters = filters;
    p.onLook = () => _lookChanged(p);
    return p;
  }

  Future<void> _upgradeToFull(Iterable<String> imageIds) async {
    final ids = imageIds.toSet();
    if (ids.isEmpty) return;
    _fullQualityIds.addAll(ids);
    for (final id in ids) {
      _cache.evict(id);
    }
    final affectedPanes = _panes
        .where((p) => ids.contains(p.imageId) && p.studyId.isNotEmpty)
        .toList();
    if (affectedPanes.isEmpty) return;

    for (final p in affectedPanes) {
      p.upgrading = true;
      p.touch();
    }
    try {
      final futures = <Future<void>>[];
      for (final p in affectedPanes) {
        futures.add(_show(p, p.studyId, p.imageId, keepView: true));
      }
      await Future.wait(futures);
    } finally {
      for (final p in affectedPanes) {
        p.upgrading = false;
        p.touch();
      }
    }
  }

  void _start(RadStudy s) {
    _started = true;
    _annos = {
      for (final e in s.annotations.entries) e.key: [...e.value],
    };
    _cal = {...s.calibration};
    _savedAnnos = _copyOf(s.annotations);
    _savedCal = {...s.calibration};
    unawaited(_checkSynced());
    final st = _prefs.stateFor(s.modality);
    _layout = RadLayout.fromName(st['layout']);
    final tool = RadTool.fromName(st['tool']);
    _tool = tool == RadTool.calibrate ? RadTool.select : tool;
    _link = st['link'] == true;
    _sliceLock = st['sliceLock'] != false;
    _tab = RadPanelTab.fromName(st['tab']);
    final f = st['filters'];
    final filters = f is Map
        ? RadFilterSettings.fromJson(Map<String, dynamic>.from(f))
        : const RadFilterSettings();

    final slots = _slots(s);
    final initial = widget.initialImageId;
    final first = initial != null && s.images.any((i) => i.id == initial)
        ? initial
        : slots
                  .where(
                    (id) =>
                        !(s.images.firstWhere((i) => i.id == id).compressed),
                  )
                  .firstOrNull ??
              slots.firstOrNull ??
              '';
    final firstStack = first.isEmpty ? null : _stackFor(s.id, first);
    final order = [
      first,
      ...slots.where(
        (id) => id != first && !(firstStack?.contains(id) ?? false),
      ),
    ];
    for (var i = 0; i < _layout.panes; i++) {
      final p = _newPane(s.id, filters);
      _panes.add(p);
      if (i < order.length && order[i].isNotEmpty) _show(p, s.id, order[i]);
    }
  }

  // ───────────────────────────── Layout and compare ─────────────────────────────

  void _setLayout(RadLayout l) {
    final s = _study;
    if (s == null || l == _layout) return;
    _set(() {
      while (_panes.length > l.panes) {
        final p = _panes.removeLast();
        // Its viewport leaves the tree this frame; dispose after it.
        WidgetsBinding.instance.addPostFrameCallback((_) => p.dispose());
      }
      while (_panes.length < l.panes) {
        final next =
            _slots(s)
                .where(
                  (id) => !_panes.any(
                    (p) => p.studyId == s.id && _paneShows(p, id),
                  ),
                )
                .firstOrNull ??
            '';
        final p = _newPane(s.id, _pane.baseFilters);
        _panes.add(p);
        if (next.isNotEmpty) _show(p, s.id, next);
      }
      _layout = l;
      _active = _active.clamp(0, _panes.length - 1);
    });
    _rememberState();
  }

  void _setCompare(RadStudy? other) {
    final s = _study;
    if (s == null) return;
    final old = _compare;
    if (other == null) {
      _set(() {
        _compare = null;
        for (final p in _panes) {
          if (old == null || p.studyId != old.id) continue;
          final next = _slots(s)
              .where(
                (id) =>
                    !_panes.any((q) => q.studyId == s.id && _paneShows(q, id)),
              )
              .firstOrNull;
          if (next == null) {
            p.clear();
          } else {
            _show(p, s.id, next);
          }
        }
      });
      return;
    }
    _studies[other.id] = other;
    if (_layout.panes < 2) _setLayout(RadLayout.sideBySide);
    _set(() {
      _compare = other;
      final target = _panes[_active == 1 ? 0 : 1];
      final series = _imageRef(_pane)?.seriesDescription ?? '';
      final slots = _slots(other);
      String? pick;
      if (series.isNotEmpty) {
        pick = slots
            .where(
              (id) => other.images.any(
                (i) => i.id == id && i.seriesDescription == series,
              ),
            )
            .firstOrNull;
      }
      pick ??=
          slots
              .where(
                (id) => !other.images.firstWhere((i) => i.id == id).compressed,
              )
              .firstOrNull ??
          slots.firstOrNull;
      if (pick != null) _show(target, other.id, pick);
      _link = true;
    });
    _rememberState();
  }

  void _toggleLink() {
    _set(() => _link = !_link);
    if (_link) viewChanged(_pane);
    _rememberState();
  }

  // ───────────────────────────── Saving ─────────────────────────────

  Map<String, List<RadAnnotation>> _copyAnnos() => {
    for (final e in _annos.entries)
      if (e.value.isNotEmpty) e.key: [...e.value],
  };

  void _snapshot() {
    _undo.add(_Snapshot(_copyAnnos(), {..._cal}));
    if (_undo.length > 100) _undo.removeAt(0);
    _redo.clear();
  }

  /// One undoable change to annotations or calibration, saved shortly.
  void _mutate(VoidCallback change) {
    _snapshot();
    _set(change);
    _scheduleSave();
  }

  void _scheduleSave() {
    if (!_mayEdit) return;
    _dirty = true;
    _setSaveState(RadSaveState.saving);
    _saveTimer?.cancel();
    _saveTimer = Timer(const Duration(milliseconds: 700), _flush);
  }

  Future<void> _flush() async {
    _saveTimer?.cancel();
    if (!_dirty && _lookEdits.isEmpty) return;
    await _saveStudy(_asIs);
  }

  /// [s] with the changes still waiting to be saved, so they stay on screen.
  /// Each may run more than once, so each must be safe to repeat.
  RadStudy _withUnsaved(RadStudy s) =>
      _unsaved.fold(s, (study, c) => c.apply(study));

  /// Saves the study with [change] applied, the working annotations and
  /// the changed looks. Saves run one at a time.
  Future<void> _saveStudy(
    RadStudy Function(RadStudy s) change, {
    String? audit,
    String detail = '',
  }) {
    // The server would refuse it.
    if (!_mayEdit) return Future.value();
    final run = _saving.then(
      (_) => _save(change, audit: audit, detail: detail),
    );
    _saving = run.catchError((Object _) {});
    return run;
  }

  /// Merges onto the study as it is in the database now, so whatever
  /// another device synced in meanwhile (annotations, tracing, AI reads)
  /// is kept, then writes it; the write syncs to the cloud from there.
  Future<void> _save(
    RadStudy Function(RadStudy s) change, {
    String? audit,
    String detail = '',
  }) async {
    final mine = _study;
    if (mine == null) return;
    _saveTimer?.cancel();
    _dirty = false;
    final looks = {..._lookEdits};
    _lookEdits.clear();
    // What an earlier save could not write goes first.
    final changes = <_Change>[
      ..._unsaved,
      if (change != _asIs) (apply: change, audit: audit, detail: detail),
    ];
    _unsaved.clear();
    _setSaveState(RadSaveState.saving);
    _writing = true;
    RadStudy? merged;
    try {
      final latest = await _repo.study(mine.id) ?? mine;
      final local = _copyAnnos();
      final cal = {..._cal};
      final annos = radMergeAnnotations(
        base: _savedAnnos,
        local: local,
        remote: latest.annotations,
      );
      final mergedCal = radMergeCalibration(
        base: _savedCal,
        local: cal,
        remote: latest.calibration,
      );
      final changed = changes.fold(latest, (study, c) => c.apply(study));
      final next = merged = changed.copyWith(
        annotations: annos,
        calibration: mergedCal,
        extras: radExtrasWithLooks(changed.extras, looks),
      );
      await _ctl.saveStudy(next);
      for (final c in changes) {
        if (c.audit == null) continue;
        await _ctl.log(
          c.audit!,
          targetKind: 'study',
          targetId: next.id,
          detail: c.detail,
        );
      }
      _study = next;
      _studies[next.id] = next;
      _savedAnnos = _copyOf(annos);
      _savedCal = {...mergedCal};
      // Another device's annotations came in with the merge: show them,
      // keeping anything drawn here while this save ran.
      final cameIn =
          !radSameAnnotations(annos, local) || !mapEquals(mergedCal, cal);
      if (cameIn && mounted) {
        _set(() {
          _annos = radMergeAnnotations(
            base: local,
            local: _copyAnnos(),
            remote: annos,
          );
          _cal = radMergeCalibration(
            base: cal,
            local: {..._cal},
            remote: mergedCal,
          );
          _undo.clear();
          _redo.clear();
        });
      }
      if (!_dirty && _lookEdits.isEmpty) unawaited(_checkSynced());
    } catch (_) {
      for (final e in looks.entries) {
        _lookEdits.putIfAbsent(e.key, () => e.value);
      }
      _unsaved.insertAll(0, changes);
      // Shown as done: asked for again (a second Accept) it would be written
      // to the chart twice.
      _study = merged ?? _withUnsaved(mine);
      _studies[mine.id] = _study!;
      _dirty = true;
      _setSaveState(RadSaveState.failed);
      if (mounted) {
        radToast(
          context,
          "Couldn't save the changes. They'll be saved again shortly.",
        );
        _saveTimer?.cancel();
        _saveTimer = Timer(const Duration(seconds: 3), _flush);
      }
    } finally {
      _writing = false;
    }
  }

  void _setSaveState(RadSaveState state) {
    if (mounted) _saveState.value = state;
  }

  /// Saved on this device until the sync has sent it; checked again every
  /// few seconds until it has.
  Future<void> _checkSynced() async {
    _syncTimer?.cancel();
    final id = _study?.id ?? widget.studyId;
    final synced = await _repo.isSynced(id);
    if (!mounted || _dirty || _lookEdits.isNotEmpty) return;
    if (synced == null) return;
    _setSaveState(synced ? RadSaveState.synced : RadSaveState.savedHere);
    if (!synced) {
      _syncTimer = Timer(const Duration(seconds: 3), _checkSynced);
    }
  }

  /// Takes a finding marked by hand off the image again, and off the chart if
  /// it went there since.
  void _unmark(({String imageId, RadAiFinding finding}) mark) {
    final now = _study == null
        ? null
        : radToothMarks(
            _study!,
          ).where((m) => m.id == mark.finding.id).firstOrNull;
    // Removed in the panel already: undo the step before it.
    if (now == null) return _undoStep();
    _redo.add(_Snapshot.mark((imageId: mark.imageId, finding: now.finding)));
    if (now.finding.chartId.isNotEmpty) {
      unawaited(
        ref
            .read(dentalRepositoryProvider)
            .deleteToothChartEntry(now.finding.chartId),
      );
    }
    unawaited(
      changeStudy(
        (s) => radChangeFinding(s, mark.finding.id, (_) => null),
        audit: 'Removed a finding',
      ),
    );
  }

  void _undoStep() {
    // Mid-drawing, the half-drawn shape goes first.
    if (_pane.draft != null) {
      _pane.draft = null;
      _pane.draftHover = null;
      return _pane.touch();
    }
    if (_undo.isEmpty) return;
    final s = _undo.removeLast();
    if (s.mark case final mark?) return _unmark(mark);
    _redo.add(_Snapshot(_copyAnnos(), {..._cal}));
    _set(() {
      _annos = s.annos;
      _cal = s.cal;
      _selectedId = null;
    });
    _scheduleSave();
  }

  void _redoStep() {
    if (_redo.isEmpty) return;
    final s = _redo.removeLast();
    if (s.mark case final mark?) {
      _undo.add(s);
      // Its chart entry went with the undo.
      unawaited(
        changeStudy(
          (st) => radWithHandMark(
            st,
            mark.imageId,
            mark.finding.copyWith(chartId: ''),
          ),
          audit: 'Marked a finding',
        ),
      );
      return;
    }
    _undo.add(_Snapshot(_copyAnnos(), {..._cal}));
    _set(() {
      _annos = s.annos;
      _cal = s.cal;
      _selectedId = null;
    });
    _scheduleSave();
  }

  String? _imageOf(String annotationId) {
    for (final e in _annos.entries) {
      if (e.value.any((a) => a.id == annotationId)) return e.key;
    }
    return null;
  }

  void _update(String id, RadAnnotation Function(RadAnnotation a) change) {
    final image = _imageOf(id);
    if (image == null) return;
    _mutate(() {
      _annos[image] = [
        for (final a in _annos[image]!) a.id == id ? change(a) : a,
      ];
    });
  }

  List<RadAnnotation> _annotationsFor(RadPane p) {
    if (p.studyId == _study?.id) return _annos[p.imageId] ?? const [];
    return _studies[p.studyId]?.annotations[p.imageId] ?? const [];
  }

  /// The findings to draw on [p]'s image.
  List<RadToothMark> _marksFor(RadPane p) {
    final s = _studies[p.studyId] ?? (_study?.id == p.studyId ? _study : null);
    if (s == null || p.imageId.isEmpty) return const [];
    final draft = _draftMark;
    // The area picked in the Teeth panel; it goes by the whole study.
    final shown = radInArea(
      radToothMarks(s).where(radShowsMark).toList(),
      ref.watch(radAreaProvider),
    );
    return [
      for (final m in shown)
        if (m.imageId == p.imageId) m,
      if (draft != null &&
          draft.imageId == p.imageId &&
          p.studyId == _study?.id)
        draft,
    ];
  }

  double? _mmPerPxFor(RadPane p) {
    final s = _studies[p.studyId];
    if (s == null) return null;
    if (p.studyId == _study?.id) {
      return _cal[p.imageId] ??
          s.images.where((i) => i.id == p.imageId).firstOrNull?.pixelSpacingMm;
    }
    return RadMeasure.mmPerPx(s, p.imageId);
  }
}
