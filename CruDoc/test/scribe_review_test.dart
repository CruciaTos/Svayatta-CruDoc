// The AI scribe's notes are drafts until a clinician reviews them: they
// are never part of the patient's record unreviewed.

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:doctor_management_app/core/clinic/clinic_permission.dart';
import 'package:doctor_management_app/core/clinic/clinic_session.dart';
import 'package:doctor_management_app/features/patients/data/models/patient.dart';
import 'package:doctor_management_app/features/patients/presentation/widgets/details/session_history_card.dart';
import 'package:doctor_management_app/features/scribe/data/models/consultation_note.dart';
import 'package:doctor_management_app/features/scribe/data/providers/scribe_providers.dart';
import 'package:doctor_management_app/features/scribe/data/repo/consultation_note_repository.dart';
import 'package:doctor_management_app/features/scribe/presentation/session_note_screen.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

ConsultationNote _draft({String unsure = '', String id = 'd1'}) =>
    ConsultationNote(
      id: id,
      doctorId: 'clinic-1',
      patientId: 'p1',
      visitId: 'v1',
      specialty: SessionSpecialty.homeopathy,
      chiefComplaint: 'Migraine, left side',
      notes: 'Presenting complaint\nMigraine for 3 days.',
      confidenceNote: unsure,
      authorUid: 'doc-1',
      createdAt: DateTime(2026, 11, 20, 10, 30),
    );

Patient _patient() => Patient.fromMap(const {
  'firstName': 'Asha',
  'lastName': 'Rao',
  'phone': '9000000000',
}, id: 'p1');

/// Records what the screen asked the repository to do.
class _FakeRepo implements ConsultationNoteRepository {
  final confirmed = <ConsultationNote>[];
  final discarded = <ConsultationNote>[];
  final drafts = <ConsultationNote>[];

  @override
  Future<ConsultationNote> saveSessionNote(ConsultationNote note) async {
    confirmed.add(note);
    return note.copyWith(
      status: ConsultationNoteStatus.confirmed,
      confirmedAt: DateTime(2026, 11, 20, 11),
      confirmedByUid: 'doc-1',
    );
  }

  @override
  Future<void> discardDraft(ConsultationNote note) async => discarded.add(note);

  @override
  Future<ConsultationNote> saveDraft(ConsultationNote note) async {
    drafts.add(note);
    return note;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Future<_FakeRepo> _openReview(
  WidgetTester tester,
  ConsultationNote note, {
  bool canEdit = true,
}) async {
  final repo = _FakeRepo();
  await tester.binding.setSurfaceSize(const Size(900, 1400));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        consultationNoteRepositoryProvider.overrideWithValue(repo),
        clinicCanProvider.overrideWith(
          (ref, p) => p == ClinicPermission.clinicalEdit ? canEdit : true,
        ),
      ],
      child: MaterialApp(
        theme: CruTheme.day(),
        home: Navigator(
          onGenerateRoute: (_) => MaterialPageRoute<void>(
            builder: (_) => const Scaffold(body: Text('Patient page')),
          ),
          onGenerateInitialRoutes: (navigator, _) => [
            MaterialPageRoute<void>(
              builder: (_) => const Scaffold(body: Text('Patient page')),
            ),
            MaterialPageRoute<void>(
              builder: (_) => SessionNoteScreen(note: note, patient: _patient()),
            ),
          ],
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return repo;
}

void main() {
  group('Draft session notes', () {
    test('a new note is a draft until confirmed, and who confirmed is kept', () {
      expect(_draft().status, ConsultationNoteStatus.draft);
      expect(_draft().needsReview, isTrue);

      final confirmed = _draft().copyWith(
        status: ConsultationNoteStatus.confirmed,
        confirmedAt: DateTime(2026, 11, 20, 11),
        confirmedByUid: 'doc-2',
      );
      expect(confirmed.needsReview, isFalse);
      for (final map in [confirmed.toLocalMap(), confirmed.toMap()]) {
        final back = ConsultationNote.fromMap(map, id: 'd1');
        expect(back.confirmedByUid, 'doc-2');
        expect(back.status, ConsultationNoteStatus.confirmed);
      }
      // Notes confirmed before review was required have no reviewer.
      final legacy = confirmed.toLocalMap()..remove('confirmedByUid');
      expect(ConsultationNote.fromMap(legacy, id: 'd1').confirmedByUid, isNull);
    });

    testWidgets('a draft is marked Needs review', (t) async {
      await t.pumpWidget(
        MaterialApp(
          theme: CruTheme.day(),
          home: Scaffold(
            body: Column(
              children: [
                SessionNoteHeader(note: _draft()),
                SessionDraftsCard(patient: _patient(), drafts: [_draft()]),
              ],
            ),
          ),
        ),
      );
      expect(find.text('Needs review'), findsOneWidget);
      expect(find.text('Session note to review'), findsOneWidget);
      expect(find.textContaining('· Needs review'), findsOneWidget);
    });
  });

  group('Reviewing a draft', () {
    testWidgets('it is not in the record until added', (t) async {
      final repo = await _openReview(t, _draft());
      expect(find.text('Review session note'), findsOneWidget);
      expect(find.textContaining('Not in the patient’s record'), findsOneWidget);
      expect(find.text('Edit note'), findsNothing);

      await t.tap(find.text('Add to record'));
      await t.pumpAndSettle();
      expect(repo.confirmed, hasLength(1));
      expect(find.text('Session note'), findsOneWidget);
      expect(find.text('Needs review'), findsNothing);
      expect(find.text('Edit note'), findsOneWidget);
    });

    testWidgets('what the AI was unsure of must be acknowledged first', (
      t,
    ) async {
      final repo = await _openReview(
        t,
        _draft(unsure: 'Potency of Belladonna unclear (30C or 200C).'),
      );
      expect(
        find.text('⚠ Check: Potency of Belladonna unclear (30C or 200C).'),
        findsOneWidget,
      );

      await t.tap(find.text('Add to record'));
      await t.pumpAndSettle();
      expect(find.text('Did you check what the AI was unsure of?'), findsOneWidget);
      await t.tap(find.text('Cancel'));
      await t.pumpAndSettle();
      expect(repo.confirmed, isEmpty, reason: 'added without acknowledging');

      await t.tap(find.text('Add to record'));
      await t.pumpAndSettle();
      // The dialog's own button, not the review bar's behind it.
      await t.tap(
        find.descendant(
          of: find.byType(Dialog),
          matching: find.text('Add to record'),
        ),
      );
      await t.pumpAndSettle();
      expect(repo.confirmed, hasLength(1));
    });

    testWidgets('discarding deletes the draft and leaves', (t) async {
      final repo = await _openReview(t, _draft());
      await t.tap(find.text('Discard draft'));
      await t.pumpAndSettle();
      await t.tap(find.text('Discard'));
      await t.pumpAndSettle();
      expect(repo.discarded, hasLength(1));
      expect(repo.confirmed, isEmpty);
      expect(find.text('Patient page'), findsOneWidget);
    });

    testWidgets('leaving without adding it asks first, and keeps the draft', (
      t,
    ) async {
      final repo = await _openReview(t, _draft());
      await t.tap(find.bySemanticsLabel('Back'));
      await t.pumpAndSettle();
      expect(
        find.text('Leave without adding it to the record?'),
        findsOneWidget,
      );
      await t.tap(find.text('Leave'));
      await t.pumpAndSettle();
      expect(find.text('Patient page'), findsOneWidget);
      expect(repo.confirmed, isEmpty);
      expect(repo.discarded, isEmpty);
    });

    testWidgets('someone without clinical edit access cannot add it', (
      t,
    ) async {
      await _openReview(t, _draft(), canEdit: false);
      expect(find.text('Add to record'), findsNothing);
      expect(find.textContaining('needs to review this draft'), findsOneWidget);
    });
  });
}
