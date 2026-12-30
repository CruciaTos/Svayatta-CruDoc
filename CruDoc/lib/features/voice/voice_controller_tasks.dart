part of 'voice_controller.dart';

/// The form kind the task dialog goes by ([VoiceDialogHook.voiceKind]).
const _taskKind = 'task';

/// "…and confirm", ", save it", at the end of a task. Not "…to confirm".
final _andSave = RegExp(
  r'(?:\s*[,.]\s*(?:and\s+)?|\s+and\s+)(?:confirm|save)'
  r'(?:\s+(?:it|this|that))?\s*[.!]*$',
  caseSensitive: false,
);

/// The doctor's own tasks: "remind me to order gloves tomorrow", "mark the
/// task call the lab as done". Both wait for the final words.
extension _VoiceControllerTasks on VoiceController {
  /// True when [t] was about a task, and is dealt with.
  bool _tryTask(VoiceTranscript t) {
    if (_open != null || _acted) return false;
    final said = readTask(t.text, DateTime.now());
    if (said == null) return false;
    // In a pop-up the words belong to its form.
    if (_otherForm()?.inPopup ?? false) return false;
    if (!_visibleTabs().any((v) => v.tab == DesktopTab.todos)) return false;
    if (!t.isFinal || t.source == 'fast') {
      understood.value = switch (said) {
        SpokenNewTask() => 'New task…',
        SpokenTaskDone() => 'Task done…',
        SpokenTaskKept() => 'Task…',
      };
      return true;
    }
    _acted = true;
    asking.value = null;
    switch (said) {
      case SpokenNewTask():
        final save = _andSave.hasMatch(t.text);
        final now = DateTime.now();
        final details = save
            ? (readTask(t.text.replaceFirst(_andSave, ''), now)
                      as SpokenNewTask? ??
                  said)
            : said;
        unawaited(_openTask(details.details, thenSave: save));
      case SpokenTaskDone(:final title):
        unawaited(_finishTask(title));
      case SpokenTaskKept():
        understood.value = 'Left as it is · nothing ticked off';
    }
    return true;
  }

  Future<void> _openTask(TaskDetails d, {bool thenSave = false}) async {
    understood.value = d.title.isEmpty ? 'New task' : 'New task · ${d.title}';
    final saved = showTodoDialog(_context(), draft: d);
    if (thenSave && d.title.isNotEmpty) {
      for (var i = 0; i < 60 && VoiceBus.openKind.value != _taskKind; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 25));
      }
      if (VoiceBus.openKind.value == _taskKind) _confirmTask();
    }
    if (await saved) {
      understood.value = 'Task saved';
      // "Undo" now would take back something older.
      _lastAction = null;
    }
  }

  /// Everything said while the task form is open goes into it.
  void _onTaskTranscript(VoiceTranscript t) {
    if (t.source == 'fast' || !t.isFinal) return;
    _utteranceDone = true;
    _settle?.cancel();
    if (t.text.trim().isEmpty) return;
    final now = DateTime.now();
    switch (VoiceCommand.parse(t.text, now).intent) {
      case VoiceIntent.confirm:
        return _confirmTask();
      case VoiceIntent.cancel:
        VoiceBus.emit(const VoiceCancel());
        understood.value = null;
        return;
      default:
    }
    final save = _andSave.hasMatch(t.text);
    var text = save ? t.text.replaceFirst(_andSave, '') : t.text;
    final note = RegExp(
      r'^\s*(?:add\s+(?:a\s+)?)?notes?\b[\s:,]*',
      caseSensitive: false,
    ).firstMatch(text);
    if (note != null) {
      VoiceBus.emit(VoiceFields({'note': text.substring(note.end).trim()}));
      understood.value = 'Task · note added';
      if (save) _confirmTask();
      return;
    }
    final title = RegExp(
      r'^\s*(?:the\s+)?(?:title|task)(?:\s+is)?\b[\s:,]*',
      caseSensitive: false,
    ).firstMatch(text);
    if (title != null) text = text.substring(title.end);
    final again = readTask(text, now);
    final d = again is SpokenNewTask
        ? again.details
        : readTaskDetails(text, now);
    final has = '${VoiceBus.formValues?.call()['title'] ?? ''}'.trim();
    // "Tomorrow at 5" changes when; other words are the title, unless it
    // has one already and they weren't said to be it.
    final named =
        d.title.isNotEmpty &&
        (has.isEmpty || title != null || again is SpokenNewTask);
    if (!named && d.due == null) {
      understood.value = VoiceAiBridge.notUnderstood;
      return;
    }
    VoiceBus.emit(
      VoiceFields({
        if (named) 'title': d.title,
        'due': ?d.due,
        'repeat': ?d.repeat,
      }),
    );
    understood.value = [
      'Task',
      if (named) d.title else has,
      if (d.due != null) _when(d.due!),
    ].join(' · ');
    if (save) _confirmTask();
  }

  void _confirmTask() {
    if (VoiceBus.missing.value.isNotEmpty) {
      understood.value = "Can't save yet · say what needs doing";
      return;
    }
    VoiceBus.emit(const VoiceConfirm());
  }

  Future<void> _finishTask(String said) async {
    final repo = _ref.read(todoRepositoryProvider);
    if (repo == null) return;
    final List<Todo> open;
    // Nothing on screen may be watching the list, and unwatched it never loads.
    final watching = _ref.listenManual(myTodosProvider, (_, _) {});
    try {
      open = [
        for (final t
            in await _ref
                .read(myTodosProvider.future)
                .timeout(const Duration(seconds: 5)))
          if (!t.done && t.assignedTo == repo.uid) t,
      ];
    } catch (e) {
      debugPrint('[Voice] Tasks not loaded: $e');
      understood.value = "Couldn't load your tasks. Try again";
      return;
    } finally {
      watching.close();
    }
    if (open.isEmpty) {
      understood.value = 'No open tasks';
      return;
    }
    final hits = matchTasks(said, open);
    if (hits.isEmpty) {
      understood.value = 'No open task called "$said"';
    } else if (hits.length == 1 && saidInFull(said, hits.single)) {
      await _tickTask(repo, hits.single);
    } else if (hits.length == 1 && said.isNotEmpty) {
      // Only part of what was said is in it: ask, don't guess.
      final task = hits.single;
      _ask(
        'Did you mean this task?',
        [
          VoiceChoice(
            task.title,
            detail: task.dueAt == null ? null : 'Due ${_when(task.dueAt!)}',
            words: const ['yes', 'yeah', 'yep', 'confirm'],
          ),
          const VoiceChoice('No', words: ['nope', 'cancel']),
        ],
        (i) async {
          if (i == 0) return _tickTask(repo, task);
          understood.value = 'Left as it is';
        },
      );
    } else {
      final options = hits.take(4).toList();
      _ask('Which task is done?', [
        for (final t in options)
          VoiceChoice(
            t.title,
            detail: t.dueAt == null ? null : 'Due ${_when(t.dueAt!)}',
          ),
      ], (i) => _tickTask(repo, options[i]));
    }
  }

  Future<void> _tickTask(TodoRepository repo, Todo task) async {
    try {
      await repo.complete(task);
    } catch (e) {
      debugPrint('[Voice] Task not ticked off: $e');
      understood.value = "Couldn't mark the task done. Try again";
      return;
    }
    final mine = (
      kind: 'task',
      who: task.title,
      visitId: null,
      patientId: null,
      oldStart: null,
    );
    // Said and tapped: only once.
    var undone = false;
    Future<void> undo() async {
      if (undone) return;
      undone = true;
      if (_lastAction == mine) _lastAction = null;
      // A repeating one only moved on to its next time.
      await (task.repeat != TodoRepeat.none && task.dueAt != null
          ? repo.undoRepeat(task)
          : repo.reopen(task));
      understood.value = 'Undone · ${task.title}';
    }

    _undoTask = undo;
    _lastAction = mine;
    final text = 'Done · ${task.title}';
    understood.value = text;
    if (!AppNotices.hosted) return;
    AppNotices.show(
      AppNotice(
        text: text,
        actionLabel: 'Undo',
        onAction: () => unawaited(
          undo().catchError((Object e) {
            debugPrint('[Voice] Task undo failed: $e');
            understood.value = "Couldn't undo that";
          }),
        ),
        duration: AppNotices.undoTime,
        countdown: true,
      ),
    );
  }
}
