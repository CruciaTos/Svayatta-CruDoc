import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:doctor_management_app/core/clinic/clinic_access.dart';
import 'package:doctor_management_app/core/clinic/clinic_session.dart';
import 'package:doctor_management_app/core/services/ai_consent.dart';
import 'package:doctor_management_app/features/dashboard/presentation/dashboard_actions.dart';
import 'package:doctor_management_app/features/team/data/team_providers.dart';
import 'package:doctor_management_app/features/todos/data/todo.dart';
import 'package:doctor_management_app/features/todos/data/todo_repository.dart';
import 'package:doctor_management_app/features/voice/presentation/voice_dialog_hook.dart';
import 'package:doctor_management_app/features/voice/services/speech_engine.dart';
import 'package:doctor_management_app/features/voice/voice_controller.dart';

import '../../patients/patients_fixtures.dart';

class _Todos implements TodoRepository {
  final saved = <Todo>[];
  final done = <String>[];
  final reopened = <String>[];
  @override
  String get clinicId => 'c';
  @override
  String get uid => 'd';
  @override
  String newId() => 'new';
  @override
  Future<void> save(Todo t, {bool isNew = false}) async => saved.add(t);
  @override
  Future<void> complete(Todo t) async => done.add(t.title);
  @override
  Future<void> reopen(Todo t) async => reopened.add(t.title);
  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

void main() {
  late _Todos todos;
  late List<int> opened;
  late VoiceController voice;

  Future<void> start(WidgetTester t) async {
    t.view.physicalSize = const Size(1400, 1400);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    SharedPreferences.setMockInitialValues({});
    await AiConsent.set(true);
    todos = _Todos();
    opened = [];
    late WidgetRef ref;
    late BuildContext context;
    await t.pumpWidget(
      ProviderScope(
        overrides: [
          ...patientsOverrides(patients: fixturePatients, visits: const []),
          clinicAccessProvider.overrideWith(
            (_) => Stream.value(ClinicAccess.owner('d', clinical: true)),
          ),
          activeClinicProvider.overrideWith((_) => Stream.value(null)),
          clinicMembersProvider.overrideWith((_) => Stream.value(const [])),
          todoRepositoryProvider.overrideWithValue(todos),
          myTodosProvider.overrideWith(
            (_) => Stream.value([
              for (final s in ['Call the lab', 'Order gloves'])
                Todo(id: s, title: s, createdBy: 'd', assignedTo: 'd'),
            ]),
          ),
          shellNavigatorProvider.overrideWith(
            (_) => (tab) {
              opened.add(tab);
              return true;
            },
          ),
        ],
        child: MaterialApp(
          home: Consumer(
            builder: (c, r, _) {
              ref = r;
              context = c;
              r.watch(clinicAccessProvider);
              return const Scaffold();
            },
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
    voice = VoiceController(ref, () => context);
    addTearDown(voice.dispose);
  }

  Future<void> hear(WidgetTester t, String text) async {
    voice.beginUtterance().ignore();
    await t.pump(const Duration(milliseconds: 50));
    voice
        .onTranscript(
          VoiceTranscript(
            text,
            isFinal: true,
            source: 'accurate',
            latencyMs: 100,
          ),
        )
        .ignore();
    for (var i = 0; i < 20; i++) {
      await t.pump(const Duration(milliseconds: 50));
    }
  }

  bool shows(WidgetTester t, String text) => t
      .widgetList<EditableText>(find.byType(EditableText))
      .any((e) => e.controller.text == text);

  testWidgets('what makes no sense opens nothing and says so', (t) async {
    await start(t);
    for (final said in [
      'use the stick',
      'medicine',
      'blue',
      'take the medicine after food',
    ]) {
      await hear(t, said);
      // Longer sentences ask the AI helper first; here it can't be reached.
      await t.pump(const Duration(seconds: 5));
      await t.pump(const Duration(seconds: 1));
      expect(
        voice.understood.value,
        "Couldn't understand that. Try again",
        reason: said,
      );
      expect(opened, isEmpty, reason: said);
    }
    await hear(t, 'open patient zzyzx');
    expect(voice.understood.value, startsWith('No patient called'));
    await hear(t, '');
    expect(voice.understood.value, "Didn't catch that. Try again");
    expect(opened, isEmpty);
    // The AI helper's idle timer.
    await t.pump(const Duration(minutes: 3));
  });

  testWidgets('opens Tasks', (t) async {
    await start(t);
    for (final said in ['open tasks', 'show my to do list', 'go to to-do']) {
      opened.clear();
      await hear(t, said);
      await t.pump(const Duration(seconds: 2));
      expect(opened, hasLength(1), reason: said);
      expect(
        opened.single,
        anyOf(DesktopTab.todos, DesktopTab.allTasks),
        reason: said,
      );
      expect(voice.understood.value, 'Tasks');
    }
  });

  testWidgets('a task is filled in, changed and saved by voice', (t) async {
    await start(t);
    await hear(t, 'remind me to order gloves tomorrow at 5');
    expect(VoiceBus.openKind.value, 'task');
    expect(shows(t, 'Order gloves'), isTrue);
    expect(todos.saved, isEmpty);
    await hear(t, 'tomorrow at 6 pm');
    expect(shows(t, 'Order gloves'), isTrue);
    await hear(t, 'confirm');
    await t.pumpAndSettle();
    final now = DateTime.now();
    expect(todos.saved.single.title, 'Order gloves');
    expect(
      todos.saved.single.dueAt,
      DateTime(now.year, now.month, now.day + 1, 18),
    );
    expect(VoiceBus.openKind.value, isNull);
    expect(voice.understood.value, 'Task saved');
  });

  testWidgets('an empty one takes its title next, or is closed', (t) async {
    await start(t);
    await hear(t, 'new task');
    await hear(t, 'confirm');
    expect(voice.understood.value, startsWith("Can't save yet"));
    await hear(t, 'call the plumber');
    expect(shows(t, 'Call the plumber'), isTrue);
    await hear(t, 'cancel');
    await t.pumpAndSettle();
    expect(VoiceBus.openKind.value, isNull);
    expect(todos.saved, isEmpty);
  });

  testWidgets('saves in one go when told to, only then', (t) async {
    await start(t);
    await hear(t, 'add task pay the rent and confirm');
    await t.pumpAndSettle();
    expect(todos.saved.single.title, 'Pay the rent');
    await hear(t, 'remind me to call the lab to confirm');
    expect(todos.saved, hasLength(1));
    expect(shows(t, 'Call the lab to confirm'), isTrue);
  });

  testWidgets('ticks one off, asks when unsure, and undoes it', (t) async {
    await start(t);
    await hear(t, 'mark the task call the lab as done');
    expect(todos.done, ['Call the lab'], reason: voice.understood.value);
    await hear(t, 'undo');
    expect(todos.reopened, ['Call the lab'], reason: voice.understood.value);
    await hear(t, 'mark the task done');
    expect(voice.asking.value?.options, hasLength(2));
    expect(todos.done, hasLength(1));
    voice.pickChoice(1).ignore();
    await t.pump(const Duration(milliseconds: 100));
    expect(todos.done.last, 'Order gloves');
    await hear(t, 'mark the task buy a car done');
    expect(voice.understood.value, 'No open task called "Buy a car"');
  });

  testWidgets('a half match is asked about, never ticked off', (t) async {
    await start(t);
    // "Order gloves" is on the list; small ones were never asked for.
    for (final (answer, ticked) in [('no', 0), ('yes', 1)]) {
      await hear(t, 'mark the task order small gloves as done');
      expect(voice.asking.value?.prompt, 'Did you mean this task?');
      expect(todos.done, isEmpty);
      await hear(t, answer);
      expect(todos.done, hasLength(ticked), reason: answer);
    }
    expect(todos.done, ['Order gloves']);
  });

  testWidgets('"not done" and "check" tick nothing off', (t) async {
    await start(t);
    await hear(t, 'mark the task order gloves as not done');
    expect(voice.understood.value, 'Left as it is · nothing ticked off');
    await hear(t, 'check task for gloves');
    await t.pump(const Duration(seconds: 5));
    expect(todos.done, isEmpty);
    // The AI helper's idle timer.
    await t.pump(const Duration(minutes: 3));
  });
}
