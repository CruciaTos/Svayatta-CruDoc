part of 'viewer_screen.dart';

enum _ExportKind { toFiles, pngMarks, png, jpgMarks, jpg, area, dicom }

/// The phone bar's groups: each opens its own row of tools.
enum _PhoneGroup { adjust, measure, draw, tooth, rotate, more }

/// The desktop toolbar's groups: the active group's tools show on the row
/// below the group tabs, each with its name.
enum _DeskGroup {
  move('Move'),
  adjust('Adjust'),
  measure('Measure'),
  draw('Draw'),
  tooth('Tooth'),
  view('View');

  const _DeskGroup(this.label);
  final String label;

  /// Its drag tools; the first is picked when the group opens the first
  /// time. View holds actions only.
  List<RadTool> get tools => switch (this) {
    move => const [RadTool.select, RadTool.pan, RadTool.zoom],
    adjust => const [RadTool.window],
    measure => const [
      RadTool.length,
      RadTool.angle,
      RadTool.polygon,
      RadTool.calibrate,
    ],
    draw => const [
      RadTool.arrow,
      RadTool.freehand,
      RadTool.text,
      RadTool.rect,
      RadTool.ellipse,
      RadTool.polyline,
    ],
    tooth => const [RadTool.finding, RadTool.boneLevel, RadTool.tooth],
    view => const [],
  };

  static _DeskGroup of(RadTool t) =>
      values.firstWhere((g) => g.tools.contains(t), orElse: () => move);
}

extension _RadViewerBars on _RadViewerScreenState {
  String _tip(String label, RadViewerAction a) {
    final k = _prefs.keyFor(a);
    return k.isEmpty ? label : '$label ($k)';
  }

  /// The desktop toolbar: the group tabs on top (Move · Adjust · Measure ·
  /// Draw · Tooth · View) with global utilities, and the active group's
  /// tools on the row directly below.
  Widget _toolbar(RadStudy s, List<RadStudy> others) {
    final c = context.cru;
    final p = _pane;
    final has = p.hasImage;
    final own = p.studyId == s.id;
    final writes = own && _mayEdit;
    final image = _imageRef(p);

    Widget tool(RadTool t) => RadBarButton(
      icon: t.icon,
      label: t.short,
      tooltip: _tip(t.label, RadViewerAction.values.byName(t.name)),
      selected: _tool == t,
      style: RadBarButtonStyle.tool,
      onPressed: t == RadTool.calibrate
          ? (has && writes ? startCalibration : null)
          : !_mayEdit && (t == RadTool.finding || t == RadTool.boneLevel)
          ? null
          : () => _toggleTool(t),
    );
    Widget act(
      CruIconData icon,
      String label,
      String tip,
      RadViewerAction a, {
      bool enabled = true,
    }) => RadBarButton(
      icon: icon,
      label: label,
      tooltip: _tip(tip, a),
      onPressed: enabled ? () => _run(a) : null,
    );
    Widget toggle(
      CruIconData icon,
      String label,
      String tip,
      bool on,
      VoidCallback? onPressed,
    ) => RadBarButton(
      icon: icon,
      label: label,
      tooltip: tip,
      selected: on,
      style: RadBarButtonStyle.toggle,
      onPressed: onPressed,
    );
    Widget push(CruIconData icon, String label, String tip, Widget? page) =>
        RadBarButton(
          icon: icon,
          label: label,
          tooltip: tip,
          onPressed: page == null ? null : () => _push(page),
        );
    final magnifier = toggle(
      RadViewerIcons.loupe,
      'Magnifier',
      _tip('Magnifier', RadViewerAction.magnifier),
      _loupe,
      () => _set(() => _loupe = !_loupe),
    );

    final List<Widget> groupTools = switch (_deskGroup) {
      _DeskGroup.move => [
        for (final t in _DeskGroup.move.tools) tool(t),
        const RadBarDivider(),
        act(
          RadViewerIcons.fit,
          'Fit',
          'Fit to pane',
          RadViewerAction.fit,
          enabled: has,
        ),
        magnifier,
        act(
          RadViewerIcons.reset,
          'Reset view',
          'Reset view',
          RadViewerAction.reset,
          enabled: has,
        ),
      ],
      _DeskGroup.adjust => [
        tool(RadTool.window),
        toggle(
          RadViewerIcons.invert,
          'Invert',
          _tip('Invert', RadViewerAction.invert),
          p.userInvert,
          has ? toggleInvert : null,
        ),
        RadMenuButton<RadWindowPreset?>(
          icon: RadViewerIcons.window,
          label: 'Presets',
          tooltip: 'Brightness and contrast presets',
          enabled: has,
          items: () => [
            radMenuItem<RadWindowPreset?>(context, null, 'Default'),
            for (final pr in [...radBuiltInPresets, ..._prefs.presets])
              radMenuItem<RadWindowPreset?>(context, pr, pr.name),
          ],
          onSelected: applyPreset,
        ),
        magnifier,
        RadBarButton(
          icon: RadViewerIcons.reset,
          label: 'Reset',
          tooltip: 'Undo every adjustment on this image',
          onPressed: has ? () => unawaited(resetAdjustments()) : null,
        ),
        const RadBarDivider(),
        RadBarButton(
          icon: RadViewerIcons.panel,
          label: 'Sharpen & more',
          tooltip: 'Sharpening, contrast boost and your own presets',
          onPressed: () => _showPanelTab(RadPanelTab.adjust),
        ),
      ],
      _DeskGroup.measure => [
        for (final t in _DeskGroup.measure.tools) tool(t),
        const RadBarDivider(),
        RadBarButton(
          icon: RadViewerIcons.panel,
          label: 'All measurements',
          tooltip: 'The list of measurements on this image',
          onPressed: () => _showPanelTab(RadPanelTab.measure),
        ),
      ],
      _DeskGroup.draw => [for (final t in _DeskGroup.draw.tools) tool(t)],
      _DeskGroup.tooth => [
        for (final t in _DeskGroup.tooth.tools) tool(t),
        const RadBarDivider(),
        RadBarButton(
          icon: RadViewerIcons.panel,
          label: 'All findings',
          tooltip: 'What was found on each tooth',
          onPressed: () => _showPanelTab(RadPanelTab.teeth),
        ),
      ],
      _DeskGroup.view => [
        act(
          RadViewerIcons.rotate,
          'Rotate',
          'Rotate 90°',
          RadViewerAction.rotate,
          enabled: has,
        ),
        act(
          RadViewerIcons.flipH,
          'Mirror',
          'Flip left–right',
          RadViewerAction.flipH,
          enabled: has,
        ),
        act(
          RadViewerIcons.flipV,
          'Flip',
          'Flip up–down',
          RadViewerAction.flipV,
          enabled: has,
        ),
        const RadBarDivider(),
        RadMenuButton<RadLayout>(
          icon: _layout.icon,
          label: 'Layout',
          tooltip: 'How many images side by side',
          items: () => [
            for (final l in RadLayout.values)
              radMenuItem(
                context,
                l,
                l.label,
                icon: l.icon,
                checked: l == _layout,
              ),
          ],
          onSelected: _setLayout,
        ),
        if (others.isNotEmpty)
          RadMenuButton<String>(
            icon: RadViewerIcons.compare,
            label: 'Compare',
            tooltip: 'Compare with another study of this patient',
            selected: _compare != null,
            items: () => [
              for (final o in others)
                radMenuItem(
                  context,
                  o.id,
                  '${o.modality.short} · ${RadFormat.date(o.studyDate)}',
                  hint: RadFormat.images(o.images.length),
                  checked: o.id == _compare?.id,
                ),
              if (_compare != null) radMenuItem(context, '', 'Stop comparing'),
            ],
            onSelected: (id) => _setCompare(
              id.isEmpty ? null : others.where((o) => o.id == id).firstOrNull,
            ),
          ),
        if (_panes.length > 1)
          toggle(
            RadViewerIcons.link,
            'Link',
            _link ? 'Zoom and pan are linked' : 'Link zoom and pan',
            _link,
            _toggleLink,
          ),
        push(
          RadViewerIcons.subtract,
          'Subtract',
          'Compare two images and show what changed',
          has && own
              ? RadSubtractionScreen(studyId: s.id, imageIdA: p.imageId)
              : null,
        ),
        if (_isCeph(s))
          push(
            RadViewerIcons.ceph,
            'Ceph tracing',
            'Trace landmarks and angles',
            has && own
                ? RadCephScreen(studyId: s.id, imageId: p.imageId)
                : null,
          ),
      ],
    };

    return Container(
      height: radToolbarHeight,
      decoration: BoxDecoration(
        color: c.surface,
        border: Border(bottom: BorderSide(color: c.separator)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            height: 44,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: CruSpace.s12),
              child: Row(
                children: [
                  CruSegmentedControl<_DeskGroup>(
                    semanticLabel: 'Tool groups',
                    segments: [
                      for (final g in _DeskGroup.values) CruSegment(g, g.label),
                    ],
                    selected: _deskGroup,
                    onChanged: _openGroup,
                  ),
                  const RadBarDivider(),
                  RadBarButton(
                    icon: RadViewerIcons.undo,
                    tooltip: 'Undo (Ctrl Z)',
                    onPressed: _undo.isEmpty ? null : _undoStep,
                  ),
                  RadBarButton(
                    icon: RadViewerIcons.redo,
                    tooltip: 'Redo (Ctrl Y)',
                    onPressed: _redo.isEmpty ? null : _redoStep,
                  ),
                  const RadBarDivider(),
                  RadBarButton(
                    icon: RadViewerIcons.keyImage,
                    tooltip: _tip('Mark key image', RadViewerAction.keyImage),
                    onPressed: has && writes && !_busy
                        ? () => _run(RadViewerAction.keyImage)
                        : null,
                  ),
                  RadMenuButton<_ExportKind>(
                    icon: RadViewerIcons.export,
                    tooltip: 'Export',
                    enabled: has && !_busy,
                    items: () => [
                      radMenuItem(
                        context,
                        _ExportKind.toFiles,
                        "Save to patient's files (with marks)",
                        icon: RadViewerIcons.file,
                      ),
                      radMenuItem(
                        context,
                        _ExportKind.pngMarks,
                        'PNG with marks',
                        icon: RadViewerIcons.export,
                      ),
                      radMenuItem(
                        context,
                        _ExportKind.png,
                        'PNG without marks',
                        icon: RadViewerIcons.export,
                      ),
                      radMenuItem(
                        context,
                        _ExportKind.jpgMarks,
                        'JPG with marks',
                        icon: RadViewerIcons.export,
                      ),
                      radMenuItem(
                        context,
                        _ExportKind.jpg,
                        'JPG without marks',
                        icon: RadViewerIcons.export,
                      ),
                      if (_selectedBox(_pane) != null)
                        radMenuItem(
                          context,
                          _ExportKind.area,
                          'PNG of the selected area',
                          icon: RadViewerIcons.export,
                        ),
                      if (image?.kind == RadFileKind.dicom)
                        radMenuItem(
                          context,
                          _ExportKind.dicom,
                          'Anonymised DICOM',
                          icon: RadViewerIcons.file,
                        ),
                    ],
                    onSelected: _export,
                  ),
                  const RadBarDivider(),
                  RadBarButton(
                    icon: RadViewerIcons.thumbnails,
                    tooltip: _tip('Thumbnails', RadViewerAction.thumbnails),
                    selected: _prefs.thumbs,
                    style: RadBarButtonStyle.toggle,
                    onPressed: _toggleThumbs,
                  ),
                  RadBarButton(
                    icon: RadViewerIcons.panel,
                    tooltip: _tip('Side panel', RadViewerAction.panel),
                    selected: _prefs.panelOpen,
                    style: RadBarButtonStyle.toggle,
                    onPressed: _togglePanel,
                  ),
                  RadBarButton(
                    icon: RadViewerIcons.readingMode,
                    tooltip: _tip('Reading mode', RadViewerAction.readingMode),
                    onPressed: () => _set(() => _reading = true),
                  ),
                ],
              ),
            ),
          ),
          Divider(height: 1, thickness: 1, color: c.separator),
          Expanded(
            child: Align(
              alignment: Alignment.centerLeft,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: CruSpace.s12),
                child: AnimatedSwitcher(
                  duration: CruMotion.of(context, CruMotion.fast),
                  switchInCurve: CruMotion.curve,
                  switchOutCurve: CruMotion.curve,
                  layoutBuilder: (current, previous) => Stack(
                    alignment: Alignment.centerLeft,
                    children: [...previous, ?current],
                  ),
                  child: SingleChildScrollView(
                    key: ValueKey(_deskGroup),
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.start,
                      children: [
                        for (var i = 0; i < groupTools.length; i++) ...[
                          if (i > 0 &&
                              groupTools[i] is! RadBarDivider &&
                              groupTools[i - 1] is! RadBarDivider)
                            const SizedBox(width: CruSpace.s4),
                          groupTools[i],
                        ],
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  // ───────────────────────────── Phone bar ─────────────────────────────

  bool _isCeph(RadStudy s) {
    final image = _imageRef(_pane);
    return s.modality == RadModality.ceph ||
        (image?.seriesDescription.toLowerCase().contains('ceph') ?? false);
  }

  /// The tools as a photo editor lays them out: labelled buttons along the
  /// bottom, groups opening their own row, and a line on how to use the
  /// current tool.
  Widget _phoneBar(RadStudy s, List<RadStudy> others) {
    final p = _pane;
    final has = p.hasImage;
    final own = p.studyId == s.id;
    final group = _phoneGroup;

    void open(_PhoneGroup g) => _set(() => _phoneGroup = group == g ? null : g);
    RadPhoneBarItem tool(RadTool t, {bool enabled = true}) => RadPhoneBarItem(
      icon: t.icon,
      label: t.short,
      selected: _tool == t,
      onTap: !enabled
          ? null
          : t == RadTool.calibrate && _tool != RadTool.calibrate
          ? startCalibration
          : () => _toggleTool(t),
    );
    RadPhoneBarItem act(
      CruIconData icon,
      String label,
      VoidCallback action, {
      bool enabled = true,
      bool selected = false,
    }) => RadPhoneBarItem(
      icon: icon,
      label: label,
      selected: selected,
      onTap: enabled ? action : null,
    );

    const measuring = {
      RadTool.length,
      RadTool.angle,
      RadTool.polygon,
      RadTool.calibrate,
    };
    const drawing = {
      RadTool.arrow,
      RadTool.freehand,
      RadTool.text,
      RadTool.rect,
      RadTool.ellipse,
      RadTool.polyline,
    };

    final items = [
      RadPhoneBarItem(
        icon: RadTool.select.icon,
        label: 'Move',
        selected:
            group == null &&
            {RadTool.select, RadTool.pan, RadTool.zoom}.contains(_tool),
        onTap: () {
          _setTool(RadTool.select);
          _set(() {
            _phoneGroup = null;
            _phonePanel = false;
          });
        },
      ),
      RadPhoneBarItem(
        icon: RadTool.window.icon,
        label: 'Adjust',
        selected:
            group == _PhoneGroup.adjust ||
            (group == null && _tool == RadTool.window),
        onTap: () => open(_PhoneGroup.adjust),
      ),
      RadPhoneBarItem(
        icon: RadTool.length.icon,
        label: 'Measure',
        selected:
            group == _PhoneGroup.measure ||
            (group == null && measuring.contains(_tool)),
        onTap: () => open(_PhoneGroup.measure),
      ),
      RadPhoneBarItem(
        icon: RadTool.freehand.icon,
        label: 'Draw',
        selected:
            group == _PhoneGroup.draw ||
            (group == null && drawing.contains(_tool)),
        onTap: () => open(_PhoneGroup.draw),
      ),
      RadPhoneBarItem(
        icon: RadTool.tooth.icon,
        label: 'Tooth',
        selected:
            group == _PhoneGroup.tooth ||
            (group == null && _DeskGroup.tooth.tools.contains(_tool)),
        onTap: () => open(_PhoneGroup.tooth),
      ),
      RadPhoneBarItem(
        icon: RadViewerIcons.rotate,
        label: 'Rotate',
        selected: group == _PhoneGroup.rotate,
        onTap: () => open(_PhoneGroup.rotate),
      ),
      act(
        RadViewerIcons.fit,
        'Fit',
        () => _run(RadViewerAction.fit),
        enabled: has,
      ),
      act(RadViewerIcons.panel, 'Details', _togglePanel, selected: _phonePanel),
      // No thumbnail strip on a phone: pick the image from a list instead.
      if (_slots(s).length > 1)
        act(RadViewerIcons.thumbnails, 'Images', () => _imagesSheet(s)),
      act(
        RadViewerIcons.export,
        'Export',
        () => _exportSheet(),
        enabled: has && !_busy,
      ),
      RadPhoneBarItem(
        icon: CruIcons.more,
        label: 'More',
        selected: group == _PhoneGroup.more,
        onTap: () => open(_PhoneGroup.more),
      ),
    ];

    final List<RadPhoneBarItem>? sub = switch (group) {
      null => null,
      _PhoneGroup.adjust => [
        tool(RadTool.window, enabled: has),
        act(
          RadViewerIcons.invert,
          'Invert',
          toggleInvert,
          enabled: has,
          selected: p.userInvert,
        ),
        act(
          RadViewerIcons.loupe,
          'Magnifier',
          () => _set(() => _loupe = !_loupe),
          selected: _loupe,
        ),
        act(
          RadViewerIcons.cursorOffset,
          'Offset',
          _toggleCursorOffset,
          selected: _prefs.cursorOffset,
        ),
        act(
          RadViewerIcons.reset,
          'Reset',
          () => _run(RadViewerAction.reset),
          enabled: has,
        ),
      ],
      _PhoneGroup.measure => [
        tool(RadTool.length),
        tool(RadTool.angle),
        tool(RadTool.polygon),
        tool(RadTool.calibrate, enabled: has && own && _mayEdit),
      ],
      _PhoneGroup.draw => [
        tool(RadTool.arrow),
        tool(RadTool.freehand),
        tool(RadTool.text),
        tool(RadTool.rect),
        tool(RadTool.ellipse),
        tool(RadTool.polyline),
      ],
      _PhoneGroup.tooth => [
        tool(RadTool.finding, enabled: has && own && _mayEdit),
        tool(RadTool.boneLevel, enabled: has && own && _mayEdit),
        tool(RadTool.tooth),
        act(RadViewerIcons.panel, 'Findings', () {
          _setTab(RadPanelTab.teeth);
          if (!_phonePanel) _togglePanel();
        }),
      ],
      _PhoneGroup.rotate => [
        act(
          RadViewerIcons.rotate,
          'Rotate 90°',
          () => _run(RadViewerAction.rotate),
          enabled: has,
        ),
        act(
          RadViewerIcons.flipH,
          'Mirror',
          () => _run(RadViewerAction.flipH),
          enabled: has,
        ),
        act(
          RadViewerIcons.flipV,
          'Flip',
          () => _run(RadViewerAction.flipV),
          enabled: has,
        ),
      ],
      _PhoneGroup.more => [
        act(
          RadViewerIcons.keyImage,
          'Key image',
          () => _run(RadViewerAction.keyImage),
          enabled: has && own && _mayEdit && !_busy,
        ),
        if (others.isNotEmpty)
          act(
            RadViewerIcons.compare,
            'Compare',
            // Tapped again while comparing: stop comparing.
            _compare != null
                ? () => _setCompare(null)
                : () => _compareSheet(others),
            selected: _compare != null,
          ),
        if (_panes.length > 1)
          act(RadViewerIcons.link, 'Link', _toggleLink, selected: _link),
        act(
          RadViewerIcons.subtract,
          'Subtract',
          () => _push(RadSubtractionScreen(studyId: s.id, imageIdA: p.imageId)),
          enabled: has && own,
        ),
        if (_isCeph(s))
          act(
            RadViewerIcons.ceph,
            'Ceph',
            () => _push(RadCephScreen(studyId: s.id, imageId: p.imageId)),
            enabled: has && own,
          ),
        act(
          RadViewerIcons.cursorOffset,
          'Cursor offset',
          _toggleCursorOffset,
          selected: _prefs.cursorOffset,
        ),
        act(
          RadViewerIcons.readingMode,
          'Full screen',
          () => _set(() => _reading = true),
        ),
      ],
    };

    return RadPhoneToolBar(
      hint: () {
        if (!_aims) return _tool.hint;
        final pen = _pane.pen;
        if (pen != null && pen.carrying) return RadToolText.carryingHint;
        if (pen != null && pen.onPoint) return RadToolText.onPointHint;
        return _tool.offsetHint;
      },
      hintChanges: _pane,
      items: items,
      subItems: sub,
    );
  }

  /// The study's images as a list, for the phone; opens the one picked.
  Future<void> _imagesSheet(RadStudy s) async {
    final slots = _slots(s);
    final byId = {for (final i in s.images) i.id: i};
    final id = await _sheet<String>('Images', [
      for (var n = 0; n < slots.length; n++)
        (
          slots[n],
          [
            'Image ${n + 1}',
            if (byId[slots[n]]?.seriesDescription.trim().isNotEmpty ?? false)
              byId[slots[n]]!.seriesDescription.trim(),
            if (_paneShows(_pane, slots[n])) 'showing',
          ].join(' · '),
        ),
    ]);
    if (id == null || !mounted) return;
    _set(() {
      unawaited(_show(_pane, s.id, id));
    });
  }

  /// A bottom sheet of choices; returns the picked value.
  Future<T?> _sheet<T>(String title, List<(T, String)> choices) {
    return showCruSheet<T>(
      context: context,
      useRootNavigator: true,
      showDragHandle: true,
      builder: (sheet) {
        final c = sheet.cru;
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(
              CruSpace.s8,
              0,
              CruSpace.s8,
              CruSpace.s16,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(
                    CruSpace.s16,
                    0,
                    CruSpace.s16,
                    CruSpace.s8,
                  ),
                  child: Text(title, style: CruType.headline.tint(c.label)),
                ),
                for (final (value, label) in choices)
                  ListTile(
                    title: Text(label, style: CruType.text.tint(c.label)),
                    onTap: () => Navigator.pop(sheet, value),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }

  Future<void> _exportSheet() async {
    final image = _imageRef(_pane);
    final kind = await _sheet<_ExportKind>('Export', [
      (_ExportKind.toFiles, "Save to patient's files (with marks)"),
      (_ExportKind.pngMarks, 'PNG with marks'),
      (_ExportKind.png, 'PNG without marks'),
      (_ExportKind.jpgMarks, 'JPG with marks'),
      (_ExportKind.jpg, 'JPG without marks'),
      if (_selectedBox(_pane) != null)
        (_ExportKind.area, 'PNG of the selected area'),
      if (image?.kind == RadFileKind.dicom)
        (_ExportKind.dicom, 'Anonymised DICOM'),
    ]);
    if (kind != null && mounted) await _export(kind);
  }

  Future<void> _compareSheet(List<RadStudy> others) async {
    final id = await _sheet<String>('Compare with', [
      for (final o in others)
        (o.id, '${o.modality.short} · ${RadFormat.date(o.studyDate)}'),
      if (_compare != null) ('', 'Stop comparing'),
    ]);
    if (id == null || !mounted) return;
    _setCompare(
      id.isEmpty ? null : others.where((o) => o.id == id).firstOrNull,
    );
  }
}

/// A round dark icon button on top of the image (layers, slice lock);
/// ringed while [active].
class _SliceChip extends StatelessWidget {
  const _SliceChip({
    required this.icon,
    required this.label,
    required this.onTap,
    this.active = false,
  });

  final CruIconData icon;
  final String label;
  final bool active;

  /// Null when it can't be used right now (dimmed).
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return CruPressable(
      onTap: onTap,
      semanticLabel: label,
      builder: (context, _) => AnimatedContainer(
        duration: CruMotion.of(context, CruMotion.fast),
        curve: CruMotion.curve,
        width: CruSize.control,
        height: CruSize.control,
        decoration: ShapeDecoration(
          color: RadInk.overlayFill,
          shape: CircleBorder(
            side: BorderSide(
              color: active ? RadInk.overlay : RadInk.overlayBorder,
            ),
          ),
        ),
        child: Center(
          child: CruIcon(
            icon,
            size: 18,
            strokeWidth: 2,
            color: RadInk.overlay.withValues(alpha: onTap == null ? 0.35 : 1),
          ),
        ),
      ),
    );
  }
}

/// A small dark pill on top of the image panes.
class _OverlayPill extends StatelessWidget {
  const _OverlayPill({required this.label, this.icon, this.onTap});

  final String label;
  final CruIconData? icon;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final pill = Container(
      height: CruSize.capsule,
      padding: const EdgeInsets.symmetric(horizontal: CruSpace.s12),
      decoration: const ShapeDecoration(
        color: RadInk.overlayFill,
        shape: StadiumBorder(),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            CruIcon(icon!, size: 13, strokeWidth: 2.2, color: RadInk.overlay),
            const SizedBox(width: CruSpace.s6),
          ],
          Text(label, style: CruType.caption.w500.tint(RadInk.overlay)),
        ],
      ),
    );
    final tap = onTap;
    if (tap == null) return pill;
    return CruPressable(
      onTap: tap,
      semanticLabel: label,
      builder: (context, _) => pill,
    );
  }
}

/// How to use the current tool, at the foot of the image; with an action
/// when a step is missing (Calibrate). Fades between tools.
class _ToolHint extends StatelessWidget {
  const _ToolHint({required this.hint});

  final ({String text, String? action, VoidCallback? onAction})? hint;

  @override
  Widget build(BuildContext context) {
    final h = hint;
    return AnimatedSwitcher(
      duration: CruMotion.of(context, CruMotion.fast),
      switchInCurve: CruMotion.curve,
      switchOutCurve: CruMotion.curve,
      child: h == null
          ? const SizedBox.shrink()
          : Container(
              key: ValueKey(h.text),
              height: CruSize.capsule,
              padding: EdgeInsets.only(
                left: CruSpace.s12,
                right: h.action == null ? CruSpace.s12 : CruSpace.s4,
              ),
              decoration: const ShapeDecoration(
                color: RadInk.overlayFill,
                shape: StadiumBorder(),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Flexible(
                    child: Text(
                      h.text,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: CruType.caption.w500.tint(RadInk.overlay),
                    ),
                  ),
                  if (h.action != null) ...[
                    const SizedBox(width: CruSpace.s8),
                    CruPressable(
                      onTap: h.onAction,
                      semanticLabel: h.action,
                      builder: (context, hovered) => Container(
                        height: CruSize.capsule - CruSpace.s8,
                        padding: const EdgeInsets.symmetric(
                          horizontal: CruSpace.s10,
                        ),
                        alignment: Alignment.center,
                        decoration: ShapeDecoration(
                          color: context.cru.accent,
                          shape: const StadiumBorder(),
                        ),
                        child: Text(
                          h.action!,
                          style: CruType.caption.w600.tint(
                            context.cru.onAccent,
                          ),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
    );
  }
}

/// The other hand's button while the cursor offset is on: pressing it is
/// pressing the image at the ring, for as long as it is held.
class _RegisterButton extends StatelessWidget {
  const _RegisterButton({required this.pane, required this.enabled});

  final RadPane pane;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    return Semantics(
      button: true,
      enabled: enabled,
      label: 'Register',
      excludeSemantics: true,
      onTap: enabled
          ? () => pane.pen
              ?..down(-1, Duration.zero)
              ..up(-1)
          : null,
      child: VoiceHoldOff(
        child: Listener(
          behavior: HitTestBehavior.opaque,
          onPointerDown: enabled
              ? (e) => pane.pen?.down(e.pointer, e.timeStamp)
              : null,
          onPointerUp: (e) => pane.pen?.up(e.pointer),
          onPointerCancel: (e) => pane.pen?.cancel(e.pointer),
          child: ListenableBuilder(
            listenable: pane,
            builder: (context, _) {
              final held = pane.pen?.held ?? false;
              return AnimatedContainer(
                duration: CruMotion.of(context, CruMotion.fast),
                curve: CruMotion.curve,
                // Tall, to be found by a thumb without looking.
                height: CruSpace.s24 * 2,
                padding: const EdgeInsets.symmetric(horizontal: CruSpace.s20),
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: !enabled
                      ? c.inset
                      : held
                      ? c.label
                      : c.accent,
                  borderRadius: BorderRadius.circular(CruRadius.control),
                ),
                child: Text(
                  'Register',
                  style: CruType.callout.w600.tint(
                    !enabled
                        ? c.label3
                        : held
                        ? c.surface
                        : c.onAccent,
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
  }
}
