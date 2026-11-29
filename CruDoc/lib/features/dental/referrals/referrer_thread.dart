import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:doctor_management_app/core/services/auth_providers.dart';
import 'package:doctor_management_app/features/dental/referrals/referral_models.dart';
import 'package:doctor_management_app/features/dental/referrals/referral_network.dart';
import 'package:doctor_management_app/features/dental/referrals/referrer_chat.dart';
import 'package:doctor_management_app/features/dental/referrals/referrer_safety.dart';
import 'package:doctor_management_app/features/radiology/data/radiology_models.dart';
import 'package:doctor_management_app/features/radiology/data/radiology_providers.dart';

bool sameMonth(DateTime a, DateTime b) =>
    a.year == b.year && a.month == b.month;

/// One line of the Referrers list: a saved doctor or clinic, a scan sender
/// from radiology, or both when the names match.
class ReferrerEntry {
  ReferrerEntry({this.contact, this.scanSender})
    : assert(contact != null || scanSender != null);

  final ReferralContact? contact;
  final RadReferrer? scanSender;
  final List<DentalReferral> referrals = [];
  final List<RadStudy> studies = [];

  /// Stable identifier for this entry across rebuilds.
  String get key => contact != null ? contact!.id : 'scan:${scanSender!.id}';

  String get name => contact?.name ?? scanSender!.name;
  String get clinic => contact?.clinic ?? scanSender!.clinic;
  String get city => (contact?.city.isNotEmpty ?? false)
      ? contact!.city
      : scanSender?.city ?? '';

  int inMonth(DateTime now) =>
      referrals.where((r) => sameMonth(r.recordedAt, now)).length +
      studies.where((s) => sameMonth(s.receivedAt, now)).length;

  int get waiting =>
      referrals.where((r) => r.status.isOpen).length +
      studies.where((s) => s.status.isOpen).length;

  double fees(DateTime now) => studies
      .where((s) => sameMonth(s.receivedAt, now))
      .fold<double>(0, (t, s) => t + (s.fee ?? 0));
}

/// Saved doctors and clinics, plus radiology's scan senders not saved as
/// a doctor, each with their referrals and studies.
List<ReferrerEntry> buildReferrerEntries({
  required List<ReferralContact> contacts,
  required List<RadReferrer> scanSenders,
  required List<DentalReferral> referrals,
  required List<RadStudy> studies,
}) {
  String norm(String s) => s.trim().toLowerCase();
  final byName = <String, ReferrerEntry>{};
  final byContact = <String, ReferrerEntry>{};
  final byUid = <String, ReferrerEntry>{};
  final out = <ReferrerEntry>[];

  for (final c in contacts) {
    final e = ReferrerEntry(contact: c);
    out.add(e);
    byContact[c.id] = e;
    if (c.crudocUid.isNotEmpty) byUid.putIfAbsent(c.crudocUid, () => e);
    byName.putIfAbsent(norm(c.name), () => e);
  }

  final bySender = <String, ReferrerEntry>{};
  for (final r in scanSenders) {
    final same = byName[norm(r.name)];
    final e = same != null && same.scanSender == null
        ? (ReferrerEntry(contact: same.contact, scanSender: r)
            ..referrals.addAll(same.referrals))
        : ReferrerEntry(scanSender: r);
    if (same != null && same.scanSender == null) {
      out[out.indexOf(same)] = e;
      byContact[same.contact!.id] = e;
      if (same.contact!.crudocUid.isNotEmpty) {
        byUid[same.contact!.crudocUid] = e;
      }
      byName[norm(r.name)] = e;
    } else {
      out.add(e);
    }
    bySender[r.id] = e;
  }

  for (final r in referrals) {
    ReferrerEntry? target = byContact[r.contactId];
    if (target == null && r.share != null) {
      final otherUid = r.direction == ReferralDirection.inbound
          ? r.share!.senderUid
          : r.share!.recipientUid;
      if (otherUid.isNotEmpty) target = byUid[otherUid];
    }
    target ??= byName[norm(r.contactName)];
    target?.referrals.add(r);
  }

  for (final s in studies) {
    if (s.referrerId.isNotEmpty) bySender[s.referrerId]?.studies.add(s);
  }
  return out;
}

/// Builds in-memory contacts (`chat:<uid>`) for CruDoc doctors we have a chat
/// with or have blocked, when they are not in [contacts].
List<ReferralContact> unsavedThreadContacts({
  required List<ReferralContact> contacts,
  required String myUid,
  required Map<String, ReferrerChat> chats,
  required Set<String> blockedUids,
  required Map<String, ReferrerRequest> links,
}) {
  final knownUids = {
    for (final c in contacts)
      if (c.crudocUid.isNotEmpty) c.crudocUid,
  };
  final extraUids = <String>{
    for (final chat in chats.values)
      for (final u in chat.uids)
        if (u.isNotEmpty && u != myUid) u,
    for (final u in blockedUids)
      if (u.isNotEmpty && u != myUid) u,
  };
  final out = <ReferralContact>[];
  for (final uid in extraUids) {
    if (knownUids.contains(uid)) continue;
    final person = links[uid]?.other(myUid);
    final doc = person?.doctor;
    final name = (doc?.name.trim().isNotEmpty ?? false)
        ? doc!.name
        : 'CruDoc doctor';
    out.add(
      ReferralContact(
        id: 'chat:$uid',
        name: name,
        clinic: doc?.clinicName ?? '',
        specialty: doc?.specialty ?? '',
        city: doc?.city ?? '',
        crudocUid: uid,
        crudocName: doc?.name ?? '',
        crudocSpecialty: doc?.specialty ?? '',
        crudocId: person?.crudocId ?? '',
      ),
    );
  }
  return out;
}

/// Live list of referrer entries, shared by the list and open chat screens.
final referrerEntriesProvider = Provider<List<ReferrerEntry>>((ref) {
  final contacts = ref.watch(referralContactsProvider);
  final myUid = ref.watch(authStateProvider).value?.uid ?? '';
  final chats = ref.watch(referrerChatsProvider).value ?? const {};
  final blockedUids =
      ref.watch(blockedReferrerUidsProvider).value ?? const <String>{};
  // Names for people not saved: any request between us, whichever way and
  // however it ended (the links alone leave out ones I declined or blocked).
  final people = <String, ReferrerRequest>{
    for (final r
        in ref.watch(referrerRequestsProvider).value ??
            const <ReferrerRequest>[])
      r.otherUid(myUid): r,
    ...ref.watch(referrerLinksProvider),
  };
  final scanSenders =
      ref.watch(radReferrersProvider).value ?? const <RadReferrer>[];
  final studies = ref.watch(radStudiesProvider).value ?? const <RadStudy>[];
  final referrals = ref.watch(allReferralsProvider);
  final allContacts = [
    ...contacts,
    ...unsavedThreadContacts(
      contacts: contacts,
      myUid: myUid,
      chats: chats,
      blockedUids: blockedUids,
      links: people,
    ),
  ];
  return buildReferrerEntries(
    contacts: allContacts,
    scanSenders: scanSenders,
    referrals: referrals,
    studies: studies,
  );
});

/// One item in a referrer's chat timeline, oldest first.
sealed class ThreadItem {
  const ThreadItem({required this.at, required this.mine});

  final DateTime at;
  final bool mine;

  int get _order;
}

class ThreadReferralItem extends ThreadItem {
  const ThreadReferralItem({
    required this.referral,
    required super.at,
    required super.mine,
  });

  final DentalReferral referral;

  @override
  int get _order => 0;
}

class ThreadUpdateItem extends ThreadItem {
  const ThreadUpdateItem({
    required this.referral,
    required this.word,
    required this.note,
    required super.at,
  }) : super(mine: false);

  final DentalReferral referral;
  final String word;
  final String note;

  @override
  int get _order => 1;
}

class ThreadReplyItem extends ThreadItem {
  const ThreadReplyItem({
    required this.referral,
    required this.text,
    required super.at,
    required super.mine,
  });

  final DentalReferral referral;
  final String text;

  @override
  int get _order => 2;
}

class ThreadScanItem extends ThreadItem {
  const ThreadScanItem({required this.study, required super.at})
    : super(mine: false);

  final RadStudy study;

  @override
  int get _order => 3;
}

class ThreadMessageItem extends ThreadItem {
  const ThreadMessageItem({
    required this.message,
    required super.at,
    required super.mine,
  });

  final ReferrerMessage message;

  @override
  int get _order => 4;
}

const _updateWords = <String, String>{
  'acknowledged': 'accepted',
  'seen': 'patient seen',
  'completed': 'completed',
  'declined': 'declined',
  'withdrawn': 'withdrawn',
};

/// Builds the chronological (oldest first) timeline of referrals, status
/// updates, replies, radiology scans, and short messages with [e].
List<ThreadItem> referrerThread(
  ReferrerEntry e, {
  List<ReferrerMessage> messages = const [],
  String myUid = '',
}) {
  final items = <ThreadItem>[];

  for (final r in e.referrals) {
    items.add(
      ThreadReferralItem(
        referral: r,
        at: r.recordedAt,
        mine: r.direction == ReferralDirection.out,
      ),
    );

    String? prevStatus;
    for (final h in r.history) {
      if (h.status == prevStatus) continue;
      prevStatus = h.status;
      final word = _updateWords[h.status];
      if (word == null) continue;
      items.add(
        ThreadUpdateItem(
          referral: r,
          word: word,
          note: h.status == 'declined' ? h.note.trim() : '',
          at: h.at,
        ),
      );
    }

    final replyText = r.reply.trim();
    if (replyText.isNotEmpty) {
      final replyAt = r.history.isNotEmpty ? r.history.last.at : r.recordedAt;
      items.add(
        ThreadReplyItem(
          referral: r,
          text: replyText,
          at: replyAt,
          mine: r.direction == ReferralDirection.inbound,
        ),
      );
    }
  }

  for (final s in e.studies) {
    items.add(ThreadScanItem(study: s, at: s.receivedAt));
  }

  for (final m in messages) {
    items.add(
      ThreadMessageItem(
        message: m,
        at: m.createdAt,
        mine: myUid.isNotEmpty && m.fromUid == myUid,
      ),
    );
  }

  items.sort((a, b) {
    final cmp = a.at.compareTo(b.at);
    return cmp != 0 ? cmp : a._order.compareTo(b._order);
  });
  return items;
}
