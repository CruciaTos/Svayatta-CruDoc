import 'package:doctor_management_app/core/clinic/clinic_permission.dart';
import 'package:doctor_management_app/features/homeopathy/data/homeopathy_dispensing.dart';

import 'package:doctor_management_app/features/ai_tools/core/ai_tool.dart';

String _day(DateTime d) =>
    '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

/// Homeopathy remedy stock and what was dispensed.
List<AiTool> homeopathyTools() => [
  AiTool(
    name: 'list_remedy_stock',
    description:
        'The clinic homeopathy remedy stock (remedy, potency, form, quantity), '
        'A to Z. Optionally only lines at or below their low level.',
    group: AiToolGroup.inventory,
    risk: AiToolRisk.read,
    permission: ClinicPermission.inventory,
    params: const {
      'lowOnly': AiParam.boolean('Only low lines.', required: false),
    },
    run: (ctx, args) async {
      final lines = ctx.read(homeoStockProvider).value ?? const [];
      final low = args['lowOnly'] == true;
      final list = [
        for (final l in lines)
          if (!low || l.isLow) l,
      ];
      return AiToolResult.ok({
        'count': list.length,
        'stock': [
          for (final l in list.take(25))
            {
              'remedy': remedyLabel(l.remedy, l.potency),
              'form': l.form.label,
              'qty': l.qty,
              'unit': l.unit,
              if (l.isLow) 'low': true,
            },
        ],
        if (list.length > 25) 'truncated': true,
      });
    },
  ),
  AiTool(
    name: 'list_remedy_dispenses',
    description:
        'Remedies dispensed to one patient, newest first, with quantity.',
    group: AiToolGroup.clinical,
    risk: AiToolRisk.read,
    permission: ClinicPermission.clinicalView,
    params: const {'patientId': AiParam.string('Patient id.')},
    run: (ctx, args) async {
      final id = args['patientId'];
      if (id is! String || id.trim().isEmpty) {
        return AiToolResult.error('patientId is required.');
      }
      final list = ctx.read(homeoDispensesProvider(id.trim())).value ?? const [];
      return AiToolResult.ok({
        'count': list.length,
        'dispenses': [
          for (final d in list.take(15))
            {
              'remedy': remedyLabel(d.remedy, d.potency),
              'form': d.form.label,
              'qty': d.qty,
              'unit': d.unit,
              'date': _day(d.date),
              if (d.note.isNotEmpty) 'notes': d.note,
            },
        ],
      });
    },
  ),
];
