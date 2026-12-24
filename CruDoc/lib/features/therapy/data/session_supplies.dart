import 'dart:math' as math;

import 'package:doctor_management_app/features/dental/records/dental_records_repo.dart';
import 'package:doctor_management_app/features/inventory/data/models/medicine_model.dart';
import 'package:doctor_management_app/features/inventory/data/repo/inventory_repository.dart';

/// One thing a treatment uses up.
class Supply {
  const Supply(this.name, this.qty, {this.open = false, this.itemId = ''});

  factory Supply.fromJson(Map<String, dynamic> m) => Supply(
    m['name'] as String? ?? '',
    (m['qty'] as num?)?.toInt() ?? 0,
    open: m['open'] == true,
    itemId: m['itemId'] as String? ?? '',
  );

  final String name;

  /// How many were used. For an [open] one, how many new ones were opened.
  final int qty;

  /// Comes in a bottle, tube or roll that lasts many sessions: only opening
  /// a new one counts.
  final bool open;

  /// The stock item it is taken from; empty when it is not counted.
  final String itemId;

  Supply copyWith({int? qty, String? itemId}) =>
      Supply(name, qty ?? this.qty, open: open, itemId: itemId ?? this.itemId);

  bool same(Supply o) =>
      (itemId.isNotEmpty && itemId == o.itemId) || _norm(name) == _norm(o.name);

  Map<String, dynamic> toJson() => {
    'name': name,
    'qty': qty,
    if (open) 'open': true,
    if (itemId.isNotEmpty) 'itemId': itemId,
  };
}

List<Supply> _supplies(Object? list) => [
  for (final s in (list as List? ?? const []))
    Supply.fromJson(Map<String, dynamic>.from(s as Map)),
];

/// "Needles 6 · Swabs 2 · Gel".
String suppliesLine(List<Supply> list) => [
  for (final s in list)
    if (s.open)
      s.qty == 0 ? s.name : '${s.name}, ${s.qty} opened'
    else if (s.qty > 0)
      '${s.name} ${s.qty}',
].join(' · ');

/// The same treatment on another place, or side, is another one.
String treatmentKey(Map<String, dynamic> t) => [
  for (final k in const ['id', 'area', 'side', 'place', 'part']) t[k] ?? '',
].join('|');

/// What was used without saying in which treatment, kept with the session as
/// if it were one.
const Map<String, dynamic> kOtherUse = {'id': 'session', 'name': 'Also used'};

const _gel = Supply('Ultrasound gel', 0, open: true);
const _pads = Supply('Electrode pads', 0, open: true);
const _oil = Supply('Massage oil', 0, open: true);

/// Where a clinic starts, by the 3D page's treatment ids. Starting points
/// only: each clinic changes them to how it works.
const Map<String, List<Supply>> kUsualKits = {
  'dry': [Supply('Needles', 6), Supply('Swabs', 2), Supply('Glove pairs', 1)],
  'eneedle': [
    Supply('Needles', 4),
    Supply('Swabs', 2),
    Supply('Glove pairs', 1),
  ],
  'tens': [_pads],
  'ift': [_pads],
  'nmes': [_pads],
  'biofeedback': [_pads],
  'us': [_gel],
  'shock': [_gel],
  'massage': [_oil],
  'release': [_oil],
  'iastm': [_oil],
  'cupping': [_oil],
  'tape': [Supply('Kinesiology tape', 0, open: true)],
  'wax': [Supply('Paraffin wax', 0, open: true)],
};

String _norm(String s) => s.trim().toLowerCase();

/// The clinic's own kits, and which stock item each supply comes from. One
/// clinic-wide record: `{kits: {treatmentId: [supply]}, links: {name: item}}`.
class SupplyKits {
  const SupplyKits([this.record]);

  final DentalRecord? record;

  Map<String, dynamic> _map(String k) =>
      Map<String, dynamic>.from(record?.data[k] as Map? ?? const {});

  List<Supply> usual(String treatmentId) {
    final own = _map('kits')[treatmentId];
    return own == null ? kUsualKits[treatmentId] ?? const [] : _supplies(own);
  }

  /// Everything the clinic has a name for, each once.
  List<Supply> get known {
    final out = <String, Supply>{};
    for (final s in [
      for (final l in _map('kits').values) ..._supplies(l),
      for (final l in kUsualKits.values) ...l,
      for (final n in _map('links').keys)
        Supply(n[0].toUpperCase() + n.substring(1), 0),
    ]) {
      out.putIfAbsent(_norm(s.name), () => s.copyWith(qty: 0));
    }
    return [...out.values];
  }

  /// [list] with every supply the clinic has linked pointing at its stock.
  List<Supply> linked(List<Supply> list) {
    final links = _map('links');
    return [
      for (final s in list)
        s.itemId.isEmpty
            ? s.copyWith(itemId: links[_norm(s.name)] as String?)
            : s,
    ];
  }

  DentalRecord _with(String k, Map<String, dynamic> v) {
    final data = {...?record?.data, k: v};
    return record?.copyWith(data: data) ??
        DentalRecord.create('', RecKind.physioKits, data);
  }

  SupplyKits withKit(String treatmentId, List<Supply> list) => SupplyKits(
    _with('kits', {
      ..._map('kits'),
      treatmentId: [
        // A bottle opened today is not opened every time.
        for (final s in list) (s.open ? s.copyWith(qty: 0) : s).toJson(),
      ],
    }),
  );

  SupplyKits withLinks(List<Supply> list) => SupplyKits(
    _with('links', {
      ..._map('links'),
      for (final s in list)
        if (s.itemId.isNotEmpty) _norm(s.name): s.itemId,
    }),
  );
}

/// The supplies of the treatments in one session's [data], by
/// [treatmentKey].
Map<String, List<Supply>> suppliesOf(Map<String, dynamic>? data) => {
  for (final e in (data?['supplies'] as Map? ?? const {}).entries)
    '${e.key}': _supplies(e.value),
};

/// How long one bottle, tube or roll lasts, in sessions.
class BottleLife {
  const BottleLife({this.since, this.lasts});

  /// Sessions that used it since a new one was last opened, that one
  /// included. Null when none was ever opened.
  final int? since;

  /// What the last few lasted on average. Null until a second one is opened.
  final int? lasts;

  static BottleLife of(Iterable<DentalRecord> sessions, String itemId) {
    final list = sessions.toList()
      ..sort((a, b) => a.recordedAt.compareTo(b.recordedAt));
    final runs = <int>[];
    for (final r in list) {
      final used = [
        for (final l in suppliesOf(r.data).values)
          for (final s in l)
            if (s.itemId == itemId) s,
      ];
      if (used.isEmpty) continue;
      if (used.any((s) => s.qty > 0)) {
        runs.add(1);
      } else if (runs.isNotEmpty) {
        runs.last++;
      }
    }
    if (runs.isEmpty) return const BottleLife();
    final done = runs.sublist(math.max(0, runs.length - 4), runs.length - 1);
    return BottleLife(
      since: runs.last,
      lasts: done.isEmpty
          ? null
          : (done.reduce((a, b) => a + b) / done.length).round(),
    );
  }
}

/// Reads and saves the kits, and takes what a session used off the stock.
class SupplyStore {
  SupplyStore({
    required this.repo,
    required this.inventory,
    required this.doctorId,
    required this.canCount,
  });

  final DentalRecordsRepository repo;
  final InventoryRepository inventory;
  final String doctorId;

  /// Someone who may not touch the inventory still notes what was used.
  final bool canCount;

  SupplyKits kits = const SupplyKits();

  Future<void> load() async {
    final all = await repo.all(doctorId, RecKind.physioKits);
    // Two devices can each start one: the newest wins.
    all.sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    kits = SupplyKits(all.firstOrNull);
  }

  Future<void> save(SupplyKits next) async {
    kits = next;
    await repo.save(doctorId, next.record!);
  }

  Future<List<MedicineModel>> stock() =>
      canCount ? inventory.watchMedicines().first : Future.value(const []);

  Future<BottleLife> bottle(String itemId) async =>
      BottleLife.of(await repo.all(doctorId, RecKind.physioSession), itemId);

  /// Brings the stock in line with session [next], which was [old] before.
  Future<void> take(DentalRecord? old, DentalRecord next) async {
    if (!canCount) return;
    final before = _used(old), now = _used(next);
    for (final id in {...before.keys, ...now.keys}) {
      final qty = now[id] ?? 0;
      if (qty == (before[id] ?? 0)) continue;
      await inventory.setUsage(
        usageId: 'use_${next.id}_$id',
        medicineId: id,
        quantity: qty,
        visitId: next.str('visitId'),
        note: 'Used in a session',
        at: next.recordedAt,
      );
    }
  }

  static Map<String, int> _used(DentalRecord? r) {
    final out = <String, int>{};
    for (final list in suppliesOf(r?.data).values) {
      for (final s in list) {
        if (s.itemId.isEmpty) continue;
        out.update(s.itemId, (n) => n + s.qty, ifAbsent: () => s.qty);
      }
    }
    return out;
  }
}
