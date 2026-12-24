import 'package:flutter/material.dart' hide Dialog, showDialog;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:doctor_management_app/core/clinic/clinic_permission.dart';
import 'package:doctor_management_app/core/clinic/clinic_session.dart';
import 'package:doctor_management_app/core/ui/pop_from_below.dart';
import 'package:doctor_management_app/features/dental/presentation/providers/dental_desktop_providers.dart';
import 'package:doctor_management_app/features/dental/records/dental_records_repo.dart';
import 'package:doctor_management_app/features/inventory/data/models/medicine_model.dart';
import 'package:doctor_management_app/features/inventory/data/providers/inventory_providers.dart';
import 'package:doctor_management_app/features/therapy/data/body_sessions.dart';
import 'package:doctor_management_app/features/therapy/data/session_supplies.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

final supplyStoreProvider = Provider<SupplyStore>(
  (ref) => SupplyStore(
    repo: ref.watch(dentalRecordsRepoProvider),
    inventory: ref.watch(inventoryRepositoryProvider),
    doctorId: ref.watch(dentalDoctorIdProvider),
    canCount: ref.watch(clinicCanProvider(ClinicPermission.inventory)),
  ),
);

/// Changes what [treatment] used up. Null when nothing was changed.
Future<List<Supply>?> showSuppliesDialog(
  BuildContext context, {
  required SupplyStore store,
  required SessionTreatment treatment,
  required List<Supply> supplies,
}) => showDialog<List<Supply>>(
  context: context,
  builder: (_) =>
      SuppliesDialog(store: store, treatment: treatment, supplies: supplies),
);

class SuppliesDialog extends StatefulWidget {
  const SuppliesDialog({
    super.key,
    required this.store,
    required this.treatment,
    required this.supplies,
  });

  final SupplyStore store;
  final SessionTreatment treatment;
  final List<Supply> supplies;

  @override
  State<SuppliesDialog> createState() => _SuppliesDialogState();
}

class _SuppliesDialogState extends State<SuppliesDialog> {
  late List<Supply> _list = widget.store.kits.linked(widget.supplies);
  Map<String, MedicineModel> _stock = const {};
  Map<String, BottleLife> _bottles = const {};
  bool _always = false;
  bool _busy = false;
  String? _notice;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final stock = {for (final m in await widget.store.stock()) m.id: m};
    final bottles = {
      for (final s in _list)
        if (s.open && s.itemId.isNotEmpty)
          s.itemId: await widget.store.bottle(s.itemId),
    };
    if (!mounted) return;
    setState(() {
      _stock = stock;
      _bottles = bottles;
    });
  }

  void _set(int i, Supply s) => setState(() => _list = [..._list]..[i] = s);

  Future<void> _link(int? i) async {
    final old = i == null ? null : _list[i];
    final picked = await showDialog<Supply>(
      context: context,
      builder: (_) => _StockDialog(
        store: widget.store,
        supply: old,
        stock: _stock.values.toList(),
      ),
    );
    if (picked == null || !mounted) return;
    if (i == null) {
      setState(() => _list = [..._list, picked]);
    } else {
      _set(i, picked);
    }
    await _load();
  }

  Future<void> _save() async {
    setState(() {
      _busy = true;
      _notice = null;
    });
    try {
      final store = widget.store;
      final newLink = _list.indexed.any(
        (e) =>
            e.$2.itemId.isNotEmpty &&
            store.kits.linked([Supply(e.$2.name, 0)]).single.itemId !=
                e.$2.itemId,
      );
      var kits = store.kits;
      if (newLink) kits = kits.withLinks(_list);
      if (_always) kits = kits.withKit(widget.treatment.id, _list);
      if (!identical(kits, store.kits)) await store.save(kits);
      if (mounted) Navigator.of(context).pop(_list);
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _notice = 'Could not save. Try again.';
      });
    }
  }

  @override
  Widget build(BuildContext context) => CruFormDialog(
    title: 'Supplies used',
    subtitle: [
      widget.treatment.name,
      widget.treatment.where,
    ].where((s) => s.isNotEmpty).join(', '),
    submitLabel: 'Save',
    busy: _busy,
    notice: _notice,
    onSubmit: _save,
    body: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final (i, s) in _list.indexed)
          _SupplyRow(
            supply: s,
            item: _stock[s.itemId],
            bottle: _bottles[s.itemId],
            onLink: widget.store.canCount && !_stock.containsKey(s.itemId)
                ? () => _link(i)
                : null,
            onQty: (n) => _set(i, s.copyWith(qty: n)),
            onRemove: () => setState(() => _list = [..._list]..removeAt(i)),
          ),
        const SizedBox(height: CruSpace.s8),
        Align(
          alignment: Alignment.centerLeft,
          child: CruButton(
            label: 'Add another',
            icon: CruIcons.plus,
            kind: CruButtonKind.inset,
            onPressed: _busy ? null : () => _link(null),
          ),
        ),
        if (widget.treatment.id != kOtherUse['id']) ...[
          const SizedBox(height: CruSpace.s8),
          CruSwitchRow(
            title: 'Use these amounts every time',
            value: _always,
            onChanged: (v) => setState(() => _always = v),
          ),
        ],
      ],
    ),
  );
}

class _SupplyRow extends StatelessWidget {
  const _SupplyRow({
    required this.supply,
    required this.item,
    required this.bottle,
    required this.onLink,
    required this.onQty,
    required this.onRemove,
  });

  final Supply supply;
  final MedicineModel? item;
  final BottleLife? bottle;

  /// Null when it is counted already, or may not be.
  final VoidCallback? onLink;
  final ValueChanged<int> onQty;
  final VoidCallback onRemove;

  String get _detail {
    final m = item;
    if (m == null) return '';
    String n(int c) => '$c session${c == 1 ? '' : 's'}';
    return [
      if (m.name.toLowerCase() != supply.name.toLowerCase()) m.name,
      '${m.currentStock} in stock',
      if (bottle?.since case final since?) 'opened ${n(since)} ago',
      if (bottle?.lasts case final lasts?) 'lasts about ${n(lasts)}',
    ].join(' · ');
  }

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    final s = supply;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: CruSpace.s8),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(s.name, style: CruType.text.w600.tint(c.label)),
                if (_detail.isNotEmpty)
                  Text(_detail, style: CruType.caption.tabular.tint(c.label2)),
                if (onLink != null)
                  Padding(
                    padding: const EdgeInsets.only(top: CruSpace.s6),
                    child: CruCapsuleButton(
                      label: 'Count it',
                      semanticLabel: 'Count ${s.name} from stock',
                      onPressed: onLink,
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(width: CruSpace.s8),
          if (s.open && s.qty == 0)
            CruCapsuleButton(
              label: 'Opened a new one',
              semanticLabel: 'Opened a new ${s.name}',
              onPressed: () => onQty(1),
            )
          else ...[
            CruIconButton(
              icon: CruIcons.minus,
              semanticLabel: 'Less ${s.name}',
              onPressed: s.qty == 0 ? null : () => onQty(s.qty - 1),
            ),
            SizedBox(
              width: 36,
              child: Text(
                '${s.qty}',
                textAlign: TextAlign.center,
                style: CruType.text.w600.tabular.tint(c.label),
              ),
            ),
            CruIconButton(
              icon: CruIcons.plus,
              semanticLabel: 'More ${s.name}',
              onPressed: () => onQty(s.qty + 1),
            ),
          ],
          CruIconButton(
            icon: CruIcons.close,
            iconSize: 16,
            semanticLabel: 'Remove ${s.name}',
            onPressed: onRemove,
          ),
        ],
      ),
    );
  }
}

/// Says which stock item a supply comes from: one already there, or a new
/// one with how many there are now. Asked once per supply.
class _StockDialog extends StatefulWidget {
  const _StockDialog({
    required this.store,
    required this.supply,
    required this.stock,
  });

  final SupplyStore store;

  /// Null for something that is not in the list yet.
  final Supply? supply;
  final List<MedicineModel> stock;

  @override
  State<_StockDialog> createState() => _StockDialogState();
}

class _StockDialogState extends State<_StockDialog> {
  late final _name = TextEditingController(text: widget.supply?.name ?? '');
  final _count = TextEditingController();
  late bool _open = widget.supply?.open ?? false;
  bool _busy = false;
  String? _notice;

  bool get _new => widget.supply == null;

  @override
  void dispose() {
    _name.dispose();
    _count.dispose();
    super.dispose();
  }

  /// The likeliest first: its name shares a word with the supply's.
  List<MedicineModel> get _likely {
    final words = _name.text
        .toLowerCase()
        .split(RegExp(r'\W+'))
        .where((w) => w.length > 2)
        .map((w) => w.endsWith('s') ? w.substring(0, w.length - 1) : w)
        .toList();
    bool like(MedicineModel m) => words.any(m.name.toLowerCase().contains);
    return [
      ...widget.stock.where(like),
      ...widget.stock.where((m) => !like(m)),
    ];
  }

  void _use(String itemId, String name) => Navigator.of(context).pop(
    Supply(
      _new ? name : widget.supply!.name,
      _new ? (_open ? 0 : 1) : widget.supply!.qty,
      open: _open,
      itemId: itemId,
    ),
  );

  Future<void> _add() async {
    final name = _name.text.trim(), count = int.tryParse(_count.text);
    if (name.isEmpty) return setState(() => _notice = 'Give it a name.');
    if (!widget.store.canCount) return _use('', name);
    if (count == null) {
      return setState(() => _notice = 'Say how many you have now.');
    }
    setState(() => _busy = true);
    try {
      final now = DateTime.now();
      final id = await widget.store.inventory.createMedicine(
        MedicineModel(
          id: '',
          name: name,
          category: 'Supplies',
          unit: 'pcs',
          currentStock: count,
          reorderThreshold: _open ? 1 : 10,
          createdAt: now,
          updatedAt: now,
        ),
      );
      if (mounted) _use(id, name);
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _notice = 'Could not add it. Try again.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    final likely = widget.store.canCount ? _likely : const <MedicineModel>[];
    return CruFormDialog(
      title: _new ? 'Add a supply' : 'Count ${widget.supply!.name}',
      submitLabel: _new ? 'Add' : 'Start counting',
      busy: _busy,
      notice: _notice,
      onSubmit: _add,
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_new) ...[
            CruTextField(
              label: 'Name',
              controller: _name,
              autofocus: true,
              textCapitalization: TextCapitalization.sentences,
              onChanged: (_) => setState(() => _notice = null),
            ),
            CruSwitchRow(
              title: 'One lasts many sessions',
              subtitle: 'A bottle, tube or roll',
              value: _open,
              onChanged: (v) => setState(() => _open = v),
            ),
            const SizedBox(height: CruSpace.s8),
          ],
          if (widget.store.canCount)
            CruTextField(
              label: _open
                  ? 'How many unopened ones do you have?'
                  : 'How many do you have now?',
              help: _new || widget.supply!.qty == 0
                  ? null
                  : 'Include the ones used in this session.',
              controller: _count,
              autofocus: !_new,
              keyboardType: TextInputType.number,
              inputFormatters: [
                FilteringTextInputFormatter.digitsOnly,
                LengthLimitingTextInputFormatter(6),
              ],
              tabular: true,
              onChanged: (_) => setState(() => _notice = null),
              onSubmitted: (_) => _add(),
            ),
          if (likely.isNotEmpty) ...[
            const SizedBox(height: CruSpace.s16),
            Text(
              'Or pick it from your stock',
              style: CruType.groupLabel.tint(c.label3),
            ),
            for (final m in likely)
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(m.name, style: CruType.text.w600.tint(c.label)),
                subtitle: Text(
                  '${m.currentStock} in stock',
                  style: CruType.caption.tabular.tint(c.label2),
                ),
                onTap: _busy ? null : () => _use(m.id, m.name),
              ),
          ],
        ],
      ),
    );
  }
}
