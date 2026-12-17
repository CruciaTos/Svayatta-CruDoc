import 'package:firebase_auth/firebase_auth.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// [base] made per signed-in user, so one person's yes is not another's on
/// a shared device. Signed out (or before Firebase starts): [base] alone.
String consentKeyFor(String base) {
  String? uid;
  try {
    uid = FirebaseAuth.instance.currentUser?.uid;
  } catch (_) {}
  return uid == null || uid.isEmpty ? base : '$base.$uid';
}

/// The doctor's choice about sending data to the cloud AI. Stored per
/// signed-in user on this device.
class AiConsent {
  static const _base = 'ai.consent.v1'; // 'yes' | 'no' | unset
  static bool? _cached;
  static String? _cachedKey;

  static Future<bool?> read() async {
    final key = consentKeyFor(_base);
    // A different user signed in: what was cached was theirs.
    if (_cachedKey != key) _cached = null;
    if (_cached != null) return _cached;
    final p = await SharedPreferences.getInstance();
    final v = p.getString(key);
    _cachedKey = key;
    return _cached = v == null ? null : v == 'yes';
  }

  static Future<void> set(bool granted) async {
    final key = consentKeyFor(_base);
    final p = await SharedPreferences.getInstance();
    await p.setString(key, granted ? 'yes' : 'no');
    _cached = granted;
    _cachedKey = key;
  }

  /// True only when the doctor said yes.
  static Future<bool> get granted async => (await read()) == true;
}

class AiConsentRequired implements Exception {
  const AiConsentRequired();
  @override
  String toString() =>
      'AI is off. Turn it on in Settings > AI assistance to use this.';
}

