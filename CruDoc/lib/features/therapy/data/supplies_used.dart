import 'dart:async';

import 'package:flutter_riverpod/misc.dart'
    show ProviderListenable, ProviderOrFamily;

import 'package:doctor_management_app/features/dental/presentation/providers/dental_desktop_providers.dart';
import 'package:doctor_management_app/features/dental/records/dental_records_repo.dart';
import 'package:doctor_management_app/features/patients/data/providers/patients_list_providers.dart';
import 'package:doctor_management_app/features/therapy/data/body_sessions.dart';
import 'package:doctor_management_app/features/therapy/data/session_supplies.dart';
import 'package:doctor_management_app/features/therapy/data/spoken_supplies.dart';
import 'package:doctor_management_app/features/therapy/presentation/supplies_dialog.dart';

/// Patients whose session was changed from outside its own screen, so an open
/// 3D body reads it again instead of saving over it.
final sessionChanged = StreamController<String>.broadcast();

/// Writes what was said to be used into a patient's session, which takes it
/// off the stock.
class SuppliesUsed {
  SuppliesUsed(this._read, this._invalidate);

  final T Function<T>(ProviderListenable<T>) _read;
  final void Function(ProviderOrFamily) _invalidate;

  SupplyStore get _store => _read(supplyStoreProvider);

  Future<SupplyCatalog> catalog() async {
    final store = _store;
    await store.load();
    return SupplyCatalog(store.kits, await store.stock());
  }

  /// Every item must have one meaning and a number by now. Returns what to
  /// say, and how to take it back. Null when there was no session yesterday.
  Future<({String text, Future<void> Function() undo})?> record(
    String patientId,
    List<SpokenItem> items, {
    bool yesterday = false,
  }) async {
    Object? failed;
    final store = _store;
    BodySessionBook open() => BodySessionBook(
      repo: _read(dentalRecordsRepoProvider),
      doctorId: _read(dentalDoctorIdProvider),
      patientId: patientId,
      clock: DateTime.now,
      visits:
          _read(patientSummaryProvider(patientId)).value?.visits ?? const [],
      supplies: store,
      onError: (e) => failed = e,
    );
    Future<void> done(BodySessionBook book) async {
      await book.saved;
      if (failed != null) throw failed!;
      _invalidate(
        patientRecordsProvider((
          patientId: patientId,
          kind: RecKind.physioSession,
        )),
      );
      sessionChanged.add(patientId);
    }

    final book = open();
    await book.load();
    var session = book.today;
    if (yesterday) {
      final n = DateTime.now(), day = DateTime(n.year, n.month, n.day - 1);
      final past = book.sessions
          .where((s) => DateTime(s.at.year, s.at.month, s.at.day) == day)
          .firstOrNull;
      if (past == null) return null;
      session = past;
    }

    // Which stock a supply comes from is worked out, or asked, only once.
    final link = [
      for (final i in items)
        if (i.supply.itemId.isNotEmpty &&
            store.kits
                .linked(store.kits.known)
                .any((k) => k.itemId.isEmpty && k.same(i.supply)))
          i.supply,
    ];
    if (link.isNotEmpty) await store.save(store.kits.withLinks(link));

    final before = book.use(session, [
      for (final i in items) (supply: i.supply, qty: i.qty, more: i.more),
    ]);
    await done(book);

    final now = book.byKey(session.key).supplies.values.expand((l) => l);
    final stock = {for (final m in await store.stock()) m.id: m};
    String total(Supply s) {
      final same = now.where((x) => x.same(s));
      final n = same.fold(0, (a, x) => a + x.qty);
      return suppliesLine([s.copyWith(qty: n)]).isEmpty
          ? '${s.name} 0'
          : suppliesLine([s.copyWith(qty: n)]);
    }

    final notes = [
      for (final i in items)
        if (stock[i.supply.itemId] case final m?)
          if (m.isLowStock) '${m.name}: ${m.currentStock} left' else ''
        else if (store.canCount)
          '${i.supply.name} not in your stock',
    ];
    return (
      text: [
        for (final i in items) total(i.supply),
        ...notes.where((n) => n.isNotEmpty),
      ].join(' · '),
      undo: () async {
        final again = open();
        await again.load();
        again.putBack(again.byKey(session.key), before);
        await done(again);
      },
    );
  }
}
