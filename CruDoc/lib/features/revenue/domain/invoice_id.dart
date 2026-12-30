/// The document id of a new invoice.
///
/// `invoices` is one collection for every clinic, and a write to an id that is
/// already there replaces that bill. Ids used to end in the last six digits of
/// the clock, which come round every 17 minutes, so a new bill could replace
/// an old one. The end is random now: 32^12 choices.
library;

import 'dart:math';

/// No I, L, O or U: a bill without a number shows its id.
const _letters = '0123456789ABCDEFGHJKMNPQRSTVWXYZ';

final _random = Random.secure();

String newInvoiceId(DateTime now, {Random? random}) {
  final r = random ?? _random;
  final end = List.generate(12, (_) => _letters[r.nextInt(_letters.length)]);
  return 'INV-${now.year}-${end.join()}';
}
