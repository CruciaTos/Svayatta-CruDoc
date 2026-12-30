import 'package:doctor_management_app/features/revenue/domain/invoice_id.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('bills made at the same clock reading never share an id', () {
    final now = DateTime(2026, 12, 30, 20);
    final ids = {for (var i = 0; i < 100000; i++) newInvoiceId(now)};
    expect(ids, hasLength(100000));
  });

  test('an id is a plain document id that starts with the year', () {
    expect(
      newInvoiceId(DateTime(2027)),
      matches(RegExp(r'^INV-2027-[0-9A-HJKMNP-TV-Z]{12}$')),
    );
  });
}
