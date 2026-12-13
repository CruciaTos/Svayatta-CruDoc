import 'package:doctor_management_app/core/clinic/clinic_permission.dart';
import 'package:doctor_management_app/features/dental/presentation/providers/dental_desktop_providers.dart';
import 'package:doctor_management_app/features/dental/records/dental_records_repo.dart';
import 'package:doctor_management_app/features/therapy/data/exercise_library.dart';
import 'package:doctor_management_app/features/therapy/domain/hep_models.dart';
import 'package:doctor_management_app/features/therapy/domain/physio_extras_models.dart';

import 'package:doctor_management_app/features/ai_tools/core/ai_tool.dart';

String? _str(Map<String, Object?> a, String k) {
  final v = a[k];
  return v is String && v.trim().isNotEmpty ? v.trim() : null;
}

String _day(DateTime d) =>
    '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

/// Physiotherapy: home exercise programs and goals.
List<AiTool> therapyTools() => [
  AiTool(
    name: 'find_exercises',
    description:
        'Search the exercise library by name, goal or body region. Returns '
        'exerciseIds for create_hep_program.',
    group: AiToolGroup.clinical,
    risk: AiToolRisk.read,
    permission: ClinicPermission.clinicalView,
    params: const {
      'query': AiParam.string('Words to look for, e.g. "knee" or "hamstring".'),
    },
    run: (ctx, args) async {
      final q = _str(args, 'query')?.toLowerCase();
      if (q == null) return AiToolResult.error('Say what to look for.');
      final words = q.split(RegExp(r'\s+'));
      final hits = [
        for (final e in kExerciseLibrary)
          if (words.every(
            (w) =>
                e.name.toLowerCase().contains(w) ||
                e.goal.toLowerCase().contains(w) ||
                e.region.label.toLowerCase().contains(w),
          ))
            e,
      ];
      return AiToolResult.ok({
        'count': hits.length,
        'exercises': [
          for (final e in hits.take(12))
            {
              'exerciseId': e.id,
              'name': e.name,
              'region': e.region.label,
              'dose': HepItem.fromExercise(e).doseText,
            },
        ],
      });
    },
  ),
  AiTool(
    name: 'list_hep_programs',
    description:
        'Home exercise programs saved for a patient, newest first, with '
        'their exercises and doses.',
    group: AiToolGroup.clinical,
    risk: AiToolRisk.read,
    permission: ClinicPermission.clinicalView,
    params: const {'patientId': AiParam.string('Patient id.')},
    run: (ctx, args) async {
      final id = _str(args, 'patientId');
      if (id == null) return AiToolResult.error('patientId is required.');
      final recs = await ctx.read(
        patientRecordsProvider((patientId: id, kind: RecKind.physioHep)).future,
      );
      final programs = [for (final r in recs) HepProgram.fromRecord(r)];
      return AiToolResult.ok({
        'count': programs.length,
        'programs': [
          for (final p in programs.take(5))
            {
              'programId': p.id,
              'title': p.title,
              'date': _day(p.date),
              'exercises': [
                for (final i in p.items) '${i.name}: ${i.doseText}',
              ],
            },
        ],
      });
    },
  ),
  AiTool(
    name: 'create_hep_program',
    description:
        'Save a home exercise program for a patient from library exercises '
        '(ids from find_exercises). Uses each exercise default dose.',
    group: AiToolGroup.clinical,
    risk: AiToolRisk.write,
    permission: ClinicPermission.clinicalEdit,
    params: {
      'patientId': const AiParam.string('Patient id.'),
      'title': const AiParam.string('Program title.'),
      'exerciseIds': const AiParam.list(
        AiParam.string('Exercise id.'),
        'Exercises to include.',
      ),
      'note': const AiParam.string('Note for the patient.', required: false),
    },
    run: (ctx, args) async {
      final pid = _str(args, 'patientId');
      final title = _str(args, 'title');
      final ids = [
        for (final e in (args['exerciseIds'] as List?) ?? const [])
          if (e is String) e,
      ];
      if (pid == null || title == null || ids.isEmpty) {
        return AiToolResult.error('patientId, title and exercises are needed.');
      }
      final byId = {for (final e in kExerciseLibrary) e.id: e};
      final missing = [
        for (final i in ids)
          if (!byId.containsKey(i)) i,
      ];
      if (missing.isNotEmpty) {
        return AiToolResult.error(
          'Unknown exercise ids: ${missing.join(', ')}',
        );
      }
      final record = DentalRecord.create(
        pid,
        RecKind.physioHep,
        HepProgram.toData(
          title: title,
          note: _str(args, 'note') ?? '',
          items: [for (final i in ids) HepItem.fromExercise(byId[i]!)],
        ),
      );
      final repo = ctx.read(dentalRecordsRepoProvider);
      await repo.save(ctx.read(dentalDoctorIdProvider), record);
      return AiToolResult.ok(
        {'programId': record.id, 'exercises': ids.length},
        summary: 'Saved "$title" with ${ids.length} exercises',
        undo: () => repo.delete(record.id),
      );
    },
  ),
  AiTool(
    name: 'list_physio_goals',
    description: "A patient's physiotherapy goals with target date and status.",
    group: AiToolGroup.clinical,
    risk: AiToolRisk.read,
    permission: ClinicPermission.clinicalView,
    params: const {'patientId': AiParam.string('Patient id.')},
    run: (ctx, args) async {
      final id = _str(args, 'patientId');
      if (id == null) return AiToolResult.error('patientId is required.');
      final recs = await ctx.read(
        patientRecordsProvider((
          patientId: id,
          kind: RecKind.physioGoal,
        )).future,
      );
      final now = DateTime.now();
      return AiToolResult.ok({
        'count': recs.length,
        'goals': [
          for (final r in recs.take(15))
            () {
              final g = PhysioGoal.fromRecord(r);
              return {
                'goalId': g.id,
                'text': g.text,
                'status': g.status.label,
                if (g.target != null) 'target': _day(g.target!),
                if (g.overdue(now)) 'overdue': true,
              };
            }(),
        ],
      });
    },
  ),
  AiTool(
    name: 'add_physio_goal',
    description:
        'Add a goal for a physiotherapy patient, optionally by a date.',
    group: AiToolGroup.clinical,
    risk: AiToolRisk.write,
    permission: ClinicPermission.clinicalEdit,
    params: const {
      'patientId': AiParam.string('Patient id.'),
      'text': AiParam.string('The goal, e.g. "Walk 1 km without pain".'),
      'target': AiParam.date('Reach it by.', required: false),
      'note': AiParam.string('Extra note.', required: false),
    },
    run: (ctx, args) async {
      final pid = _str(args, 'patientId');
      final text = _str(args, 'text');
      if (pid == null || text == null) {
        return AiToolResult.error('patientId and the goal text are needed.');
      }
      final targetRaw = _str(args, 'target');
      final target = targetRaw == null ? null : DateTime.tryParse(targetRaw);
      if (targetRaw != null && target == null) {
        return AiToolResult.error('Could not read the date "$targetRaw".');
      }
      final record = DentalRecord.create(
        pid,
        RecKind.physioGoal,
        PhysioGoal.toData(
          text: text,
          target: target,
          status: GoalStatus.open,
          note: _str(args, 'note') ?? '',
        ),
      );
      final repo = ctx.read(dentalRecordsRepoProvider);
      await repo.save(ctx.read(dentalDoctorIdProvider), record);
      return AiToolResult.ok(
        {'goalId': record.id},
        summary: 'Added goal "$text"',
        undo: () => repo.delete(record.id),
      );
    },
  ),
];
