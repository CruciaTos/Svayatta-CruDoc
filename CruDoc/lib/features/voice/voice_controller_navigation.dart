part of 'voice_controller.dart';

const _usageKey = 'voice.gate.usage.v1';

const _actionForms = {
  'action.addItem': VoiceForm.item,
  'action.recordPayment': VoiceForm.transaction,
  'action.recordExpense': VoiceForm.transaction,
  'action.newInvoice': VoiceForm.invoice,
};

extension _VoiceControllerNavigation on VoiceController {
  // ── Moving around the app ──────────────────────────────────────────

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
    SpeechEngine.instance.finishSoon =
        !t.isFinal && asking.value == null && early.wholeCommand;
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
    if (VoiceController._patientRef(t.text) != null) return false;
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
          // Live words fill it themselves once it is up.
          if (t.isFinal && form != null && _hasDetails(t.text, action!)) {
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
            '"remind me to order gloves tomorrow" · "open tasks" · '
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

  /// Builds the gate for the screens this login has (again if they change).
  void _prepareGate() {
    final visible = _visibleTabs();
    final key = visible.map((v) => v.tab).join(',');
    if (key != _gateKey) {
      _gateKey = key;
      _policy.configure(visible: visible, usage: _usage);
    }
    if (!_usageLoaded) {
      _usageLoaded = true;
      unawaited(_loadUsage());
    }
  }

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

  String _gateLabel(NavTarget target, String? action) {
    if (action != null) return _spotLabel(action) ?? 'Open';
    final spot = target.spots.firstOrNull;
    if (spot != null) return _spotLabel(spot) ?? 'Open';
    final tab = target.tab;
    if (tab == null) return 'Open';
    return _placeName(tab);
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

  static bool _hasDetails(String text, String spot) =>
      EarlyActionPolicy.hasDetails(text, spot);

  static String? _spotLabel(String id) =>
      voiceSpots.where((s) => s.id == id).firstOrNull?.label;

  /// Opens [target]. When a sidebar item or nav tab leads there, the live
  /// cursor glides to it and taps it first; the screen changes as it lands.
  /// Completes once the screen has changed (at once without a cursor).
  /// On a phone the screen changes at once, while the cursor glides.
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
      unawaited(
        LiveCursor.pressOn(
          cursor,
          go,
          wait: _ref.read(shellNavigatorProvider) != null,
        ),
      );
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
      name = _placeName(tab);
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

  static String _placeName(int tab) => switch (tab) {
    DesktopTab.queue => 'Queue',
    DesktopTab.allTasks || DesktopTab.todos => 'Tasks',
    _ => DesktopTab.label(tab),
  };

  /// The phone tab that shows [tab], if it has one of its own.
  static int? _phoneTabFor(int tab) => switch (tab) {
    DesktopTab.dashboard => MobileTab.home,
    DesktopTab.appointments || DesktopTab.queue => MobileTab.schedule,
    DesktopTab.patients => MobileTab.patients,
    DesktopTab.allTasks || DesktopTab.todos => MobileTab.tasks,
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
          LiveCursor.pressOn(
            LiveCursorIds.mobileTab(MobileTab.home),
            home,
            wait: false,
          ),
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
                  '${VoiceController._fmtTime(TimeOfDay.fromDateTime(next.scheduledStart))}'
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
}
