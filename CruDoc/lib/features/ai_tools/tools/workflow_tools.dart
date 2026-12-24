import 'package:doctor_management_app/core/clinic/clinic_permission.dart';
import 'package:doctor_management_app/core/errors/queue_exceptions.dart';
import 'package:doctor_management_app/core/errors/visit_exceptions.dart';
import 'package:doctor_management_app/core/providers/specialty_provider.dart';
import 'package:doctor_management_app/features/advisor/data/advisor_providers.dart';
import 'package:doctor_management_app/features/advisor/data/working_hours_repository.dart';
import 'package:doctor_management_app/features/advisor/domain/advisor_models.dart';
import 'package:doctor_management_app/features/advisor/domain/working_hours.dart';
import 'package:doctor_management_app/features/ai_tools/core/ai_tool.dart';
import 'package:doctor_management_app/features/appointments/data/followup_ask_service.dart';
import 'package:doctor_management_app/features/appointments/data/model/visits_model.dart';
import 'package:doctor_management_app/features/appointments/data/providers/visit_providers.dart';
import 'package:doctor_management_app/features/dashboard/data/providers/doctor_identity_provider.dart';
import 'package:doctor_management_app/features/queue/data/provider/queue_providers.dart';
import 'package:doctor_management_app/features/revenue/data/providers/revenue_providers.dart';
import 'package:doctor_management_app/features/revenue/domain/revenue_tags.dart';
import 'package:doctor_management_app/features/subscription/data/doctor_subscription_service.dart';

const int _maxRows = 15;
const _weekdays = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];

String? _s(Object? v) {
  if (v is! String) return null;
  final t = v.trim();
  return t.isEmpty ? null : t;
}

double? _n(Object? v) {
  if (v is num) return v.toDouble();
  if (v is String) return double.tryParse(v.trim());
  return null;
}

String _two(int n) => n.toString().padLeft(2, '0');
String _ymd(DateTime d) => '${d.year}-${_two(d.month)}-${_two(d.day)}';
String _hm(int m) => '${_two(m ~/ 60)}:${_two(m % 60)}';

String _rupees(double v) {
  final whole = v == v.roundToDouble();
  return '₹${whole ? v.round().toString() : v.toStringAsFixed(2)}';
}

/// "09:30" to minutes from midnight; null when it is not a time.
int? _minutes(Object? v) {
  final t = _s(v);
  if (t == null) return null;
  final m = RegExp(r'^(\d{1,2}):(\d{2})$').firstMatch(t);
  if (m == null) return null;
  final h = int.parse(m.group(1)!);
  final min = int.parse(m.group(2)!);
  if (h > 24 || min > 59 || (h == 24 && min > 0)) return null;
  return h * 60 + min;
}

AiToolResult _fail(Object e) {
  if (e is QueueAlreadyServingException) {
    return AiToolResult.error(
      'Another patient is already being served. Finish or cancel that '
      'consultation first.',
    );
  }
  if (e is QueueException) return AiToolResult.error(e.message);
  if (e is VisitException) return AiToolResult.error(e.message);
  return AiToolResult.error('Could not complete that: $e');
}

/// Visit rows of one advisor kind, with the patient they are about.
AiToolResult _adviceRows(AiToolContext ctx, AdviceKind kind) {
  final rows = <Map<String, Object?>>[];
  var total = 0;
  for (final a in ctx.read(adviceProvider)) {
    if (a.kind != kind) continue;
    for (final r in a.rows) {
      total++;
      if (rows.length >= _maxRows) continue;
      rows.add({
        if (r.visitId != null) 'visitId': r.visitId,
        if (r.patientId != null) 'patientId': r.patientId,
        'patientName': r.title,
        'when': r.subtitle,
      });
    }
  }
  return AiToolResult.ok({
    'count': total,
    'visits': rows,
    if (total > rows.length) 'moreNotShown': total - rows.length,
  });
}

Future<void> _saveHours(AiToolContext ctx, WorkingHours hours) async {
  await WorkingHoursRepository.instance.save(hours);
  ctx.refresh(savedHoursProvider);
}

/// Tools that finish the clinic's "suggestions" tasks: missing charges,
/// unfinished notes, unclosed visits, plan, hours, queue and booking fixes.
List<AiTool> workflowTools() => [
  AiTool(
    name: 'list_unbilled_visits',
    description:
        'Finished visits that have no charge or payment recorded yet (the '
        '"Add missing charges" suggestion). Use to see what money was '
        'forgotten; then ask the person the amount and call add_visit_charge '
        'with the visitId.',
    group: AiToolGroup.billing,
    risk: AiToolRisk.read,
    permission: ClinicPermission.revenue,
    run: (ctx, args) async => _adviceRows(ctx, AdviceKind.unbilled),
  ),
  AiTool(
    name: 'add_visit_charge',
    description:
        'Record the fee of a finished visit that has no charge yet, as money '
        'received. Get visitId from list_unbilled_visits and ask the person '
        'the amount; never guess it. Mode (cash, upi, card...) is optional.',
    group: AiToolGroup.billing,
    risk: AiToolRisk.confirm,
    permission: ClinicPermission.billing,
    params: {
      'visitId': const AiParam.string('Visit id'),
      'amount': const AiParam.number('Amount in rupees', min: 0),
      'description': const AiParam.string(
        'Short note, e.g. "Scaling"',
        required: false,
      ),
      'mode': AiParam.enumOf(
        [for (final m in PaymentMode.values) m.value],
        'How it was paid',
        required: false,
      ),
      'patientName': const AiParam.string(
        'Patient name, for the confirm card',
        required: false,
      ),
    },
    confirmText: (a) {
      final amt = _n(a['amount']) ?? 0;
      final who = _s(a['patientName']);
      return 'Add ${_rupees(amt)} charge to this visit'
          '${who == null ? '' : ' ($who)'}?';
    },
    run: (ctx, args) async {
      final visitId = _s(args['visitId']);
      if (visitId == null) return AiToolResult.error('visitId is required.');
      final amount = _n(args['amount']);
      if (amount == null || amount <= 0) {
        return AiToolResult.error('amount must be above zero.');
      }
      final modeRaw = _s(args['mode']);
      final mode = modeRaw == null ? null : PaymentMode.fromValue(modeRaw);
      final visits = ctx.read(visitRepositoryProvider);
      final revenue = ctx.read(revenueRepositoryProvider);
      try {
        final v = await visits.getVisit(visitId);
        if (v == null || v.isDeleted) {
          return AiToolResult.error('No visit with that id.');
        }
        if (v.isPaid) {
          return AiToolResult.error('This visit already has a charge.');
        }
        final entryId = await visits.recordPayment(
          visitId,
          amount: amount,
          mode: mode,
          note: _s(args['description']),
        );
        return AiToolResult.ok(
          {
            'visitId': visitId,
            'entryId': entryId,
            'recorded': amount,
            'currency': 'INR',
          },
          summary: '${_rupees(amount)} charge added',
          undo: () async {
            await revenue.softDeleteRevenueEntry(entryId);
            await visits.updateVisit(visitId, {
              'isPaid': false,
              'amountCharged': null,
            });
          },
        );
      } catch (e) {
        return _fail(e);
      }
    },
  ),
  AiTool(
    name: 'list_unfinished_notes',
    description:
        'Completed visits from 2 or more days ago that still have no '
        'consultation note (the "Finish consultation notes" suggestion). Use '
        'to see which patients need notes; open_patient to write them.',
    group: AiToolGroup.clinical,
    risk: AiToolRisk.read,
    permission: ClinicPermission.clinicalView,
    run: (ctx, args) async => _adviceRows(ctx, AdviceKind.notesUnfinished),
  ),
  AiTool(
    name: 'list_unclosed_visits',
    description:
        'Past appointments (last 14 days) still marked scheduled, that nobody '
        'closed. Close each with set_appointment_status (done or missed).',
    group: AiToolGroup.appointments,
    risk: AiToolRisk.read,
    permission: ClinicPermission.schedule,
    run: (ctx, args) async => _adviceRows(ctx, AdviceKind.unclosed),
  ),
  AiTool(
    name: 'get_plan_status',
    description:
        "The clinic's CruDoc subscription: plan name, whether it has "
        'expired, the expiry date and days left. Use when asked about the '
        'plan or renewal. To renew, open_screen the subscription screen; '
        'never take payment here.',
    group: AiToolGroup.core,
    risk: AiToolRisk.read,
    run: (ctx, args) async {
      try {
        final info = await ctx.read(subscriptionInfoProvider.future);
        return AiToolResult.ok({
          'plan': info.planName,
          'status': info.doctorStatus,
          'expired': info.isExpired,
          'cancelled': info.isCancelled,
          if (info.expiresDate != null) 'expiresOn': _ymd(info.expiresDate!),
          if (info.daysRemaining != null) 'daysLeft': info.daysRemaining,
          'paidModulesAvailable': [
            for (final m in info.purchasableModules) m.moduleKey,
          ],
        });
      } catch (e) {
        return AiToolResult.error('Could not read the plan: $e');
      }
    },
  ),
  AiTool(
    name: 'request_plan_upgrade',
    description:
        'Send the Svayatta team a request to add paid modules to this plan. '
        'It only sends a request; it takes no payment and starts no '
        'checkout. Module keys come from get_plan_status '
        '(paidModulesAvailable). To pay or renew, open_screen the '
        'subscription screen instead.',
    group: AiToolGroup.core,
    risk: AiToolRisk.confirm,
    params: const {
      'modules': AiParam.list(
        AiParam.string('Module key'),
        'Module keys to request',
      ),
    },
    confirmText: (a) {
      final m = a['modules'] is List ? (a['modules'] as List).length : 0;
      return 'Send a request to add $m module${m == 1 ? '' : 's'} to your '
          'plan?';
    },
    run: (ctx, args) async {
      final raw = args['modules'];
      final keys = <String>{
        if (raw is List)
          for (final k in raw)
            if (_s(k) != null) _s(k)!.toLowerCase(),
      };
      if (keys.isEmpty) return AiToolResult.error('Name at least one module.');
      try {
        final info = await ctx.read(subscriptionInfoProvider.future);
        final offered = {
          for (final m in info.purchasableModules) m.moduleKey.toLowerCase(): m,
        };
        final unknown = [
          for (final k in keys)
            if (!offered.containsKey(k)) k,
        ];
        if (unknown.isNotEmpty) {
          return AiToolResult.error(
            'Not available to request: ${unknown.join(', ')}.',
            data: {'available': offered.keys.toList()},
          );
        }
        final total = keys.fold<double>(
          0,
          (sum, k) => sum + offered[k]!.monthlyPriceInr,
        );
        await DoctorSubscriptionService().submitUpgradeRequest(
          requestedModules: keys.toList(),
          totalMonthlyPrice: total,
          currentPlan: info.planName,
        );
        return AiToolResult.ok({
          'requested': keys.toList(),
          'monthlyTotal': total,
          'currency': 'INR',
        }, summary: 'Upgrade request sent');
      } catch (e) {
        return AiToolResult.error('Could not send the request: $e');
      }
    },
  ),
  AiTool(
    name: 'set_working_hours',
    description:
        'Set the clinic sittings for one weekday, e.g. Monday 09:00-13:00 and '
        '17:00-20:00. Pass an empty sittings list to make it a day off. This '
        'also confirms the hours (no longer guessed). Check get_working_hours '
        'first. Optional patientsAtOnce sets how many patients one doctor '
        'sees at the same time.',
    group: AiToolGroup.appointments,
    risk: AiToolRisk.write,
    permission: ClinicPermission.schedule,
    params: {
      'weekday': AiParam.enumOf(_weekdays, 'Weekday'),
      'sittings': AiParam.list(
        AiParam.object({
          'start': const AiParam.time('Sitting start'),
          'end': const AiParam.time('Sitting end'),
        }, 'One sitting'),
        'Sittings that day; empty for a day off',
      ),
      'patientsAtOnce': const AiParam.integer(
        'Patients seen at the same time',
        required: false,
        min: 1,
        max: 10,
      ),
    },
    run: (ctx, args) async {
      final h = ctx.read(workingHoursProvider);
      if (h == null) return AiToolResult.error('Hours are still loading.');
      final idx = _weekdays.indexOf(_s(args['weekday']) ?? '');
      if (idx < 0) return AiToolResult.error('Pick a weekday, Mon to Sun.');
      final raw = args['sittings'];
      if (raw is! List) {
        return AiToolResult.error('sittings must be a list (empty for off).');
      }
      final spans = <HoursSpan>[];
      for (final r in raw) {
        if (r is! Map) continue;
        final a = _minutes(r['start']);
        final b = _minutes(r['end']);
        if (a == null || b == null || b <= a) {
          return AiToolResult.error(
            'Each sitting needs a start and a later end as HH:MM.',
          );
        }
        spans.add(HoursSpan(a, b));
      }
      spans.sort((x, y) => x.start.compareTo(y.start));
      for (var i = 1; i < spans.length; i++) {
        if (spans[i].start < spans[i - 1].end) {
          return AiToolResult.error('Sittings must not overlap.');
        }
      }
      final parallel = _n(args['patientsAtOnce'])?.round();
      final day = idx + 1;
      final next = h.copyWith(
        clinic: {...h.clinic, day: spans},
        parallel: parallel?.clamp(1, 10),
        confirmed: true,
      );
      final previous = ctx.read(savedHoursProvider).value;
      try {
        await _saveHours(ctx, next);
      } catch (e) {
        return AiToolResult.error('Could not save the hours: $e');
      }
      return AiToolResult.ok(
        {
          'weekday': _weekdays[idx],
          'sittings': [for (final s in spans) '${_hm(s.start)}-${_hm(s.end)}'],
          'confirmed': true,
        },
        summary: spans.isEmpty
            ? '${_weekdays[idx]} set as a day off'
            : '${_weekdays[idx]} hours saved',
        undo: () => _saveHours(ctx, previous ?? h.copyWith(confirmed: false)),
      );
    },
  ),
  AiTool(
    name: 'confirm_working_hours',
    description:
        'Accept the hours the app guessed from past bookings as the '
        "clinic's real working hours. Use when get_working_hours says "
        'confirmed is false and the person agrees the shown week is right. '
        'To change a day use set_working_hours instead.',
    group: AiToolGroup.appointments,
    risk: AiToolRisk.write,
    permission: ClinicPermission.schedule,
    run: (ctx, args) async {
      final h = ctx.read(workingHoursProvider);
      if (h == null) return AiToolResult.error('Hours are still loading.');
      if (h.confirmed) {
        return AiToolResult.ok({'confirmed': true}, summary: 'Already set');
      }
      final previous = ctx.read(savedHoursProvider).value;
      try {
        await _saveHours(ctx, h.copyWith(confirmed: true));
      } catch (e) {
        return AiToolResult.error('Could not save the hours: $e');
      }
      return AiToolResult.ok(
        {'confirmed': true},
        summary: 'Working hours confirmed',
        undo: () => _saveHours(ctx, previous ?? h.copyWith(confirmed: false)),
      );
    },
  ),
  AiTool(
    name: 'skip_queue_entry',
    description:
        "Skip a waiting or called token (patient not here / stepped away). "
        'It can be brought back with requeue_queue_entry. Use entryId from '
        'list_queue.',
    group: AiToolGroup.queue,
    risk: AiToolRisk.write,
    permission: ClinicPermission.schedule,
    params: const {'entryId': AiParam.string('Queue entry id')},
    run: (ctx, args) async {
      final id = _s(args['entryId']);
      if (id == null) return AiToolResult.error('entryId is required.');
      final repo = ctx.read(queueRepositoryProvider);
      try {
        final e = await repo.getEntry(id);
        if (e == null || e.isDeleted) {
          return AiToolResult.error('No queue entry with that id.');
        }
        await repo.skip(id);
        return AiToolResult.ok(
          {'entryId': id, 'token': e.tokenNumber, 'status': 'skipped'},
          summary: 'Token ${e.tokenNumber} skipped',
          undo: () => repo.requeue(id),
        );
      } catch (e) {
        return _fail(e);
      }
    },
  ),
  AiTool(
    name: 'requeue_queue_entry',
    description:
        'Put a skipped token back in the waiting line at its original '
        'number. Use entryId from list_queue.',
    group: AiToolGroup.queue,
    risk: AiToolRisk.write,
    permission: ClinicPermission.schedule,
    params: const {'entryId': AiParam.string('Queue entry id')},
    run: (ctx, args) async {
      final id = _s(args['entryId']);
      if (id == null) return AiToolResult.error('entryId is required.');
      final repo = ctx.read(queueRepositoryProvider);
      try {
        final e = await repo.getEntry(id);
        if (e == null || e.isDeleted) {
          return AiToolResult.error('No queue entry with that id.');
        }
        await repo.requeue(id);
        return AiToolResult.ok(
          {'entryId': id, 'token': e.tokenNumber, 'status': 'waiting'},
          summary: 'Token ${e.tokenNumber} back in line',
          undo: () => repo.skip(id),
        );
      } catch (e) {
        return _fail(e);
      }
    },
  ),
  AiTool(
    name: 'mark_arrived',
    description:
        'Mark a waiting token as arrived now (for a pre-booked patient who '
        'has come in, before or after their slot). Use entryId from list_queue.',
    group: AiToolGroup.queue,
    risk: AiToolRisk.write,
    permission: ClinicPermission.schedule,
    params: const {'entryId': AiParam.string('Queue entry id')},
    run: (ctx, args) async {
      final id = _s(args['entryId']);
      if (id == null) return AiToolResult.error('entryId is required.');
      final repo = ctx.read(queueRepositoryProvider);
      try {
        final e = await repo.getEntry(id);
        if (e == null || e.isDeleted) {
          return AiToolResult.error('No queue entry with that id.');
        }
        await repo.markArrived(id);
        // No undo: the repository has no way to put the old time back.
        return AiToolResult.ok({
          'entryId': id,
          'token': e.tokenNumber,
        }, summary: 'Token ${e.tokenNumber} marked arrived');
      } catch (e) {
        return _fail(e);
      }
    },
  ),
  AiTool(
    name: 'call_queue_entry',
    description:
        'Call one particular waiting token now, out of order (the doctor '
        'asked for this patient). It only calls them; use start_consultation '
        'to begin the visit. Fails if someone else is already being seen.',
    group: AiToolGroup.queue,
    risk: AiToolRisk.write,
    permission: ClinicPermission.schedule,
    params: const {'entryId': AiParam.string('Queue entry id')},
    run: (ctx, args) async {
      final id = _s(args['entryId']);
      if (id == null) return AiToolResult.error('entryId is required.');
      final repo = ctx.read(queueRepositoryProvider);
      try {
        final called = await repo.callEntry(
          id,
          allowConcurrent: ctx.read(isPhysiotherapyProvider),
        );
        return AiToolResult.ok(
          {
            'entryId': called.id,
            'token': called.tokenNumber,
            'status': called.status.value,
          },
          summary: 'Called token ${called.tokenNumber}',
          undo: () => repo.releaseCalled(called.id),
        );
      } catch (e) {
        return _fail(e);
      }
    },
  ),
  AiTool(
    name: 'set_visit_type',
    description:
        'Change an appointment between a clinic visit and a home visit. Use '
        'visitId from the schedule or an advisor list.',
    group: AiToolGroup.appointments,
    risk: AiToolRisk.write,
    permission: ClinicPermission.schedule,
    params: const {
      'visitId': AiParam.string('Appointment id'),
      'type': AiParam.enumOf(['clinic', 'home'], 'New visit type'),
    },
    run: (ctx, args) async {
      final repo = ctx.read(visitRepositoryProvider);
      final next = switch (_s(args['type'])) {
        'clinic' => VisitType.clinic,
        'home' => VisitType.home,
        _ => null,
      };
      if (next == null) return AiToolResult.error('type must be clinic or home.');
      try {
        final v = await repo.getVisit(_s(args['visitId']) ?? '');
        if (v == null || v.isDeleted) {
          return AiToolResult.error('No appointment with that id.');
        }
        final before = v.visitType;
        await repo.updateVisitType(v.id, next);
        return AiToolResult.ok(
          {
            'visitId': v.id,
            'type': next.value,
            'previousType': before.value,
          },
          summary: 'Visit set to ${next.value}',
          undo: () => repo.updateVisitType(v.id, before),
        );
      } catch (e) {
        return _fail(e);
      }
    },
  ),
  AiTool(
    name: 'delete_appointment',
    description:
        'Permanently remove an appointment that was made by mistake. It '
        'cannot be undone and leaves no history. To cancel a real booking '
        'use cancel_appointment instead. Pass patientName and when only to '
        'word the confirm card.',
    group: AiToolGroup.appointments,
    risk: AiToolRisk.confirm,
    permission: ClinicPermission.schedule,
    params: const {
      'visitId': AiParam.string('Appointment id'),
      'patientName': AiParam.string(
        'Patient name, for the confirm card',
        required: false,
      ),
      'when': AiParam.string(
        'Appointment time, for the confirm card',
        required: false,
      ),
    },
    confirmText: (a) {
      final who = _s(a['patientName']) ?? 'this patient';
      final when = _s(a['when']);
      return 'Permanently delete the appointment for $who'
          '${when == null ? '' : ' ($when)'}? This cannot be undone.';
    },
    run: (ctx, args) async {
      final repo = ctx.read(visitRepositoryProvider);
      try {
        final v = await repo.getVisit(_s(args['visitId']) ?? '');
        if (v == null || v.isDeleted) {
          return AiToolResult.error('No appointment with that id.');
        }
        await repo.softDeleteVisit(v.id);
        return AiToolResult.ok({
          'visitId': v.id,
          'deleted': true,
        }, summary: 'Appointment deleted');
      } catch (e) {
        return _fail(e);
      }
    },
  ),
  AiTool(
    name: 'set_followup_ask',
    description:
        'Turn the WhatsApp "shall we book your follow-up?" ask on or off for '
        "a visit. When turning on, give followUpDate (the patient's "
        'follow-up day, at least 2 days from today); the message goes out a '
        'few days before it. The patient needs a phone number.',
    group: AiToolGroup.messaging,
    risk: AiToolRisk.write,
    permission: ClinicPermission.messaging,
    params: const {
      'visitId': AiParam.string('Visit id'),
      'enabled': AiParam.boolean('True to ask, false to stop asking'),
      'followUpDate': AiParam.date(
        'Follow-up day; needed when enabled is true',
        required: false,
      ),
    },
    run: (ctx, args) async {
      final visitId = _s(args['visitId']);
      if (visitId == null) return AiToolResult.error('visitId is required.');
      final enabled = args['enabled'] == true;
      try {
        final v = await ctx.read(visitRepositoryProvider).getVisit(visitId);
        if (v == null || v.isDeleted) {
          return AiToolResult.error('No visit with that id.');
        }
        final previous = await FollowUpAskService.lastOnDate(visitId);
        var target = DateTime.tryParse(_s(args['followUpDate']) ?? '');
        if (enabled) {
          if (target == null) {
            return AiToolResult.error('followUpDate is needed to turn it on.');
          }
          final now = DateTime.now();
          final today = DateTime(now.year, now.month, now.day);
          target = DateTime(target.year, target.month, target.day);
          if (target.difference(today).inDays < 2) {
            return AiToolResult.error(
              'The follow-up must be at least 2 days away.',
            );
          }
        } else {
          target ??= previous;
          if (target == null) {
            return AiToolResult.ok({
              'visitId': visitId,
              'enabled': false,
            }, summary: 'Nothing was switched on');
          }
        }
        // A new date replaces the old ask first, as the visit screen does.
        if (enabled && previous != null && previous != target) {
          await setFollowUpAsk(
            patientId: v.patientId,
            visitId: visitId,
            targetDate: previous,
            enabled: false,
          );
        }
        await setFollowUpAsk(
          patientId: v.patientId,
          visitId: visitId,
          targetDate: target,
          enabled: enabled,
        );
        final on = target;
        return AiToolResult.ok(
          {
            'visitId': visitId,
            'enabled': enabled,
            'followUpDate': _ymd(on),
          },
          summary: enabled ? 'Follow-up ask on' : 'Follow-up ask off',
          undo: () async {
            await setFollowUpAsk(
              patientId: v.patientId,
              visitId: visitId,
              targetDate: on,
              enabled: !enabled,
            );
            if (!enabled && previous != null) {
              await setFollowUpAsk(
                patientId: v.patientId,
                visitId: visitId,
                targetDate: previous,
                enabled: true,
              );
            }
          },
        );
      } catch (e) {
        return AiToolResult.error('Could not change the follow-up ask: $e');
      }
    },
  ),
];
