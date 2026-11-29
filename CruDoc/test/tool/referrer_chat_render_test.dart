import 'dart:io';
import 'dart:ui' as ui;

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:doctor_management_app/core/services/auth_providers.dart';
import 'package:doctor_management_app/features/dental/records/dental_records_repo.dart';
import 'package:doctor_management_app/features/dental/referrals/referral_models.dart';
import 'package:doctor_management_app/features/dental/referrals/referral_network.dart';
import 'package:doctor_management_app/features/dental/referrals/referrer_chat.dart';
import 'package:doctor_management_app/features/dental/referrals/referrer_safety.dart';
import 'package:doctor_management_app/features/dental/referrals/referrer_thread_view.dart';
import 'package:doctor_management_app/features/dental/referrals/referrers_screen.dart';
import 'package:doctor_management_app/features/patients/data/models/patient.dart';
import 'package:doctor_management_app/features/patients/data/providers/patient_providers.dart';
import 'package:doctor_management_app/features/radiology/data/radiology_models.dart';
import 'package:doctor_management_app/features/radiology/data/radiology_providers.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

const _outDir = 'build/referrer_chat_render';

class _FakeUser implements User {
  _FakeUser(this.uid);
  @override
  final String uid;
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

DentalRecord _rec(String id, DateTime at) => DentalRecord(
  id: id,
  patientId: 'p1',
  kind: RecKind.referral,
  data: const {},
  recordedAt: at,
  createdAt: at,
  updatedAt: at,
);

CrudocPerson _person(String uid, String name) => CrudocPerson(
  doctor: CruDocDoctor(
    uid: uid,
    name: name,
    specialty: 'Physiotherapist',
    clinicName: 'City Clinic',
    city: 'Pune',
  ),
  crudocId: 'ABCD-1234',
  isDoctor: true,
);

void main() {
  testWidgets('render referrer list and chat screens', (tester) async {
    Directory(_outDir).createSync(recursive: true);

    final loader = FontLoader('Geist');
    for (final w in ['Regular', 'Medium', 'SemiBold', 'Bold']) {
      loader.addFont(rootBundle.load('assets/fonts/Geist/Geist-$w.ttf'));
    }
    await loader.load();

    addTearDown(() {
      tester.view.reset();
    });

    final now = DateTime.now();
    final today10 = DateTime(now.year, now.month, now.day, 10, 20);
    final today11 = DateTime(now.year, now.month, now.day, 11, 5);
    final today14 = DateTime(now.year, now.month, now.day, 14, 15);
    final today16 = DateTime(now.year, now.month, now.day, 16, 40);
    final today17 = DateTime(now.year, now.month, now.day, 17, 2);
    final today1710 = DateTime(now.year, now.month, now.day, 17, 10);
    final yesterday = now.subtract(const Duration(days: 1));

    const cAccepted = ReferralContact(
      id: 'c-accepted',
      name: 'Dr. Rutuja Kulkarni',
      clinic: 'Guvi Clinic',
      specialty: 'Physiotherapist',
      city: 'Pune',
      phone: '+919800000001',
      crudocUid: 'uid-rutuja',
      crudocName: 'Rutuja Kulkarni',
      crudocId: 'K7Q9-2XMB',
    );
    const cPending = ReferralContact(
      id: 'c-pending',
      name: 'Dr. Smit Patil',
      clinic: 'City Hospital',
      specialty: 'Anaesthesiologist',
      city: 'Mumbai',
      crudocUid: 'uid-smit',
    );
    const cDeclined = ReferralContact(
      id: 'c-declined',
      name: 'Dr. Meera Shah',
      clinic: 'Heart Care',
      specialty: 'Cardiologist',
      crudocUid: 'uid-meera',
    );
    const cEmpty = ReferralContact(
      id: 'c-empty',
      name: 'Dr. Vikram Joshi',
      clinic: 'Smile Studio',
      specialty: 'Endodontist',
      crudocUid: 'uid-vikram',
    );
    const cNoReq = ReferralContact(
      id: 'c-noreq',
      name: 'Dr. Neha Deshmukh',
      clinic: 'Ortho Care',
      specialty: 'Orthodontist',
      crudocUid: 'uid-neha',
    );
    const cSaved = ReferralContact(
      id: 'c-saved',
      name: 'Dr. Anil Verma',
      clinic: 'Verma Dental',
      specialty: 'Prosthodontist',
    );
    final scanOnly = RadReferrer(
      id: 'rad-1',
      name: 'Dr. Kiran Rao',
      clinic: 'Rao Diagnostics',
      city: 'Nashik',
      createdAt: yesterday,
    );
    final scanRutuja = RadReferrer(
      id: 'rad-rutuja',
      name: 'Dr. Rutuja Kulkarni',
      clinic: 'Guvi Clinic',
      city: 'Pune',
      createdAt: yesterday,
    );

    final patients = [
      Patient(
        id: 'p1',
        doctorId: 'me',
        firstName: 'Asha',
        lastName: 'Patil',
        phone: '9811111111',
        email: '',
        gender: 'Female',
        dateOfBirth: DateTime(1990, 5, 1),
        diagnosis: const [],
        notes: '',
        oldId: '',
        abhaNumber: '',
        abhaAddress: '',
        packageBalance: 0,
        isArchived: false,
        createdAt: yesterday,
        updatedAt: yesterday,
      ),
    ];

    final links = <String, ReferrerRequest>{
      'uid-rutuja': ReferrerRequest(
        fromUid: 'me',
        toUid: 'uid-rutuja',
        from: _person('me', 'Me'),
        to: _person('uid-rutuja', 'Rutuja Kulkarni'),
        status: ReferrerRequestStatus.accepted,
      ),
      'uid-smit': ReferrerRequest(
        fromUid: 'me',
        toUid: 'uid-smit',
        from: _person('me', 'Me'),
        to: _person('uid-smit', 'Smit Patil'),
        status: ReferrerRequestStatus.pending,
      ),
      'uid-meera': ReferrerRequest(
        fromUid: 'me',
        toUid: 'uid-meera',
        from: _person('me', 'Me'),
        to: _person('uid-meera', 'Meera Shah'),
        status: ReferrerRequestStatus.declined,
        answeredAt: now.subtract(const Duration(hours: 2)),
      ),
      'uid-vikram': ReferrerRequest(
        fromUid: 'me',
        toUid: 'uid-vikram',
        from: _person('me', 'Me'),
        to: _person('uid-vikram', 'Vikram Joshi'),
        status: ReferrerRequestStatus.accepted,
      ),
    };

    final referrals = <DentalReferral>[
      DentalReferral(
        id: 'ref-sent',
        patientId: 'p1',
        direction: ReferralDirection.out,
        contactId: 'c-accepted',
        contactName: 'Dr. Rutuja Kulkarni',
        contactSpecialty: 'Physiotherapist',
        reason: 'Knee pain and TMJ physiotherapy evaluation',
        teeth: const ['36', '37'],
        findings: '',
        question: '',
        urgency: ReferralUrgency.urgent,
        attachments: const ['xray.png', 'notes.pdf'],
        status: ReferralStatus.completed,
        history: [
          ReferralHistoryItem(status: 'acknowledged', at: today11),
          ReferralHistoryItem(status: 'completed', at: today16),
        ],
        reply: 'Started therapy; responds well to ultrasound.',
        recordedAt: today10,
        record: _rec('ref-sent', today10),
        shareId: 'sh-1',
      ),
      DentalReferral(
        id: 'ref-wait',
        patientId: 'p1',
        direction: ReferralDirection.inbound,
        contactId: 'c-accepted',
        contactName: 'Dr. Rutuja Kulkarni',
        contactSpecialty: 'Physiotherapist',
        reason: 'Follow-up dental clearance',
        teeth: const [],
        findings: '',
        question: '',
        urgency: ReferralUrgency.routine,
        attachments: const [],
        status: ReferralStatus.sent,
        history: const [],
        reply: '',
        recordedAt: today14,
        record: _rec('ref-wait', today14),
        shareId: 'sh-2',
        share: ReferralShare(
          id: 'sh-2',
          senderUid: 'uid-rutuja',
          senderName: 'Dr. Rutuja Kulkarni',
          senderSpecialty: 'Physiotherapist',
          senderClinicName: 'Guvi Clinic',
          recipientUid: 'me',
          recipientName: 'Dr. Me',
          recipientSpecialty: 'Dentist',
          localReferralId: 'l2',
          status: ReferralStatus.sent,
          urgency: ReferralUrgency.routine,
          teeth: const [],
          patientName: 'Asha Patil',
          patientPhone: '',
          patientGender: '',
          patientAge: 36,
          reason: 'Follow-up dental clearance',
          findings: '',
          question: '',
          reply: '',
          attachments: const [],
          history: const [],
          createdAt: today14,
        ),
      ),
      DentalReferral(
        id: 'ref-draft',
        patientId: 'p1',
        direction: ReferralDirection.out,
        contactId: 'c-accepted',
        contactName: 'Dr. Rutuja Kulkarni',
        contactSpecialty: 'Physiotherapist',
        reason: 'Post-op rehab draft',
        teeth: const [],
        findings: '',
        question: '',
        urgency: ReferralUrgency.routine,
        attachments: const [],
        status: ReferralStatus.draft,
        history: const [],
        reply: '',
        recordedAt: yesterday,
        record: _rec('ref-draft', yesterday),
      ),
      DentalReferral(
        id: 'ref-declined',
        patientId: 'p1',
        direction: ReferralDirection.out,
        contactId: 'c-accepted',
        contactName: 'Dr. Rutuja Kulkarni',
        contactSpecialty: 'Physiotherapist',
        reason: 'Evening slot request',
        teeth: const [],
        findings: '',
        question: '',
        urgency: ReferralUrgency.routine,
        attachments: const [],
        status: ReferralStatus.declined,
        history: [
          ReferralHistoryItem(
            status: 'declined',
            at: yesterday.add(const Duration(hours: 2)),
            note: 'Clinic closed on Sundays',
          ),
        ],
        reply: '',
        recordedAt: yesterday,
        record: _rec('ref-declined', yesterday),
      ),
    ];

    final studies = <RadStudy>[
      RadStudy(
        id: 'st-1',
        patientId: 'p1',
        patientName: 'Asha Patil',
        modality: RadModality.cbct,
        studyDate: today10,
        receivedAt: today11,
        createdAt: today11,
        updatedAt: today11,
        description: 'Mandible 36-37 FOV',
        referrerId: 'rad-1',
        status: RadStudyStatus.delivered,
        fee: 2500,
      ),
      RadStudy(
        id: 'st-rutuja',
        patientId: 'p1',
        patientName: 'Asha Patil',
        modality: RadModality.cbct,
        studyDate: today10,
        receivedAt: today11.add(const Duration(minutes: 20)),
        createdAt: today11.add(const Duration(minutes: 20)),
        updatedAt: today11.add(const Duration(minutes: 20)),
        description: 'Mandible 36-37 FOV',
        referrerId: 'rad-rutuja',
        status: RadStudyStatus.delivered,
        fee: 2500,
      ),
    ];

    final rutujaChatId = referrerChatId('me', 'uid-rutuja');
    final msg150 = List.filled(150, 'a').join();
    final rutujaMessages = <ReferrerMessage>[
      ReferrerMessage(
        id: 'm3',
        fromUid: 'me',
        text: 'Please confirm when she visits next.',
        createdAt: today1710,
      ),
      ReferrerMessage(
        id: 'm2',
        fromUid: 'uid-rutuja',
        text: msg150,
        createdAt: today17,
      ),
      ReferrerMessage(
        id: 'm1',
        fromUid: 'me',
        text: 'Thanks, noted.',
        createdAt: today16.add(const Duration(minutes: 5)),
      ),
    ];

    final chats = <String, ReferrerChat>{
      rutujaChatId: ReferrerChat(
        id: rutujaChatId,
        uids: const ['me', 'uid-rutuja'],
        lastFromUid: 'uid-rutuja',
        lastText: 'Sure, will update you after 5 pm.',
        lastAt: today1710,
        readAt: {
          'uid-rutuja': today17.millisecondsSinceEpoch,
          'me': today16.millisecondsSinceEpoch,
        },
      ),
    };

    final boundary = GlobalKey();
    var gen = 0;

    Future<void> renderShot({
      required String name,
      required Size size,
      required bool dark,
      required Widget child,
      double keyboardHeight = 0,
      Set<String> blockedUids = const {},
      Future<void> Function()? afterPump,
    }) async {
      gen++;
      const dpr = 1.0;
      tester.view.devicePixelRatio = dpr;
      tester.view.physicalSize = size;
      tester.view.viewInsets = FakeViewPadding(bottom: keyboardHeight);
      await tester.pumpWidget(const SizedBox());
      await tester.pump();
      await tester.pumpWidget(
        ProviderScope(
          key: ValueKey(gen),
          overrides: [
            authStateProvider.overrideWith(
              (ref) => Stream.value(_FakeUser('me')),
            ),
            blockedReferrerUidsProvider.overrideWith(
              (ref) => Stream.value(blockedUids),
            ),
            referralContactsProvider.overrideWithValue([
              cAccepted,
              cPending,
              cDeclined,
              cEmpty,
              cNoReq,
              cSaved,
            ]),
            radReferrersProvider.overrideWith((ref) => [scanOnly, scanRutuja]),
            radStudiesProvider.overrideWith((ref) => studies),
            allReferralsProvider.overrideWithValue(referrals),
            patientsStreamProvider.overrideWith((ref) => Stream.value(patients)),
            referrerRequestsProvider.overrideWith(
              (ref) => Stream.value(links.values.toList()),
            ),
            incomingReferrerRequestsProvider.overrideWithValue(const []),
            referrerLinksProvider.overrideWithValue(links),
            referrerChatsProvider.overrideWith((ref) => Stream.value(chats)),
            referrerMessagesProvider(rutujaChatId).overrideWith(
              (ref) => Stream.value(rutujaMessages),
            ),
            referrerMessagesProvider(referrerChatId('me', 'uid-vikram'))
                .overrideWith((ref) => Stream.value(const [])),
          ],
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: dark ? CruTheme.evening() : CruTheme.day(),
            home: RepaintBoundary(
              key: boundary,
              child: Scaffold(body: SafeArea(child: child)),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      if (afterPump != null) {
        await afterPump();
        await tester.pumpAndSettle();
      }

      await tester.runAsync(() async {
        final ro =
            boundary.currentContext!.findRenderObject()!
                as RenderRepaintBoundary;
        final img = await ro.toImage(pixelRatio: dpr);
        final bd = await img.toByteData(format: ui.ImageByteFormat.png);
        File('$_outDir/$name.png').writeAsBytesSync(bd!.buffer.asUint8List());
      });
    }

    for (final dark in [false, true]) {
      final mode = dark ? 'dark' : 'light';
      for (final size in [const Size(390, 844), const Size(1280, 800)]) {
        final tag = '${size.width.toInt()}x${size.height.toInt()}_$mode';
        await renderShot(
          name: 'list_$tag',
          size: size,
          dark: dark,
          child: const ReferrersScreen(),
        );
        await renderShot(
          name: 'chat_$tag',
          size: size,
          dark: dark,
          child: ReferrerThreadView(
            entryKey: cAccepted.id,
            onInfo: () {},
            onClose: () {},
          ),
        );
        await renderShot(
          name: 'empty_$tag',
          size: size,
          dark: dark,
          child: ReferrerThreadView(
            entryKey: cEmpty.id,
            onInfo: () {},
            onClose: () {},
          ),
        );
      }
    }

    // Bottom-bar variants & keyboard open on phone light.
    for (final entryKey in [
      cAccepted.id,
      cPending.id,
      cNoReq.id,
      cSaved.id,
      cDeclined.id,
      'scan:${scanOnly.id}',
    ]) {
      await renderShot(
        name: 'bar_${entryKey.replaceAll(':', '_')}',
        size: const Size(390, 844),
        dark: false,
        child: ReferrerThreadView(
          entryKey: entryKey,
          onInfo: () {},
          onClose: () {},
        ),
      );
    }

    await renderShot(
      name: 'keyboard_390x844_light',
      size: const Size(390, 844),
      dark: false,
      keyboardHeight: 300,
      child: ReferrerThreadView(
        entryKey: cAccepted.id,
        onInfo: () {},
        onClose: () {},
      ),
    );

    // Block & Report screenshots at 390x844 and 1280x800, light and dark.
    for (final dark in [false, true]) {
      final mode = dark ? 'dark' : 'light';
      for (final size in [const Size(390, 844), const Size(1280, 800)]) {
        final tag = '${size.width.toInt()}x${size.height.toInt()}_$mode';
        await renderShot(
          name: 'menu_$tag',
          size: size,
          dark: dark,
          child: ReferrerThreadView(
            entryKey: cAccepted.id,
            onInfo: () {},
            onClose: () {},
          ),
          afterPump: () async {
            await tester.tap(find.byType(PopupMenuButton<String>));
          },
        );
        await renderShot(
          name: 'blocked_bar_$tag',
          size: size,
          dark: dark,
          blockedUids: {cAccepted.crudocUid},
          child: ReferrerThreadView(
            entryKey: cAccepted.id,
            onInfo: () {},
            onClose: () {},
          ),
        );
        await renderShot(
          name: 'blocked_list_$tag',
          size: size,
          dark: dark,
          blockedUids: {cAccepted.crudocUid},
          child: const ReferrersScreen(),
        );
        await renderShot(
          name: 'report_empty_$tag',
          size: size,
          dark: dark,
          child: const Center(
            child: ReportReferrerDialog(
              uid: 'uid-rutuja',
              name: 'Rutuja Kulkarni',
              alreadyBlocked: false,
            ),
          ),
        );
        await renderShot(
          name: 'report_filled_$tag',
          size: size,
          dark: dark,
          child: const Center(
            child: ReportReferrerDialog(
              uid: 'uid-rutuja',
              name: 'Rutuja Kulkarni',
              alreadyBlocked: false,
              initialReason: 'abuse',
              initialNote: 'Sent inappropriate remarks in chat.',
              initialConsent: true,
            ),
          ),
        );
        await renderShot(
          name: 'report_sending_$tag',
          size: size,
          dark: dark,
          child: const Center(
            child: ReportReferrerDialog(
              uid: 'uid-rutuja',
              name: 'Rutuja Kulkarni',
              alreadyBlocked: false,
              initialReason: 'abuse',
              initialNote: 'Sent inappropriate remarks in chat.',
              initialConsent: true,
              initialBusy: true,
            ),
          ),
        );
        await renderShot(
          name: 'report_error_$tag',
          size: size,
          dark: dark,
          child: const Center(
            child: ReportReferrerDialog(
              uid: 'uid-rutuja',
              name: 'Rutuja Kulkarni',
              alreadyBlocked: false,
              initialReason: 'abuse',
              initialNote: 'Sent inappropriate remarks in chat.',
              initialConsent: true,
              initialError: "You've already reported them. We're looking at it.",
            ),
          ),
        );
      }
    }
  });
}
