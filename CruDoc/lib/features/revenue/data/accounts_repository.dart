import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:doctor_management_app/core/clinic/clinic_permission.dart';
import 'package:doctor_management_app/core/clinic/clinic_session.dart';
import 'package:doctor_management_app/core/services/storage_sync_queue.dart';
import 'package:doctor_management_app/features/revenue/data/providers/revenue_providers.dart';
import 'package:doctor_management_app/features/revenue/domain/accounts.dart';

/// The one document `clinics/{clinicId}/money/accounts`.
class AccountsRepository {
  AccountsRepository._();
  static final instance = AccountsRepository._();

  /// Null when there is no cloud clinic, and so no accounts.
  String? get tenantOrNull {
    final t = ClinicSession.instance.tenantId;
    if (t == null || t.isEmpty || t == kLocalDoctorId) return null;
    return t;
  }

  String get myUid => FirebaseAuth.instance.currentUser?.uid ?? '';

  DocumentReference<Map<String, dynamic>> _doc(String tenant) =>
      FirebaseFirestore.instance
          .collection('clinics')
          .doc(tenant)
          .collection('money')
          .doc('accounts');

  /// Null until the clinic has set its accounts up. Errors are passed on, so
  /// a failed read never looks like "not set up" and gets overwritten.
  Stream<AccountsBook?> watch(String tenant) =>
      _doc(tenant).snapshots().map((snap) {
        final data = snap.data();
        if (data == null) return null;
        final book = AccountsBook.fromMap(data);
        return book.accounts.isEmpty ? null : book;
      });

  /// Replaces the account list; transfers and counts are left alone.
  Future<void> saveAccounts(List<MoneyAccount> accounts) => _write({
    'accounts': [for (final a in accounts) a.toMap()],
  });

  /// arrayUnion, so two devices adding at once both keep theirs.
  Future<void> addTransfer(AccountTransfer t) => _write({
    'transfers': FieldValue.arrayUnion([t.toMap()]),
  });

  Future<void> addCount(CashCount c) => _write({
    'counts': FieldValue.arrayUnion([c.toMap()]),
  });

  Future<void> _write(Map<String, dynamic> data) async {
    final tenant = tenantOrNull;
    if (tenant == null) throw StateError('No active clinic');
    // Offline the future only completes on reconnect, but the write is
    // already queued and shows locally.
    await _doc(tenant)
        .set(data, SetOptions(merge: true))
        .timeout(const Duration(seconds: 4), onTimeout: () {});
  }
}

final accountsBookProvider = StreamProvider.autoDispose<AccountsBook?>((ref) {
  ref.watch(clinicAccessProvider);
  final tenant = AccountsRepository.instance.tenantOrNull;
  if (tenant == null ||
      !ref.watch(clinicCanProvider(ClinicPermission.revenue))) {
    return Stream.value(null);
  }
  return AccountsRepository.instance.watch(tenant);
});

/// Balances and ledgers; null until the accounts and entries have loaded.
final accountsSummaryProvider = Provider.autoDispose<AccountsSummary?>((ref) {
  final book = ref.watch(accountsBookProvider).value;
  final entries = ref.watch(recentRevenueEntriesProvider).value;
  if (book == null || entries == null) return null;
  final now = DateTime.now();
  // "Today" moves on at midnight even when nothing else changes.
  final midnight = DateTime(now.year, now.month, now.day + 1);
  final timer = Timer(midnight.difference(now), ref.invalidateSelf);
  ref.onDispose(timer.cancel);
  return summariseAccounts(book, entries, now);
});
