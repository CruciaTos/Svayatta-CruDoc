import 'dart:math';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:doctor_management_app/core/services/auth_providers.dart';
import 'package:doctor_management_app/core/services/demo_session_service.dart';
import 'package:doctor_management_app/core/services/encryption_key_manager.dart';
import 'package:doctor_management_app/core/services/field_cipher.dart';
import 'package:doctor_management_app/features/dental/referrals/referral_network.dart';

/// Maximum length of one short message to a referrer, in Unicode code points.
const int kReferrerMessageMax = 150;

/// Deterministic chat document id for two doctors' uids.
String referrerChatId(String uidA, String uidB) {
  final pair = [uidA, uidB]..sort();
  return '${pair[0]}_${pair[1]}';
}

const _idChars =
    'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789_-';
final _rng = Random.secure();

/// Generates a client-side message id accepted by `sendMessage`.
String newReferrerMessageId() =>
    List.generate(20, (_) => _idChars[_rng.nextInt(_idChars.length)]).join();

/// Summary of a 1:1 referrer chat (`referrer_chats/{chatId}`).
class ReferrerChat {
  const ReferrerChat({
    required this.id,
    required this.uids,
    required this.lastFromUid,
    required this.lastText,
    required this.lastAt,
    required this.readAt,
  });

  final String id;
  final List<String> uids;
  final String lastFromUid;
  final String lastText;
  final DateTime? lastAt;

  /// Per-uid read cursor in milliseconds since epoch.
  final Map<String, int> readAt;

  factory ReferrerChat.fromMap(String id, Map<String, dynamic> d) {
    final key = EncryptionKeyManager.chatKey(id);
    final rawRead = d['readAt'];
    final readMap = <String, int>{};
    if (rawRead is Map) {
      for (final e in rawRead.entries) {
        if (e.value is num) {
          readMap['${e.key}'] = (e.value as num).toInt();
        }
      }
    }
    return ReferrerChat(
      id: id,
      uids: [for (final u in d['uids'] as List? ?? const []) '$u'],
      lastFromUid: d['lastFromUid'] as String? ?? '',
      lastText: FieldCipher.decryptWith(d['lastText'] as String?, key),
      lastAt: (d['lastAt'] as Timestamp?)?.toDate(),
      readAt: readMap,
    );
  }
}

/// One short message inside `referrer_chats/{chatId}/messages/{id}`.
class ReferrerMessage {
  const ReferrerMessage({
    required this.id,
    required this.fromUid,
    required this.text,
    required this.createdAt,
  });

  final String id;
  final String fromUid;
  final String text;
  final DateTime createdAt;

  factory ReferrerMessage.fromMap(
    String id,
    String chatId,
    Map<String, dynamic> d,
  ) {
    final key = EncryptionKeyManager.chatKey(chatId);
    final ts = d['createdAt'];
    return ReferrerMessage(
      id: id,
      fromUid: d['fromUid'] as String? ?? '',
      text: FieldCipher.decryptWith(d['text'] as String?, key),
      createdAt: ts is Timestamp ? ts.toDate() : DateTime.now(),
    );
  }
}

extension ReferrerChatApi on ReferralNetworkApi {
  /// Sends a short message to [toUid] with idempotent [messageId].
  Future<void> sendMessage({
    required String toUid,
    required String text,
    required String messageId,
  }) async {
    await callAction('sendMessage', {
      'toUid': toUid,
      'text': text,
      'messageId': messageId,
    });
  }

  /// Marks messages from [otherUid] read up to [upTo] (milliseconds).
  Future<void> markRead({required String otherUid, required int upTo}) async {
    await callAction('markRead', {'otherUid': otherUid, 'upTo': upTo});
  }
}

/// All referrer chats the signed-in doctor is part of, keyed by chat id.
final referrerChatsProvider = StreamProvider<Map<String, ReferrerChat>>((ref) {
  final uid = ref.watch(authStateProvider).value?.uid;
  if (uid == null || DemoSessionService.isDemoMode) {
    return Stream.value(const {});
  }
  return FirebaseFirestore.instance
      .collection('referrer_chats')
      .where('uids', arrayContains: uid)
      .snapshots()
      .map(
        (snap) => {
          for (final d in snap.docs) d.id: ReferrerChat.fromMap(d.id, d.data()),
        },
      );
});

/// Latest 100 messages in [chatId], newest first as stored.
final referrerMessagesProvider =
    StreamProvider.autoDispose.family<List<ReferrerMessage>, String>((
      ref,
      chatId,
    ) {
      final uid = ref.watch(authStateProvider).value?.uid;
      if (uid == null || chatId.isEmpty || DemoSessionService.isDemoMode) {
        return Stream.value(const []);
      }
      return FirebaseFirestore.instance
          .collection('referrer_chats')
          .doc(chatId)
          .collection('messages')
          .orderBy('createdAt', descending: true)
          .limit(100)
          .snapshots()
          .map(
            (snap) => [
              for (final d in snap.docs)
                ReferrerMessage.fromMap(d.id, chatId, d.data()),
            ],
          );
    });
