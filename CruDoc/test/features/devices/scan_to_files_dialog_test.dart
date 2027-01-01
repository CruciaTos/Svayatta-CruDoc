@TestOn('windows')
library;

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:doctor_management_app/core/providers/specialty_provider.dart';
import 'package:doctor_management_app/features/devices/presentation/scan_to_files_dialog.dart';
import 'package:doctor_management_app/features/devices/twain_helper.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

/// The Scan window with the real helper against a stand-in driver (see
/// twain_helper_test.dart for building it).
final _helper = Directory('build/sensor_test/32/Release').absolute.path;

class _Paths extends PathProviderPlatform {
  _Paths(this.path);
  final String path;
  @override
  Future<String?> getApplicationSupportPath() async => path;
  @override
  Future<String?> getTemporaryPath() async => path;
}

/// The helper is a real program, so real time has to pass.
Future<void> waitFor(WidgetTester tester, bool Function() done) async {
  for (var i = 0; i < 100 && !done(); i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 100)),
    );
    await tester.pump(const Duration(milliseconds: 100));
  }
  expect(done(), true);
}

void main() {
  final missing = !File('$_helper/crudoc_sensor32.exe').existsSync();
  final scan = find.widgetWithText(CruButton, 'Scan');

  /// Opens the window on a driver behaving as [mode]; the pages it gave.
  Future<List<File>? Function()> open(WidgetTester tester, String mode) async {
    final temp = Directory.systemTemp.createTempSync('scan');
    addTearDown(() => temp.deleteSync(recursive: true));
    PathProviderPlatform.instance = _Paths(temp.path);
    SharedPreferences.setMockInitialValues({});
    final twain = TwainHelper(
      folder: _helper,
      extraArgs: ['--manager', '$_helper\\fake_twain32.dll'],
      environment: {'FAKE_SENSOR': mode},
    );

    List<File>? got;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [isDentalProvider.overrideWithValue(false)],
        child: MaterialApp(
          theme: CruTheme.day(),
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () async =>
                    got = await showTwainScanDialog(context, twain: twain),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('open'));
    await waitFor(tester, () => scan.evaluate().isNotEmpty);
    await tester.tap(scan);
    return () => got;
  }

  testWidgets('scans into a folder of its own for someone with no inbox', (
    tester,
  ) async {
    final got = await open(tester, 'gray16');
    await waitFor(tester, () => got() != null);

    expect(got()!.single.path, contains('crudoc_scan_'));
    expect(got()!.single.existsSync(), true);
  }, skip: missing);

  testWidgets('a jam says so and keeps the pages that came', (tester) async {
    final got = await open(tester, 'jam');
    await waitFor(
      tester,
      () => find.text('Scan the rest').evaluate().isNotEmpty,
    );

    expect(got(), null);
    expect(find.textContaining('jam'), findsOneWidget);
    final add = find.textContaining('Add ');
    expect(add, findsOneWidget);
    await tester.tap(add);
    await tester.pumpAndSettle();
    expect(got(), isNotEmpty);
    expect(got()!.every((f) => f.existsSync()), true);
  }, skip: missing);
}
