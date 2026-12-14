/// Shared rules for UPI links and bank-transfer details.
library;

/// A `upi://pay` link. [amount] is left out when null or not positive.
String buildUpiUri({
  required String upiId,
  required String payeeName,
  required String note,
  double? amount,
}) {
  return 'upi://pay?'
      'pa=${Uri.encodeComponent(upiId.trim())}&'
      'pn=${Uri.encodeComponent(payeeName.trim())}&'
      '${amount != null && amount > 0 ? 'am=${amount.toStringAsFixed(2)}&' : ''}'
      'cu=INR&'
      'tn=${Uri.encodeComponent(note)}';
}

/// NPCI's UPI address for paying a bank account by its number and IFSC. Not
/// every UPI app accepts it.
String accountUpiAddress(String accountNumber, String ifsc) =>
    '${accountNumber.trim()}@${ifsc.trim().toUpperCase()}.ifsc.npci';

/// Label and value of each bank detail to show. Empty unless both the
/// account number and the IFSC are set, as a transfer needs both.
List<(String, String)> bankTransferRows({
  required String accountName,
  required String accountNumber,
  required String ifsc,
  required String bankName,
}) {
  if (accountNumber.trim().isEmpty || ifsc.trim().isEmpty) return const [];
  return [
    if (accountName.trim().isNotEmpty) ('Name', accountName.trim()),
    ('A/c no', accountNumber.trim()),
    ('IFSC', ifsc.trim()),
    if (bankName.trim().isNotEmpty) ('Bank', bankName.trim()),
  ];
}

/// UPI IDs are optional; when given, name@bank.
String? validateUpiId(String? value) {
  final v = value?.trim() ?? '';
  final ok = RegExp(r'^[\w.\-]{2,}@[\w.\-]{2,}$').hasMatch(v);
  return v.isEmpty || ok ? null : 'Looks like name@bank';
}

/// Account numbers are optional; when given, 6 to 20 digits.
String? validateAccountNumber(String? value) {
  final v = value?.trim() ?? '';
  if (v.isEmpty || RegExp(r'^[0-9]{6,20}$').hasMatch(v)) return null;
  return 'Account number must be 6 to 20 digits';
}

/// IFSC is optional; when given, four letters, a zero, six letters or digits.
String? validateIfsc(String? value) {
  final v = value?.trim() ?? '';
  if (v.isEmpty || RegExp(r'^[A-Z]{4}0[A-Z0-9]{6}$').hasMatch(v)) return null;
  return 'Enter a valid IFSC, like HDFC0001234';
}
