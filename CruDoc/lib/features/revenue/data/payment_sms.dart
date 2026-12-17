/// Confirms a payment from the bank's credit SMS (Android). Messages are read
/// on this phone only and never uploaded.
library;

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Money a bank says it has taken in: [paise], and the UPI/bank reference.
typedef BankCredit = ({int paise, String? ref});

/// A [BankCredit] as it arrived. [key] is the same for the same message.
/// [trusted]: the sender looks like a bank's DLT header, so the credit may be
/// recorded without asking; any other sender is always asked about.
typedef BankSms = ({
  int paise,
  String? ref,
  String key,
  DateTime sent,
  bool trusted,
});

// A DLT header such as VM-HDFCBK or AD-SBIUPI-S. A phone number never matches
// (three letters are needed), nor does a promotional "-P" header.
final _header = RegExp(
  r'^(?:[A-Z]{2}-?)?(?=[A-Z0-9]*[A-Z]{3})[A-Z0-9]{3,11}(?:-[STG])?$',
  caseSensitive: false,
);

// A bank's DLT header: two letters, a dash, six letters or digits, and maybe
// -S or -T, such as VM-HDFCBK or AD-SBIINB-S. "SHOP12" or "Mom" is not one.
final _dltHeader = RegExp(
  r'^[A-Z]{2}-(?=[A-Z0-9]*[A-Z]{3})[A-Z0-9]{6}(?:-[ST])?$',
  caseSensitive: false,
);

/// Whether [sender] looks like a bank's header (see [BankSms.trusted]).
bool isBankHeader(String sender) => _dltHeader.hasMatch(sender.trim());

/// Anything that is not plainly money received. Missing a real credit only
/// means tapping "Received"; accepting a wrong one records money not paid.
final _notACredit = RegExp(
  r'\b(debit(ed)?|otp|one[ -]time|request(ed|ing)?|fail(ed|ure)?|declined?|'
  r'unsuccessful|rejected|revers(ed|al)|refund(ed)?|pending|on hold|'
  r'beneficiary|payee|credit card|loan|offer|pre-?approved|eligible|apply|'
  r'click|bill|recharge|wallet|towards|premium|emi|will|shall|would|can be|'
  r'to be|not (been )?credited|from your|credited to (your )?vpa|'
  r'sent (rs|inr|₹))',
  caseSensitive: false,
);

final _accountWord = RegExp(r'\b(a/?c|acct?|account)\b', caseSensitive: false);
final _accountDigits = RegExp(
  r'[x*]+\d{3,}|\b(a/?c|acct?|account)\W*(no\W*)?\d{3,}',
  caseSensitive: false,
);

const _amount =
    r'(?:\brs\s*[.:]?|\binr|₹)\s*([0-9][0-9,]*(?:\.[0-9]{1,2})?)'
    r'(?![0-9]|\.[0-9])(?:\s*/-)?';

// The amount has to touch "credited" or "received", so a balance or a limit
// elsewhere in the message is never taken.
final _credited = [
  '$_amount\\s*(?:has been |have been |is |was )?credited\\b',
  '\\bcredited\\s*(?:with|by|for)?[\\s:\\-]*$_amount',
  '$_amount\\s*(?:has been |is |was )?received\\s+(?:in|into)\\b',
  '\\breceived[\\s:\\-]*(?:(?:a |an )?(?:payment|amount) of )?$_amount'
      '(?:\\s+from [\\w@.\\- ]{1,40}?)?\\s+(?:in|into)\\b',
].map((p) => RegExp(p, caseSensitive: false)).toList();

final _reference = RegExp(
  r'(?:\bupi|\bref(?:erence)?\s*(?:no|id|number)?|\brrn|\butr(?:\s*no)?)'
  r'[\s.:#/\-]*(?:(?:p2[am]|cr)/)?([a-z]{0,4}\d{9,18})',
  caseSensitive: false,
);

/// The credit [body] reports, or null unless a bank header says, plainly, that
/// money has come into an account.
BankCredit? parseBankCredit(String sender, String body) {
  if (!_header.hasMatch(sender.trim())) return null;
  final text = body.replaceAll(RegExp(r'\s+'), ' ');
  if (_notACredit.hasMatch(text) ||
      !_accountWord.hasMatch(text) ||
      !_accountDigits.hasMatch(text)) {
    return null;
  }
  for (final pattern in _credited) {
    final amount = pattern.firstMatch(text)?.group(1);
    if (amount == null) continue;
    final parts = amount.replaceAll(',', '').split('.');
    final rupees = int.tryParse(parts[0]);
    if (rupees == null) return null;
    final paise =
        rupees * 100 +
        (parts.length > 1 ? int.parse(parts[1].padRight(2, '0')) : 0);
    if (paise <= 0) return null;
    return (paise: paise, ref: _reference.firstMatch(text)?.group(1));
  }
  return null;
}

/// The Settings switch, the permission and the messages (PaymentSms.kt).
abstract final class PaymentSms {
  static const _events = EventChannel('crudoc/payment_sms');
  static const _permission = MethodChannel('crudoc/payment_sms_permission');
  static const _onKey = 'payment_sms_confirm';
  static const _usedKey = 'payment_sms_used';

  static bool get supported =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  /// Switched on here, and still allowed to read messages.
  static Future<bool> isOn() async {
    if (!supported) return false;
    try {
      final prefs = await SharedPreferences.getInstance();
      return (prefs.getBool(_onKey) ?? false) &&
          await _permission.invokeMethod<bool>('granted') == true;
    } catch (e) {
      debugPrint('payment SMS setting failed: $e');
      return false;
    }
  }

  /// Asks for the permission when turning on. The answer is the new state.
  static Future<bool> setOn(bool on) async {
    var value = false;
    try {
      value = on && await _permission.invokeMethod<bool>('request') == true;
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_onKey, value);
    } catch (e) {
      debugPrint('payment SMS setting failed: $e');
    }
    return value;
  }

  /// Opens CruDoc's App info page, where SMS can be allowed.
  static Future<void> openAppInfo() async {
    try {
      await _permission.invokeMethod<void>('openAppInfo');
    } catch (e) {
      debugPrint('payment SMS app info failed: $e');
    }
  }

  /// Bank credits arriving while listened to. One listener at a time.
  static Stream<BankSms> credits() =>
      _events.receiveBroadcastStream().expand((event) => credit(event));

  /// The credit one received message [event] reports, if any. Without a
  /// reference the key holds the send time, so two alike messages differ.
  @visibleForTesting
  static List<BankSms> credit(Object? event) {
    if (event is! Map) return const [];
    final sender = event['sender'] as String? ?? '';
    final body = event['body'] as String? ?? '';
    final time = event['time'] as int? ?? 0;
    final parsed = parseBankCredit(sender, body);
    if (parsed == null) return const [];
    return [
      (
        paise: parsed.paise,
        ref: parsed.ref,
        key: parsed.ref ?? '$sender $time ${body.hashCode}',
        sent: DateTime.fromMillisecondsSinceEpoch(time),
        trusted: isBankHeader(sender),
      ),
    ];
  }

  // Bank credits PaymentSmsReceiver.kt kept while CruDoc was closed or on
  // another screen, matching a payment waiting to be confirmed.
  static const _inbox = MethodChannel('crudoc/payment_sms_inbox');
  static const _inboxKey = 'payment_sms.inbox';

  /// [onChanged] runs when a match arrives with CruDoc in front.
  static void watchInbox(VoidCallback onChanged) {
    if (!supported) return;
    _inbox.setMethodCallHandler((call) async {
      if (call.method == 'changed') onChanged();
    });
  }

  /// The kept credits, oldest first, removed as they are read.
  static Future<List<BankSms>> takeInbox() async {
    if (!supported) return const [];
    try {
      final prefs = await SharedPreferences.getInstance();
      // Written by the receiver, outside this app's cached copy.
      await prefs.reload();
      final raw = prefs.getString(_inboxKey);
      if (raw == null) return const [];
      await prefs.remove(_inboxKey);
      unawaited(_inbox.invokeMethod<void>('clearNotice'));
      return [for (final item in jsonDecode(raw) as List) ...credit(item)];
    } catch (e) {
      debugPrint('payment SMS inbox failed: $e');
      return const [];
    }
  }

  /// Marks a message as used. False if it already confirmed a collection.
  static Future<bool> claim(String key) async {
    final prefs = await SharedPreferences.getInstance();
    final used = prefs.getStringList(_usedKey) ?? const <String>[];
    if (used.contains(key)) return false;
    await prefs.setStringList(_usedKey, [
      ...used.skip(used.length > 200 ? used.length - 200 : 0),
      key,
    ]);
    return true;
  }

  /// Gives a message back after [claim] when recording it failed.
  static Future<void> unclaim(String key) async {
    final prefs = await SharedPreferences.getInstance();
    final used = prefs.getStringList(_usedKey) ?? const <String>[];
    if (used.contains(key)) {
      await prefs.setStringList(_usedKey, [
        for (final k in used)
          if (k != key) k,
      ]);
    }
  }
}
