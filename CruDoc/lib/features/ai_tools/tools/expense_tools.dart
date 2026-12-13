import 'package:doctor_management_app/core/clinic/clinic_permission.dart';
import 'package:doctor_management_app/features/revenue/data/models/revenue_entry.dart';
import 'package:doctor_management_app/features/revenue/data/providers/revenue_providers.dart';
import 'package:doctor_management_app/features/revenue/domain/revenue_tags.dart';

import 'package:doctor_management_app/features/ai_tools/core/ai_tool.dart';

const _maxItems = 15;

String? _str(Map<String, Object?> a, String k) {
  final v = a[k];
  return v is String && v.trim().isNotEmpty ? v.trim() : null;
}

String _day(DateTime d) =>
    '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

List<AiTool> expenseTools() => [
  AiTool(
    name: 'list_expenses',
    description:
        'Recent money-out entries (rent, salary, lab, supplies...), newest '
        'first, max 15. Optionally one category.',
    group: AiToolGroup.billing,
    risk: AiToolRisk.read,
    permission: ClinicPermission.revenue,
    params: {
      'category': AiParam.enumOf(
        [for (final c in ExpenseCategory.values) c.value],
        'Only this category.',
        required: false,
      ),
    },
    run: (ctx, args) async {
      final cat = _str(args, 'category');
      final all = await ctx.read(recentRevenueEntriesProvider.future);
      final list = [
        for (final e in all)
          if (!e.isDeleted &&
              e.kind == TransactionKind.expense &&
              (cat == null || e.category == cat))
            e,
      ]..sort((a, b) => b.date.compareTo(a.date));
      return AiToolResult.ok({
        'count': list.length,
        'expenses': [
          for (final e in list.take(_maxItems))
            {
              'entryId': e.id,
              'date': _day(e.date),
              'amount': e.amount,
              'currency': 'INR',
              'description': e.description,
              if (e.category != null) 'category': e.category,
              if (e.paymentMode != null) 'mode': e.paymentMode,
            },
        ],
        if (list.length > _maxItems) 'truncated': true,
      });
    },
  ),
  AiTool(
    name: 'record_expense',
    description:
        'Record money the clinic spent (rent, salary, lab bill, supplies...). '
        'Amount in rupees. Date defaults to today.',
    group: AiToolGroup.billing,
    risk: AiToolRisk.confirm,
    permission: ClinicPermission.revenue,
    params: {
      'description': const AiParam.string('What it was for.'),
      'amount': const AiParam.number('Amount in rupees.', min: 1),
      'category': AiParam.enumOf([
        for (final c in ExpenseCategory.values) c.value,
      ], 'Kind of expense.'),
      'date': const AiParam.date('Date it was paid.', required: false),
      'mode': AiParam.enumOf(
        [for (final m in PaymentMode.values) m.value],
        'What it was paid from, only if the user said.',
        required: false,
      ),
    },
    confirmText: (a) {
      final mode = PaymentMode.fromValue(_str(a, 'mode'));
      return 'Record an expense of Rs ${a['amount'] ?? ''} for '
          '${a['description'] ?? 'this'}'
          '${mode == null ? '' : ', paid by ${mode.label}'}?';
    },
    run: (ctx, args) async {
      final desc = _str(args, 'description');
      final amount = args['amount'] is num
          ? (args['amount'] as num).toDouble()
          : double.tryParse('${args['amount'] ?? ''}');
      final category = ExpenseCategory.fromValue(_str(args, 'category'));
      if (desc == null) return AiToolResult.error('Say what it was for.');
      if (amount == null || amount <= 0) {
        return AiToolResult.error('The amount must be more than zero.');
      }
      if (category == null) return AiToolResult.error('Pick a category.');
      final mode = PaymentMode.fromValue(_str(args, 'mode'));
      final dateRaw = _str(args, 'date');
      final date = dateRaw == null
          ? DateTime.now()
          : DateTime.tryParse(dateRaw);
      if (date == null) {
        return AiToolResult.error('Could not read the date "$dateRaw".');
      }
      final now = DateTime.now();
      final repo = ctx.read(revenueRepositoryProvider);
      final id = await repo.createRevenueEntry(
        RevenueEntry(
          id: '',
          date: date,
          description: desc,
          amount: amount,
          type: RevenueType.miscellaneous,
          kind: TransactionKind.expense,
          category: category.value,
          paymentMode: mode?.value,
          createdAt: now,
          updatedAt: now,
        ),
      );
      return AiToolResult.ok(
        {'entryId': id, 'amount': amount, 'category': category.value},
        summary: 'Recorded ${category.label} expense of Rs ${amount.round()}',
        undo: () => repo.softDeleteRevenueEntry(id),
      );
    },
  ),
];
