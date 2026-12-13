import 'package:doctor_management_app/core/clinic/clinic_permission.dart';
import 'package:doctor_management_app/features/advisor/data/advisor_providers.dart';
import 'package:doctor_management_app/features/advisor/data/working_hours_repository.dart';
import 'package:doctor_management_app/features/advisor/domain/working_hours.dart';

import 'package:doctor_management_app/features/ai_tools/core/ai_tool.dart';

String _hm(int m) =>
    '${(m ~/ 60).toString().padLeft(2, '0')}:${(m % 60).toString().padLeft(2, '0')}';

const _days = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];

/// Working hours and doctor leave.
List<AiTool> hoursTools() => [
  AiTool(
    name: 'get_working_hours',
    description:
        'When the clinic sees patients each weekday, plus upcoming leave. '
        'Says whether the hours are confirmed or only guessed.',
    group: AiToolGroup.appointments,
    risk: AiToolRisk.read,
    permission: ClinicPermission.schedule,
    run: (ctx, args) async {
      final h = ctx.read(workingHoursProvider);
      if (h == null) return AiToolResult.error('Hours are still loading.');
      final now = DateTime.now();
      return AiToolResult.ok({
        'confirmed': h.confirmed,
        'patientsAtOnce': h.parallel,
        'week': {
          for (var d = 1; d <= 7; d++)
            _days[d - 1]: [
              for (final s in h.clinic[d] ?? const <HoursSpan>[])
                '${_hm(s.start)}-${_hm(s.end)}',
            ],
        },
        'leave': [
          for (final a in h.away)
            if (a.to.isAfter(now))
              {
                'doctorId': a.doctorUid,
                'from': a.from.toIso8601String(),
                'to': a.to.toIso8601String(),
              },
        ],
      });
    },
  ),
  AiTool(
    name: 'add_doctor_leave',
    description:
        'Mark a doctor away for a stretch so the advisor stops planning '
        'patients then. Use list_doctors for doctorId; leave it out for '
        'the clinic owner.',
    group: AiToolGroup.appointments,
    risk: AiToolRisk.write,
    permission: ClinicPermission.schedule,
    params: const {
      'from': AiParam.string('Start, ISO date-time like 2026-12-20T09:00.'),
      'to': AiParam.string('End, ISO date-time.'),
      'doctorId': AiParam.string(
        'Doctor id from list_doctors.',
        required: false,
      ),
    },
    run: (ctx, args) async {
      final from = DateTime.tryParse('${args['from'] ?? ''}');
      final to = DateTime.tryParse('${args['to'] ?? ''}');
      if (from == null || to == null || !to.isAfter(from)) {
        return AiToolResult.error('Give a valid start and a later end.');
      }
      final hours = ctx.read(workingHoursProvider);
      if (hours == null) return AiToolResult.error('Hours are still loading.');
      final raw = args['doctorId'];
      final doctor = advisorDoctorUid(raw is String ? raw.trim() : '');
      final repo = WorkingHoursRepository.instance;
      await repo.save(
        hours.copyWith(away: [...hours.away, Away(doctor, from, to)]),
      );
      ctx.refresh(savedHoursProvider);
      return AiToolResult.ok(
        {'from': from.toIso8601String(), 'to': to.toIso8601String()},
        summary: 'Marked away',
        undo: () async {
          await repo.save(hours);
          ctx.refresh(savedHoursProvider);
        },
      );
    },
  ),
];
