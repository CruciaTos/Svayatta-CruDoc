/// How an income entry was paid. Stored as [value] in
/// `RevenueEntry.paymentMode`; null means not recorded.
enum PaymentMode {
  cash('cash', 'Cash'),
  upi('upi', 'UPI'),
  gpay('gpay', 'GPay'),
  phonepe('phonepe', 'PhonePe'),
  paytm('paytm', 'Paytm'),
  card('card', 'Card'),
  bankTransfer('bank', 'Bank transfer'),
  cheque('cheque', 'Cheque'),
  insurance('insurance', 'Insurance'),
  other('other', 'Other');

  const PaymentMode(this.value, this.label);

  final String value;
  final String label;

  /// Null for null or unknown values, so old entries stay untagged.
  static PaymentMode? fromValue(String? value) {
    for (final m in PaymentMode.values) {
      if (m.value == value) return m;
    }
    return null;
  }
}

/// What an expense was for. Stored as [value] in
/// `RevenueEntry.category`; null means not recorded.
enum ExpenseCategory {
  rent('rent', 'Rent'),
  salary('salary', 'Salary'),
  lab('lab', 'Lab'),
  supplies('supplies', 'Supplies'),
  utilities('utilities', 'Utilities'),
  marketing('marketing', 'Marketing'),
  other('other', 'Other');

  const ExpenseCategory(this.value, this.label);

  final String value;
  final String label;

  /// Null for null or unknown values, so old entries stay untagged.
  static ExpenseCategory? fromValue(String? value) {
    for (final c in ExpenseCategory.values) {
      if (c.value == value) return c;
    }
    return null;
  }
}
