part of 'advisor_engine.dart';

extension _AdvisorPlanningRules on _Advisor {
  /// Weekday and hour slots where bookings are often missed.
  void _oftenMissedSlot() {
    final from = _plus(today, -90);
    final total = <(int, int), int>{};
    final missed = <(int, int), int>{};
    for (final v in visits) {
      final at = v.scheduledStart;
      if (at.isBefore(from) || !at.isBefore(today)) continue;
      if (v.status != VisitStatus.completed && v.status != VisitStatus.missed) {
        continue;
      }
      final slot = (at.weekday, at.hour);
      total[slot] = (total[slot] ?? 0) + 1;
      if (v.status == VisitStatus.missed) {
        missed[slot] = (missed[slot] ?? 0) + 1;
      }
    }
    final last = _plus(today, 7);
    final seen = <String>{};
    final rows = <AdviceRow>[];
    final facts = <String>[];
    String? first;
    var maxSamples = 8;
    for (final v in visits) {
      final at = v.scheduledStart;
      final slot = (at.weekday, at.hour);
      final n = total[slot] ?? 0;
      final m = missed[slot] ?? 0;
      if (v.status != VisitStatus.scheduled ||
          !at.isAfter(now) ||
          _dayOf(at).isAfter(last) ||
          n < 8 ||
          m * 10 < n * 3 ||
          !_active(v.patientId) ||
          !seen.add(v.patientId)) {
        continue;
      }
      if (n > maxSamples) maxSamples = n;
      final name = _name(v.patientId);
      final when = _whenFormat.format(at);
      first ??=
          '$m of $n bookings around '
          '${DateFormat('EEEE h a', 'en_US').format(at)} were missed.';
      facts.add('${queueDateKeyFor(at)}/${v.id}');
      rows.add(
        AdviceRow(
          title: name,
          subtitle: '$when · $m of $n missed at this time',
          action: AdviceDo.message,
          patientId: v.patientId,
          visitId: v.id,
          message: 'Hello $name, please confirm your appointment on $when.',
        ),
      );
    }
    _add(
      AdviceKind.oftenMissedSlot,
      AdviceUrgency.soon,
      facts: facts,
      title: 'Confirm often-missed times',
      reason: first ?? '',
      rows: rows,
      confidence: 0.5 + (maxSamples - 8) * 0.05,
    );
  }

  void _quietDay() {
    final candidates = <String>{...overdue.keys, ...stalled.keys};
    if (candidates.isEmpty) return;
    var working = 0;
    // Looks far enough ahead to skip closed days.
    for (var offset = 1; offset <= 14 && working < 3; offset++) {
      final day = _plus(today, offset);
      var open = 0;
      var booked = 0;
      for (final doctor in doctors) {
        final minutes = hours.openMinutes(doctor, day);
        if (minutes == 0) continue;
        open += minutes * hours.parallel;
        booked += _bookedMinutes(doctor, day);
      }
      if (open == 0) continue;
      working++;
      if (booked * 100 >= open * 40) continue;
      final when = _dayFormat.format(day);
      _add(
        AdviceKind.quietDay,
        AdviceUrgency.soon,
        facts: [queueDateKeyFor(day), ...candidates.take(_maxRows)],
        title: '$when is quiet',
        reason:
            'Only ${(booked * 100 / open).round()}% booked. '
            '${_count(candidates.length, 'patient')} '
            '${candidates.length == 1 ? 'is' : 'are'} due a visit.',
        rows: [
          for (final id in candidates.take(_maxRows))
            AdviceRow(
              title: _name(id),
              subtitle: overdue[id]?.text ?? stalled[id]!.label,
              action: AdviceDo.message,
              patientId: id,
              day: day,
              message:
                  'Hello ${_name(id)}, we have time on $when. Would you like '
                  'to book a visit?',
            ),
        ],
        confidence: _forecastConfidence(_scheduledOn(day)),
      );
      return;
    }
  }

  void _busyDay(Set<(String, DateTime)> congested) {
    for (final doctor in doctors) {
      // The next 7 working days with how full each is.
      final days = <(DateTime, double)>[];
      for (var offset = 1; offset <= 21 && days.length < 7; offset++) {
        final day = _plus(today, offset);
        final load = _load(doctor, day);
        if (load != null) days.add((day, load));
      }
      final busy = days
          .where(
            (d) =>
                d.$2 > 0.9 &&
                !d.$1.isAfter(_plus(today, 7)) &&
                !congested.contains((doctor, d.$1)),
          )
          .firstOrNull;
      final light = days.where((d) => d.$2 < 0.5).firstOrNull;
      if (busy == null || light == null) continue;
      final full = _dayFormat.format(busy.$1);
      final free = _dayFormat.format(light.$1);
      _add(
        AdviceKind.busyDay,
        AdviceUrgency.later,
        facts: [queueDateKeyFor(busy.$1), queueDateKeyFor(light.$1), doctor],
        title: '$full is nearly full${_forDoctor(doctor)}',
        reason:
            '${(busy.$2 * 100).round()}% booked, while $free is only '
            '${(light.$2 * 100).round()}% booked.',
        rows: [
          AdviceRow(
            title: 'Offer new bookings on $free',
            action: AdviceDo.openDay,
            day: light.$1,
          ),
        ],
        confidence: _forecastConfidence(_doctorVisitsOn(doctor, busy.$1)),
      );
    }
  }

  void _visitLength() {
    final found = <(String, TreatmentStat, int)>[];
    for (final e in learned.byTreatment.entries) {
      final stat = e.value;
      final minutes = (stat.actual + 4) ~/ 5 * 5;
      if (stat.actual - stat.booked < 10) continue;
      if ((hours.lengths[e.key] ?? 0) >= minutes) continue;
      found.add((e.key, stat, minutes));
    }
    found.sort(
      (a, b) =>
          (b.$2.actual - b.$2.booked).compareTo(a.$2.actual - a.$2.booked),
    );
    final maxSamples = found.fold<int>(
      kMinSamples,
      (m, e) => math.max(m, e.$2.samples),
    );
    _add(
      AdviceKind.visitLength,
      AdviceUrgency.later,
      facts: [for (final (name, _, minutes) in found) '$name/$minutes'],
      title: 'Book more time',
      reason: found.isEmpty
          ? ''
          : '${_capital(found.first.$1)} usually takes '
                '${found.first.$2.actual} min but '
                '${found.first.$2.booked} min is booked.',
      rows: [
        for (final (name, stat, minutes) in found)
          AdviceRow(
            title: '${_capital(name)}: $minutes min',
            subtitle: 'Takes ${stat.actual} min, booked ${stat.booked} min',
            action: AdviceDo.setLength,
            treatment: name,
            minutes: minutes,
          ),
      ],
      confidence: 0.5 + (maxSamples - kMinSamples) * 0.03,
    );
  }

  void _walkInHours() {
    final from = _plus(today, -28);
    final observed = <int, Set<String>>{};
    final counts = <(int, int), int>{};
    for (final q in queue) {
      final at = q.checkedInAt;
      if (at.isBefore(from) || !at.isBefore(today)) continue;
      (observed[at.weekday] ??= {}).add(queueDateKeyFor(at));
      if (q.isPrebooked) continue;
      counts[(at.weekday, at.hour)] = (counts[(at.weekday, at.hour)] ?? 0) + 1;
    }

    final found = <({DateTime start, int usual, int booked, int samples})>[];
    for (final e in counts.entries) {
      final (weekday, hour) = e.key;
      final weeks = observed[weekday]!.length;
      if (weeks < 2 || e.value < 3 * weeks) continue;
      for (var offset = 0; offset <= 7; offset++) {
        final day = _plus(today, offset);
        final start = DateTime(day.year, day.month, day.day, hour);
        if (day.weekday != weekday || !start.isAfter(now)) continue;
        final end = start.add(const Duration(hours: 1));
        final booked = _scheduledOn(day)
            .where(
              (v) =>
                  v.scheduledStart.isBefore(end) &&
                  v.scheduledEnd.isAfter(start),
            )
            .length;
        if (booked > 0) {
          found.add((
            start: start,
            usual: (e.value / weeks).round(),
            booked: booked,
            samples: e.value,
          ));
        }
        break;
      }
    }
    if (found.isEmpty) return;
    found.sort((a, b) => a.start.compareTo(b.start));
    final first = found.first;
    final maxSamples = found.fold<int>(6, (m, f) => math.max(m, f.samples));
    _add(
      AdviceKind.walkInHours,
      AdviceUrgency.later,
      facts: [
        for (final f in found) '${queueDateKeyFor(f.start)}/${f.start.hour}',
      ],
      title: 'Keep walk-in hours light',
      reason:
          'About ${first.usual} walk-ins usually arrive around '
          '${_timeFormat.format(first.start)} on that weekday.',
      rows: [
        for (final f in found)
          AdviceRow(
            title: _whenFormat.format(f.start),
            subtitle:
                'About ${f.usual} walk-ins expected, ${f.booked} already '
                'booked',
            action: AdviceDo.openDay,
            day: _dayOf(f.start),
          ),
      ],
      confidence: 0.5 + (maxSamples - 6) * 0.05,
    );
  }

  void _lateStart() {
    final from = _plus(today, -28);
    final firstStart = <(String, DateTime), DateTime>{};
    for (final q in queue) {
      final at = q.consultationStartedAt;
      if (at == null) continue;
      final key = (q.attendingDoctorUid, _dayOf(at));
      final known = firstStart[key];
      if (known == null || at.isBefore(known)) firstStart[key] = at;
    }
    for (final doctor in doctors) {
      final gaps = <int>[];
      for (var day = from; day.isBefore(today); day = _plus(day, 1)) {
        final started = firstStart[(doctor, day)];
        if (started == null) continue;
        final booked = (byDay[day] ?? const <Visit>[])
            .where(
              (v) =>
                  v.attendingDoctorUid == doctor &&
                  v.visitType == VisitType.clinic &&
                  v.status != VisitStatus.cancelled &&
                  v.status != VisitStatus.missed,
            )
            .firstOrNull;
        if (booked == null) continue;
        gaps.add(started.difference(booked.scheduledStart).inMinutes);
      }
      if (gaps.length < 8) continue;
      final late = median(gaps);
      if (late < 20) continue;
      _add(
        AdviceKind.lateStart,
        AdviceUrgency.later,
        facts: [doctor, '${late ~/ 10 * 10}'],
        title: 'Start bookings later${_forDoctor(doctor)}',
        reason:
            'Over ${gaps.length} days, the first patient was usually seen '
            '$late min after the first booked time.',
        rows: const [
          AdviceRow(title: 'Change clinic hours', action: AdviceDo.openHours),
        ],
        confidence: 0.5 + (gaps.length - 8) * 0.05,
      );
    }
  }

  void _homeRoute() {
    for (var offset = 0; offset <= 1; offset++) {
      final day = _plus(today, offset);
      for (final doctor in doctors) {
        final groups = <String>{};
        final stops = [
          for (final v in _scheduledOn(day))
            if (v.attendingDoctorUid == doctor &&
                v.visitType == VisitType.home &&
                v.latitude != null &&
                v.longitude != null &&
                groups.add(v.groupId ?? v.id))
              v,
        ];
        if (stops.length < 3) continue;

        final left = stops.sublist(1);
        final better = [stops.first];
        while (left.isNotEmpty) {
          final here = better.last;
          final next = left.reduce(
            (a, b) => _km(here, a) <= _km(here, b) ? a : b,
          );
          left.remove(next);
          better.add(next);
        }
        final was = _routeKm(stops), will = _routeKm(better);
        if (was - will < 3 || was - will < was * 0.2) continue;
        _add(
          AdviceKind.homeRoute,
          AdviceUrgency.later,
          facts: [queueDateKeyFor(day), for (final v in better) v.id],
          title: 'Reorder home visits${_forDoctor(doctor)}',
          reason:
              'Saves about ${(was - will).round()} km ${_dayWord(day)}: '
              '${was.round()} km becomes ${will.round()} km.',
          rows: [
            for (final (i, v) in better.indexed)
              AdviceRow(
                title: '${i + 1}. ${_name(v.patientId)}',
                subtitle: 'Booked ${_timeFormat.format(v.scheduledStart)}',
                action: AdviceDo.openDay,
                patientId: v.patientId,
                visitId: v.id,
                day: day,
              ),
          ],
        );
      }
    }
  }

  void _confirmHours() {
    if (hours.confirmed) return;
    _add(
      AdviceKind.confirmHours,
      AdviceUrgency.soon,
      facts: const [],
      title: 'Confirm your clinic hours',
      reason: 'They are guessed from past bookings until you confirm them.',
      rows: const [AdviceRow(title: 'Check hours', action: AdviceDo.openHours)],
    );
  }

  void _noBreak() {
    final rows = <AdviceRow>[];
    final facts = <String>[];
    final relevant = <Visit>[];
    var longestHours = 0.0;

    for (var offset = 0; offset <= 6; offset++) {
      final day = _plus(today, offset);
      for (final doctor in doctors) {
        final dayVisits =
            _doctorVisitsOn(doctor, day)
                .where(
                  (v) =>
                      offset > 0 ||
                      !v.scheduledStart
                          .add(Duration(minutes: learned.minutesFor(v, hours)))
                          .isBefore(now),
                )
                .toList()
              ..sort((a, b) => a.scheduledStart.compareTo(b.scheduledStart));
        if (dayVisits.length < 2) continue;

        DateTime? runStart;
        DateTime? runEnd;
        var runVisits = <Visit>[];

        void flushRun() {
          if (runStart == null || runEnd == null) return;
          final spanMin = runEnd.difference(runStart).inMinutes;
          if (spanMin >= 240) {
            final hrs = spanMin / 60;
            if (hrs > longestHours) longestHours = hrs;
            facts.add('$doctor@${queueDateKeyFor(day)}:${runStart.hour}');
            relevant.addAll(runVisits);
            rows.add(
              AdviceRow(
                title:
                    '${_capital(_dayWord(day))}: ${hrs.toStringAsFixed(hrs == hrs.roundToDouble() ? 0 : 1)} h straight${_forDoctor(doctor)}',
                subtitle:
                    '${_timeFormat.format(runStart)} to ${_timeFormat.format(runEnd)} (${runVisits.length} bookings)',
                action: AdviceDo.openDay,
                day: day,
              ),
            );
          }
        }

        for (final v in dayVisits) {
          final vStart = v.scheduledStart;
          final vEnd = vStart.add(Duration(minutes: learned.minutesFor(v, hours)));
          if (runStart == null) {
            runStart = vStart;
            runEnd = vEnd;
            runVisits = [v];
          } else if (vStart.difference(runEnd!).inMinutes < 5) {
            if (vEnd.isAfter(runEnd)) runEnd = vEnd;
            runVisits.add(v);
          } else {
            flushRun();
            runStart = vStart;
            runEnd = vEnd;
            runVisits = [v];
          }
        }
        flushRun();
      }
    }

    _add(
      AdviceKind.noBreak,
      AdviceUrgency.soon,
      facts: facts,
      title: 'Long stretch without a break',
      reason:
          '${_count(rows.length, 'stretch')} of 4+ hours booked back to back '
          '(up to ${longestHours.toStringAsFixed(1)} h).',
      rows: rows,
      confidence: _forecastConfidence(relevant),
    );
  }

  void _noTravelTime() {
    final rows = <AdviceRow>[];
    final facts = <String>[];
    var anyToday = false;

    for (var offset = 0; offset <= 6; offset++) {
      final day = _plus(today, offset);
      for (final doctor in doctors) {
        final dayVisits =
            _doctorVisitsOn(doctor, day)
                .where(
                  (v) =>
                      offset > 0 ||
                      v.scheduledStart
                          .add(Duration(minutes: v.durationMinutes))
                          .isAfter(now),
                )
                .toList()
              ..sort((a, b) => a.scheduledStart.compareTo(b.scheduledStart));
        for (var i = 0; i + 1 < dayVisits.length; i++) {
          final a = dayVisits[i];
          final b = dayVisits[i + 1];
          if (a.visitType != VisitType.home && b.visitType != VisitType.home) {
            continue;
          }
          final aEnd = a.scheduledStart.add(
            Duration(minutes: a.durationMinutes),
          );
          final gap = b.scheduledStart.difference(aEnd).inMinutes;
          if (gap > 0) continue;
          if (offset == 0) anyToday = true;
          final home = a.visitType == VisitType.home ? a : b;
          facts.add('${a.id}->${b.id}');
          rows.add(
            AdviceRow(
              title:
                  '${_name(home.patientId)} (${_capital(_dayWord(day))}, ${_timeFormat.format(home.scheduledStart)})',
              subtitle:
                  'Home visit has no gap next to ${_name(home == a ? b.patientId : a.patientId)}',
              action: AdviceDo.openDay,
              patientId: home.patientId,
              visitId: home.id,
              day: day,
            ),
          );
        }
      }
    }

    _add(
      AdviceKind.noTravelTime,
      anyToday ? AdviceUrgency.now : AdviceUrgency.soon,
      facts: facts,
      title: 'Add travel time for home visit',
      reason:
          '${_count(rows.length, 'home visit')} booked right next to another patient with no travel gap.',
      rows: rows,
    );
  }

  void _oneDoctorOverloaded() {
    if (doctors.length < 2) return;
    final rows = <AdviceRow>[];
    final facts = <String>[];
    final relevant = <Visit>[];
    var anyToday = false;

    for (var offset = 0; offset <= 6; offset++) {
      final day = _plus(today, offset);
      final stats =
          <({String doctor, int openMin, int bookedMin, List<Visit> visits})>[];
      for (final doctor in doctors) {
        final spans = hours.sessions(doctor, day);
        final openMin = spans.fold<int>(
          0,
          (sum, s) => sum + s.end.difference(s.start).inMinutes,
        );
        if (openMin <= 0) continue;
        final list = _doctorVisitsOn(doctor, day).toList();
        final bookedMin = list.fold<int>(
          0,
          (sum, v) => sum + learned.minutesFor(v, hours),
        );
        stats.add((
          doctor: doctor,
          openMin: openMin,
          bookedMin: bookedMin,
          visits: list,
        ));
      }
      if (stats.length < 2) continue;

      final busy = stats
          .where((d) => d.bookedMin >= d.openMin * 0.85)
          .toList()
        ..sort((a, b) => (b.bookedMin / b.openMin).compareTo(a.bookedMin / a.openMin));
      final free = stats
          .where(
            (d) =>
                d.openMin - d.bookedMin >= 60 &&
                d.bookedMin <= d.openMin * 0.5,
          )
          .toList()
        ..sort((a, b) => (b.openMin - b.bookedMin).compareTo(a.openMin - a.bookedMin));
      if (busy.isEmpty || free.isEmpty) continue;

      final topBusy = busy.first;
      final topFree = free.first;
      if (topBusy.doctor == topFree.doctor) continue;
      if (offset == 0) anyToday = true;

      final busyName = s.doctorNames[topBusy.doctor]?.trim().isNotEmpty == true
          ? s.doctorNames[topBusy.doctor]!.trim()
          : 'One doctor';
      final freeName = s.doctorNames[topFree.doctor]?.trim().isNotEmpty == true
          ? s.doctorNames[topFree.doctor]!.trim()
          : 'Another doctor';
      final pct = ((topBusy.bookedMin / topBusy.openMin) * 100).round();
      final freeMin = topFree.openMin - topFree.bookedMin;

      facts.add('${queueDateKeyFor(day)}:${topBusy.doctor}->${topFree.doctor}');
      relevant..addAll(topBusy.visits)..addAll(topFree.visits);
      rows.add(
        AdviceRow(
          title: '${_capital(_dayWord(day))}: $busyName $pct% full',
          subtitle: '$freeName has $freeMin min open',
          action: AdviceDo.openDay,
          day: day,
        ),
      );
    }

    _add(
      AdviceKind.oneDoctorOverloaded,
      anyToday ? AdviceUrgency.now : AdviceUrgency.soon,
      facts: facts,
      title: 'Balance bookings across doctors',
      reason:
          '${_count(rows.length, 'day')} where one doctor is nearly full while another is free.',
      rows: rows,
      confidence: _forecastConfidence(relevant),
    );
  }

  void _weekdayRunsLate() {
    const weekdayNames = [
      '',
      'Monday',
      'Tuesday',
      'Wednesday',
      'Thursday',
      'Friday',
      'Saturday',
      'Sunday',
    ];
    final from = _plus(today, -42);
    final rows = <AdviceRow>[];
    final facts = <String>[];
    var maxWeeks = 4;

    for (final doctor in doctors) {
      for (var weekday = 1; weekday <= 7; weekday++) {
        final overruns = <int>[];
        for (var day = from; day.isBefore(today); day = _plus(day, 1)) {
          if (day.weekday != weekday) continue;
          final dayVisits = [
            for (final v in byDay[day] ?? const <Visit>[])
              if (v.attendingDoctorUid == doctor &&
                  v.status != VisitStatus.cancelled &&
                  v.status != VisitStatus.missed)
                v,
          ];
          if (dayVisits.isEmpty) continue;
          int? worstOver;
          for (final v in dayVisits) {
            final entries = linked[v.id] ?? const <QueueEntry>[];
            for (final q in entries) {
              final end = q.completedAt;
              final start = q.consultationStartedAt;
              int? over;
              if (end != null) {
                final bookedEnd = v.scheduledStart.add(
                  Duration(minutes: v.durationMinutes),
                );
                over = end.difference(bookedEnd).inMinutes;
              } else if (start != null) {
                over = start.difference(v.scheduledStart).inMinutes;
              }
              if (over != null && (worstOver == null || over > worstOver)) {
                worstOver = over;
              }
            }
          }
          if (worstOver != null && worstOver >= 20) {
            overruns.add(worstOver);
          }
        }
        if (overruns.length < 4) continue;
        if (overruns.length > maxWeeks) maxWeeks = overruns.length;

        final typical = median(overruns);
        var nextDay = today;
        while (nextDay.weekday != weekday) {
          nextDay = _plus(nextDay, 1);
        }
        facts.add('$doctor:w$weekday:${overruns.length}');
        rows.add(
          AdviceRow(
            title: '${weekdayNames[weekday]}s${_forDoctor(doctor)}',
            subtitle:
                'Ran ${overruns.length} of the last 6 weeks $typical min over',
            action: AdviceDo.openDay,
            day: nextDay,
          ),
        );
      }
    }

    _add(
      AdviceKind.weekdayRunsLate,
      AdviceUrgency.later,
      facts: facts,
      title: 'One weekday keeps running late',
      reason:
          '${_count(rows.length, 'weekday')} ran 20+ min over in at least 4 of the last 6 weeks.',
      rows: rows,
      confidence: 0.5 + (maxWeeks - 4) * 0.1,
    );
  }
}
