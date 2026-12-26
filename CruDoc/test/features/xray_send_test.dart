import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:doctor_management_app/features/dashboard/data/providers/doctor_identity_provider.dart';
import 'package:doctor_management_app/features/dental/presentation/providers/dental_desktop_providers.dart';
import 'package:doctor_management_app/features/dental/records/dental_records_repo.dart';
import 'package:doctor_management_app/features/patients/data/models/patient.dart';
import 'package:doctor_management_app/features/patients/data/providers/patient_providers.dart';
import 'package:doctor_management_app/features/radiology/ai/xray_send.dart';
import 'package:doctor_management_app/features/scan/data/ocr/ocr_models.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

class _Repo extends Fake implements DentalRecordsRepository {
  final saved = <DentalRecord>[];

  @override
  Future<void> save(String doctorId, DentalRecord r) async => saved.add(r);
}

DentalRecord _answer(bool agreed, {int? version, DateTime? at}) =>
    DentalRecord.create('p', RecKind.aiConsent, {
      'use': 'xray',
      'agreed': agreed,
      'version': version ?? kXrayAiConsentVersion,
    }, at: at);

Matcher _near(Rect r) => isA<Rect>()
    .having((x) => x.left, 'left', closeTo(r.left, 1e-6))
    .having((x) => x.top, 'top', closeTo(r.top, 1e-6))
    .having((x) => x.right, 'right', closeTo(r.right, 1e-6))
    .having((x) => x.bottom, 'bottom', closeTo(r.bottom, 1e-6));

void main() {
  test('the newest answer counts', () {
    expect(XrayAiConsent.of(null), isNull);
    expect(XrayAiConsent.of([_answer(true)])!.agreed, isTrue);
    final yes = _answer(true, at: DateTime(2026, 12, 1));
    final no = _answer(false, at: DateTime(2026, 12, 20));
    expect(XrayAiConsent.of([yes, no])!.agreed, isFalse);
    expect(XrayAiConsent.of([no, yes])!.agreed, isFalse);
  });

  test('new words need asking again, but a no stays a no', () {
    expect(XrayAiConsent.of([_answer(true, version: 0)]), isNull);
    expect(XrayAiConsent.of([_answer(false, version: 0)])!.agreed, isFalse);
  });

  test('print is covered; side markers and tall shapes are not', () {
    const box = Rect.fromLTRB(0.1, 0.1, 0.4, 0.15);
    List<Rect> of(List<OcrLine> lines, {int turns = 0}) =>
        coversFor(OcrPage(lines: lines, turns: turns));
    expect(of(const [OcrLine('RAO ASHA 61Y F', box: box)]), hasLength(1));
    expect(
      of(const [OcrLine('RAO ASHA', box: box)]).single,
      _near(const Rect.fromLTRB(0.09, 0.09, 0.41, 0.16)),
    );
    expect(
      of(const [
        OcrLine('R', box: box),
        OcrLine('LEFT', box: box),
        OcrLine('--', box: box),
        OcrLine('MWMW', box: Rect.fromLTRB(0.1, 0.3, 0.9, 0.8)),
        OcrLine('no place'),
      ]),
      isEmpty,
    );
    // Read after one turn clockwise: put back where it is on the picture.
    expect(
      of(const [OcrLine('RAO ASHA', box: box)], turns: 1).single,
      _near(const Rect.fromLTRB(0.09, 0.59, 0.16, 0.91)),
    );
  });

  test("the AI's box lands on the stored image, however it was shown", () {
    const b = Rect.fromLTRB(0.1, 0.2, 0.3, 0.5);
    expect(boxOnImage(b), _near(b));
    expect(
      boxOnImage(b, flipH: true),
      _near(const Rect.fromLTRB(0.7, 0.2, 0.9, 0.5)),
    );
    expect(
      boxOnImage(b, flipV: true),
      _near(const Rect.fromLTRB(0.1, 0.5, 0.3, 0.8)),
    );
    expect(
      boxOnImage(b, quarterTurns: 1),
      _near(const Rect.fromLTRB(0.2, 0.7, 0.5, 0.9)),
    );
  });

  testWidgets('what is covered is really gone from the picture', (t) async {
    await t.runAsync(() async {
      final rec = ui.PictureRecorder();
      Canvas(rec).drawRect(
        const Rect.fromLTWH(0, 0, 100, 50),
        Paint()..color = const Color(0xFFFFFFFF),
      );
      final white = await rec.endRecording().toImage(100, 50);
      final sent = await coverPicture(white, const [
        Rect.fromLTRB(0, 0, 0.5, 0.5),
      ]);
      expect((sent.width, sent.height), (100, 50));
      final data = (await sent.toByteData())!;
      int red(int x, int y) => data.getUint8((y * 100 + x) * 4);
      expect(red(10, 10), 0);
      expect(red(80, 40), 255);
    });
  });

  group('asking', () {
    Future<_Repo> ask(WidgetTester t, {required int age}) async {
      final repo = _Repo();
      final now = DateTime.now();
      final patient = Patient(
        id: 'p',
        firstName: 'Asha',
        lastName: 'Rao',
        phone: '9876543210',
        gender: 'Female',
        dateOfBirth: DateTime(now.year - age, 1, 2),
        diagnosis: const [],
        packageBalance: 0,
        isArchived: false,
        createdAt: DateTime(2025),
        updatedAt: DateTime(2025),
      );
      await t.pumpWidget(
        ProviderScope(
          overrides: [
            dentalRecordsRepoProvider.overrideWithValue(repo),
            dentalDoctorIdProvider.overrideWithValue('d'),
            doctorIdentityProvider.overrideWithValue(const DoctorIdentity()),
            patientsStreamProvider.overrideWith((_) => Stream.value([patient])),
          ],
          child: MaterialApp(
            theme: CruTheme.day(),
            home: const Scaffold(body: XrayConsentDialog(patientId: 'p')),
          ),
        ),
      );
      await t.pumpAndSettle();
      return repo;
    }

    testWidgets('a yes is saved with the words they were told', (t) async {
      final repo = await ask(t, age: 40);
      expect(find.text(kXrayAiConsentText), findsOneWidget);
      await t.tap(find.text('They agree'));
      await t.pumpAndSettle();
      final d = repo.saved.single.data;
      expect((d['agreed'], d['text']), (true, kXrayAiConsentText));
    });

    testWidgets('a no is saved too', (t) async {
      final repo = await ask(t, age: 40);
      await t.tap(find.text('They said no'));
      await t.pumpAndSettle();
      expect(repo.saved.single.data['agreed'], isFalse);
    });

    testWidgets('a child needs a parent or guardian', (t) async {
      final repo = await ask(t, age: 9);
      await t.tap(find.text('The parent agrees'));
      await t.pumpAndSettle();
      expect(repo.saved, isEmpty);
      await t.enterText(find.byType(EditableText), 'Meera Rao');
      await t.tap(find.text('The parent agrees'));
      await t.pumpAndSettle();
      expect(repo.saved.single.data['guardian'], 'Meera Rao');
    });
  });
}
