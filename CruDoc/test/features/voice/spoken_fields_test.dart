import 'package:flutter_test/flutter_test.dart';

import 'package:doctor_management_app/features/voice/domain/spoken_fields.dart';

void main() {
  group('inventory item', () {
    final cases = <String, Map<String, dynamic>>{
      'Add item paracetamol 500 mg, 100 tablets, price 2 rupees each, batch B12, expiry March 2027.':
          {
            'name': 'Paracetamol 500mg',
            'stock': 100,
            'unit': 'Tablets',
            'unitPrice': 2.0,
            'batch': 'B12',
            'expiryDate': '2027-03-31',
          },
      'surgical gloves 20 boxes 350 rupees per box from cipla': {
        'name': 'Surgical Gloves',
        'stock': 20,
        'unit': 'Boxes',
        'unitPrice': 350.0,
        'supplier': 'Cipla',
      },
      'amoxiclav 625 fifty tablets reorder at twenty supplier sun pharma': {
        'name': 'Amoxiclav 625',
        'stock': 50,
        'unit': 'Tablets',
        'reorderLevel': 20,
        'supplier': 'Sun Pharma',
      },
      'add 10 boxes of surgical masks to the inventory': {
        'name': 'Surgical Masks',
        'stock': 10,
        'unit': 'Boxes',
      },
      'Dolo 650, two hundred and fifty tablets, ₹1.50 and confirm': {
        'name': 'Dolo 650',
        'stock': 250,
        'unit': 'Tablets',
        'unitPrice': 1.5,
      },
      'insulin 2 thousand 5 hundred vials expiry twenty twenty seven': {
        'name': 'Insulin',
        'stock': 2500,
        'unit': 'Vials',
      },
      'syringes 5 ml quantity 40 expiry 12 march 2028': {
        'name': 'Syringes 5ml',
        'stock': 40,
        'expiryDate': '2028-03-12',
      },
      // Two readings: left to Gemini or the doctor.
      'cetirizine 1 strip of 10 tablets': {'name': 'Cetirizine'},
      'gauze total 500 rupees': {'name': 'Gauze Total'},
      'add item': {},
    };
    for (final MapEntry(key: said, value: want) in cases.entries) {
      if (said.contains('total')) continue;
      test(said, () => expect(readItemFields(said), want));
    }

    test('a total is not the unit price', () {
      expect(
        readItemFields('gauze, total 500 rupees').containsKey('unitPrice'),
        isFalse,
      );
    });

    test('a later sentence changes values, never the name', () {
      const now = {'name': 'Paracetamol 500mg'};
      expect(readItemFields('make it 50 tablets', current: now), {
        'stock': 50,
        'unit': 'Tablets',
      });
      expect(readItemFields('no the price is 30', current: now), {
        'unitPrice': 30.0,
      });
      expect(readItemFields('thank you doctor', current: now), isEmpty);
      expect(readItemFields('make it fifty'), isEmpty);
    });

    test('live: nothing half-said is filled, and it grows to the final', () {
      const all = 'paracetamol 500 mg 100 tablets price 25 rupees';
      final words = all.split(' ');
      final names = <Object?>{}, stocks = <Object?>{}, prices = <Object?>{};
      for (var i = 1; i <= words.length; i++) {
        final v = readItemFields(words.take(i).join(' '), live: true);
        names.add(v['name']);
        stocks.add(v['stock']);
        prices.add(v['unitPrice']);
      }
      expect(names, {null, 'Paracetamol', 'Paracetamol 500mg'});
      expect(stocks, {null, 100});
      expect(prices, {null, 25.0});
    });
  });

  group('payment', () {
    final now = DateTime(2026, 12, 30, 10);
    Map<String, dynamic> read(String s, {String kind = 'payment'}) =>
        readPaymentFields(
          s,
          now: now,
          current: {'kind': kind},
          choices: const {
            'payment categories': ['Consultation Fee', 'Follow-up Visit'],
            'expense categories': ['Rent', 'Salaries', 'Other'],
          },
        );

    test('who, how much, what for, how', () {
      expect(read('500 rupees from Rahul Patel for consultation by UPI'), {
        'amount': 500.0,
        'payer': 'Rahul Patel',
        'description': 'Consultation',
        'category': 'Consultation Fee',
        'notes': 'UPI',
      });
    });

    test('an expense, yesterday', () {
      expect(read('expense of 15000 for rent yesterday in cash'), {
        'kind': 'expense',
        'amount': 15000.0,
        'description': 'Rent',
        'category': 'Rent',
        'notes': 'Cash',
        'date': '2026-12-29',
      });
    });

    test('two amounts are not guessed between, unless corrected', () {
      expect(read('500 and 200').containsKey('amount'), isFalse);
      expect(read('500 rupees no sorry 700 rupees')['amount'], 700.0);
    });

    test('a date is not an amount', () {
      expect(read('from Riya on 12 march')['amount'], isNull);
    });
  });
}
