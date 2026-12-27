part of 'advisor_engine.dart';

extension _AdvisorPatientRules on _Advisor {
  void _labNotBack() {
    final last = _plus(today, 3);
    final found = <(Visit, AdvisorFact)>[];
    for (final c in s.pendingLabCases) {
      final visit = visits
          .where(
            (v) =>
                v.patientId == c.patientId &&
                v.status == VisitStatus.scheduled &&
                !v.scheduledStart.isBefore(today) &&
                !_dayOf(v.scheduledStart).isAfter(last),
          )
          .firstOrNull;
      if (visit == null) continue;
      final due = c.date == null ? null : _dayOf(c.date!);
      final needed = _plus(_dayOf(visit.scheduledStart), -1);
      // Due in good time and that day not yet past: still on schedule.
      if (due != null && due.isBefore(needed) && !due.isBefore(today)) continue;
      found.add((visit, c));
    }
    if (found.isEmpty) return;
    found.sort((a, b) => a.$1.scheduledStart.compareTo(b.$1.scheduledStart));
    final soonest = _dayOf(found.first.$1.scheduledStart);
    _add(
      AdviceKind.labNotBack,
      soonest.isAfter(_plus(today, 1)) ? AdviceUrgency.soon : AdviceUrgency.now,
      facts: [
        for (final (v, c) in found)
          '${queueDateKeyFor(v.scheduledStart)}/${v.id}/${c.label}',
      ],
      title: 'Chase the lab',
      reason:
          '${_count(found.length, 'lab case')} not back, with the visit '
          'coming up.',
      rows: [
        for (final (v, c) in found)
          AdviceRow(
            title: _name(v.patientId),
            subtitle: '${c.label}, visit ${_dayWord(_dayOf(v.scheduledStart))}',
            action: AdviceDo.openPatient,
            patientId: v.patientId,
            visitId: v.id,
          ),
      ],
    );
  }

  void _consentMissing() {
    final consents = s.consentPatientIds;
    final consent = <String, Visit>{};
    final history = <String, Visit>{};
    for (final v in _scheduledOn(today)) {
      final treatment = treatmentKey(v.treatmentType);
      if (consents != null &&
          !consents.contains(v.patientId) &&
          _consentTreatments.any(treatment.contains)) {
        consent[v.patientId] = v;
      }
      final seen = lastCompleted[v.patientId];
      final returning =
          seen != null &&
          visits.any(
            (o) =>
                o.patientId == v.patientId &&
                o.status == VisitStatus.completed &&
                o.scheduledStart.isBefore(v.scheduledStart),
          );
      if (!returning && s.patients[v.patientId]?.hasMedicalHistory == false) {
        history[v.patientId] = v;
      }
    }
    final all = {...history, ...consent}.values.toList()
      ..sort((a, b) => a.scheduledStart.compareTo(b.scheduledStart));
    String missing(String patient) {
      if (!history.containsKey(patient)) return 'Consent not on file';
      if (!consent.containsKey(patient)) return 'Medical history not filled';
      return 'Consent and medical history missing';
    }

    _add(
      AdviceKind.consentMissing,
      AdviceUrgency.now,
      facts: [queueDateKeyFor(today), for (final v in all) v.id],
      title: 'Fill in before the sitting',
      reason:
          '${_count(all.length, 'patient')} today '
          '${all.length == 1 ? 'has' : 'have'} a consent or medical history '
          'missing.',
      rows: [
        for (final v in all)
          AdviceRow(
            title: _name(v.patientId),
            subtitle:
                '${missing(v.patientId)}, '
                '${_timeFormat.format(v.scheduledStart)}',
            action: AdviceDo.openPatient,
            patientId: v.patientId,
            visitId: v.id,
          ),
      ],
    );
  }

  void _noPhone() {
    final found = [
      for (final v in _next48Hours())
        if (s.patients[v.patientId]?.phone.trim().isEmpty ?? false) v,
    ];
    _add(
      AdviceKind.noPhone,
      AdviceUrgency.soon,
      facts: [
        for (final v in found) '${queueDateKeyFor(v.scheduledStart)}/${v.id}',
      ],
      title: 'Add phone numbers',
      reason:
          '${_count(found.length, 'patient')} booked soon '
          '${found.length == 1 ? 'has' : 'have'} no phone number.',
      rows: [
        for (final v in found)
          AdviceRow(
            title: _name(v.patientId),
            subtitle: _whenFormat.format(v.scheduledStart),
            action: AdviceDo.openPatient,
            patientId: v.patientId,
            visitId: v.id,
          ),
      ],
    );
  }

  void _followUpOverdue() {
    _add(
      AdviceKind.followUpOverdue,
      AdviceUrgency.later,
      facts: [
        for (final e in overdue.entries)
          '${e.key}@${queueDateKeyFor(e.value.date!)}',
      ],
      title: 'Book overdue visits',
      reason:
          '${_count(overdue.length, 'patient')} '
          '${overdue.length == 1 ? 'is' : 'are'} past a follow-up or recall '
          'date with nothing booked.',
      rows: [
        for (final e in overdue.entries)
          AdviceRow(
            title: _name(e.key),
            subtitle: e.value.text,
            action: AdviceDo.book,
            patientId: e.key,
          ),
      ],
    );
  }

  /// As many as the card shows, then one row for the whole list.
  List<AdviceRow> _withRest(List<AdviceRow> rows) => rows.length <= _maxRows
      ? rows
      : [
          ...rows.take(_maxRows - 1),
          AdviceRow(
            title: 'See all ${rows.length}',
            subtitle: 'Treatment plans, Not done yet',
            action: AdviceDo.openTab,
            target: AdviceTarget.untreated,
          ),
        ];

  void _openWorkToday() {
    final found = openToday.values.toList()
      ..sort((a, b) => a.scheduledStart.compareTo(b.scheduledStart));
    _add(
      AdviceKind.openWorkToday,
      AdviceUrgency.soon,
      // Everyone counted is listed: they are left off the other cards.
      maxRows: found.length,
      facts: [queueDateKeyFor(today), for (final v in found) v.id],
      title: 'Still to do today',
      reason:
          '${_count(found.length, 'patient')} booked today '
          '${found.length == 1 ? 'has' : 'have'} dental work still open.',
      rows: [
        for (final v in found)
          AdviceRow(
            title:
                '${_timeFormat.format(v.scheduledStart)}  '
                '${_name(v.patientId)}',
            subtitle: openWork[v.patientId]!.line(),
            action: AdviceDo.openPatient,
            patientId: v.patientId,
            visitId: v.id,
          ),
      ],
    );
  }

  bool _namedToday(String patientId) =>
      showsOpenToday && openToday.containsKey(patientId);

  void _treatmentNotBooked() {
    // Those on today's list are already named above.
    final planned = [
      for (final u in undone.values)
        if (!_namedToday(u.patientId)) ?u.planned,
    ];
    // Those with a visit coming need no call, so they come last.
    final found = [
      for (final u in planned)
        if (u.nextVisit == null) u,
      for (final u in planned)
        if (u.nextVisit != null) u,
    ];
    AdviceRow row(UntreatedPatient u) {
      final next = u.nextVisit;
      if (next != null) {
        return AdviceRow(
          title: _name(u.patientId),
          subtitle:
              '${u.line()}. Coming ${_dayWord(_dayOf(next))}: raise it then',
          action: AdviceDo.openPatient,
          patientId: u.patientId,
        );
      }
      final reachable =
          s.patients[u.patientId]?.phone.trim().isNotEmpty ?? false;
      return AdviceRow(
        title: _name(u.patientId),
        subtitle: '${u.line()}. ${u.items.first.group.label}',
        action: reachable ? AdviceDo.message : AdviceDo.book,
        patientId: u.patientId,
        message: reachable
            ? untreatedMessage(
                name: _name(u.patientId),
                doctor: s.doctorNames[lastDoctor[u.patientId] ?? ''],
              )
            : null,
      );
    }

    _add(
      AdviceKind.treatmentNotBooked,
      AdviceUrgency.later,
      facts: [
        for (final u in found)
          '${u.patientId}/${[for (final i in u.items) i.key].join('+')}',
      ],
      title: 'Treatment not done yet',
      reason:
          '${_count(found.length, 'patient')} '
          '${found.length == 1 ? 'has' : 'have'} agreed or suggested '
          'treatment that was not done.',
      rows: _withRest([for (final u in found) row(u)]),
    );
  }

  void _findingNoPlan() {
    final found = [
      for (final u in undone.values)
        // Someone with planned work is already on the card above.
        if (u.planned == null && !_namedToday(u.patientId))
          ?u.found,
    ];
    _add(
      AdviceKind.findingNoPlan,
      AdviceUrgency.later,
      facts: [
        for (final u in found)
          '${u.patientId}/${[for (final i in u.items) i.key].join('+')}',
      ],
      title: 'Findings with no plan',
      reason:
          '${_count(found.length, 'patient')} '
          '${found.length == 1 ? 'has' : 'have'} a tooth that needs care on '
          'the chart and no treatment planned for it.',
      rows: _withRest([
        for (final u in found)
          AdviceRow(
            title: _name(u.patientId),
            subtitle: [
              '${u.line()}, since ${_dayFormat.format(u.items.first.since)}',
              if (u.nextVisit case final next?)
                'coming ${_dayWord(_dayOf(next))}',
            ].join(', '),
            action: AdviceDo.openPatient,
            patientId: u.patientId,
          ),
      ]),
    );
  }

  void _stalledPackage() {
    _add(
      AdviceKind.stalledPackage,
      AdviceUrgency.later,
      facts: [for (final f in stalled.values) '${f.patientId}/${f.label}'],
      title: 'Restart paused packages',
      reason:
          '${_count(stalled.length, 'patient')} '
          '${stalled.length == 1 ? 'has' : 'have'} sessions left and nothing '
          'booked.',
      rows: [
        for (final f in stalled.values)
          AdviceRow(
            title: _name(f.patientId),
            subtitle: f.label,
            action: AdviceDo.message,
            patientId: f.patientId,
            message:
                'Hello ${_name(f.patientId)}, you still have sessions left '
                'in ${f.label}. Shall we book your next one?',
          ),
      ],
    );
  }

  void _requestsWaiting() {
    final found = <String, AdvisorFact>{};
    for (final f in s.followUpRequests) {
      if (!_active(f.patientId) || upcoming.contains(f.patientId)) continue;
      found.putIfAbsent(f.patientId, () => f);
    }
    _add(
      AdviceKind.requestsWaiting,
      AdviceUrgency.soon,
      facts: [
        for (final f in found.values)
          '${f.patientId}@${f.date?.millisecondsSinceEpoch ?? ''}',
      ],
      title: 'Call about follow-ups',
      reason:
          '${_count(found.length, 'follow-up')} could not be booked on '
          'WhatsApp and ${found.length == 1 ? 'is' : 'are'} waiting for you.',
      rows: [
        for (final f in found.values)
          AdviceRow(
            title: _name(f.patientId),
            subtitle: f.label,
            action: AdviceDo.openPatient,
            patientId: f.patientId,
          ),
      ],
    );
  }

  void _treatmentStopped() {
    final found = stopped.values.toList()
      ..sort((a, b) => b.date!.compareTo(a.date!));
    _add(
      AdviceKind.treatmentStopped,
      AdviceUrgency.later,
      facts: [
        for (final f in found) '${f.patientId}@${queueDateKeyFor(f.date!)}',
      ],
      title: 'Treatment may be unfinished',
      reason:
          '${_count(found.length, 'patient')} had a sitting over 2 weeks ago '
          'and ${found.length == 1 ? 'has' : 'have'} nothing booked.',
      rows: [
        for (final f in found)
          AdviceRow(
            title: _name(f.patientId),
            subtitle:
                '${_capital(f.label)}, last sitting '
                '${_dayFormat.format(f.date!)}',
            action: AdviceDo.book,
            patientId: f.patientId,
          ),
      ],
    );
  }

  void _homePainUp() {
    final found = [
      for (final f in s.homePain)
        if (_active(f.patientId)) f,
    ]..sort((a, b) => (b.value ?? 0).compareTo(a.value ?? 0));
    _add(
      AdviceKind.homePainUp,
      AdviceUrgency.soon,
      facts: [for (final f in found) '${f.patientId}/${f.value}'],
      title: 'Pain is going up at home',
      reason:
          '${_count(found.length, 'patient')} reported more pain with '
          'their home exercises.',
      rows: [
        for (final f in found)
          AdviceRow(
            title: _name(f.patientId),
            subtitle: f.label,
            action: AdviceDo.openPatient,
            patientId: f.patientId,
          ),
      ],
    );
  }

  void _homeExerciseStopped() {
    final painful = {for (final f in s.homePain) f.patientId};
    final found = [
      for (final f in s.homeStopped)
        // Someone in more pain is already on the card above.
        if (_active(f.patientId) && !painful.contains(f.patientId)) f,
    ]..sort((a, b) => (a.value ?? 0).compareTo(b.value ?? 0));
    _add(
      AdviceKind.homeExerciseStopped,
      AdviceUrgency.later,
      facts: [for (final f in found) f.patientId],
      title: 'Home exercises stopped',
      reason:
          '${_count(found.length, 'patient')} stopped marking their home '
          'exercises as done.',
      rows: [
        for (final f in found)
          AdviceRow(
            title: _name(f.patientId),
            subtitle: 'Nothing for ${f.value} days. ${f.label}',
            action: AdviceDo.openPatient,
            patientId: f.patientId,
          ),
      ],
    );
  }

  void _referralSilent() {
    final found = [
      for (final f in s.awaitingReferrals)
        if (f.date != null &&
            _daysAgo(f.date!) > 14 &&
            _daysAgo(f.date!) <= _staleDays &&
            _active(f.patientId))
          f,
    ]..sort((a, b) => a.date!.compareTo(b.date!));
    _add(
      AdviceKind.referralSilent,
      AdviceUrgency.later,
      facts: [
        for (final f in found)
          '${f.patientId}/${f.label}@${queueDateKeyFor(f.date!)}',
      ],
      title: 'No reply to referrals',
      reason:
          '${_count(found.length, 'referral')} sent over 2 weeks ago '
          '${found.length == 1 ? 'has' : 'have'} no report back.',
      rows: [
        for (final f in found)
          AdviceRow(
            title: _name(f.patientId),
            subtitle: [
              if (f.label.trim().isNotEmpty) 'To ${f.label.trim()}',
              '${_daysAgo(f.date!)} days ago',
            ].join(', '),
            action: AdviceDo.openPatient,
            patientId: f.patientId,
          ),
      ],
    );
  }

  void _painNotImproving() {
    final scores = <String, List<AdvisorFact>>{};
    for (final f in s.painScores) {
      if (f.date != null && f.value != null) {
        (scores[f.patientId] ??= []).add(f);
      }
    }
    final rows = <AdviceRow>[];
    final facts = <String>[];
    for (final MapEntry(key: patient, value: list) in scores.entries) {
      list.sort((a, b) => a.date!.compareTo(b.date!));
      final first = list.first.value!;
      final latest = list.last.value!;
      if (list.length < 4 ||
          latest < 4 ||
          first - latest >= 2 ||
          _daysAgo(list.last.date!) > _painRecentDays ||
          !_active(patient)) {
        continue;
      }
      facts.add('$patient/${list.length}');
      rows.add(
        AdviceRow(
          title: _name(patient),
          subtitle:
              'Pain $first at first, $latest now, over ${list.length} scores',
          action: AdviceDo.openPatient,
          patientId: patient,
        ),
      );
    }
    _add(
      AdviceKind.painNotImproving,
      AdviceUrgency.later,
      facts: facts,
      title: 'Review the plan',
      reason:
          '${_count(rows.length, 'patient')} '
          '${rows.length == 1 ? 'has' : 'have'} pain still 4 or more and less '
          'than 2 points better.',
      rows: rows,
    );
  }

  void _packageUsedUp() {
    final found = <String, AdvisorFact>{
      for (final f in s.usedUpPackages)
        if (f.date != null &&
            _daysAgo(f.date!) <= 30 &&
            !upcoming.contains(f.patientId) &&
            _active(f.patientId))
          f.patientId: f,
    };
    String package(AdvisorFact f) => f.label.trim().isEmpty
        ? 'session package'
        : '${f.label.trim()} package';
    _add(
      AdviceKind.packageUsedUp,
      AdviceUrgency.later,
      facts: [
        for (final f in found.values)
          '${f.patientId}@${queueDateKeyFor(f.date!)}',
      ],
      title: 'Offer a renewal',
      reason:
          '${_count(found.length, 'patient')} used the last session in the past '
          '30 days and ${found.length == 1 ? 'has' : 'have'} nothing booked.',
      rows: [
        for (final f in found.values)
          AdviceRow(
            title: _name(f.patientId),
            subtitle:
                '${_capital(package(f))}, finished '
                '${_dayFormat.format(f.date!)}',
            action: AdviceDo.message,
            patientId: f.patientId,
            message:
                'Hello ${_name(f.patientId)}, you have used all the sessions '
                'in your ${package(f)}. Would you like to renew it?',
          ),
      ],
    );
  }

  void _newNoReturn() {
    final done = <String, List<Visit>>{};
    for (final v in visits) {
      if (v.status == VisitStatus.completed) {
        (done[v.patientId] ??= []).add(v);
      }
    }
    final found = [
      for (final MapEntry(key: patient, value: list) in done.entries)
        if (list.length == 1 &&
            _daysAgo(list.single.scheduledStart) >= 30 &&
            _daysAgo(list.single.scheduledStart) <= 90 &&
            _active(patient) &&
            !upcoming.contains(patient) &&
            // Already asked back by another card.
            !overdue.containsKey(patient) &&
            !stalled.containsKey(patient) &&
            !agreed.containsKey(patient) &&
            !stopped.containsKey(patient))
          list.single,
    ]..sort((a, b) => b.scheduledStart.compareTo(a.scheduledStart));
    _add(
      AdviceKind.newNoReturn,
      AdviceUrgency.later,
      facts: [for (final v in found) v.id],
      title: 'Invite first-time patients back',
      reason:
          '${_count(found.length, 'patient')} came once, 30 to 90 days ago, '
          'and ${found.length == 1 ? 'has' : 'have'} nothing booked.',
      rows: [
        for (final v in found)
          AdviceRow(
            title: _name(v.patientId),
            subtitle: 'Visited ${_dayFormat.format(v.scheduledStart)}',
            action: AdviceDo.message,
            patientId: v.patientId,
            message:
                'Hello ${_name(v.patientId)}, it has been a while since your '
                'visit on ${_dayFormat.format(v.scheduledStart)}. Would you '
                'like to book another one?',
          ),
      ],
    );
  }

  Set<String> _packageExpiring() {
    final found = <String, AdvisorFact>{};
    for (final f in s.expiringPackages) {
      if (f.date == null || (f.value ?? 0) <= 0 || !_active(f.patientId)) {
        continue;
      }
      if (overdue.containsKey(f.patientId) ||
          stalled.containsKey(f.patientId) ||
          agreed.containsKey(f.patientId) ||
          stopped.containsKey(f.patientId)) {
        continue;
      }
      final daysLeft = _dayOf(f.date!).difference(today).inDays;
      if (daysLeft < 0 || daysLeft > 14) continue;
      final existing = found[f.patientId];
      if (existing == null || f.date!.isBefore(existing.date!)) {
        found[f.patientId] = f;
      }
    }

    final list = found.values.toList()
      ..sort((a, b) => a.date!.compareTo(b.date!));

    _add(
      AdviceKind.packageExpiring,
      AdviceUrgency.soon,
      facts: [
        for (final f in list) '${f.patientId}@${queueDateKeyFor(f.date!)}',
      ],
      title: 'Packages expiring soon',
      reason:
          '${_count(list.length, 'patient')} ${list.length == 1 ? 'has' : 'have'} '
          'a package expiring within 14 days with sessions left.',
      rows: [
        for (final f in list)
          AdviceRow(
            title: _name(f.patientId),
            subtitle:
                '${f.value} session${f.value == 1 ? '' : 's'} left · expires ${_dayFormat.format(f.date!)}',
            action: AdviceDo.message,
            patientId: f.patientId,
            day: f.date,
            message:
                'Hello ${_name(f.patientId)}, you still have ${f.value} '
                'session${f.value == 1 ? '' : 's'} left in ${f.label} '
                '(expires ${_dayFormat.format(f.date!)}). Would you like to book?',
          ),
      ],
    );
    return found.keys.toSet();
  }

  void _notSeenIn6Months(Set<String> expiringPatients) {
    final completedCount = <String, int>{};
    final latestSeen = <String, DateTime>{};
    for (final v in visits) {
      if (v.status != VisitStatus.completed) continue;
      completedCount[v.patientId] = (completedCount[v.patientId] ?? 0) + 1;
      final known = latestSeen[v.patientId];
      if (known == null || v.scheduledStart.isAfter(known)) {
        latestSeen[v.patientId] = v.scheduledStart;
      }
    }

    final excluded = {
      ...overdue.keys,
      ...stalled.keys,
      ...agreed.keys,
      ...stopped.keys,
      ...expiringPatients,
      for (final f in s.awaitingReferrals) f.patientId,
      for (final f in s.usedUpPackages) f.patientId,
    };

    final found = <({String patientId, int count, DateTime last})>[];
    for (final e in completedCount.entries) {
      final patient = e.key;
      if (e.value < 3) continue;
      final last = latestSeen[patient]!;
      if (_daysAgo(last) < 180) continue;
      if (!_active(patient) ||
          upcoming.contains(patient) ||
          excluded.contains(patient)) {
        continue;
      }
      found.add((patientId: patient, count: e.value, last: last));
    }
    found.sort((a, b) => b.last.compareTo(a.last));

    _add(
      AdviceKind.notSeenIn6Months,
      AdviceUrgency.later,
      facts: [
        for (final x in found) '${x.patientId}@${queueDateKeyFor(x.last)}',
      ],
      title: 'Check in with regulars',
      reason:
          '${_count(found.length, 'regular patient')} visited 3+ times but not in 6 months, with nothing booked.',
      rows: [
        for (final x in found)
          AdviceRow(
            title: _name(x.patientId),
            subtitle:
                '${x.count} visits · last seen ${_dayFormat.format(x.last)}',
            action: AdviceDo.message,
            patientId: x.patientId,
            message:
                'Hello ${_name(x.patientId)}, it has been a while since your last visit. '
                'Let us know if you would like to book a check-up.',
          ),
      ],
    );
  }

  void _notesUnfinished() {
    final notedVisits = s.notedVisitIds;
    if (notedVisits == null) return;
    final notedDays = s.notedPatientDayKeys ?? const <String>{};

    final missing = [
      for (final v in visits)
        if (v.status == VisitStatus.completed &&
            _daysAgo(v.scheduledStart) >= 2 &&
            _daysAgo(v.scheduledStart) <= 30 &&
            !notedVisits.contains(v.id) &&
            !notedDays.contains(
              '${v.patientId}@${queueDateKeyFor(v.scheduledStart)}',
            ))
          v,
    ]..sort((a, b) => b.scheduledStart.compareTo(a.scheduledStart));

    _add(
      AdviceKind.notesUnfinished,
      AdviceUrgency.soon,
      facts: [for (final v in missing) v.id],
      title: 'Finish consultation notes',
      reason:
          '${_count(missing.length, 'completed visit')} from 2+ days ago still '
          '${missing.length == 1 ? 'has' : 'have'} no note.',
      rows: [
        for (final v in missing)
          AdviceRow(
            title: _name(v.patientId),
            subtitle:
                '${_dayFormat.format(v.scheduledStart)} · ${_daysAgo(v.scheduledStart)} days ago',
            action: AdviceDo.openPatient,
            patientId: v.patientId,
            visitId: v.id,
          ),
      ],
    );
  }
}
