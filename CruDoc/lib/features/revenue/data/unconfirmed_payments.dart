/// UPI or bank payments asked for on this phone that no bank SMS confirmed
/// and nobody marked received. After [unconfirmedAfter] they become a
/// suggestion to check the payment app. Kept on this phone only.
library;

import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// How long a shown QR waits for the bank before it counts as not confirmed.
const unconfirmedAfter = Duration(minutes: 5);

/// One payment asked for: who, how much, and when the QR or details went up.
class UnconfirmedPayment {
  const UnconfirmedPayment({
    required this.patientId,
    required this.patientName,
    required this.paise,
    required this.since,
    this.single = true,
    this.sessions = const {},
    this.note = '',
  });

  final String patientId;
  final String patientName;
  final int paise;
  final DateTime since;

  /// What was being collected, so a bank SMS that comes after the screen
  /// closed can still be recorded the same way: one plain amount, or these
  /// sessions (visit id to rupees).
  final bool single;
  final Map<String, double> sessions;
  final String note;

  // Short keys: PaymentSmsReceiver.kt reads p, n, a and s too.
  Map<String, Object> toJson() => {
    'p': patientId,
    'n': patientName,
    'a': paise,
    's': since.millisecondsSinceEpoch,
    'g': single,
    'v': sessions,
    't': note,
  };

  static UnconfirmedPayment? fromJson(Object? json) {
    if (json is! Map) return null;
    final id = json['p'], name = json['n'], paise = json['a'], at = json['s'];
    if (id is! String || paise is! int || at is! int) return null;
    final sessions = json['v'];
    final note = json['t'];
    return UnconfirmedPayment(
      patientId: id,
      patientName: name is String ? name : '',
      paise: paise,
      since: DateTime.fromMillisecondsSinceEpoch(at),
      single: json['g'] != false,
      sessions: {
        if (sessions is Map)
          for (final MapEntry(:key, :value) in sessions.entries)
            if (key is String && value is num) key: value.toDouble(),
      },
      note: note is String ? note : '',
    );
  }
}

/// One entry per patient: asking again replaces the amount, recording any
/// payment from the patient removes it. Entries older than a week drop off.
class UnconfirmedPayments extends AsyncNotifier<List<UnconfirmedPayment>> {
  static const _key = 'payments.unconfirmed';
  static const _keep = Duration(days: 7);

  @override
  Future<List<UnconfirmedPayment>> build() async =>
      readFrom(await SharedPreferences.getInstance());

  /// The saved list, also for the advisor's closed-app check.
  static List<UnconfirmedPayment> readFrom(SharedPreferences prefs) {
    try {
      final raw = prefs.getString(_key);
      if (raw == null) return const [];
      final cutoff = DateTime.now().subtract(_keep);
      return [
        for (final item in jsonDecode(raw) as List)
          if (UnconfirmedPayment.fromJson(item) case final p?
              when p.since.isAfter(cutoff))
            p,
      ];
    } catch (e) {
      debugPrint('unconfirmed payments read failed: $e');
      return const [];
    }
  }

  /// A QR or the bank details were shown for [paise] from the patient.
  Future<void> asked(UnconfirmedPayment payment) async => _write([
    for (final p in await future)
      if (p.patientId != payment.patientId) p,
    payment,
  ]);

  /// Money from [patientId] was recorded, or the doctor cleared it.
  Future<void> settled(String patientId) async {
    final now = await future;
    if (!now.any((p) => p.patientId == patientId)) return;
    await _write([
      for (final p in now)
        if (p.patientId != patientId) p,
    ]);
  }

  Future<void> _write(List<UnconfirmedPayment> list) async {
    state = AsyncData(list);
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        _key,
        jsonEncode([for (final p in list) p.toJson()]),
      );
    } catch (e) {
      debugPrint('unconfirmed payments save failed: $e');
    }
  }
}

final unconfirmedPaymentsProvider =
    AsyncNotifierProvider<UnconfirmedPayments, List<UnconfirmedPayment>>(
      UnconfirmedPayments.new,
    );
