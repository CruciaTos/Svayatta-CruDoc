// Curo AI in the app: the client's requests, the conversation controller,
// the chat panel, and the floating button (home page and dashboard only).

import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:doctor_management_app/core/clinic/clinic_access.dart';
import 'package:doctor_management_app/core/clinic/clinic_models.dart';
import 'package:doctor_management_app/core/clinic/clinic_permission.dart';
import 'package:doctor_management_app/core/clinic/clinic_session.dart';
import 'package:doctor_management_app/features/curo/data/curo_client.dart';
import 'package:doctor_management_app/features/curo/presentation/curo_chat_panel.dart';
import 'package:doctor_management_app/features/curo/presentation/curo_controller.dart';
import 'package:doctor_management_app/features/curo/presentation/curo_hint_typer.dart';
import 'package:doctor_management_app/features/curo/presentation/curo_launcher.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

/// A Curo server that answers from a script and records what it was sent.
class _Server {
  final requests = <http.Request>[];
  final replies = <http.Response>[];

  http.Client get client => MockClient((request) async {
    requests.add(request);
    return replies.isEmpty
        ? http.Response(jsonEncode(_reply('OK.')), 200)
        : replies.removeAt(0);
  });

  Map<String, dynamic> body(int i) =>
      jsonDecode(requests[i].body) as Map<String, dynamic>;
}

Map<String, dynamic> _reply(
  String text, {
  List<Map<String, String>> actions = const [],
  bool refused = false,
}) => {
  'conversation_id': 'conv0000abcd',
  'reply': text,
  'refused': refused,
  'actions': actions,
};

const _booking = {
  'id': 'act1',
  'kind': 'book',
  'summary': 'Book Ramesh Patil with Dr. Sharma on Friday 2026-12-04 at 11:00.',
};

CuroClient _client(_Server s, {String baseUrl = 'https://curo.test'}) =>
    CuroClient(
      httpClient: s.client,
      baseUrl: baseUrl,
      idToken: () async => 'id-token',
      clinicId: () => 'clinic_1',
    );

ProviderContainer _container(_Server s, {bool consent = true}) =>
    ProviderContainer(
      overrides: [
        curoClientProvider.overrideWithValue(_client(s)),
        curoConsentProvider.overrideWithValue(() async => consent),
      ],
    );

ClinicAccess _access({bool ai = true}) => ClinicAccess(
  clinicId: 'clinic_1',
  uid: 'u1',
  roleId: 'doctor',
  roleName: 'Doctor',
  kind: MemberKind.doctor,
  perms: {ClinicPermission.schedule, if (ai) ClinicPermission.ai},
  modules: const {'dashboard', 'ai_assistant'},
);

Future<void> _pumpLauncher(
  WidgetTester t,
  _Server s, {
  required Size size,
  bool ai = true,
}) async {
  // The view itself, so MediaQuery reports this size too.
  t.view.physicalSize = size;
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  await t.pumpWidget(
    ProviderScope(
      overrides: [
        curoClientProvider.overrideWithValue(_client(s)),
        curoConsentProvider.overrideWithValue(() async => true),
        clinicAccessProvider.overrideWith((ref) => Stream.value(_access(ai: ai))),
      ],
      child: MaterialApp(
        theme: CruTheme.day(),
        home: const Scaffold(
          body: Stack(
            children: [
              Center(child: Text('Dashboard')),
              Positioned.fill(child: CuroLauncher()),
            ],
          ),
        ),
      ),
    ),
  );
  await t.pumpAndSettle();
}

void main() {
  group('CuroClient', () {
    test('sends the token and clinic; a new chat has no conversation id', () async {
      final s = _Server()
        ..replies.add(http.Response(jsonEncode(_reply('Hi', actions: [_booking])), 200));
      final reply = await _client(s).send(message: 'hello');
      expect(s.requests.single.headers['Authorization'], 'Bearer id-token');
      expect(s.requests.single.url.toString(), 'https://curo.test/api/curo/chat');
      expect(s.body(0), {'clinic_id': 'clinic_1', 'message': 'hello'});
      expect(reply.conversationId, 'conv0000abcd');
      expect(reply.actions.single.summary, startsWith('Book Ramesh Patil'));
    });

    test("the server's message is what the person sees on an error", () async {
      final s = _Server()
        ..replies.add(http.Response(jsonEncode({'detail': 'Not a member of this clinic.'}), 403));
      expect(
        () => _client(s).send(message: 'hi'),
        throwsA(isA<CuroException>()
            .having((e) => e.status, 'status', 403)
            .having((e) => e.message, 'message', 'Not a member of this clinic.')),
      );
    });

    test('without a server address it says so and sends nothing', () async {
      final s = _Server();
      await expectLater(
        _client(s, baseUrl: '').send(message: 'hi'),
        throwsA(isA<CuroException>().having((e) => e.message, 'message', contains('CURO_API_URL'))),
      );
      expect(s.requests, isEmpty);
    });
  });

  group('CuroChatController', () {
    test('a reply and its proposed booking join the conversation', () async {
      final s = _Server()
        ..replies.add(http.Response(jsonEncode(_reply('Press Confirm.', actions: [_booking])), 200));
      final c = _container(s);
      addTearDown(c.dispose);
      await c.read(curoChatProvider.notifier).send('book ramesh at 11');
      final chat = c.read(curoChatProvider);
      expect(chat.messages.map((m) => m.author), [CuroAuthor.person, CuroAuthor.curo]);
      expect(chat.conversationId, 'conv0000abcd');
      expect(chat.stateOf(chat.messages.last.actions.single), CuroActionState.pending);
    });

    test('nothing is sent without AI consent', () async {
      final s = _Server();
      final c = _container(s, consent: false);
      addTearDown(c.dispose);
      await c.read(curoChatProvider.notifier).send('hello');
      expect(s.requests, isEmpty);
      expect(c.read(curoChatProvider).messages.last.failed, isTrue);
    });

    test('Confirm makes the change; an expired one is dismissed', () async {
      final s = _Server()
        ..replies.addAll([
          http.Response(jsonEncode(_reply('Press Confirm.', actions: [_booking])), 200),
          http.Response(jsonEncode(_reply('Booked Ramesh Patil.')), 200),
          http.Response(jsonEncode(_reply('Press Confirm.', actions: [{..._booking, 'id': 'act2'}])), 200),
          http.Response(jsonEncode({'detail': 'That request has expired. Ask again.'}), 404),
        ]);
      final c = _container(s);
      addTearDown(c.dispose);
      final ctl = c.read(curoChatProvider.notifier);
      await ctl.send('book');
      final first = c.read(curoChatProvider).messages.last.actions.single;
      await ctl.confirm(first);
      expect(s.requests[1].url.path, '/api/curo/actions/act1/confirm');
      expect(s.body(1), {'clinic_id': 'clinic_1', 'conversation_id': 'conv0000abcd'});
      expect(c.read(curoChatProvider).stateOf(first), CuroActionState.done);
      expect(c.read(curoChatProvider).messages.last.text, 'Booked Ramesh Patil.');

      await ctl.send('another');
      final second = c.read(curoChatProvider).messages.last.actions.single;
      await ctl.confirm(second);
      expect(c.read(curoChatProvider).stateOf(second), CuroActionState.dismissed);
    });
  });

  group('Chat panel', () {
    testWidgets('a typed question asks Curo, and the booking card confirms', (t) async {
      final s = _Server()
        ..replies.addAll([
          http.Response(jsonEncode(_reply('Prepared it.', actions: [_booking])), 200),
          http.Response(jsonEncode(_reply('Booked.')), 200),
        ]);
      await t.binding.setSurfaceSize(const Size(500, 900));
      addTearDown(() => t.binding.setSurfaceSize(null));
      await t.pumpWidget(ProviderScope(
        overrides: [
          curoClientProvider.overrideWithValue(_client(s)),
          curoConsentProvider.overrideWithValue(() async => true),
        ],
        child: MaterialApp(
          theme: CruTheme.day(),
          home: Scaffold(body: CuroChatPanel(onClose: () {})),
        ),
      ));
      await t.enterText(find.byType(TextField), 'Who is booked today?');
      await t.tap(find.bySemanticsLabel('Send'));
      await t.pumpAndSettle();
      expect(s.body(0)['message'], 'Who is booked today?');
      expect(find.text('Prepared it.'), findsOneWidget);
      expect(find.text(_booking['summary']!), findsOneWidget);
      await t.tap(find.text('Confirm'));
      await t.pumpAndSettle();
      expect(find.text('Done'), findsOneWidget);
      expect(find.text('Booked.'), findsOneWidget);
    });
  });

  group('Curo AI button', () {
    testWidgets('only for roles with AI', (t) async {
      await _pumpLauncher(t, _Server(), size: const Size(1400, 900), ai: false);
      expect(find.text('Curo AI'), findsNothing);
    });

    testWidgets('on a computer it opens and closes the panel above it', (t) async {
      await _pumpLauncher(t, _Server(), size: const Size(1400, 900));
      expect(find.text('Your CruDoc assistant'), findsNothing);
      await t.tap(find.bySemanticsLabel(RegExp('^Open Curo AI assistant')));
      await t.pumpAndSettle();
      expect(find.text('Your CruDoc assistant'), findsOneWidget);
      final panel = t.getRect(find.byType(CuroChatPanel));
      final button = t.getRect(find.bySemanticsLabel(RegExp('^Close Curo AI')));
      expect(panel.bottom, lessThan(button.top), reason: 'panel covers the button');
      expect(panel.right, closeTo(button.right, 1));
      await t.tap(find.bySemanticsLabel(RegExp('^Close Curo AI')));
      await t.pumpAndSettle();
      expect(find.text('Your CruDoc assistant'), findsNothing);
    });

    testWidgets('on a phone it opens as a sheet', (t) async {
      await _pumpLauncher(t, _Server(), size: const Size(390, 844));
      await t.tap(find.bySemanticsLabel(RegExp('^Open Curo AI assistant')));
      await t.pumpAndSettle();
      // A sheet across the phone, not the computer's 400 px panel.
      expect(t.getRect(find.byType(CuroChatPanel)).width, 390);
      expect(find.text('Your CruDoc assistant'), findsOneWidget);
      await t.tap(find.bySemanticsLabel(RegExp('^Close Curo(?! AI)')));
      await t.pumpAndSettle();
      expect(find.byType(CuroChatPanel), findsNothing);
    });

    for (final dark in [false, true]) {
      testWidgets('the chat bar grows into the chat and back (${dark ? 'evening' : 'day'})', (t) async {
        t.view.physicalSize = const Size(390, 844);
        t.view.devicePixelRatio = 1;
        addTearDown(t.view.reset);
        await t.pumpWidget(ProviderScope(
          overrides: [
            curoClientProvider.overrideWithValue(_client(_Server())),
            curoConsentProvider.overrideWithValue(() async => true),
            clinicAccessProvider.overrideWith((ref) => Stream.value(_access())),
          ],
          child: MaterialApp(
            theme: dark ? CruTheme.evening() : CruTheme.day(),
            home: Scaffold(
              body: ListView(
                padding: const EdgeInsets.all(16),
                children: const [CuroChatBar()],
              ),
            ),
          ),
        ));
        await t.pumpAndSettle();
        expect(find.text(curoHintQuestions.first), findsOneWidget);
        final bar = t.getRect(find.byType(CuroChatBar));
        expect(bar.height, 56);
        await t.tap(find.bySemanticsLabel(RegExp('^Ask Curo AI')));
        await t.pump();
        await t.pump(const Duration(milliseconds: 120));
        final mid = t.getRect(find.byType(CuroChatPanel));
        expect(mid.height, greaterThan(56));
        await t.pumpAndSettle();
        expect(t.getRect(find.byType(CuroChatPanel)).width, 390);
        expect(find.text('Your CruDoc assistant'), findsOneWidget);
        // The composer shows the bar's hint (the bar itself is hidden).
        expect(find.text(curoHintQuestions.first), findsNWidgets(2));
        await t.tap(find.bySemanticsLabel(RegExp('^Close Curo(?! AI)')));
        await t.pumpAndSettle();
        expect(find.byType(CuroChatPanel), findsNothing);
        expect(find.text(curoHintQuestions.first), findsOneWidget);
      });
    }

    testWidgets('the hint is typed over the old one, left to right', (t) async {
      final typer = CuroHintTyper(
        questions: const ['Short one', 'A much longer second question'],
        canRun: () => true,
        instant: () => false,
        every: const Duration(seconds: 20),
        perCharacter: const Duration(milliseconds: 35),
      )..start();
      await t.pump(const Duration(seconds: 20));
      await t.pump(const Duration(milliseconds: 35 * 3));
      expect(typer.text.value, 'A mrt one');
      await t.pump(const Duration(seconds: 2));
      expect(typer.text.value, 'A much longer second question');
      typer.dispose();
    });

    test('is placed on the home page and dashboard only', () {
      final placed = <String>[];
      for (final f in Directory('lib').listSync(recursive: true).whereType<File>()) {
        if (!f.path.endsWith('.dart') || f.path.contains('${Platform.pathSeparator}curo${Platform.pathSeparator}')) {
          continue;
        }
        final source = f.readAsStringSync();
        if (source.contains('CuroLauncher(') ||
            source.contains('CuroChatBar(')) {
          placed.add(f.uri.pathSegments.last);
        }
      }
      expect(placed..sort(), ['dashboard_screen.dart', 'mobile_home.dart']);
    });
  });
}
