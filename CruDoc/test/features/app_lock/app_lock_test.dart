import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:local_auth/local_auth.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:doctor_management_app/core/theme/cru_theme.dart';
import 'package:doctor_management_app/features/app_lock/app_lock_controller.dart';
import 'package:doctor_management_app/features/app_lock/app_lock_gate.dart';

class _Auth implements AppLockAuth {
  bool supported = true;
  int prompts = 0;

  /// The open prompt, answered by the test.
  Completer<bool>? prompt;

  @override
  Future<bool> isSupported() async {
    await check?.future;
    return supported;
  }

  /// Holds the screen lock check back while set.
  Completer<void>? check;

  @override
  Future<bool> authenticate(String reason) {
    prompts++;
    return (prompt = Completer<bool>()).future;
  }

  void succeed() => prompt!.complete(true);

  void fail(LocalAuthExceptionCode code) =>
      prompt!.completeError(LocalAuthException(code: code));
}

Future<void> _settle() async {
  for (var i = 0; i < 10; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

void main() {
  late _Auth auth;
  late DateTime now;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    auth = _Auth();
    now = DateTime(2026, 1, 1, 9);
  });
  tearDown(() => AppLockController.active = null);

  Future<AppLockController> start({bool signedIn = true}) async {
    final lock = AppLockController(auth: auth, now: () => now);
    lock.setSignedIn(signedIn);
    await lock.load();
    await _settle();
    return lock;
  }

  /// Unlocked after the cold start.
  Future<AppLockController> open() async {
    final lock = await start();
    auth.succeed();
    await _settle();
    return lock;
  }

  Future<void> away(AppLockController lock, Duration time) async {
    lock.onLifecycle(AppLifecycleState.inactive);
    lock.onLifecycle(AppLifecycleState.hidden);
    lock.onLifecycle(AppLifecycleState.paused);
    now = now.add(time);
    lock.onLifecycle(AppLifecycleState.resumed);
    await _settle();
  }

  test('covered before anything is known', () {
    expect(AppLockController(auth: auth).locked, isTrue);
  });

  test('cold start locks, asks once and opens', () async {
    final lock = await start();
    expect(lock.locked, isTrue);
    expect(auth.prompts, 1);
    auth.succeed();
    await _settle();
    expect(lock.locked, isFalse);
  });

  test('cold start signed out does not lock, nor does signing in', () async {
    final lock = await start(signedIn: false);
    expect(lock.locked, isFalse);
    lock.setSignedIn(true);
    expect(lock.locked, isFalse);
    expect(auth.prompts, 0);
  });

  test('back within a minute stays open', () async {
    final lock = await open();
    await away(lock, const Duration(seconds: 59));
    expect(lock.locked, isFalse);
    expect(lock.showCover, isFalse);
    expect(auth.prompts, 1);
  });

  test('covered while away, locked after more than a minute', () async {
    final lock = await open();
    lock.onLifecycle(AppLifecycleState.hidden);
    expect(lock.showCover, isTrue);
    now = now.add(const Duration(seconds: 61));
    lock.onLifecycle(AppLifecycleState.resumed);
    await _settle();
    expect(lock.locked, isTrue);
    expect(auth.prompts, 2);
  });

  test('the prompt pausing the app does not ask again', () async {
    final lock = await start();
    lock.onLifecycle(AppLifecycleState.inactive);
    lock.onLifecycle(AppLifecycleState.paused);
    now = now.add(const Duration(minutes: 3));
    // Android can resume before the answer arrives.
    lock.onLifecycle(AppLifecycleState.resumed);
    auth.succeed();
    await _settle();
    expect(lock.locked, isFalse);
    expect(auth.prompts, 1);
  });

  test('cancel stays locked until Unlock is pressed', () async {
    final lock = await start();
    auth.fail(LocalAuthExceptionCode.userCanceled);
    await _settle();
    await away(lock, const Duration(seconds: 2));
    expect(lock.locked, isTrue);
    expect(lock.message, isNull);
    expect(auth.prompts, 1);
    unawaited(lock.unlock());
    await _settle();
    expect(auth.prompts, 2);
  });

  test('lockout says so and stays locked', () async {
    final lock = await start();
    auth.fail(LocalAuthExceptionCode.temporaryLockout);
    await _settle();
    expect(lock.locked, isTrue);
    expect(lock.message, contains('Too many tries'));
  });

  test('no screen lock opens the app', () async {
    auth.supported = false;
    final lock = await start();
    expect(lock.locked, isFalse);
    expect(auth.prompts, 0);
  });

  test('no credentials opens the app', () async {
    final lock = await start();
    auth.fail(LocalAuthExceptionCode.noCredentialsSet);
    await _settle();
    expect(lock.locked, isFalse);
  });

  test('switched off never locks', () async {
    SharedPreferences.setMockInitialValues({AppLockController.prefKey: false});
    final lock = await start();
    await away(lock, const Duration(hours: 1));
    expect(lock.locked, isFalse);
    expect(auth.prompts, 0);
  });

  test('turning off asks first, and cancel keeps it on', () async {
    final lock = await open();
    var result = lock.setEnabled(false);
    auth.fail(LocalAuthExceptionCode.userCanceled);
    await result;
    expect(lock.enabled, isTrue);
    result = lock.setEnabled(false);
    auth.succeed();
    await result;
    expect(lock.enabled, isFalse);
  });

  test('a tap waits for the unlock and is dropped on sign out', () async {
    var lock = await start();
    AppLockController.active = lock;
    var ran = 0;
    AppLockController.runWhenUnlocked(() => ran++);
    expect(ran, 0);
    auth.succeed();
    await _settle();
    expect(ran, 1);

    lock = await start();
    AppLockController.active = lock;
    AppLockController.runWhenUnlocked(() => ran++);
    final waited = AppLockController.whenUnlocked();
    lock.setSignedIn(false);
    expect(await waited, isFalse);
    expect(ran, 1);
  });

  testWidgets('covered content cannot be touched or read', (tester) async {
    final semantics = tester.ensureSemantics();
    var taps = 0;
    late final AppLockController lock;
    await tester.runAsync(() async => lock = await start());
    await tester.pumpWidget(
      MaterialApp(
        theme: CruTheme.day(),
        builder: (context, child) => AppLockGate(
          controller: lock,
          onSignOut: () async {},
          child: child!,
        ),
        home: Scaffold(
          body: Center(
            child: TextButton(
              onPressed: () => taps++,
              child: const Text('Patient name'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Patient name'), warnIfMissed: false);
    expect(taps, 0);
    expect(find.bySemanticsLabel('Patient name'), findsNothing);
    expect(find.text('Unlock'), findsOneWidget);
    expect(find.text('Sign out'), findsOneWidget);

    auth.succeed();
    await tester.runAsync(_settle);
    await tester.pump();
    expect(find.text('Unlock'), findsNothing);
    await tester.tap(find.text('Patient name'));
    expect(taps, 1);
    semantics.dispose();
  });

  test('leaving during the screen lock check asks again on return', () async {
    final lock = await open();
    final before = auth.prompts;
    lock.onLifecycle(AppLifecycleState.paused);
    now = now.add(const Duration(minutes: 5));
    auth.check = Completer<void>();
    lock.onLifecycle(AppLifecycleState.resumed);
    lock.onLifecycle(AppLifecycleState.paused);
    auth.check!.complete();
    auth.check = null;
    await _settle();
    expect(auth.prompts, before);
    expect(lock.locked, isTrue);
    expect(lock.prompting, isFalse);

    lock.onLifecycle(AppLifecycleState.resumed);
    await _settle();
    expect(auth.prompts, before + 1);
    auth.succeed();
    await _settle();
    expect(lock.locked, isFalse);
  });
}
