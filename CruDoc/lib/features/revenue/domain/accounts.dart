/// Cash and bank balances. Pure: money is integer paise, and nothing here
/// reads a clock, a database or the network.
library;

import 'package:intl/intl.dart';

import 'package:doctor_management_app/features/revenue/data/models/revenue_entry.dart';
import 'package:doctor_management_app/features/revenue/domain/revenue_tags.dart';

enum AccountKind { cash, bank }

/// Midnight of [d]'s calendar day.
DateTime dayOf(DateTime d) => DateTime(d.year, d.month, d.day);

int _int(Object? v) => (v as num?)?.toInt() ?? 0;

DateTime _date(Object? v) => DateTime.fromMillisecondsSinceEpoch(_int(v));

String _string(Object? v) => v as String? ?? '';

class MoneyAccount {
  const MoneyAccount({
    required this.id,
    required this.name,
    required this.kind,
    required this.openingPaise,
    required this.openingDate,
    this.modes = const [],
  });

  final String id;
  final String name;
  final AccountKind kind;

  /// Balance at the start of [openingDate].
  final int openingPaise;
  final DateTime openingDate;

  /// Payments made these ways land in (or leave from) this account.
  final List<PaymentMode> modes;

  MoneyAccount copyWith({
    String? name,
    int? openingPaise,
    List<PaymentMode>? modes,
  }) => MoneyAccount(
    id: id,
    name: name ?? this.name,
    kind: kind,
    openingPaise: openingPaise ?? this.openingPaise,
    openingDate: openingDate,
    modes: modes ?? this.modes,
  );

  Map<String, dynamic> toMap() => {
    'id': id,
    'name': name,
    'kind': kind.name,
    'openingPaise': openingPaise,
    'openingDate': openingDate.millisecondsSinceEpoch,
    'modes': [for (final m in modes) m.value],
  };

  static MoneyAccount fromMap(Map<String, dynamic> m) => MoneyAccount(
    id: _string(m['id']),
    name: _string(m['name']),
    kind: m['kind'] == 'cash' ? AccountKind.cash : AccountKind.bank,
    openingPaise: _int(m['openingPaise']),
    openingDate: _date(m['openingDate']),
    modes: [
      for (final v in m['modes'] as List? ?? const [])
        ?PaymentMode.fromValue(v as String?),
    ],
  );
}

/// Money moved between two of the clinic's own accounts.
class AccountTransfer {
  const AccountTransfer({
    required this.id,
    required this.fromId,
    required this.toId,
    required this.paise,
    required this.date,
    this.note = '',
    this.byUid = '',
  });

  final String id;
  final String fromId;
  final String toId;
  final int paise;
  final DateTime date;
  final String note;
  final String byUid;

  Map<String, dynamic> toMap() => {
    'id': id,
    'fromId': fromId,
    'toId': toId,
    'paise': paise,
    'date': date.millisecondsSinceEpoch,
    'note': note,
    'byUid': byUid,
  };

  static AccountTransfer fromMap(Map<String, dynamic> m) => AccountTransfer(
    id: _string(m['id']),
    fromId: _string(m['fromId']),
    toId: _string(m['toId']),
    paise: _int(m['paise']),
    date: _date(m['date']),
    note: _string(m['note']),
    byUid: _string(m['byUid']),
  );
}

/// A physical count of an account, and the correction it made.
class CashCount {
  const CashCount({
    required this.id,
    required this.accountId,
    required this.date,
    required this.countedPaise,
    required this.adjustPaise,
    this.byUid = '',
  });

  final String id;
  final String accountId;
  final DateTime date;
  final int countedPaise;

  /// Counted minus the balance at the time.
  final int adjustPaise;
  final String byUid;

  Map<String, dynamic> toMap() => {
    'id': id,
    'accountId': accountId,
    'date': date.millisecondsSinceEpoch,
    'countedPaise': countedPaise,
    'adjustPaise': adjustPaise,
    'byUid': byUid,
  };

  static CashCount fromMap(Map<String, dynamic> m) => CashCount(
    id: _string(m['id']),
    accountId: _string(m['accountId']),
    date: _date(m['date']),
    countedPaise: _int(m['countedPaise']),
    adjustPaise: _int(m['adjustPaise']),
    byUid: _string(m['byUid']),
  );
}

/// Everything stored in `clinics/{clinicId}/money/accounts`.
class AccountsBook {
  const AccountsBook({
    this.accounts = const [],
    this.transfers = const [],
    this.counts = const [],
  });

  final List<MoneyAccount> accounts;
  final List<AccountTransfer> transfers;
  final List<CashCount> counts;

  MoneyAccount? account(String id) {
    for (final a in accounts) {
      if (a.id == id) return a;
    }
    return null;
  }

  /// The account [mode] pays into; null when the mode is missing or unmapped.
  MoneyAccount? accountFor(PaymentMode? mode) {
    if (mode == null) return null;
    for (final a in accounts) {
      if (a.modes.contains(mode)) return a;
    }
    return null;
  }

  static AccountsBook fromMap(Map<String, dynamic> m) {
    List<T> list<T>(String key, T Function(Map<String, dynamic>) parse) => [
      for (final v in m[key] as List? ?? const [])
        if (v is Map) parse(Map<String, dynamic>.from(v)),
    ];
    return AccountsBook(
      accounts: list('accounts', MoneyAccount.fromMap),
      transfers: list('transfers', AccountTransfer.fromMap),
      counts: list('counts', CashCount.fromMap),
    );
  }
}

/// [accounts] with [target] added or replaced. A payment mode belongs to one
/// account at most, so the target's modes are taken off the others.
List<MoneyAccount> withAccount(
  List<MoneyAccount> accounts,
  MoneyAccount target,
) {
  final others = [
    for (final a in accounts)
      a.id == target.id
          ? target
          : a.copyWith(
              modes: [
                for (final m in a.modes)
                  if (!target.modes.contains(m)) m,
              ],
            ),
  ];
  if (accounts.every((a) => a.id != target.id)) others.add(target);
  return others;
}

class LedgerLine {
  const LedgerLine({
    required this.date,
    required this.description,
    required this.deltaPaise,
    required this.balancePaise,
    this.mode,
  });

  final DateTime date;
  final String description;

  /// Positive is money in.
  final int deltaPaise;

  /// The account's balance after this line.
  final int balancePaise;

  /// Set for payments; null for transfers and counts.
  final PaymentMode? mode;
}

class AccountStatement {
  const AccountStatement({
    required this.account,
    required this.balancePaise,
    required this.todayInPaise,
    required this.todayOutPaise,
    required this.lines,
  });

  final MoneyAccount account;
  final int balancePaise;

  /// Payments and transfers dated today; count corrections are not included.
  final int todayInPaise;
  final int todayOutPaise;

  /// Newest first.
  final List<LedgerLine> lines;
}

class AccountsSummary {
  const AccountsSummary({
    required this.statements,
    required this.totalPaise,
    required this.unassigned,
    required this.unassignedInPaise,
    required this.unassignedOutPaise,
  });

  final List<AccountStatement> statements;
  final int totalPaise;

  /// Payments that count in no account, newest first.
  final List<RevenueEntry> unassigned;
  final int unassignedInPaise;
  final int unassignedOutPaise;

  AccountStatement? statement(String accountId) {
    for (final s in statements) {
      if (s.account.id == accountId) return s;
    }
    return null;
  }
}

int paiseOf(RevenueEntry e) => (e.amount * 100).round();

typedef _Move = ({
  DateTime date,
  DateTime created,
  String description,
  int delta,
  PaymentMode? mode,
  bool correction,
});

/// Balances and ledgers as of [now]. Only items dated on or after an
/// account's opening day move it.
AccountsSummary summariseAccounts(
  AccountsBook book,
  Iterable<RevenueEntry> entries,
  DateTime now,
) {
  final moves = {for (final a in book.accounts) a.id: <_Move>[]};

  void add(MoneyAccount? account, _Move move) {
    if (account == null) return;
    if (dayOf(move.date).isBefore(dayOf(account.openingDate))) return;
    moves[account.id]!.add(move);
  }

  DateTime? firstDay;
  for (final a in book.accounts) {
    final day = dayOf(a.openingDate);
    if (firstDay == null || day.isBefore(firstDay)) firstDay = day;
  }

  final unassigned = <RevenueEntry>[];
  var unassignedIn = 0;
  var unassignedOut = 0;

  for (final e in entries) {
    if (e.isDeleted) continue;
    final out = e.kind == TransactionKind.expense;
    final mode = PaymentMode.fromValue(e.paymentMode);
    final account = book.accountFor(mode);
    if (account == null) {
      if (firstDay != null && !dayOf(e.date).isBefore(firstDay)) {
        unassigned.add(e);
        if (out) {
          unassignedOut += paiseOf(e);
        } else {
          unassignedIn += paiseOf(e);
        }
      }
      continue;
    }
    add(account, (
      date: e.date,
      created: e.createdAt,
      description: e.description,
      delta: out ? -paiseOf(e) : paiseOf(e),
      mode: mode,
      correction: false,
    ));
  }

  for (final t in book.transfers) {
    final from = book.account(t.fromId);
    final to = book.account(t.toId);
    final note = t.note.isEmpty ? '' : ' · ${t.note}';
    add(from, (
      date: t.date,
      created: t.date,
      description: 'Moved to ${to?.name ?? 'another account'}$note',
      delta: -t.paise,
      mode: null,
      correction: false,
    ));
    add(to, (
      date: t.date,
      created: t.date,
      description: 'Moved from ${from?.name ?? 'another account'}$note',
      delta: t.paise,
      mode: null,
      correction: false,
    ));
  }

  for (final c in book.counts) {
    add(book.account(c.accountId), (
      date: c.date,
      created: c.date,
      description: 'Counted ${formatPaise(c.countedPaise)}',
      delta: c.adjustPaise,
      mode: null,
      correction: true,
    ));
  }

  final today = dayOf(now);
  final statements = <AccountStatement>[];
  var total = 0;
  for (final a in book.accounts) {
    final list = moves[a.id]!
      ..sort((x, y) {
        final byDate = x.date.compareTo(y.date);
        return byDate != 0 ? byDate : x.created.compareTo(y.created);
      });
    var balance = a.openingPaise;
    var todayIn = 0;
    var todayOut = 0;
    final lines = <LedgerLine>[];
    for (final m in list) {
      balance += m.delta;
      if (!m.correction && dayOf(m.date) == today) {
        if (m.delta > 0) {
          todayIn += m.delta;
        } else {
          todayOut -= m.delta;
        }
      }
      lines.add(
        LedgerLine(
          date: m.date,
          description: m.description,
          deltaPaise: m.delta,
          balancePaise: balance,
          mode: m.mode,
        ),
      );
    }
    total += balance;
    statements.add(
      AccountStatement(
        account: a,
        balancePaise: balance,
        todayInPaise: todayIn,
        todayOutPaise: todayOut,
        lines: lines.reversed.toList(),
      ),
    );
  }

  unassigned.sort((a, b) => b.date.compareTo(a.date));
  return AccountsSummary(
    statements: statements,
    totalPaise: total,
    unassigned: unassigned,
    unassignedInPaise: unassignedIn,
    unassignedOutPaise: unassignedOut,
  );
}

final NumberFormat _whole = NumberFormat.currency(
  locale: 'en_IN',
  symbol: '₹',
  decimalDigits: 0,
);
final NumberFormat _exact = NumberFormat.currency(
  locale: 'en_IN',
  symbol: '₹',
  decimalDigits: 2,
);

/// ₹1,20,500, or ₹950.50 when there are paise. Negatives read −₹200.
String formatPaise(int paise) {
  final abs = paise.abs();
  final text = (abs % 100 == 0 ? _whole : _exact).format(abs / 100);
  return paise < 0 ? '−$text' : text;
}

/// [formatPaise] with a plus sign on money in.
String formatSignedPaise(int paise) =>
    paise > 0 ? '+${formatPaise(paise)}' : formatPaise(paise);

/// Paise for a typed amount ("1,200.50"); null when it isn't one.
int? parsePaise(String text) {
  final t = text.replaceAll(RegExp(r'[,\s]'), '');
  if (!RegExp(r'^\d{1,10}(\.\d{0,2})?$').hasMatch(t)) return null;
  return (double.parse(t) * 100).round();
}
