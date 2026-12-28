part of 'advisor_engine.dart';

extension _AdvisorOpsRules on _Advisor {
  void _oldDues() {
    final seen = <String>{};
    final owing = [
      for (final v in _scheduledOn(today))
        if ((s.dues[v.patientId] ?? 0) > 0 && seen.add(v.patientId)) v,
    ];
    final total = owing.fold(0.0, (sum, v) => sum + s.dues[v.patientId]!);
    _add(
      AdviceKind.oldDues,
      AdviceUrgency.now,
      facts: [queueDateKeyFor(today), for (final v in owing) v.patientId],
      title: 'Collect pending dues',
      reason:
          '${_count(owing.length, 'patient')} coming today '
          '${owing.length == 1 ? 'owes' : 'owe'} ${_rupees.format(total)}.',
      rows: [
        for (final v in owing)
          AdviceRow(
            title: _name(v.patientId),
            subtitle: '${_rupees.format(s.dues[v.patientId])} pending',
            action: AdviceDo.openPatient,
            message: _duesMessage(v.patientId, s.dues[v.patientId]!),
            patientId: v.patientId,
            visitId: v.id,
          ),
      ],
    );
  }

  void _unbilled() {
    final found = [
      for (final id in s.unbilledVisitIds)
        if (byId[id] case final Visit v when v.status != VisitStatus.cancelled)
          v,
    ]..sort((a, b) => b.scheduledStart.compareTo(a.scheduledStart));
    _add(
      AdviceKind.unbilled,
      AdviceUrgency.soon,
      facts: [for (final v in found) v.id],
      title: found.length == 1 ? 'Collect payment' : 'Collect payments',
      reason:
          '${_count(found.length, 'finished visit')} '
          '${found.length == 1 ? 'has' : 'have'} no payment recorded.',
      rows: [
        for (final v in found)
          AdviceRow(
            title: _name(v.patientId),
            subtitle: _whenFormat.format(v.scheduledStart),
            action: AdviceDo.collect,
            patientId: v.patientId,
            visitId: v.id,
          ),
      ],
    );
  }

  void _notSynced() {
    final since = s.unsyncedSince;
    if (s.unsyncedCount == 0 ||
        since == null ||
        now.difference(since) <= const Duration(days: 2)) {
      return;
    }
    _add(
      AdviceKind.notSynced,
      AdviceUrgency.soon,
      facts: [queueDateKeyFor(since)],
      title: 'Not backed up yet',
      reason:
          '${_count(s.unsyncedCount, 'change')} on this device '
          '${s.unsyncedCount == 1 ? 'is' : 'are'} waiting to sync, the oldest '
          'since ${_dayFormat.format(since)}. Check the internet connection.',
      rows: const [
        AdviceRow(
          title: 'Open storage settings',
          action: AdviceDo.openTab,
          target: AdviceTarget.storage,
        ),
      ],
    );
  }

  void _storageFull() {
    final used = s.storageUsed;
    final limit = s.storageLimit;
    if (used == null || limit == null || limit <= 0) return;
    if (used * 10 <= limit * 9) return;
    final percent = (used * 100 / limit).round();
    _add(
      AdviceKind.storageFull,
      AdviceUrgency.soon,
      facts: ['$limit', '${percent ~/ 5 * 5}'],
      title: 'Storage almost full',
      reason: 'CruDoc is using $percent% of its storage limit on this device.',
      rows: const [
        AdviceRow(
          title: 'Open storage settings',
          action: AdviceDo.openTab,
          target: AdviceTarget.storage,
        ),
      ],
    );
  }

  void _remindersOff() {
    if (!s.remindersOff) return;
    final tomorrow = _plus(today, 1);
    final booked = _scheduledOn(tomorrow).length;
    if (booked == 0) return;
    _add(
      AdviceKind.remindersOff,
      AdviceUrgency.soon,
      facts: [queueDateKeyFor(tomorrow)],
      title: 'Reminders are off',
      reason:
          '${_count(booked, 'booking')} tomorrow will get no appointment '
          'reminder.',
      rows: const [
        AdviceRow(
          title: 'Open reminders',
          action: AdviceDo.openTab,
          target: AdviceTarget.reminders,
        ),
      ],
    );
  }

  /// A UPI QR or bank details went up 5+ minutes ago and no bank SMS came,
  /// nor did anyone tap "Received": the money may have gone to a UPI ID
  /// whose SMS reaches another phone, or never come at all.
  void _paymentUnconfirmed() {
    final waiting = [
      for (final f in s.unconfirmedPayments)
        if (f.date != null &&
            (f.value ?? 0) > 0 &&
            !s.now.difference(f.date!).isNegative &&
            s.now.difference(f.date!) >= const Duration(minutes: 5))
          f,
    ]..sort((a, b) => b.date!.compareTo(a.date!));
    if (waiting.isEmpty) return;
    final total = waiting.fold<int>(0, (sum, f) => sum + f.value!);
    _add(
      AdviceKind.paymentUnconfirmed,
      AdviceUrgency.now,
      facts: [
        for (final f in waiting)
          '${f.patientId}:${f.date!.millisecondsSinceEpoch}',
      ],
      title: waiting.length == 1
          ? 'Payment not confirmed'
          : 'Payments not confirmed',
      reason:
          'No bank SMS for ${_rupees.format(total / 100)} in 5 minutes. '
          'Check the UPI app the money goes to, then mark it received.',
      rows: [
        for (final f in waiting)
          AdviceRow(
            title: s.patients.containsKey(f.patientId)
                ? _name(f.patientId)
                : f.label,
            subtitle:
                '${_rupees.format(f.value! / 100)} · asked at '
                '${DateFormat.jm().format(f.date!)}',
            action: s.patients.containsKey(f.patientId)
                ? AdviceDo.openPatient
                : AdviceDo.openTab,
            patientId: s.patients.containsKey(f.patientId) ? f.patientId : null,
            target: s.patients.containsKey(f.patientId)
                ? null
                : AdviceTarget.revenue,
          ),
      ],
    );
  }

  void _duesOver30() {
    final byPatient = <String, ({int amount, DateTime oldest, String label})>{};
    for (final f in s.overduePendingPayments) {
      if (f.date == null || (f.value ?? 0) <= 0 || _daysAgo(f.date!) <= 30) {
        continue;
      }
      final prev = byPatient[f.patientId];
      final sum = (prev?.amount ?? 0) + f.value!;
      final oldest = prev == null || f.date!.isBefore(prev.oldest)
          ? f.date!
          : prev.oldest;
      final label = prev == null ? f.label : prev.label;
      byPatient[f.patientId] = (amount: sum, oldest: oldest, label: label);
    }
    if (byPatient.isEmpty) return;

    final entries = byPatient.entries.toList()
      ..sort((a, b) => b.value.amount.compareTo(a.value.amount));
    final total = entries.fold<int>(0, (s, e) => s + e.value.amount);

    _add(
      AdviceKind.duesOver30,
      AdviceUrgency.soon,
      facts: [for (final e in entries) '${e.key}:${e.value.amount}'],
      title: 'Pending payments past 30 days',
      reason:
          '${_count(entries.length, 'patient')} owe ${_rupees.format(total)} '
          'older than 30 days.',
      rows: [
        for (final e in entries)
          AdviceRow(
            title: _name(e.key),
            subtitle:
                '${_rupees.format(e.value.amount)} · since ${_dayFormat.format(e.value.oldest)}',
            action: s.patients.containsKey(e.key)
                ? AdviceDo.openPatient
                : AdviceDo.openTab,
            patientId: s.patients.containsKey(e.key) ? e.key : null,
            target: s.patients.containsKey(e.key) ? null : AdviceTarget.revenue,
            message: s.patients.containsKey(e.key)
                ? _duesMessage(e.key, e.value.amount)
                : null,
          ),
      ],
    );
  }

  void _invoicesUnpaid() {
    final found = [
      for (final f in s.unpaidInvoices)
        if (f.date != null && (f.value ?? 0) > 0 && _daysAgo(f.date!) >= 30) f,
    ]..sort((a, b) => a.date!.compareTo(b.date!));
    if (found.isEmpty) return;

    final total = found.fold<int>(0, (s, f) => s + (f.value ?? 0));
    _add(
      AdviceKind.invoicesUnpaid,
      AdviceUrgency.soon,
      facts: [
        for (final f in found)
          '${f.patientId}@${queueDateKeyFor(f.date!)}:${f.value}',
      ],
      title: 'Invoices unpaid 30+ days',
      reason:
          '${_count(found.length, 'invoice')} worth ${_rupees.format(total)} '
          '${found.length == 1 ? 'has' : 'have'} been unpaid for 30+ days.',
      rows: [
        for (final f in found)
          AdviceRow(
            title: f.patientId.isNotEmpty && s.patients.containsKey(f.patientId)
                ? _name(f.patientId)
                : (f.label.isEmpty ? 'Invoice' : f.label),
            subtitle:
                '${_rupees.format(f.value ?? 0)} unpaid · ${_daysAgo(f.date!)} days old',
            action:
                f.patientId.isNotEmpty && s.patients.containsKey(f.patientId)
                ? AdviceDo.openPatient
                : AdviceDo.openTab,
            patientId:
                f.patientId.isNotEmpty && s.patients.containsKey(f.patientId)
                ? f.patientId
                : null,
            target:
                f.patientId.isNotEmpty && s.patients.containsKey(f.patientId)
                ? null
                : AdviceTarget.revenue,
            message:
                f.patientId.isNotEmpty && s.patients.containsKey(f.patientId)
                ? _duesMessage(f.patientId, f.value ?? 0)
                : null,
          ),
      ],
    );
  }

  void _collectionLow() {
    final from7 = _plus(today, -6);
    final from8w = _plus(today, -62);
    var last7 = 0.0;
    final weekBuckets = List<double>.filled(8, 0.0);

    for (final e in s.moneyEntries) {
      if (e.isExpense || e.amount <= 0) continue;
      final d = _dayOf(e.date);
      if (d.isAfter(today)) continue;
      if (!d.isBefore(from7)) {
        last7 += e.amount;
      } else if (!d.isBefore(from8w)) {
        final daysBeforeLastWeek = _plus(today, -7).difference(d).inDays;
        final bucket = daysBeforeLastWeek ~/ 7;
        if (bucket >= 0 && bucket < 8) {
          weekBuckets[bucket] += e.amount;
        }
      }
    }

    final activeWeeks = [
      for (final w in weekBuckets)
        if (w > 0) w.round(),
    ];
    if (activeWeeks.length < 4) return;
    final usual = median(activeWeeks);
    if (usual <= 0 || last7 >= usual * 0.6) return;

    final pctDown = (((usual - last7) / usual) * 100).round();
    _add(
      AdviceKind.collectionLow,
      AdviceUrgency.later,
      facts: [queueDateKeyFor(today), '${last7.round()}/$usual'],
      title: 'Collections below usual',
      reason:
          'Last 7 days brought ${_rupees.format(last7.round())}, '
          '$pctDown% below your 8-week usual (${_rupees.format(usual)}/wk).',
      rows: [
        AdviceRow(
          title: 'Review collections',
          subtitle:
              '${_rupees.format(last7.round())} in 7 days vs ${_rupees.format(usual)} usual',
          action: AdviceDo.openTab,
          target: AdviceTarget.revenue,
        ),
      ],
      confidence: 0.5 + (activeWeeks.length - 4) * 0.1,
    );
  }

  void _expenseHigh() {
    final from7 = _plus(today, -6);
    final from8w = _plus(today, -62);
    final recentByCat = <String, double>{};
    final priorBucketsByCat = <String, List<double>>{};
    final displayCat = <String, String>{};

    for (final e in s.moneyEntries) {
      if (!e.isExpense || e.amount <= 0) continue;
      final d = _dayOf(e.date);
      if (d.isAfter(today)) continue;
      final rawCat = e.category.trim().isEmpty ? 'General' : e.category.trim();
      final key = rawCat.toLowerCase();
      displayCat.putIfAbsent(key, () => rawCat);
      if (!d.isBefore(from7)) {
        recentByCat[key] = (recentByCat[key] ?? 0) + e.amount;
      } else if (!d.isBefore(from8w)) {
        final daysBefore = _plus(today, -7).difference(d).inDays;
        final bucket = daysBefore ~/ 7;
        if (bucket >= 0 && bucket < 8) {
          (priorBucketsByCat[key] ??= List<double>.filled(8, 0.0))[bucket] +=
              e.amount;
        }
      }
    }

    final rows = <AdviceRow>[];
    final facts = <String>[];
    var maxWeeks = 3;

    for (final entry in recentByCat.entries) {
      final buckets = priorBucketsByCat[entry.key];
      if (buckets == null) continue;
      final active = [
        for (final w in buckets)
          if (w > 0) w.round(),
      ];
      if (active.length < 3) continue;
      final usual = median(active);
      final recent = entry.value.round();
      if (usual <= 0 || recent <= usual * 1.5 || (recent - usual) < 500) {
        continue;
      }
      if (active.length > maxWeeks) maxWeeks = active.length;
      final name = _capital(displayCat[entry.key]!);
      facts.add('${entry.key}:$recent/$usual');
      rows.add(
        AdviceRow(
          title: name,
          subtitle:
              '${_rupees.format(recent)} this week vs ${_rupees.format(usual)} usual',
          action: AdviceDo.openTab,
          target: AdviceTarget.revenue,
        ),
      );
    }

    _add(
      AdviceKind.expenseHigh,
      AdviceUrgency.later,
      facts: facts,
      title: 'Expense above usual',
      reason:
          '${_count(rows.length, 'expense category')} ran higher than usual in the last 7 days.',
      rows: rows,
      confidence: 0.5 + (maxWeeks - 3) * 0.08,
    );
  }

  void _sterilisationNotLogged() {
    if (s.sterilizationLoggedToday != false) return;
    final todayKey = queueDateKeyFor(today);
    final todayVisitCount = [
      for (final v in byDay[today] ?? const <Visit>[])
        if (v.status != VisitStatus.cancelled && v.status != VisitStatus.missed)
          v,
    ].length;
    final todayQueueCount = queue
        .where(
          (q) => q.queueDate == todayKey && q.status != QueueStatus.cancelled,
        )
        .length;
    final total = math.max(todayVisitCount, todayQueueCount);
    if (total == 0) return;

    _add(
      AdviceKind.sterilisationNotLogged,
      AdviceUrgency.now,
      facts: [todayKey],
      title: 'Sterilisation not logged',
      reason:
          '${_count(total, 'visit')} today and no autoclave cycle logged yet.',
      rows: [
        AdviceRow(
          title: 'Log sterilisation cycle',
          subtitle: '${_count(total, 'visit')} today',
          action: AdviceDo.openTab,
          target: AdviceTarget.sterilization,
        ),
      ],
    );
  }

  void _stockRunningOut() {
    final items = [
      for (final f in s.runningOutStock)
        if ((f.value ?? 99) <= 7) f,
    ]..sort((a, b) => (a.value ?? 7).compareTo(b.value ?? 7));
    if (items.isEmpty) return;

    final urgent = (items.first.value ?? 7) <= 2;
    _add(
      AdviceKind.stockRunningOut,
      urgent ? AdviceUrgency.now : AdviceUrgency.soon,
      facts: [for (final f in items) '${f.patientId}:${f.value}'],
      title: 'Stock running out soon',
      reason:
          '${_count(items.length, 'item')} will run out within 7 days at current use.',
      rows: [
        for (final f in items)
          AdviceRow(
            title: f.label,
            subtitle: (f.value ?? 0) <= 0
                ? 'Out of stock'
                : 'About ${f.value} day${f.value == 1 ? '' : 's'} left',
            action: AdviceDo.openTab,
            target: AdviceTarget.inventory,
          ),
      ],
    );
  }

  void _staffTasksOverdue() {
    final items = [
      for (final f in s.overdueTasks)
        if (f.date != null && f.date!.isBefore(now)) f,
    ]..sort((a, b) => a.date!.compareTo(b.date!));

    _add(
      AdviceKind.staffTasksOverdue,
      AdviceUrgency.soon,
      facts: [for (final f in items) f.patientId],
      title: 'Assigned tasks overdue',
      reason:
          '${_count(items.length, 'assigned task')} '
          '${items.length == 1 ? 'is' : 'are'} past due.',
      rows: [
        for (final f in items)
          AdviceRow(
            title: f.label,
            subtitle: 'Was due ${_dayFormat.format(f.date!)}',
            action: AdviceDo.openTab,
            target: AdviceTarget.todos,
            refId: f.patientId,
          ),
      ],
    );
  }

  void _subscriptionExpiring() {
    final days = s.subscriptionDaysRemaining;
    if (days == null || days < 0 || days > 7) return;

    _add(
      AdviceKind.subscriptionExpiring,
      days <= 2 ? AdviceUrgency.now : AdviceUrgency.soon,
      facts: [queueDateKeyFor(today), '$days'],
      title: 'Clinic plan expiring soon',
      reason: days == 0
          ? 'Your subscription expires today.'
          : 'Your subscription expires in $days day${days == 1 ? '' : 's'}.',
      rows: [
        AdviceRow(
          title: 'Open Plan & billing',
          subtitle: days == 0
              ? 'Expires today'
              : '$days day${days == 1 ? '' : 's'} left',
          action: AdviceDo.openTab,
          target: AdviceTarget.subscription,
        ),
      ],
    );
  }

  void _creditsLow() {
    const lowMark = 10;
    final balance = s.scanCreditsBalance;
    if (balance == null || balance >= lowMark) return;

    _add(
      AdviceKind.creditsLow,
      AdviceUrgency.soon,
      facts: ['$balance'],
      title: 'Scan credits low',
      reason:
          '$balance scan credit${balance == 1 ? '' : 's'} left (below $lowMark).',
      rows: [
        AdviceRow(
          title: 'Buy scan credits',
          subtitle: '$balance left',
          action: AdviceDo.openTab,
          target: AdviceTarget.subscription,
        ),
      ],
    );
  }

  void _documentsIncomplete() {
    if (!s.documentsMissingRegNo && !s.documentsMissingLetterhead) return;
    final missing = <String>[
      if (s.documentsMissingLetterhead) 'letterhead',
      if (s.documentsMissingRegNo) 'registration number',
    ];
    _add(
      AdviceKind.documentsIncomplete,
      AdviceUrgency.later,
      facts: missing,
      title: 'Document details incomplete',
      reason:
          '${_capital(missing.join(' and '))} missing from clinic documents.',
      rows: [
        if (s.documentsMissingLetterhead)
          const AdviceRow(
            title: 'Add clinic letterhead',
            subtitle: 'Clinic name missing on PDFs',
            action: AdviceDo.openTab,
            target: AdviceTarget.documents,
          ),
        if (s.documentsMissingRegNo)
          const AdviceRow(
            title: 'Add registration number',
            subtitle: 'Missing on prescriptions and receipts',
            action: AdviceDo.openTab,
            target: AdviceTarget.documents,
          ),
      ],
    );
  }
}
