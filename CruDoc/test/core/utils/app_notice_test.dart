import 'package:doctor_management_app/core/utils/app_notice.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  setUp(() => AppNotices.hosted = true);
  tearDown(() {
    AppNotices.hosted = false;
    AppNotices.clear();
  });

  String? shown() => AppNotices.current.value?.text;

  testWidgets('an Undo stays the full seven seconds', (tester) async {
    AppNotices.undo('Checked in', () async {});
    expect(AppNotices.current.value!.countdown, isTrue);
    await tester.pump(const Duration(milliseconds: 6900));
    expect(shown(), 'Checked in');
    await tester.pump(const Duration(milliseconds: 200));
    expect(shown(), isNull);
  });

  testWidgets('news waits for the countdown, a new action does not', (
    tester,
  ) async {
    AppNotices.undo('First', () async {});
    AppNotices.show(AppNotice(text: 'News', waits: true));
    expect(shown(), 'First');
    AppNotices.undo('Second', () async {});
    expect(shown(), 'Second');
    await tester.pump(const Duration(milliseconds: 7100));
    expect(shown(), 'News');
    await tester.pump(const Duration(seconds: 5));
    expect(shown(), isNull);
  });

  testWidgets('says when it can no longer be undone', (tester) async {
    AppNotices.undo('Done', () async => throw const UndoStaleException());
    AppNotices.current.value!.onAction!();
    await tester.pump();
    expect(shown(), "Can't undo. It has been changed since.");
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('no undo possible: a plain message', (tester) async {
    AppNotices.undo('Done', null);
    expect(AppNotices.current.value!.actionLabel, isNull);
    expect(AppNotices.current.value!.countdown, isFalse);
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('an older Undo message gets the same time', (tester) async {
    late ScaffoldMessengerState m;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (c) {
              m = ScaffoldMessenger.of(c);
              return const SizedBox();
            },
          ),
        ),
      ),
    );
    m.showIsland(
      SnackBar(
        content: const Text('Moved'),
        duration: const Duration(seconds: 2),
        action: SnackBarAction(label: 'Undo', onPressed: () {}),
      ),
    );
    expect(AppNotices.current.value!.duration, AppNotices.undoTime);
    expect(AppNotices.current.value!.countdown, isTrue);
    await tester.pump(const Duration(seconds: 8));
  });
}
