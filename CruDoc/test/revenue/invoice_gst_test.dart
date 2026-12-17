import 'package:flutter_test/flutter_test.dart';

import 'package:doctor_management_app/features/revenue/data/models/invoice_bill.dart';

void main() {
  test('Rs 1000 at 18% with Rs 100 off: tax on Rs 900', () {
    final t = InvoiceTotals.of(
      const InvoiceBill(
        items: [
          InvoiceBillItem(name: 'Filling', ratePaise: 100000, taxPct: 18),
        ],
        discountPaise: 10000,
      ),
    );
    expect(t.subtotal, 100000);
    expect(t.discount, 10000);
    expect(t.tax, 16200);
    expect(t.lineTax, [16200]);
    expect(t.grand, 106200);
  });

  test('the discount is shared by value across lines; line tax adds up', () {
    final t = InvoiceTotals.of(
      const InvoiceBill(
        items: [
          InvoiceBillItem(name: 'A', ratePaise: 60000, taxPct: 18),
          InvoiceBillItem(name: 'B', ratePaise: 40000, taxPct: 5),
        ],
        discountPaise: 10000,
        roundOff: false,
      ),
    );
    // A is taxed on 540.00, B on 360.00.
    expect(t.lineTax, [9720, 1800]);
    expect(t.tax, 11520);
    expect(t.grand, 90000 + 11520);
  });

  test('a discount larger than the bill is capped; no tax is left', () {
    final t = InvoiceTotals.of(
      const InvoiceBill(
        items: [InvoiceBillItem(name: 'A', ratePaise: 50000, taxPct: 18)],
        discountPaise: 100000,
      ),
    );
    expect(t.discount, 50000);
    expect(t.tax, 0);
    expect(t.grand, 0);
  });

  test('odd paise are shared without losing any', () {
    final t = InvoiceTotals.of(
      const InvoiceBill(
        items: [
          InvoiceBillItem(name: 'A', ratePaise: 333, taxPct: 12),
          InvoiceBillItem(name: 'B', ratePaise: 333, taxPct: 12),
          InvoiceBillItem(name: 'C', ratePaise: 334, taxPct: 12),
        ],
        discountPaise: 101,
        roundOff: false,
      ),
    );
    expect(t.grand, 1000 - 101 + t.tax);
    expect(t.lineTax.length, 3);
    expect(t.tax, t.lineTax.reduce((a, b) => a + b));
  });
}
