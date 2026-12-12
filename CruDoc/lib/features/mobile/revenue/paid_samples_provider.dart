import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:doctor_management_app/core/services/local_database_service.dart';
import 'package:doctor_management_app/features/revenue/data/providers/revenue_view_providers.dart';
import 'package:doctor_management_app/features/revenue/domain/revenue_aging.dart';

/// Paid pending payments, read from the local database.
///
/// markPendingPaymentAsPaid stamps `updatedAt` with the collection time and
/// leaves `date` as the due date, so due -> updatedAt is the time to pay.
/// (A later edit of a paid entry would also move updatedAt; accepted.)
/// Refreshes whenever the unpaid list changes. Empty on web.
final paidSamplesProvider = FutureProvider<List<PaidSample>>((ref) async {
  ref.watch(pendingPaymentsProvider);
  if (kIsWeb) return const [];
  try {
    final db = await LocalDatabaseService.instance.localDatabase;
    if (!db.isOpen) return const [];
    final rows = await db.query(
      'pending_payments',
      columns: ['date', 'updatedAt'],
      where: 'isActive = 1 AND isPaid = 1',
      orderBy: 'updatedAt DESC',
      limit: 200,
    );
    return [
      for (final r in rows)
        if (r['date'] is int && r['updatedAt'] is int)
          PaidSample(
            due: DateTime.fromMillisecondsSinceEpoch(r['date'] as int),
            paid: DateTime.fromMillisecondsSinceEpoch(r['updatedAt'] as int),
          ),
    ];
  } catch (_) {
    return const [];
  }
});
