import 'package:flutter_test/flutter_test.dart';

import 'package:doctor_management_app/features/dental/records/dental_records_repo.dart';
import 'package:doctor_management_app/features/dental/referrals/referral_models.dart';
import 'package:doctor_management_app/features/dental/referrals/referral_network.dart';
import 'package:doctor_management_app/features/dental/referrals/referrer_chat.dart';
import 'package:doctor_management_app/features/dental/referrals/referrer_thread.dart';

DentalRecord _rec(String id, DateTime at) => DentalRecord(
  id: id,
  patientId: 'p1',
  kind: RecKind.referral,
  data: const {},
  recordedAt: at,
  createdAt: at,
  updatedAt: at,
);

DentalReferral _ref({
  required String id,
  required ReferralDirection direction,
  String contactId = '',
  String contactName = '',
  ReferralStatus status = ReferralStatus.sent,
  List<ReferralHistoryItem> history = const [],
  String reply = '',
  DateTime? at,
  ReferralShare? share,
}) {
  final t = at ?? DateTime(2026, 11, 12, 10, 0);
  return DentalReferral(
    id: id,
    patientId: 'p1',
    direction: direction,
    contactId: contactId,
    contactName: contactName,
    contactSpecialty: '',
    reason: 'Root canal',
    teeth: const [],
    findings: '',
    question: '',
    urgency: ReferralUrgency.routine,
    attachments: const [],
    status: status,
    history: history,
    reply: reply,
    recordedAt: t,
    record: _rec(id, t),
    shareId: share?.id ?? '',
    share: share,
  );
}

ReferralShare _share({
  required String id,
  required String senderUid,
  required String recipientUid,
  DateTime? at,
}) => ReferralShare(
  id: id,
  senderUid: senderUid,
  senderName: 'Dr. Sender',
  senderSpecialty: '',
  senderClinicName: '',
  recipientUid: recipientUid,
  recipientName: 'Dr. Recipient',
  recipientSpecialty: '',
  localReferralId: 'local1',
  status: ReferralStatus.sent,
  urgency: ReferralUrgency.routine,
  teeth: const [],
  patientName: 'Asha Patil',
  patientPhone: '',
  patientGender: '',
  patientAge: null,
  reason: 'Root canal',
  findings: '',
  question: '',
  reply: '',
  attachments: const [],
  history: const [],
  createdAt: at ?? DateTime(2026, 11, 12, 10, 0),
);

void main() {
  group('referrerThread', () {
    test('referral sides and reply sides for sent and received', () {
      final entry = ReferrerEntry(
        contact: const ReferralContact(id: 'c1', name: 'Dr. Rutuja'),
      );
      final t1 = DateTime(2026, 11, 12, 10, 0);
      final t2 = DateTime(2026, 11, 12, 12, 0);
      final t3 = DateTime(2026, 11, 12, 14, 0);
      final t4 = DateTime(2026, 11, 12, 16, 0);

      entry.referrals.addAll([
        _ref(
          id: 'out1',
          direction: ReferralDirection.out,
          contactId: 'c1',
          at: t1,
          history: [ReferralHistoryItem(status: 'acknowledged', at: t2)],
          reply: 'Started therapy',
        ),
        _ref(
          id: 'in1',
          direction: ReferralDirection.inbound,
          contactId: 'c1',
          at: t3,
          history: [ReferralHistoryItem(status: 'completed', at: t4)],
          reply: 'Done and discharged',
        ),
      ]);

      final items = referrerThread(entry);
      final outRef = items
          .whereType<ThreadReferralItem>()
          .firstWhere((i) => i.referral.id == 'out1');
      final outReply = items
          .whereType<ThreadReplyItem>()
          .firstWhere((i) => i.referral.id == 'out1');
      final inRef = items
          .whereType<ThreadReferralItem>()
          .firstWhere((i) => i.referral.id == 'in1');
      final inReply = items
          .whereType<ThreadReplyItem>()
          .firstWhere((i) => i.referral.id == 'in1');

      expect(outRef.mine, isTrue);
      expect(outReply.mine, isFalse);
      expect(inRef.mine, isFalse);
      expect(inReply.mine, isTrue);
    });

    test('message side depends on myUid', () {
      final entry = ReferrerEntry(
        contact: const ReferralContact(
          id: 'c1',
          name: 'Dr. Rutuja',
          crudocUid: 'other',
        ),
      );
      final items = referrerThread(
        entry,
        myUid: 'me',
        messages: [
          ReferrerMessage(
            id: 'm1',
            fromUid: 'me',
            text: 'Hello',
            createdAt: DateTime(2026, 11, 12, 10, 0),
          ),
          ReferrerMessage(
            id: 'm2',
            fromUid: 'other',
            text: 'Hi back',
            createdAt: DateTime(2026, 11, 12, 10, 5),
          ),
        ],
      );
      expect(items.length, 2);
      expect(items[0].mine, isTrue);
      expect(items[1].mine, isFalse);
    });

    test('skips draft, sent, and repeated history entries; keeps declined note', () {
      final entry = ReferrerEntry(
        contact: const ReferralContact(id: 'c1', name: 'Dr. Rutuja'),
      );
      final t = DateTime(2026, 11, 12, 10, 0);
      entry.referrals.add(
        _ref(
          id: 'r1',
          direction: ReferralDirection.out,
          contactId: 'c1',
          at: t,
          history: [
            ReferralHistoryItem(status: 'draft', at: t),
            ReferralHistoryItem(status: 'sent', at: t.add(const Duration(minutes: 1))),
            ReferralHistoryItem(status: 'acknowledged', at: t.add(const Duration(minutes: 2))),
            ReferralHistoryItem(status: 'acknowledged', at: t.add(const Duration(minutes: 3))),
            ReferralHistoryItem(status: 'seen', at: t.add(const Duration(minutes: 4))),
            ReferralHistoryItem(
              status: 'declined',
              at: t.add(const Duration(minutes: 5)),
              note: 'Clinic closed',
            ),
          ],
        ),
      );
      final updates = referrerThread(entry).whereType<ThreadUpdateItem>().toList();
      expect(updates.map((u) => u.word), ['accepted', 'patient seen', 'declined']);
      expect(updates.last.note, 'Clinic closed');
    });

    test('oldest first, and at equal times: referral, update, reply', () {
      final entry = ReferrerEntry(
        contact: const ReferralContact(id: 'c1', name: 'Dr. Rutuja'),
      );
      final same = DateTime(2026, 11, 12, 10, 0);
      entry.referrals.add(
        _ref(
          id: 'r1',
          direction: ReferralDirection.out,
          contactId: 'c1',
          at: same,
          history: [ReferralHistoryItem(status: 'completed', at: same)],
          reply: 'All done',
        ),
      );
      final items = referrerThread(entry);
      expect(items[0], isA<ThreadReferralItem>());
      expect(items[1], isA<ThreadUpdateItem>());
      expect(items[2], isA<ThreadReplyItem>());
    });
  });

  group('buildReferrerEntries', () {
    test('matches referrals by contactId, then CruDoc uid, then name', () {
      const c1 = ReferralContact(
        id: 'c1',
        name: 'Dr. Rutuja',
        crudocUid: 'uid-rutuja',
      );
      const c2 = ReferralContact(
        id: 'c2',
        name: 'Dr. Smit',
        crudocUid: 'uid-smit',
      );
      final byId = _ref(
        id: 'r-id',
        direction: ReferralDirection.out,
        contactId: 'c1',
        contactName: 'Wrong Name',
      );
      final byUidIn = _ref(
        id: 'r-uid-in',
        direction: ReferralDirection.inbound,
        contactId: '',
        contactName: 'Dr. Rutuja Renamed',
        share: _share(id: 's1', senderUid: 'uid-rutuja', recipientUid: 'me'),
      );
      final byUidOut = _ref(
        id: 'r-uid-out',
        direction: ReferralDirection.out,
        contactId: '',
        contactName: 'Dr. Smit Renamed',
        share: _share(id: 's2', senderUid: 'me', recipientUid: 'uid-smit'),
      );
      final byName = _ref(
        id: 'r-name',
        direction: ReferralDirection.out,
        contactId: '',
        contactName: '  dr. smit ',
      );

      final entries = buildReferrerEntries(
        contacts: const [c1, c2],
        scanSenders: const [],
        referrals: [byId, byUidIn, byUidOut, byName],
        studies: const [],
      );
      final e1 = entries.firstWhere((e) => e.key == 'c1');
      final e2 = entries.firstWhere((e) => e.key == 'c2');
      expect(e1.referrals.map((r) => r.id), ['r-id', 'r-uid-in']);
      expect(e2.referrals.map((r) => r.id), ['r-uid-out', 'r-name']);
    });

    test('unsavedThreadContacts builds chat:<uid> for chat or blocked doctors not in contacts', () {
      const saved = ReferralContact(
        id: 'c1',
        name: 'Dr. Saved',
        crudocUid: 'uid-saved',
      );
      final reqChat = ReferrerRequest(
        fromUid: 'me',
        toUid: 'uid-chat',
        from: const CrudocPerson(
          doctor: CruDocDoctor(uid: 'me', name: 'Me'),
          crudocId: 'AAAA-1111',
          isDoctor: true,
        ),
        to: const CrudocPerson(
          doctor: CruDocDoctor(
            uid: 'uid-chat',
            name: 'Dr. Unsaved Chat',
            specialty: 'Endodontist',
            clinicName: 'Smile',
            city: 'Pune',
          ),
          crudocId: 'BBBB-2222',
          isDoctor: true,
        ),
        status: ReferrerRequestStatus.accepted,
      );
      final extra = unsavedThreadContacts(
        contacts: const [saved],
        myUid: 'me',
        chats: {
          'me_uid-saved': ReferrerChat(
            id: 'me_uid-saved',
            uids: const ['me', 'uid-saved'],
            lastFromUid: 'me',
            lastText: 'hi',
            lastAt: DateTime(2026, 11, 12),
            readAt: const {},
          ),
          'me_uid-chat': ReferrerChat(
            id: 'me_uid-chat',
            uids: const ['me', 'uid-chat'],
            lastFromUid: 'uid-chat',
            lastText: 'hello',
            lastAt: DateTime(2026, 11, 12),
            readAt: const {},
          ),
        },
        blockedUids: const {'uid-blocked'},
        links: {'uid-chat': reqChat},
      );
      expect(extra.length, 2);
      final chatContact = extra.firstWhere((c) => c.id == 'chat:uid-chat');
      expect(chatContact.name, 'Dr. Unsaved Chat');
      expect(chatContact.crudocId, 'BBBB-2222');
      final blockedContact = extra.firstWhere((c) => c.id == 'chat:uid-blocked');
      expect(blockedContact.name, 'CruDoc doctor');
      expect(blockedContact.crudocUid, 'uid-blocked');
    });
  });
}
