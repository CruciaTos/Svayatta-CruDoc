part of 'scan_review_page.dart';

extension _ScanReviewActions on _ScanReviewPageState {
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

  Future<List<Visit>?> _loadSessions(Patient patient) =>
      _sessions[patient.id] ??= _sessionsOf(patient).then((found) {
        // A failed read is not kept: the next ask tries again.
        if (found == null) _sessions.remove(patient.id);
        return found;
      });

  void _give(_Shot shot, Patient patient) {
    if (shot.patient?.id == patient.id) return;
    _loadSessions(patient);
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
    _set(() => _give(shot, patient));
  }

  /// This photo's patient for every photo.
  void _useForAll(_Shot from) {
    final patient = from.patient;
    if (patient == null || _busy) return;
    MobileHaptics.commit();
    _set(() {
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
      _set(() => _give(shot, patient));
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
              onTap: () => give(named),
            ),
            MobileSheetAction(
              label: 'Keep ${chosen.fullName.trim()}',
              icon: CruIcons.check,
              onTap: () {
                if (mounted) _set(() => shot.kept = named.id);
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
    final choices = await _loadSessions(patient);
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
            onTap: () => _set(() => shot.visit = v),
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
    _set(() => shot.writing = true);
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
    if (!shot.writing) _set(() => shot.writing = true);
    _focusNote(shot);
  }

  void _noteChanged(_Shot shot) {
    if (shot.note.text == shot.lastText) return;
    shot.lastText = shot.note.text;
    // Typed over: a new Sarvam note stops covering it.
    _suggest.seen(shot);
    if (mounted) _set(() {});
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
    _set(() => shot.writing = false);
  }

  /// The room a note has to be written in.
  double _writingHeight(BuildContext context) =>
      MediaQuery.textScalerOf(context).scale(19) * 4 + 60;

  /// How tall the note under a photo wants to be: room to write in while
  /// writing, more for a long note or suggestion (the photo's page caps it),
  /// and when done just what it says, up to three lines.
  double _noteHeight(BuildContext context, _Shot shot, _NoteAssist assist) {
    final scaler = MediaQuery.textScalerOf(context);
    final width =
        MediaQuery.sizeOf(context).width * _ScanReviewPageState._pagerFraction;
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
    _set(() {
      shot
        ..page = pages.first
        ..turns = 0
        ..mirrored = false
        ..kept = null;
    });
    _suggest.changed(shot);
  }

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
      _set(() {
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
    _set(() => shot.turns += shot.mirrored ? 1 : -1);
    _suggest.changed(shot);
  }

  void _mirror(_Shot shot) {
    if (_busy) return;
    MobileHaptics.select();
    _set(() => shot.mirrored = !shot.mirrored);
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
    _set(() {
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
    _set(() => _shots.add(shot));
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
      if (_pulled >= _ScanReviewPageState._addPull) {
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
    _set(() => _busy = true);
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
      _set(() {
        _busy = false;
        _index = 0;
      });
      if (_pager.hasClients) _pager.jumpToPage(0);
      if (_shots.isNotEmpty) _suggest.focus(_shots.first);
      mobileSay(context, "Couldn't save the photos. Try again.");
    }
  }
}
