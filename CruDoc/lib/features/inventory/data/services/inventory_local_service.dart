import 'dart:async';
import 'dart:math' as math;

import 'package:doctor_management_app/core/database/local_database.dart';
import 'package:doctor_management_app/core/errors/inventory_exceptions.dart';
import 'package:doctor_management_app/core/services/local_database_service.dart';
import 'package:doctor_management_app/features/inventory/data/models/medicine_model.dart';
import 'package:doctor_management_app/features/inventory/data/models/stock_transaction_model.dart';
import 'package:doctor_management_app/core/clinic/clinic_session.dart';

/// Cap for [InventoryLocalService.watchRecentTransactions] — enough to
/// feed the dashboard's activity card after it's merged with patient/
/// visit/revenue activity and truncated further.
const int kRecentTransactionsLimit = 50;

/// SQLite-backed inventory data source.
///
/// Mirrors [PatientLocalService]: repositories read/write SQLite directly
/// for instant, offline-first UI updates, while [FirestoreSyncService]
/// picks up `syncStatus = 'pending'` rows in the background.
class InventoryLocalService {
  factory InventoryLocalService({LocalDatabaseService? databaseService}) {
    if (databaseService != null) {
      return InventoryLocalService._(databaseService);
    }
    return instance;
  }

  InventoryLocalService._(this._databaseService);

  static final InventoryLocalService instance = InventoryLocalService._(
    LocalDatabaseService.instance,
  );

  InventoryLocalService.withDatabase(this._databaseService);

  final LocalDatabaseService _databaseService;
  final StreamController<List<MedicineModel>> _medicinesController =
      StreamController<List<MedicineModel>>.broadcast();

  Future<void> notifyMedicinesChanged() => _emitMedicines();
  Future<void> notifyTransactionsChanged() => _emitRecentTransactions();

  String _currentDoctorId() {
    final uid = ClinicSession.instance.tenantId;
    if (uid == null || uid.isEmpty) return '';
    return uid;
  }

  // Backs [watchRecentTransactions] — unlike [getTransactionsForMedicine],
  // this spans every medicine, most recent first, for the dashboard's
  // "Recent Activity" feed.
  final StreamController<List<StockTransactionModel>>
  _recentTransactionsController =
      StreamController<List<StockTransactionModel>>.broadcast();

  // ---------------------------------------------------------------------
  // Medicines CRUD
  // ---------------------------------------------------------------------

  Future<String> upsertMedicine(
    MedicineModel medicine, {
    String syncStatus = 'pending',
    bool pendingDelete = false,
    int? lastSyncedAt,
  }) async {
    final db = await _databaseService.localDatabase;
    final row = _medicineToRow(
      medicine,
      syncStatus: syncStatus,
      pendingDelete: pendingDelete,
      lastSyncedAt: lastSyncedAt,
    );
    final count = await db.update(
      'medicines',
      row,
      where: 'id = ?',
      whereArgs: [medicine.id],
    );
    if (count == 0) {
      await db.insert(
        'medicines',
        row,
        conflictAlgorithm: LocalConflictAlgorithm.replace,
      );
    }
    await _emitMedicines();
    return medicine.id;
  }

  Future<void> updateMedicine(
    String medicineId,
    Map<String, dynamic> data, {
    String syncStatus = 'pending',
    bool? pendingDelete,
    int? lastSyncedAt,
  }) async {
    final db = await _databaseService.localDatabase;
    final row = _updateDataToRow(data)
      ..['syncStatus'] = syncStatus
      ..['updatedAt'] = _dateTimeToMillis(
        data['updatedAt'] is DateTime
            ? data['updatedAt'] as DateTime
            : DateTime.now(),
      );

    if (pendingDelete != null) {
      row['pendingDelete'] = pendingDelete ? 1 : 0;
    }
    if (lastSyncedAt != null) {
      row['lastSyncedAt'] = lastSyncedAt;
    }

    await db.update(
      'medicines',
      row,
      where: 'id = ? AND doctorId = ?',
      whereArgs: [medicineId, _currentDoctorId()],
    );
    await _emitMedicines();
  }

  Future<void> softDeleteMedicine(String medicineId) async {
    await updateMedicine(medicineId, {
      'isActive': false,
      'updatedAt': DateTime.now(),
    }, pendingDelete: true);
  }

  Future<MedicineModel?> getMedicine(String medicineId) async {
    final db = await _databaseService.localDatabase;
    final rows = await db.query(
      'medicines',
      where: 'id = ? AND doctorId = ? AND isActive = 1',
      whereArgs: [medicineId, _currentDoctorId()],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return _medicineFromRow(rows.first);
  }

  Stream<List<MedicineModel>> watchMedicines() {
    Future<void>.microtask(_emitMedicines);
    return _medicinesController.stream;
  }

  /// Returns every active medicine for the current clinic.
  Future<List<MedicineModel>> getAllMedicines() async {
    final db = await _databaseService.localDatabase;
    final rows = await db.query(
      'medicines',
      where: 'isActive = 1 AND doctorId = ?',
      whereArgs: [_currentDoctorId()],
      orderBy: 'name ASC',
    );
    return rows.map(_medicineFromRow).toList();
  }

  /// Streams the most recent stock transactions across every medicine,
  /// newest first, capped at [kRecentTransactionsLimit]. Powers the
  /// dashboard's "Recent Activity" card — [getTransactionsForMedicine]
  /// only covers a single medicine, which isn't enough for a feed that
  /// spans the whole inventory.
  Stream<List<StockTransactionModel>> watchRecentTransactions() {
    Future<void>.microtask(_emitRecentTransactions);
    return _recentTransactionsController.stream;
  }

  /// Returns the most recent stock transactions for the current clinic.
  Future<List<StockTransactionModel>> getRecentTransactions({
    int limit = kRecentTransactionsLimit,
  }) async {
    final db = await _databaseService.localDatabase;
    final rows = await db.query(
      'stock_transactions',
      where: 'isActive = 1 AND doctorId = ?',
      whereArgs: [_currentDoctorId()],
      orderBy: 'createdAt DESC',
      limit: limit,
    );
    return rows.map(_transactionFromRow).toList();
  }

  // ---------------------------------------------------------------------
  // Stock transactions
  // ---------------------------------------------------------------------

  /// Inserts [transaction] and atomically updates the parent medicine's
  /// `currentStock` in the same DB transaction, recalculating
  /// `resultingStock` from the medicine's *current* value read inside the
  /// transaction (not whatever the caller stamped on the model), so
  /// concurrent writes can't desync the audit trail.
  Future<StockTransactionModel> recordTransaction(
    StockTransactionModel transaction,
  ) async {
    final db = await _databaseService.localDatabase;
    final now = DateTime.now();

    late final StockTransactionModel recorded;

    await db.transaction((txn) async {
      final medicineRows = await txn.query(
        'medicines',
        where: 'id = ? AND doctorId = ? AND isActive = 1',
        whereArgs: [transaction.medicineId, _currentDoctorId()],
        limit: 1,
      );
      if (medicineRows.isEmpty) {
        throw MedicineNotFoundException(
          'Medicine ${transaction.medicineId} was not found.',
        );
      }

      final currentStock =
          (medicineRows.first['currentStock'] as num?)?.toInt() ?? 0;
      final delta = _signedQuantity(transaction.type, transaction.quantity);
      final newStock = currentStock + delta;

      if (newStock < 0) {
        throw InsufficientStockException(
          'Not enough stock: only $currentStock unit(s) available.',
        );
      }

      recorded = StockTransactionModel(
        id: transaction.id,
        medicineId: transaction.medicineId,
        doctorId: transaction.doctorId,
        type: transaction.type,
        quantity: transaction.quantity,
        resultingStock: newStock,
        note: transaction.note,
        linkedVisitId: transaction.linkedVisitId,
        createdAt: transaction.createdAt,
        batchNumber: transaction.batchNumber,
        expiryDate: transaction.expiryDate,
        unitCost: transaction.unitCost,
        supplierName: transaction.supplierName,
        billKey: transaction.billKey,
      );

      await txn.insert(
        'stock_transactions',
        _transactionToRow(recorded),
        conflictAlgorithm: LocalConflictAlgorithm.replace,
      );

      await txn.update(
        'medicines',
        {
          'currentStock': newStock,
          'syncStatus': 'pending',
          'updatedAt': _dateTimeToMillis(now),
        },
        where: 'id = ? AND doctorId = ?',
        whereArgs: [transaction.medicineId, _currentDoctorId()],
      );
    });

    await _emitMedicines();
    await _emitRecentTransactions();
    return recorded;
  }

  /// Sets how much one use took, as a single `dispense` row that is changed
  /// in place: [use]'s id names the use, so saying the same thing twice takes
  /// nothing twice, and a use of 0 gives everything back.
  ///
  /// Never goes below zero: when the count was wrong it takes what is there,
  /// and remembers only that. Nothing happens for a deleted item.
  Future<void> setUsage(StockTransactionModel use) async {
    final db = await _databaseService.localDatabase;
    await db.transaction((txn) async {
      final medicine = (await txn.query(
        'medicines',
        where: 'id = ? AND doctorId = ? AND isActive = 1',
        whereArgs: [use.medicineId, _currentDoctorId()],
        limit: 1,
      )).firstOrNull;
      if (medicine == null) return;
      final row = (await txn.query(
        'stock_transactions',
        where: 'id = ? AND doctorId = ?',
        whereArgs: [use.id, _currentDoctorId()],
        limit: 1,
      )).firstOrNull;
      final had = row != null && row['isActive'] == 1
          ? (row['quantity'] as num?)?.toInt() ?? 0
          : 0;
      final stock = (medicine['currentStock'] as num?)?.toInt() ?? 0;
      final take = math.min(use.quantity - had, math.max(stock, 0));
      if (take == 0) return;
      final now = _dateTimeToMillis(DateTime.now());
      final next = {
        ..._transactionToRow(use),
        'quantity': had + take,
        'resultingStock': stock - take,
        'isActive': had + take > 0 ? 1 : 0,
        'updatedAt': now,
      };
      if (row == null) {
        await txn.insert('stock_transactions', next);
      } else {
        await txn.update(
          'stock_transactions',
          next,
          where: 'id = ?',
          whereArgs: [use.id],
        );
      }
      await txn.update(
        'medicines',
        {
          'currentStock': stock - take,
          'syncStatus': 'pending',
          'updatedAt': now,
        },
        where: 'id = ? AND doctorId = ?',
        whereArgs: [use.medicineId, _currentDoctorId()],
      );
    });
    await _emitMedicines();
    await _emitRecentTransactions();
  }

  Future<List<StockTransactionModel>> getTransactionsForMedicine(
    String medicineId,
  ) async {
    final db = await _databaseService.localDatabase;
    final rows = await db.query(
      'stock_transactions',
      where: 'medicineId = ? AND doctorId = ? AND isActive = 1',
      whereArgs: [medicineId, _currentDoctorId()],
      orderBy: 'createdAt DESC',
    );
    return rows.map(_transactionFromRow).toList();
  }

  /// Purchases (restocks with a supplier's bill, batch or cost) of the
  /// active medicines, oldest first; only [billKey]'s when given.
  Future<List<StockTransactionModel>> getPurchases({String? billKey}) async {
    final db = await _databaseService.localDatabase;
    final rows = await db.rawQuery(
      '''
      SELECT t.* FROM stock_transactions t
      JOIN medicines m ON m.id = t.medicineId
      WHERE t.doctorId = ? AND t.isActive = 1 AND t.pendingDelete = 0
        AND t.type = 'restock' AND m.isActive = 1
        AND (t.billKey IS NOT NULL OR t.unitCost IS NOT NULL
          OR t.expiryDate IS NOT NULL)
        ${billKey == null ? '' : 'AND t.billKey = ?'}
      ORDER BY t.createdAt ASC
      ''',
      [_currentDoctorId(), ?billKey],
    );
    return rows.map(_transactionFromRow).toList();
  }

  /// Positive when [type] increases stock, negative when it decreases it.
  /// `adjustment` and `expired_writeoff` both decrease stock; only
  /// `restock` increases it.
  int _signedQuantity(StockTransactionType type, int quantity) {
    final magnitude = quantity.abs();
    switch (type) {
      case StockTransactionType.restock:
        return magnitude;
      case StockTransactionType.dispense:
      case StockTransactionType.adjustment:
      case StockTransactionType.expiredWriteoff:
        return -magnitude;
    }
  }

  Future<void> _emitMedicines() async {
    if (_medicinesController.isClosed) return;
    try {
      final db = await _databaseService.localDatabase;
      if (!db.isOpen) return;
      final rows = await db.query(
        'medicines',
        where: 'isActive = 1 AND doctorId = ?',
        whereArgs: [_currentDoctorId()],
        orderBy: 'name ASC',
      );
      if (!_medicinesController.isClosed) {
        _medicinesController.add(rows.map(_medicineFromRow).toList());
      }
    } catch (_) {
      // Non-fatal if database is closed or transitioning
    }
  }

  Future<void> _emitRecentTransactions() async {
    if (_recentTransactionsController.isClosed) return;
    try {
      final db = await _databaseService.localDatabase;
      if (!db.isOpen) return;
      final rows = await db.query(
        'stock_transactions',
        where: 'isActive = 1 AND doctorId = ?',
        whereArgs: [_currentDoctorId()],
        orderBy: 'createdAt DESC',
        limit: kRecentTransactionsLimit,
      );
      if (!_recentTransactionsController.isClosed) {
        _recentTransactionsController.add(
          rows.map(_transactionFromRow).toList(),
        );
      }
    } catch (_) {
      // Non-fatal if database is closed or transitioning
    }
  }

  // ---------------------------------------------------------------------
  // Row <-> model mapping
  // ---------------------------------------------------------------------

  Map<String, dynamic> _medicineToRow(
    MedicineModel medicine, {
    required String syncStatus,
    required bool pendingDelete,
    int? lastSyncedAt,
  }) {
    return {
      'id': medicine.id,
      'doctorId': medicine.doctorId,
      'name': medicine.name,
      'category': medicine.category,
      'unit': medicine.unit,
      'currentStock': medicine.currentStock,
      'reorderThreshold': medicine.reorderThreshold,
      'goodStockLevel': medicine.goodStockLevel,
      'unitPrice': medicine.unitPrice,
      'supplierName': medicine.supplierName,
      'batchNumber': medicine.batchNumber,
      'expiryDate': medicine.expiryDate == null
          ? null
          : _dateTimeToMillis(medicine.expiryDate!),
      'imageUrl': medicine.imageUrl,
      'receiptStoragePath': medicine.receiptStoragePath,
      'lowStockNotifiedAt': medicine.lowStockNotifiedAt == null
          ? null
          : _dateTimeToMillis(medicine.lowStockNotifiedAt!),
      'expiryNotifiedAt': medicine.expiryNotifiedAt == null
          ? null
          : _dateTimeToMillis(medicine.expiryNotifiedAt!),
      'isActive': pendingDelete ? 0 : (medicine.isActive ? 1 : 0),
      'createdAt': _dateTimeToMillis(medicine.createdAt),
      'updatedAt': _dateTimeToMillis(medicine.updatedAt),
      'syncStatus': syncStatus,
      'pendingDelete': pendingDelete ? 1 : 0,
      'lastSyncedAt': lastSyncedAt,
    };
  }

  Map<String, dynamic> _updateDataToRow(Map<String, dynamic> data) {
    final row = <String, dynamic>{};
    for (final entry in data.entries) {
      switch (entry.key) {
        case 'createdAt':
        case 'updatedAt':
        case 'expiryDate':
        case 'lowStockNotifiedAt':
        case 'expiryNotifiedAt':
          if (entry.value == null) {
            row[entry.key] = null;
          } else if (entry.value is DateTime) {
            row[entry.key] = _dateTimeToMillis(entry.value as DateTime);
          } else if (entry.value is int) {
            row[entry.key] = entry.value;
          }
          break;
        case 'isActive':
          if (entry.value is bool) {
            row[entry.key] = entry.value as bool ? 1 : 0;
          } else if (entry.value is int) {
            row[entry.key] = entry.value;
          }
          break;
        case 'name':
        case 'category':
        case 'unit':
        case 'supplierName':
        case 'batchNumber':
        case 'doctorId':
        case 'imageUrl':
        case 'receiptStoragePath':
          row[entry.key] = entry.value;
          break;
        case 'currentStock':
        case 'reorderThreshold':
          row[entry.key] = (entry.value as num).toInt();
          break;
        case 'goodStockLevel':
          row[entry.key] = entry.value == null
              ? null
              : (entry.value as num).toInt();
          break;
        case 'unitPrice':
          row[entry.key] = entry.value == null
              ? null
              : (entry.value as num).toDouble();
          break;
      }
    }
    return row;
  }

  MedicineModel _medicineFromRow(Map<String, Object?> row) {
    return MedicineModel(
      id: row['id'] as String,
      doctorId: row['doctorId'] as String? ?? '',
      name: row['name'] as String? ?? '',
      category: row['category'] as String? ?? '',
      unit: row['unit'] as String? ?? '',
      currentStock: (row['currentStock'] as num?)?.toInt() ?? 0,
      reorderThreshold: (row['reorderThreshold'] as num?)?.toInt() ?? 10,
      goodStockLevel: (row['goodStockLevel'] as num?)?.toInt(),
      unitPrice: (row['unitPrice'] as num?)?.toDouble(),
      supplierName: row['supplierName'] as String?,
      batchNumber: row['batchNumber'] as String?,
      expiryDate: _millisToDateTimeOrNull(row['expiryDate']),
      imageUrl: row['imageUrl'] as String?,
      receiptStoragePath: row['receiptStoragePath'] as String?,
      lowStockNotifiedAt: _millisToDateTimeOrNull(row['lowStockNotifiedAt']),
      expiryNotifiedAt: _millisToDateTimeOrNull(row['expiryNotifiedAt']),
      isActive: row['isActive'] == 1,
      createdAt: _millisToDateTime(row['createdAt']),
      updatedAt: _millisToDateTime(row['updatedAt']),
    );
  }

  Map<String, dynamic> _transactionToRow(StockTransactionModel transaction) {
    return {
      'id': transaction.id,
      'medicineId': transaction.medicineId,
      'doctorId': transaction.doctorId,
      'type': transaction.type.stored,
      'quantity': transaction.quantity,
      'resultingStock': transaction.resultingStock,
      'note': transaction.note,
      'linkedVisitId': transaction.linkedVisitId,
      'batchNumber': transaction.batchNumber,
      'expiryDate': transaction.expiryDate == null
          ? null
          : _dateTimeToMillis(transaction.expiryDate!),
      'unitCost': transaction.unitCost,
      'supplierName': transaction.supplierName,
      'billKey': transaction.billKey,
      'isActive': 1,
      'createdAt': _dateTimeToMillis(transaction.createdAt),
      'updatedAt': _dateTimeToMillis(transaction.createdAt),
      'syncStatus': 'pending',
      'pendingDelete': 0,
      'lastSyncedAt': null,
    };
  }

  StockTransactionModel _transactionFromRow(Map<String, Object?> row) {
    return StockTransactionModel(
      id: row['id'] as String,
      medicineId: row['medicineId'] as String? ?? '',
      doctorId: row['doctorId'] as String? ?? '',
      type: StockTransactionType.fromStored(row['type'] as String?),
      quantity: (row['quantity'] as num?)?.toInt() ?? 0,
      resultingStock: (row['resultingStock'] as num?)?.toInt() ?? 0,
      note: row['note'] as String?,
      linkedVisitId: row['linkedVisitId'] as String?,
      createdAt: _millisToDateTime(row['createdAt']),
      batchNumber: row['batchNumber'] as String?,
      expiryDate: _millisToDateTimeOrNull(row['expiryDate']),
      unitCost: (row['unitCost'] as num?)?.toDouble(),
      supplierName: row['supplierName'] as String?,
      billKey: row['billKey'] as String?,
    );
  }

  int _dateTimeToMillis(DateTime value) => value.millisecondsSinceEpoch;

  DateTime _millisToDateTime(Object? value) {
    if (value is int) return DateTime.fromMillisecondsSinceEpoch(value);
    if (value is num) {
      return DateTime.fromMillisecondsSinceEpoch(value.toInt());
    }
    return DateTime.now();
  }

  DateTime? _millisToDateTimeOrNull(Object? value) {
    if (value == null) return null;
    return _millisToDateTime(value);
  }
}
