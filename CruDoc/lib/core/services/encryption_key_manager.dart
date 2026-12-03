import 'dart:convert';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:crypto/crypto.dart';
import 'package:encrypt/encrypt.dart' as enc;
import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

class EncryptionKeyManager {
  EncryptionKeyManager._();

  static final EncryptionKeyManager instance = EncryptionKeyManager._();

  static final FlutterSecureStorage _secureStorage = kIsWeb
      ? const FlutterSecureStorage()
      : const FlutterSecureStorage(
          aOptions: AndroidOptions(encryptedSharedPreferences: true),
        );

  // NOTE: this is a defense-in-depth constant, not a secret the app can
  // truly keep — anyone with the app binary can extract it. See the class
  // doc comment above for what this scheme does and doesn't protect against.
  static const String _appPepper =
      '7TKgLHp1WG3Mh2yywTCgZWDXJ7rLcwZ161LiZ9ct8SE=';

  enc.Key? _activeKey;
  String? _activeDoctorId;

  /// The currently loaded per-doctor key, if [loadForDoctor] has completed.
  enc.Key? get currentKey => _activeKey;

  bool get isReady => _activeKey != null;

  /// Loads (creating if necessary) the DEK for [doctorId]. Safe to call
  /// repeatedly — it's a no-op if the key for this doctor is already loaded.
  Future<void> loadForDoctor(String doctorId) async {
    if (_activeDoctorId == doctorId && _activeKey != null) return;

    final cacheKey = 'crudoc_dek_$doctorId';
    final cachedRawKey = await _secureStorage.read(key: cacheKey);
    if (cachedRawKey != null) {
      _activeKey = enc.Key(base64Decode(cachedRawKey));
      _activeDoctorId = doctorId;
      await _checkCachedKeyOnce(doctorId, cacheKey, cachedRawKey);
      return;
    }

    final kek = _deriveKek(doctorId);
    final doc = await FirebaseFirestore.instance
        .collection('doctor_keys')
        .doc(doctorId)
        .get();

    late final enc.Key dek;
    if (doc.exists && doc.data()?['wrappedKey'] is String) {
      dek = _unwrap(doc.data()!['wrappedKey'] as String, kek);
    } else {
      // A transaction, so two devices starting at once cannot each make a
      // key and overwrite the other's: whoever commits first wins, and the
      // other reads that key. Data encrypted with a lost key is unreadable.
      final ref = FirebaseFirestore.instance
          .collection('doctor_keys')
          .doc(doctorId);
      dek = await FirebaseFirestore.instance.runTransaction((tx) async {
        final latest = await tx.get(ref);
        final existing = latest.data()?['wrappedKey'];
        if (latest.exists && existing is String) return _unwrap(existing, kek);
        final fresh = enc.Key.fromSecureRandom(32);
        tx.set(ref, {
          'wrappedKey': _wrap(fresh, kek),
          'createdAt': FieldValue.serverTimestamp(),
        });
        return fresh;
      });
    }

    await _secureStorage.write(key: cacheKey, value: base64Encode(dek.bytes));
    _activeKey = dek;
    _activeDoctorId = doctorId;
  }

  /// Once per install: compares the key cached on this device with the one
  /// the server holds. If they differ, everything downloaded with the cached
  /// one came out unreadable ("enc:v1:..." instead of names), so the server's
  /// key replaces it. Offline or on any error nothing changes and the check
  /// runs again next time.
  Future<void> _checkCachedKeyOnce(
    String doctorId,
    String cacheKey,
    String cachedRawKey,
  ) async {
    // "_checked2": the first version of this check ran against a server key
    // that was later put back to the original, so every device looks again.
    final flag = '${cacheKey}_checked2';
    try {
      if (await _secureStorage.read(key: flag) == 'yes') return;
      final doc = await FirebaseFirestore.instance
          .collection('doctor_keys')
          .doc(doctorId)
          .get(const GetOptions(source: Source.server))
          .timeout(const Duration(seconds: 6));
      final wrapped = doc.data()?['wrappedKey'];
      if (!doc.exists || wrapped is! String) return;
      final serverKey = _unwrap(wrapped, _deriveKek(doctorId));
      if (base64Encode(serverKey.bytes) != cachedRawKey) {
        await _secureStorage.write(
          key: cacheKey,
          value: base64Encode(serverKey.bytes),
        );
        _activeKey = serverKey;
        debugPrint('[EncryptionKeyManager] replaced a stale cached key');
      }
      await _secureStorage.write(key: flag, value: 'yes');
    } catch (e) {
      debugPrint('[EncryptionKeyManager] key check skipped: $e');
    }
  }

  /// Clears the in-memory key (called on sign-out). The wrapped key and the
  /// secure-storage cache are left intact so the doctor doesn't lose access
  /// to their data next time they sign in on this or another device.
  void clear() {
    _activeKey = null;
    _activeDoctorId = null;
  }

  /// Forgets this device's cached copy of [doctorId]'s key, after the person
  /// lost access to that clinic. The wrapped key in Firestore stays.
  Future<void> forgetCachedKey(String doctorId) async {
    if (_activeDoctorId == doctorId) clear();
    await _secureStorage.delete(key: 'crudoc_dek_$doctorId');
  }

  /// The key a referral sent between doctors (`referral_shares/{shareId}`)
  /// has its text fields encrypted with. Both doctors derive it, whichever
  /// clinic they are in. Mirrors `shareKey` in functions/src/referrals.ts.
  static enc.Key shareKey(String shareId) {
    final digest = sha256.convert(
      utf8.encode('referral-share::$shareId::$_appPepper'),
    );
    return enc.Key(Uint8List.fromList(digest.bytes));
  }

  /// The key a referrer chat (`referrer_chats/{chatId}`) has its text fields
  /// encrypted with. Both doctors derive it. Mirrors `chatKey` in
  /// functions/src/referrals.ts.
  static enc.Key chatKey(String chatId) {
    final digest = sha256.convert(
      utf8.encode('referral-chat::$chatId::$_appPepper'),
    );
    return enc.Key(Uint8List.fromList(digest.bytes));
  }

  enc.Key _deriveKek(String doctorId) {
    final digest = sha256.convert(utf8.encode('$doctorId::$_appPepper'));
    return enc.Key(Uint8List.fromList(digest.bytes));
  }

  String _wrap(enc.Key dek, enc.Key kek) {
    final iv = enc.IV.fromSecureRandom(12);
    final encrypter = enc.Encrypter(enc.AES(kek, mode: enc.AESMode.gcm));
    final encrypted = encrypter.encryptBytes(dek.bytes, iv: iv);
    return '${base64Encode(iv.bytes)}.${base64Encode(encrypted.bytes)}';
  }

  enc.Key _unwrap(String wrapped, enc.Key kek) {
    final parts = wrapped.split('.');
    final iv = enc.IV(base64Decode(parts[0]));
    final cipherBytes = base64Decode(parts[1]);
    final encrypter = enc.Encrypter(enc.AES(kek, mode: enc.AESMode.gcm));
    final plainBytes = encrypter.decryptBytes(
      enc.Encrypted(cipherBytes),
      iv: iv,
    );
    return enc.Key(Uint8List.fromList(plainBytes));
  }
}

// TODO(security-upgrade): for a stronger threat model than the pepper-based
// KEK above, add an optional doctor-chosen "data passphrase" set once during
// onboarding: derive the KEK with `Pbkdf2(passphrase, salt: doctorId, iterations: 100000)`
// instead of `_deriveKek`, and prompt for the same passphrase the first time
// each new device signs in. Show the doctor a one-time recovery code when
// they set it, since there is no server-side password reset for it.
