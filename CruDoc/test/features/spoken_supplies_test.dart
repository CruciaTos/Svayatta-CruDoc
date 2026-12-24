import 'package:flutter_test/flutter_test.dart';

import 'package:doctor_management_app/features/inventory/data/models/medicine_model.dart';
import 'package:doctor_management_app/features/therapy/data/session_supplies.dart';
import 'package:doctor_management_app/features/therapy/data/spoken_supplies.dart';

final _now = DateTime(2026, 12, 24);
MedicineModel _m(String id, String name, [String unit = 'pcs']) =>
    MedicineModel(
      id: id,
      name: name,
      unit: unit,
      currentStock: 50,
      createdAt: _now,
      updatedAt: _now,
    );

void main() {
  final catalog = SupplyCatalog(const SupplyKits(), [
    _m('n', 'Acupuncture needles'),
    _m('s', 'Alcohol swabs'),
    _m('g', 'Gloves', 'pair'),
    _m('b6', 'Crepe bandage 6 inch'),
    _m('b4', 'Crepe bandage 4 inch'),
    _m('sy', 'Syringe 5 ml'),
    _m('co', 'Cotton rolls'),
    _m('pa', 'Paracetamol 500 mg', 'strip'),
  ]);

  /// "Needles 3 +1 | smit mhatre", the way it was understood.
  String read(String text) {
    final s = readSupplies(text, catalog);
    if (s == null) return '-';
    return [
      [
        for (final i in s.items)
          [
            i.matches.length > 1 ? '${i.said}?' : i.supply.name,
            i.qty ?? '_',
            if (i.more) 'more',
            if (i.pack.isNotEmpty) i.pack,
            if (i.matches.isEmpty) 'new',
          ].join(' '),
      ].join(', '),
      s.who,
      if (s.yesterday) 'yesterday',
    ].join(' | ');
  }

  const both = 'Needles 3, Swabs 2 | smit mhatre';
  const said = {
    // One thing, said many ways.
    '3 needles, 2 wipes used for Smit Mhatre': both,
    '3 needles , 2 wipes used for smit mhatre.': both,
    'Three needles and two wipes used for Smit Mhatre': both,
    'I used three needles and two swabs on Smit Mhatre today': both,
    'Used 3 needles and 2 alcohol wipes for Mr. Smit Mhatre': both,
    'Smit Mhatre, 3 needles, 2 wipes': both,
    'Smit Mhatre used 3 needles and 2 wipes': both,
    'For Smit Mhatre we used 3 needles and 2 wipes': both,
    "3 needles and 2 wipes in Smit Mhatre's session": both,
    'needles 3, wipes 2 for Smit Mhatre': both,
    'needles three wipes two used for Smit Mhatre': both,
    '3 needles to wipes used for Smit Mhatre': both,
    '3 nidles and 2 swaps used for Smit Mhatre': both,
    '3 pieces of needles and a couple of wipes used for Smit Mhatre': both,
    'Smit Mhatre ke liye teen needle aur do wipes use kiya': both,
    '3 dry needles and 2 wipes used for Smit Mhatre': both,
    'Please log 3 needles and 2 wipes for Smit Mhatre': both,
    // Other things and amounts.
    '25 needles used for Rahul Shah': 'Needles 25 | rahul shah',
    'twenty-five needles used for Rahul Shah': 'Needles 25 | rahul shah',
    'thirty needles used for Rahul': 'Needles 30 | rahul',
    '1 syringe used on Anita': 'Syringe 5 ml 1 | anita',
    'Used a syringe for Anita': 'Syringe 5 ml 1 | anita',
    'two 6 inch crepe bandages for Anita': 'Crepe bandage 6 inch 2 | anita',
    '2 crepe bandages used for Anita': 'Crepe bandages? 2 | anita',
    '4 cotton rolls used for Anita': 'Cotton rolls 4 | anita',
    '2 pairs of gloves for Anita': 'Glove pairs 2 | anita',
    '2 gloves used for Anita': 'Glove pairs 1 | anita',
    '1 strip of paracetamol used for Anita': 'Paracetamol 500 mg 1 | anita',
    // Something the clinic has no name for.
    '2 splints used for Anita': 'Splints 2 new | anita',
    // More, less and none.
    '3 more needles for Smit': 'Needles 3 more | smit',
    '3 needles more for Smit': 'Needles 3 more | smit',
    'another needle used for Smit': 'Needles 1 more | smit',
    'no wipes used for Smit': 'Swabs 0 | smit',
    // Bottles.
    'used ultrasound gel for Smit': 'Ultrasound gel _ | smit',
    'opened a new bottle of ultrasound gel for Smit': 'Ultrasound gel 1 | smit',
    'used ultrasound gel and 3 needles for Smit':
        'Ultrasound gel _, Needles 3 | smit',
    'used ultrasound gel 3 needles 2 wipes for Smit':
        'Ultrasound gel _, Needles 3, Swabs 2 | smit',
    // Nobody named.
    '3 needles used': 'Needles 3 | ',
    '3 needles used for him': 'Needles 3 | ',
    '3 needles used yesterday for Smit': 'Needles 3 | smit | yesterday',
    // Cannot be counted yet.
    'used needles for Smit': 'Needles _ | smit',
    '1 box of needles used for Smit': 'Needles 1 box | smit',
    // Not this at all.
    'open Smit Mhatre': '-',
    'book Smit Mhatre tomorrow at 3': '-',
    'Smit paid 500': '-',
    'how many needles are left': '-',
    'show me the needles in stock': '-',
    'we received 100 needles': '-',
    'add 100 needles to the stock': '-',
    'order 50 needles': '-',
    'add a note for Smit, 3 needles hurt': '-',
    'open inventory': '-',
    'Add Paracetamol 500mg, 100 tablets': '-',
    '3 needles and 2 wipes': 'Needles 3, Swabs 2 | ',
    '3 sessions used for Smit': '-',
    'he used to walk 3 days a week': '-',
    'needles': '-',
    'next patient': '-',
    'undo': '-',
    '': '-',
  };
  for (final e in said.entries) {
    test('"${e.key}"', () => expect(read(e.key), e.value));
  }

  test('works before anything is in the stock', () {
    final s = readSupplies(
      '3 needles, 2 wipes used for Smit',
      SupplyCatalog(const SupplyKits(), const []),
    )!;
    expect([for (final i in s.items) i.supply.itemId], ['', '']);
  });
}
