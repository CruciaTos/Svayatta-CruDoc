part of 'advisor_engine.dart';

extension _AdvisorScheduleRules on _Advisor {
  /// Returns the doctor days that got a card.
  Set<(String, DateTime)> _congestion() {
    final found = <(String, DateTime)>{};
    for (var offset = 0; offset <= 7; offset++) {
      final day = _plus(today, offset);
      for (final doctor in doctors) {
        if (_blocks(doctor, day).isEmpty) continue;
        final plan = planReschedule(
          day: day,
          now: now,
          doctorUid: doctor,
          hours: hours,
          dayBlocks: (d) => _blocks(doctor, d),
        );
        if (plan == null || plan.worstAfter >= plan.worstBefore) {
          if (_crowded(doctor, day)) found.add((doctor, day));
          continue;
        }

        final rows = <AdviceRow>[];
        for (final move in plan.moves) {
          // A group is never split by the row cap.
          if (rows.length + move.block.visitIds.length > _maxRows) continue;
          for (final id in move.block.visitIds) {
            final v = byId[id]!;
            final name = _name(v.patientId);
            final sameDay = _dayOf(move.to) == _dayOf(v.scheduledStart);
            rows.add(
              AdviceRow(
                title: name,
                subtitle:
                    '${_timeFormat.format(v.scheduledStart)} to '
                    '${(sameDay ? _timeFormat : _whenFormat).format(move.to)}',
                action: AdviceDo.move,
                patientId: v.patientId,
                visitId: id,
                moveTo: move.to,
                message:
                    'Hello $name, your appointment has been moved from '
                    '${_whenFormat.format(v.scheduledStart)} to '
                    '${_whenFormat.format(move.to)}.',
              ),
            );
          }
        }
        final drop =
            'longest wait drops from ${plan.worstBefore} to '
            '${plan.worstAfter} min.';
        _add(
          AdviceKind.congestion,
          day == today ? AdviceUrgency.now : AdviceUrgency.soon,
          facts: [
            queueDateKeyFor(day),
            doctor,
            for (final r in rows) r.visitId!,
          ],
          title: 'Move ${_count(rows.length, 'patient')}${_forDoctor(doctor)}',
          reason: day == today
              ? _capital(drop)
              : '${_capital(_dayWord(day))}: $drop',
          rows: rows,
          confidence: _forecastConfidence(_doctorVisitsOn(doctor, day)),
        );
        if (rows.isNotEmpty) found.add((doctor, day));
      }
    }
    return found;
  }

  /// Too crowded and nothing can be moved: say so, and leave it to the doctor.
  bool _crowded(String doctor, DateTime day) {
    final isToday = day == today;
    final blocks = _blocks(doctor, day);
    // With someone inside today, the running late card says it already.
    if (isToday && blocks.any((b) => b.startedAt != null)) return false;
    final expected = forecast(
      blocks,
      chairs: hours.parallel,
      now: isToday ? now : null,
    );
    if (expected.worst <= kWaitLimitMinutes) return false;

    final rows = <AdviceRow>[];
    var waiting = 0;
    for (final MapEntry(key: block, value: start) in expected.starts.entries) {
      if (expected.waits[block]! <= kWaitLimitMinutes) continue;
      for (final id in block.visitIds) {
        final v = byId[id]!;
        final name = _name(v.patientId);
        waiting++;
        final about = _timeFormat.format(_upToFive(start));
        rows.add(
          AdviceRow(
            title: name,
            subtitle:
                'Booked ${_timeFormat.format(v.scheduledStart)}, '
                'expected about $about',
            action: isToday ? AdviceDo.message : AdviceDo.openDay,
            patientId: v.patientId,
            visitId: id,
            day: day,
            message: isToday
                ? 'Hello $name, we are busy today and expect to see you '
                      'around $about.'
                : null,
          ),
        );
      }
    }
    if (rows.isEmpty) return false;
    final worst = _nearestFive(expected.worst);
    _add(
      AdviceKind.congestion,
      isToday ? AdviceUrgency.now : AdviceUrgency.soon,
      facts: [
        queueDateKeyFor(day),
        doctor,
        'crowded',
        for (final r in rows) r.visitId!,
      ],
      title: '${_count(waiting, 'patient')} will wait${_forDoctor(doctor)}',
      reason:
          'Up to $worst min ${_dayWord(day)}, and no appointment can be moved. '
          'Your call.',
      rows: rows,
      confidence: _forecastConfidence(_doctorVisitsOn(doctor, day)),
    );
    return true;
  }

  void _runningLate() {
    for (final doctor in doctors) {
      final blocks = _blocks(doctor, today);
      if (!blocks.any((b) => b.startedAt != null)) continue;
      final day = forecast(blocks, chairs: hours.parallel, now: now);
      final rows = <AdviceRow>[];
      int? first;
      for (final block in day.starts.keys) {
        final wait = day.waits[block]!;
        if (block.startedAt != null || wait <= kWaitLimitMinutes) continue;
        first ??= _nearestFive(wait);
        for (final id in block.visitIds) {
          if (rows.length >= 5) break;
          final v = byId[id]!;
          final name = _name(v.patientId);
          rows.add(
            AdviceRow(
              title: name,
              subtitle: 'Booked ${_timeFormat.format(v.scheduledStart)}',
              action: AdviceDo.message,
              patientId: v.patientId,
              visitId: id,
              message:
                  'Hello $name, we are running about ${_nearestFive(wait)} '
                  'minutes late today.',
            ),
          );
        }
      }
      _add(
        AdviceKind.runningLate,
        AdviceUrgency.now,
        facts: [
          queueDateKeyFor(today),
          doctor,
          for (final r in rows) r.visitId!,
        ],
        title: 'Running late${_forDoctor(doctor)}',
        reason: 'The next patient could wait about $first min.',
        rows: rows,
        confidence: _forecastConfidence(_doctorVisitsOn(doctor, today)),
      );
    }
  }

  /// Patients here today who have waited too long. The doctor decides.
  void _longWait() {
    final found = <(QueueEntry, int, int?)>[];
    for (final q in queue) {
      final id = q.patientId;
      if (q.status != QueueStatus.waiting ||
          q.queueDate != queueDateKeyFor(today) ||
          !hasArrived(q, now)) {
        continue;
      }
      final waited = now.difference(q.checkedInAt).inMinutes;
      final age = id == null ? null : s.patients[id]?.age;
      final frail = age != null && (age >= 70 || age <= 5);
      if (waited < (frail ? _frailWaitMinutes : _longWaitMinutes)) continue;
      found.add((q, waited, frail ? age : null));
    }
    if (found.isEmpty) return;
    // The old and the very young first, then the longest wait.
    found.sort((a, b) {
      final c = (a.$3 == null ? 1 : 0).compareTo(b.$3 == null ? 1 : 0);
      return c != 0 ? c : b.$2.compareTo(a.$2);
    });
    String who(QueueEntry q) =>
        q.patientId == null ? (q.walkInName ?? 'Walk-in') : _name(q.patientId!);
    final (first, waited, age) = found.first;
    _add(
      AdviceKind.longWait,
      AdviceUrgency.now,
      facts: [queueDateKeyFor(today), for (final f in found) f.$1.id],
      title: found.length == 1
          ? '${who(first)} has waited $waited min'
          : '${found.length} patients are waiting too long',
      reason: age == null
          ? 'Longest wait $waited min. See them next?'
          : 'Age $age, waiting $waited min. See them next?',
      rows: [
        for (final (q, waited, age) in found)
          if (q.patientId != null)
            AdviceRow(
              title: who(q),
              subtitle:
                  '${age == null ? '' : 'Age $age · '}waiting $waited min',
              action: AdviceDo.openPatient,
              patientId: q.patientId,
              visitId: q.linkedVisitId,
            )
          else
            AdviceRow(
              title: who(q),
              subtitle: 'Walk-in · waiting $waited min',
              action: AdviceDo.openDay,
              day: today,
            ),
      ],
    );
  }

  /// Today's bookings will not fit before closing.
  void _pastClosing() {
    if (!hours.confirmed) return;
    for (final doctor in doctors) {
      final open = hours.sessions(doctor, today);
      if (open.isEmpty) continue;
      final closing = open.last.end;
      if (!now.isBefore(closing)) continue;
      final blocks = _blocks(doctor, today);
      final expected = forecast(blocks, chairs: hours.parallel, now: now);
      var finish = closing;
      final rows = <AdviceRow>[];
      for (final MapEntry(key: block, value: start)
          in expected.starts.entries) {
        final end = start.add(Duration(minutes: block.minutes));
        if (!end.isAfter(closing)) continue;
        if (end.isAfter(finish)) finish = end;
        for (final id in block.visitIds) {
          final v = byId[id]!;
          rows.add(
            AdviceRow(
              title: _name(v.patientId),
              subtitle:
                  'Expected about ${_timeFormat.format(_upToFive(start))}',
              action: AdviceDo.openPatient,
              patientId: v.patientId,
              visitId: id,
            ),
          );
        }
      }
      final over = finish.difference(closing).inMinutes;
      if (over < _pastClosingMinutes) continue;
      _add(
        AdviceKind.pastClosing,
        AdviceUrgency.now,
        facts: [queueDateKeyFor(today), doctor],
        title: 'You will finish late${_forDoctor(doctor)}',
        reason:
            'About ${_timeFormat.format(_upToFive(finish))}, $over min past '
            'closing. Hold new walk-ins?',
        rows: rows,
        confidence: _forecastConfidence(_doctorVisitsOn(doctor, today)),
      );
    }
  }

  /// Past visits nobody marked done or missed.
  void _unclosed() {
    final from = _plus(today, -14);
    final open = [
      for (final v in visits)
        if (v.status == VisitStatus.scheduled &&
            v.scheduledStart.isBefore(today) &&
            !v.scheduledStart.isBefore(from))
          v,
    ].reversed.toList();
    if (open.isEmpty) return;
    _add(
      AdviceKind.unclosed,
      AdviceUrgency.later,
      facts: [for (final v in open.take(_maxRows)) v.id, '${open.length}'],
      title: '${_count(open.length, 'visit')} never closed',
      reason:
          'Mark them done or missed. Waiting estimates and dues depend on it.',
      rows: [
        for (final v in open)
          AdviceRow(
            title: _name(v.patientId),
            subtitle: _whenFormat.format(v.scheduledStart),
            action: AdviceDo.openDay,
            patientId: v.patientId,
            visitId: v.id,
            day: _dayOf(v.scheduledStart),
          ),
      ],
    );
  }

  void _freedSlot() {
    final notice = now.add(const Duration(hours: 1));
    final slots = <(String, DateTime), Visit>{};
    for (final v in visits) {
      if (v.status != VisitStatus.cancelled ||
          !v.scheduledStart.isAfter(notice) ||
          _dayOf(v.scheduledStart).isAfter(_plus(today, 2))) {
        continue;
      }
      final taken = visits.any(
        (o) =>
            o.attendingDoctorUid == v.attendingDoctorUid &&
            (o.status == VisitStatus.scheduled ||
                o.status == VisitStatus.completed) &&
            o.overlapsWith(v),
      );
      if (!taken) {
        slots.putIfAbsent((v.attendingDoctorUid, v.scheduledStart), () => v);
      }
    }

    final rows = <AdviceRow>[];
    final facts = <String>[];
    final offered = <String>{};
    final used = <Visit>[];
    for (final slot in slots.values) {
      final last = _plus(_dayOf(slot.scheduledStart), 7);
      var found = 0;
      for (final v in visits) {
        if (found == 3) break;
        if (v.status != VisitStatus.scheduled ||
            v.attendingDoctorUid != slot.attendingDoctorUid ||
            v.visitType != VisitType.clinic ||
            (v.groupId?.isNotEmpty ?? false) ||
            v.patientId == slot.patientId ||
            !v.scheduledStart.isAfter(slot.scheduledStart) ||
            _dayOf(v.scheduledStart).isAfter(last) ||
            linked.containsKey(v.id) ||
            learned.minutesFor(v, hours) > slot.durationMinutes ||
            !offered.add(v.patientId)) {
          continue;
        }
        found++;
        final name = _name(v.patientId);
        rows.add(
          AdviceRow(
            title: name,
            subtitle:
                '${_whenFormat.format(v.scheduledStart)} to '
                '${_whenFormat.format(slot.scheduledStart)}'
                '${_forDoctor(v.attendingDoctorUid)}',
            action: AdviceDo.move,
            patientId: v.patientId,
            visitId: v.id,
            moveTo: slot.scheduledStart,
            message:
                'Hello $name, an earlier slot is free on '
                '${_whenFormat.format(slot.scheduledStart)}. '
                'Would you like it?',
          ),
        );
        facts.add('${slot.id}>${v.id}');
      }
      if (found > 0) used.add(slot);
    }
    if (used.isEmpty) return;
    final first = used
        .map((v) => v.scheduledStart)
        .reduce((a, b) => a.isBefore(b) ? a : b);
    _add(
      AdviceKind.freedSlot,
      _dayOf(first) == today ? AdviceUrgency.now : AdviceUrgency.soon,
      facts: [queueDateKeyFor(first), ...facts],
      title: used.length == 1
          ? 'Fill the free slot'
          : 'Fill ${used.length} free slots',
      reason: used.length == 1
          ? 'A visit at ${_timeFormat.format(first)} '
                '${_dayWord(_dayOf(first))} was cancelled and the time is '
                'still free.'
          : '${used.length} cancelled times are still free.',
      rows: rows,
    );
  }

  void _noShowRisk() {
    final missed = <String, int>{};
    for (final v in visits) {
      if (v.status == VisitStatus.missed) {
        missed[v.patientId] = (missed[v.patientId] ?? 0) + 1;
      }
    }
    final risky = [
      for (final v in _next48Hours())
        if ((missed[v.patientId] ?? 0) >= 2) v,
    ];
    final maxMissed = risky.fold<int>(
      2,
      (m, v) => math.max(m, missed[v.patientId] ?? 0),
    );
    _add(
      AdviceKind.noShowRisk,
      AdviceUrgency.soon,
      facts: [
        for (final v in risky) '${queueDateKeyFor(v.scheduledStart)}/${v.id}',
      ],
      title: 'Confirm before the visit',
      reason:
          '${_count(risky.length, 'patient')} coming soon missed 2 or more '
          'visits before.',
      rows: [
        for (final v in risky)
          AdviceRow(
            title: _name(v.patientId),
            subtitle:
                'Missed ${missed[v.patientId]}, next '
                '${_whenFormat.format(v.scheduledStart)}',
            action: AdviceDo.message,
            patientId: v.patientId,
            visitId: v.id,
            message:
                'Hello ${_name(v.patientId)}, please confirm your '
                'appointment on ${_whenFormat.format(v.scheduledStart)}.',
          ),
      ],
      confidence: 0.5 + (maxMissed - 2) * 0.15,
    );
  }

  void _consultationRunningLong() {
    final todayKey = queueDateKeyFor(today);
    final rows = <AdviceRow>[];
    final facts = <String>[];
    var worstOver = 0;

    for (final q in queue) {
      if (q.queueDate != todayKey ||
          q.status != QueueStatus.inConsultation ||
          q.consultationStartedAt == null) {
        continue;
      }
      final doctor = q.attendingDoctorUid;
      final hasWaiting =
          queue.any(
            (other) =>
                other.id != q.id &&
                other.queueDate == todayKey &&
                other.attendingDoctorUid == doctor &&
                (other.status == QueueStatus.waiting ||
                    other.status == QueueStatus.called),
          ) ||
          _scheduledOn(today).any((v) {
            if (v.attendingDoctorUid != doctor || v.id == q.linkedVisitId) {
              return false;
            }
            final qList = linked[v.id];
            if (qList == null || qList.isEmpty) return true;
            return qList.any(
              (e) =>
                  e.status == QueueStatus.waiting ||
                  e.status == QueueStatus.called,
            );
          });
      if (!hasWaiting) continue;

      final v = q.linkedVisitId == null ? null : byId[q.linkedVisitId!];
      final usual = v != null
          ? learned.minutesFor(v, hours)
          : (learned.byTreatment[treatmentKey(q.reason)]?.actual ??
                hours.lengths[treatmentKey(q.reason)] ??
                kWalkInMinutes);
      if (usual < 5) continue;

      final elapsed = now.difference(q.consultationStartedAt!).inMinutes;
      if (elapsed <= usual * 2) continue;

      worstOver = math.max(worstOver, elapsed - usual);
      facts.add('${q.id}@$elapsed');
      rows.add(
        AdviceRow(
          title: _queueName(q),
          subtitle: '$elapsed min in chair (usually $usual min)${_forDoctor(doctor)}',
          action: q.patientId != null && q.patientId!.isNotEmpty
              ? AdviceDo.openPatient
              : AdviceDo.openTab,
          patientId: q.patientId,
          visitId: v?.id,
          target: q.patientId != null && q.patientId!.isNotEmpty
              ? null
              : AdviceTarget.queue,
        ),
      );
    }

    _add(
      AdviceKind.consultationRunningLong,
      AdviceUrgency.now,
      facts: facts,
      title: 'Consultation running over',
      reason:
          '${_count(rows.length, 'consultation')} ${rows.length == 1 ? 'is' : 'are'} '
          'past twice the usual length with a patient waiting ($worstOver min over).',
      rows: rows,
    );
  }

  void _skippedTokenForgotten() {
    final todayKey = queueDateKeyFor(today);
    final forgotten = [
      for (final q in queue)
        if (q.queueDate == todayKey &&
            q.status == QueueStatus.skipped &&
            now.difference(q.updatedAt).inMinutes >= 20)
          q,
    ]..sort((a, b) => a.updatedAt.compareTo(b.updatedAt));

    _add(
      AdviceKind.skippedTokenForgotten,
      AdviceUrgency.now,
      facts: [for (final q in forgotten) q.id],
      title: 'Skipped token waiting',
      reason:
          '${_count(forgotten.length, 'skipped token')} '
          '${forgotten.length == 1 ? 'has' : 'have'} not been recalled for 20+ min.',
      rows: [
        for (final q in forgotten)
          AdviceRow(
            title: '#${q.tokenNumber} · ${_queueName(q)}',
            subtitle:
                'Skipped ${now.difference(q.updatedAt).inMinutes} min ago',
            action: AdviceDo.openTab,
            patientId: q.patientId,
            target: AdviceTarget.queue,
            refId: q.id,
          ),
      ],
    );
  }

  void _repeatCanceller() {
    final from = _plus(today, -90);
    final cancels = <String, int>{};
    for (final v in visits) {
      if (v.status == VisitStatus.cancelled &&
          !v.scheduledStart.isBefore(from) &&
          !v.scheduledStart.isAfter(_plus(today, 1))) {
        cancels[v.patientId] = (cancels[v.patientId] ?? 0) + 1;
      }
    }

    final nextByPatient = <String, Visit>{};
    for (final v in visits) {
      if (v.status == VisitStatus.scheduled &&
          !v.scheduledStart.isBefore(today) &&
          (cancels[v.patientId] ?? 0) >= 3) {
        nextByPatient.putIfAbsent(v.patientId, () => v);
      }
    }

    final found = nextByPatient.values.toList()
      ..sort((a, b) => a.scheduledStart.compareTo(b.scheduledStart));
    final maxCancels = found.fold<int>(
      3,
      (m, v) => math.max(m, cancels[v.patientId] ?? 0),
    );

    _add(
      AdviceKind.repeatCanceller,
      AdviceUrgency.soon,
      facts: [
        for (final v in found) '${v.patientId}:${cancels[v.patientId]}/${v.id}',
      ],
      title: 'Confirm repeat cancellers',
      reason:
          '${_count(found.length, 'patient')} cancelled 3+ visits in 90 days '
          'and ${found.length == 1 ? 'has' : 'have'} a new booking.',
      rows: [
        for (final v in found)
          AdviceRow(
            title: _name(v.patientId),
            subtitle:
                'Cancelled ${cancels[v.patientId]} times · Next ${_whenFormat.format(v.scheduledStart)}',
            action: AdviceDo.message,
            patientId: v.patientId,
            visitId: v.id,
            message:
                'Hello ${_name(v.patientId)}, just checking you are still good '
                'for ${_whenFormat.format(v.scheduledStart)}.',
          ),
      ],
      confidence: 0.5 + (maxCancels - 3) * 0.1,
    );
  }
}
