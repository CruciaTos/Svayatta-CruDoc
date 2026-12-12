import 'package:flutter/material.dart' hide showDialog;
import 'package:doctor_management_app/core/ui/pop_from_below.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';

import 'package:doctor_management_app/core/errors/revenue_exceptions.dart';
import 'package:doctor_management_app/features/revenue/data/models/revenue_entry.dart';
import 'package:doctor_management_app/features/revenue/domain/revenue_builder.dart';
import 'package:doctor_management_app/features/revenue/domain/revenue_tags.dart';
import 'package:doctor_management_app/features/revenue/presentation/widgets/overview/revenue_icons.dart';
import 'package:doctor_management_app/features/revenue/repo/revenue_repo.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';
import 'package:doctor_management_app/features/voice/presentation/voice_dialog_hook.dart';
import 'package:doctor_management_app/features/voice/services/voice_form_ai.dart';

/// Opens the desktop Add Transaction dialog (Record payment, Record
/// expense or Add pending payment). The optional `initial…` values
/// prefill the form. Returns true when the transaction was saved.
Future<bool?> showDesktopAddTransactionDialog(
  BuildContext context, {
  TransactionKind? initialKind,
  bool isPending = false,
  RevenueRepository? repository,
  double? initialAmount,
  String? initialDescription,
  String? initialPayer,
}) {
  return showDialog<bool>(
    context: context,
    barrierDismissible: true,
    builder: (_) => DesktopAddTransactionDialog(
      initialKind: initialKind,
      isPending: isPending,
      repository: repository,
      initialAmount: initialAmount,
      initialDescription: initialDescription,
      initialPayer: initialPayer,
    ),
  );
}

enum _TransactionFormType { income, expense, pending }

class DesktopAddTransactionDialog extends StatefulWidget {
  const DesktopAddTransactionDialog({
    super.key,
    this.initialKind,
    this.isPending = false,
    this.repository,
    this.initialAmount,
    this.initialDescription,
    this.initialPayer,
  });

  final TransactionKind? initialKind;
  final bool isPending;
  final RevenueRepository? repository;
  final double? initialAmount;
  final String? initialDescription;
  final String? initialPayer;

  @override
  State<DesktopAddTransactionDialog> createState() =>
      _DesktopAddTransactionDialogState();
}

class _DesktopAddTransactionDialogState
    extends State<DesktopAddTransactionDialog>
    with VoiceDialogHook<DesktopAddTransactionDialog> {
  // Saved as written into the description; shown in sentence case.
  static const List<String> _incomeCategories = [
    'Consultation Fee',
    'Procedure / Treatment',
    'Follow-up Visit',
    'Diagnostic / Lab',
    'Pharmacy Sale',
    'Package Advance',
    'Other Revenue',
  ];

  static const List<String> _expenseCategories = [
    'Medical Supplies',
    'Medication Restock',
    'Clinic Rent',
    'Utilities & Electric',
    'Staff Salary',
    'Equipment & Maintenance',
    'Software / Tech',
    'Other Expense',
  ];

  static const List<String> _pendingCategories = [
    'Pending Visit Payment',
    'Pending Lab Test',
    'Procedure Balance',
    'Insurance Claim Due',
    'Corporate Billing',
  ];

  final _formKey = GlobalKey<FormState>();
  late final RevenueRepository _repository =
      widget.repository ?? RevenueRepository();

  late _TransactionFormType _formType;
  late final TextEditingController _amountController;
  late final TextEditingController _descriptionController;
  late final TextEditingController _payerController;
  late final TextEditingController _notesController;
  final TextEditingController _procedureController = TextEditingController();

  // No mode is assumed; the tag stays empty unless one is chosen.
  static const List<PaymentMode> _paymentModes = [
    PaymentMode.cash,
    PaymentMode.upi,
    PaymentMode.card,
    PaymentMode.insurance,
  ];
  PaymentMode? _paymentMode;
  ExpenseCategory? _expenseCategory;

  DateTime _selectedDate = DateTime.now();
  String? _selectedCategory;

  bool _dirty = false;
  bool _saving = false;
  bool _submitted = false;
  String? _notice;

  @override
  void initState() {
    super.initState();
    if (widget.isPending) {
      _formType = _TransactionFormType.pending;
    } else if (widget.initialKind == TransactionKind.expense) {
      _formType = _TransactionFormType.expense;
    } else {
      _formType = _TransactionFormType.income;
    }

    final amount = widget.initialAmount;
    _amountController = TextEditingController(
      text: amount == null || amount <= 0
          ? ''
          : (amount == amount.roundToDouble()
                ? amount.toStringAsFixed(0)
                : amount.toStringAsFixed(2)),
    );
    _descriptionController = TextEditingController(
      text: widget.initialDescription ?? '',
    );
    _payerController = TextEditingController(text: widget.initialPayer ?? '');
    _notesController = TextEditingController();
  }

  @override
  void dispose() {
    _amountController.dispose();
    _descriptionController.dispose();
    _payerController.dispose();
    _notesController.dispose();
    _procedureController.dispose();
    super.dispose();
  }

  List<String> get _currentCategories => switch (_formType) {
    _TransactionFormType.income => _incomeCategories,
    _TransactionFormType.expense => _expenseCategories,
    _TransactionFormType.pending => _pendingCategories,
  };

  void _edited([Object? _]) {
    setState(() {
      _dirty = true;
      _notice = null;
    });
  }

  void _onTypeChanged(_TransactionFormType type) {
    if (type == _formType) return;
    setState(() {
      _formType = type;
      _selectedCategory = null;
      _dirty = true;
      _notice = null;
    });
  }

  void _onCategoryTap(String cat) {
    setState(() {
      final selected = _selectedCategory != cat;
      _selectedCategory = selected ? cat : null;
      if (selected && _descriptionController.text.trim().isEmpty) {
        _descriptionController.text = cat;
      }
      _dirty = true;
      _notice = null;
    });
  }

  Future<void> _pickDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _selectedDate,
      firstDate: DateTime(2020),
      lastDate: DateTime.now().add(const Duration(days: 365)),
      helpText: 'Transaction date',
    );
    if (picked == null || !mounted) return;
    setState(() {
      _selectedDate = picked;
      _dirty = true;
      _notice = null;
    });
  }

  // ── Voice ─────────────────────────────────────────────────────────────

  @override
  String get voiceKind => 'transaction';

  @override
  Map<String, Object?> voiceValues() => {
    'kind': switch (_formType) {
      _TransactionFormType.income => 'payment',
      _TransactionFormType.expense => 'expense',
      _TransactionFormType.pending => 'pending',
    },
    'amount': double.tryParse(_amountController.text.trim()),
    'category': _selectedCategory,
    'description': _descriptionController.text.trim(),
    'payer': _payerController.text.trim(),
    'notes': _notesController.text.trim(),
    'date': _selectedDate,
  };

  @override
  Map<String, List<String>> voiceChoices() => {
    'payment categories': _incomeCategories,
    'expense categories': _expenseCategories,
    'pending categories': _pendingCategories,
  };

  @override
  void onVoiceFields(Map<String, dynamic> v) {
    setState(() {
      final kind = switch (AiValue.str(v['kind'])) {
        'payment' => _TransactionFormType.income,
        'expense' => _TransactionFormType.expense,
        'pending' => _TransactionFormType.pending,
        _ => null,
      };
      if (kind != null && kind != _formType) {
        _formType = kind;
        _selectedCategory = null;
      }
      if (AiValue.number(v['amount']) case final a? when a > 0) {
        _amountController.text = a == a.roundToDouble()
            ? a.toStringAsFixed(0)
            : a.toStringAsFixed(2);
      }
      if (AiValue.str(v['category']) case final c?) {
        final picked = AiValue.pick(c, _currentCategories);
        if (_currentCategories.contains(picked)) _selectedCategory = picked;
      }
      final description =
          AiValue.str(v['description']) ??
          (_descriptionController.text.trim().isEmpty
              ? _selectedCategory
              : null);
      if (description != null) _descriptionController.text = description;
      if (AiValue.str(v['payer']) case final p?) _payerController.text = p;
      if (AiValue.str(v['notes']) case final n?) _notesController.text = n;
      if (AiValue.date(v['date']) case final d?) _selectedDate = d;
      _dirty = true;
      _notice = null;
    });
  }

  @override
  List<String> voiceMissing() => [
    if ((double.tryParse(_amountController.text.trim()) ?? 0) <= 0) 'amount',
  ];

  @override
  void onVoiceConfirm() => _save();

  String? _validateAmount(String? v) {
    final t = (v ?? '').trim();
    if (t.isEmpty) return 'Add an amount.';
    final parsed = double.tryParse(t);
    if (parsed == null || parsed <= 0) return 'Enter an amount above ₹0.';
    return null;
  }

  Future<void> _save() async {
    if (_saving) return;
    setState(() => _submitted = true);
    if (!_formKey.currentState!.validate()) return;

    setState(() {
      _saving = true;
      _notice = null;
    });

    final amount = double.tryParse(_amountController.text.trim()) ?? 0.0;
    final typed = _descriptionController.text.trim();
    // Left empty, the entry is named by its category, or by its type.
    final description = typed.isNotEmpty
        ? typed
        : RevenueBuilder.sentence(
            _selectedCategory ??
                switch (_formType) {
                  _TransactionFormType.income => 'payment',
                  _TransactionFormType.expense => 'expense',
                  _TransactionFormType.pending => 'pending payment',
                },
          );
    final payer = _payerController.text.trim();
    final notes = _notesController.text.trim();
    final procedure = _procedureController.text.trim();
    final now = DateTime.now();

    try {
      if (_formType == _TransactionFormType.pending) {
        await _repository.createPendingPayment(
          PendingPayment(
            id: '',
            doctorId: '',
            date: _selectedDate,
            description: description,
            amount: amount,
            isPaid: false,
            payer: payer.isEmpty ? null : payer,
            notes: notes.isEmpty ? null : notes,
            createdAt: now,
            updatedAt: now,
          ),
        );
      } else {
        final kind = _formType == _TransactionFormType.income
            ? TransactionKind.income
            : TransactionKind.expense;

        final fullDesc = notes.isEmpty ? description : '$description ($notes)';

        await _repository.createRevenueEntry(
          RevenueEntry(
            id: '',
            doctorId: '',
            date: _selectedDate,
            description: fullDesc,
            amount: amount,
            type: RevenueType.miscellaneous,
            kind: kind,
            payer: payer.isEmpty ? null : payer,
            paymentMode: kind == TransactionKind.income
                ? _paymentMode?.value
                : null,
            category: kind == TransactionKind.expense
                ? _expenseCategory?.value
                : null,
            procedure: kind == TransactionKind.income && procedure.isNotEmpty
                ? procedure
                : null,
            createdAt: now,
            updatedAt: now,
          ),
        );
      }

      if (!mounted) return;
      Navigator.of(context).pop(true);
    } on RevenueValidationException catch (e) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _notice = e.message;
      });
    } catch (_) {
      if (!mounted) return;
      final what = switch (_formType) {
        _TransactionFormType.income => 'this payment',
        _TransactionFormType.expense => 'this expense',
        _TransactionFormType.pending => 'this pending payment',
      };
      setState(() {
        _saving = false;
        _notice = "Couldn't save $what. Check your connection and try again.";
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final (
      CruIconData icon,
      CruTileTone tone,
      String title,
      String subtitle,
    ) = switch (_formType) {
      _TransactionFormType.income => (
        CruIcons.rupee,
        CruTileTone.green,
        'Record payment',
        'Patient fees, clinic earnings or other money received',
      ),
      _TransactionFormType.expense => (
        RevenueIcons.receipt,
        CruTileTone.neutral,
        'Record expense',
        'Supplies, salaries, rent and other clinic costs',
      ),
      _TransactionFormType.pending => (
        CruIcons.clock,
        CruTileTone.amber,
        'Add pending payment',
        'An unpaid balance to collect later',
      ),
    };
    final submitLabel = switch (_formType) {
      _TransactionFormType.income => 'Record payment',
      _TransactionFormType.expense => 'Record expense',
      _TransactionFormType.pending => 'Save pending payment',
    };
    final (String payerLabel, String payerHint) = switch (_formType) {
      _TransactionFormType.income => (
        'Received from',
        'Patient, self-pay or insurer',
      ),
      _TransactionFormType.expense => ('Paid to', 'Supplier, landlord or lab'),
      _TransactionFormType.pending => (
        'Owed by',
        'Patient, insurer or company',
      ),
    };

    return CruFormDialog(
      title: title,
      subtitle: subtitle,
      leading: CruIconTile(icon: icon, tone: tone),
      submitLabel: submitLabel,
      onSubmit: _save,
      busy: _saving,
      dirty: _dirty,
      notice: _notice,
      body: Form(
        key: _formKey,
        autovalidateMode: _submitted
            ? AutovalidateMode.onUserInteraction
            : AutovalidateMode.disabled,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            CruFormSection(
              first: true,
              title: 'Amount',
              children: [
                CruFieldFrame(
                  label: 'Type',
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: CruSegmentedControl<_TransactionFormType>(
                      semanticLabel: 'Transaction type',
                      segments: const [
                        CruSegment(_TransactionFormType.income, 'Money in'),
                        CruSegment(_TransactionFormType.expense, 'Money out'),
                        CruSegment(_TransactionFormType.pending, 'Pending'),
                      ],
                      selected: _formType,
                      onChanged: _onTypeChanged,
                    ),
                  ),
                ),
                CruFieldRow(
                  children: [
                    CruTextField(
                      label: 'Amount',
                      controller: _amountController,
                      autofocus: _amountController.text.isEmpty,
                      prefix: '₹',
                      hint: '0',
                      tabular: true,
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                      ),
                      inputFormatters: [
                        FilteringTextInputFormatter.allow(RegExp(r'[0-9.]')),
                      ],
                      validator: _validateAmount,
                      onChanged: _edited,
                    ),
                    CruPickerField(
                      label: 'Date',
                      icon: CruIcons.calendar,
                      value: DateFormat('d MMM yyyy').format(_selectedDate),
                      placeholder: 'Pick a date',
                      trailing:
                          RevenueBuilder.sameDay(_selectedDate, DateTime.now())
                          ? const CruInfoPill(text: 'Today')
                          : null,
                      onTap: _pickDate,
                    ),
                  ],
                ),
              ],
            ),
            CruFormSection(
              title: 'Details',
              children: [
                CruFieldFrame(
                  label: 'Category',
                  optional: true,
                  child: Wrap(
                    spacing: CruSpace.s8,
                    runSpacing: CruSpace.s8,
                    children: [
                      for (final cat in _currentCategories)
                        IntrinsicWidth(
                          child: _CategoryChip(
                            label: RevenueBuilder.sentence(cat),
                            selected: _selectedCategory == cat,
                            onTap: () => _onCategoryTap(cat),
                          ),
                        ),
                    ],
                  ),
                ),
                if (_formType == _TransactionFormType.income)
                  CruFieldFrame(
                    label: 'Paid by',
                    optional: true,
                    child: Wrap(
                      spacing: CruSpace.s8,
                      runSpacing: CruSpace.s8,
                      children: [
                        for (final mode in _paymentModes)
                          IntrinsicWidth(
                            child: _CategoryChip(
                              label: mode.label,
                              selected: _paymentMode == mode,
                              onTap: () => setState(() {
                                _paymentMode = _paymentMode == mode
                                    ? null
                                    : mode;
                                _dirty = true;
                              }),
                            ),
                          ),
                      ],
                    ),
                  ),
                if (_formType == _TransactionFormType.expense)
                  CruFieldFrame(
                    label: 'Spent on',
                    optional: true,
                    child: Wrap(
                      spacing: CruSpace.s8,
                      runSpacing: CruSpace.s8,
                      children: [
                        for (final c in ExpenseCategory.values)
                          IntrinsicWidth(
                            child: _CategoryChip(
                              label: c.label,
                              selected: _expenseCategory == c,
                              onTap: () => setState(() {
                                _expenseCategory = _expenseCategory == c
                                    ? null
                                    : c;
                                _dirty = true;
                              }),
                            ),
                          ),
                      ],
                    ),
                  ),
                if (_formType == _TransactionFormType.income)
                  CruTextField(
                    label: 'Treatment',
                    optional: true,
                    controller: _procedureController,
                    hint: 'Root canal, scaling…',
                    textCapitalization: TextCapitalization.sentences,
                    onChanged: _edited,
                  ),
                CruTextField(
                  label: 'Description',
                  optional: true,
                  controller: _descriptionController,
                  hint: 'Root canal consultation, gloves and masks…',
                  textCapitalization: TextCapitalization.sentences,
                  onChanged: _edited,
                ),
                CruMoreFields(
                  label: '$payerLabel, notes',
                  open:
                      _payerController.text.isNotEmpty ||
                      _notesController.text.isNotEmpty,
                  children: [
                    CruTextField(
                      label: payerLabel,
                      optional: true,
                      controller: _payerController,
                      hint: payerHint,
                      textCapitalization: TextCapitalization.words,
                      onChanged: _edited,
                    ),
                    CruTextField(
                      label: 'Notes',
                      optional: true,
                      controller: _notesController,
                      maxLines: 3,
                      hint: 'Invoice number, cheque ID or voucher',
                      textCapitalization: TextCapitalization.sentences,
                      onChanged: _edited,
                    ),
                  ],
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// A category preset: inset capsule, filled with the label colour when
/// chosen.
class _CategoryChip extends StatelessWidget {
  const _CategoryChip({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    return Semantics(
      selected: selected,
      child: CruPressable(
        onTap: onTap,
        semanticLabel: label,
        builder: (context, hovered) => AnimatedContainer(
          duration: CruMotion.of(context, CruMotion.fast),
          curve: CruMotion.curve,
          height: CruSize.chip,
          padding: const EdgeInsets.symmetric(horizontal: CruSpace.s12),
          alignment: Alignment.center,
          decoration: ShapeDecoration(
            color: selected
                ? c.label
                : hovered
                ? cruHoverShade(c.inset, c)
                : c.inset,
            shape: const StadiumBorder(),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (selected) ...[
                CruIcon(
                  CruIcons.check,
                  size: 14,
                  strokeWidth: 2.2,
                  color: c.surface,
                ),
                const SizedBox(width: CruSpace.s6),
              ],
              Text(
                label,
                maxLines: 1,
                style: (selected ? CruType.subhead.w600 : CruType.subhead.w500)
                    .tint(selected ? c.surface : c.label2),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
