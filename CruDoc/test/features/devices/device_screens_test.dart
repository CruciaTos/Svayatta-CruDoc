@TestOn('windows')
library;

import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:image/image.dart' as img;
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:doctor_management_app/core/providers/specialty_provider.dart';
import 'package:doctor_management_app/features/devices/device_folders.dart';
import 'package:doctor_management_app/features/devices/presentation/device_inbox_dialog.dart';
import 'package:doctor_management_app/features/devices/presentation/devices_dialog.dart';
import 'package:doctor_management_app/features/devices/twain_helper.dart';
import 'package:doctor_management_app/features/radiology/presentation/rvg_capture_dialog.dart';
import 'package:doctor_management_app/features/radiology/services/rvg_sensor_service.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

/// The device screens. The capture window runs the real sensor helper against
/// a stand-in driver (see twain_helper_test.dart for building it).
/// Add --dart-define=OUT=dir to keep pictures of them.
const _out = String.fromEnvironment('OUT');
final _helper = Directory('build/sensor_test/32/Release').absolute.path;

class _Folders extends DeviceFoldersNotifier {
  _Folders(this.first);
  final DeviceFoldersState first;
  final done = <DeviceFile>[];
  int holds = 0;
  @override
  DeviceFoldersState build() => first;
  @override
  void holdCaptures(bool hold) => holds += hold ? 1 : -1;
}

class _Paths extends PathProviderPlatform {
  _Paths(this.path);
  final String path;
  @override
  Future<String?> getApplicationSupportPath() async => path;
  @override
  Future<String?> getTemporaryPath() async => path;
  @override
  Future<String?> getApplicationDocumentsPath() async => path;
}

DeviceFile _file(
  String relative, {
  String folder = 'Medit',
  int size = 1 << 24,
}) => DeviceFile(
  path: 'C:\\none\\$relative',
  folderId: folder,
  folderName: folder,
  kind: relative.endsWith('.stl') ? DeviceFileKind.scan3d : DeviceFileKind.xray,
  size: size,
  modified: DateTime(2027, 1, 1, 11, 20),
  relative: relative,
);

void main() {
  final key = GlobalKey();
  late Directory temp;

  setUp(() {
    temp = Directory.systemTemp.createTempSync('devices');
    PathProviderPlatform.instance = _Paths(temp.path);
    SharedPreferences.setMockInitialValues({});
  });
  tearDown(() {
    RvgSensorService.instance = RvgSensorService();
    temp.deleteSync(recursive: true);
  });

  Future<void> open(
    WidgetTester tester,
    _Folders folders,
    void Function(BuildContext, WidgetRef) show,
  ) async {
    await tester.runAsync(() async {
      final geist = FontLoader('Geist');
      for (final w in ['Regular', 'Medium', 'SemiBold', 'Bold']) {
        geist.addFont(rootBundle.load('assets/fonts/Geist/Geist-$w.ttf'));
      }
      await geist.load();
      for (final (f, file) in const [
        ('PhosphorRegular', 'Phosphor'),
        ('PhosphorFill', 'Phosphor-Fill'),
      ]) {
        await (FontLoader('packages/crudoc_shared/$f')..addFont(
              rootBundle.load(
                'packages/crudoc_shared/lib/fonts/phosphor/$file.ttf',
              ),
            ))
            .load();
      }
    });
    tester.view.physicalSize = const Size(1280, 860);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          deviceFoldersProvider.overrideWith(() => folders),
          isDentalProvider.overrideWithValue(true),
          hasDentalRadiologyProvider.overrideWithValue(true),
        ],
        child: RepaintBoundary(
          key: key,
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: CruTheme.day(),
            home: Consumer(
              builder: (context, ref, _) => Scaffold(
                body: TextButton(
                  onPressed: () => show(context, ref),
                  child: const Text('open'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
  }

  Future<void> snap(WidgetTester tester, String name) async {
    if (_out.isEmpty) return;
    for (var i = 0; i < 6; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump(const Duration(milliseconds: 150));
    }
    await tester.runAsync(() async {
      final boundary =
          key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final image = await boundary.toImage();
      final png = await image.toByteData(format: ui.ImageByteFormat.png);
      File('$_out/$name.png')
        ..parent.createSync(recursive: true)
        ..writeAsBytesSync(png!.buffer.asUint8List());
    });
  }

  /// Lets real time pass (the helper is a real program) until [found].
  Future<void> waitFor(WidgetTester tester, Finder found) async {
    for (var i = 0; i < 100 && found.evaluate().isEmpty; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)),
      );
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(found, findsWidgets);
  }

  testWidgets(
    'files of several patients start unticked, a 3D X-ray is one row',
    (tester) async {
      final folders = _Folders(
        DeviceFoldersState(
          ready: true,
          pending: [
            _file(r'Asha Rao\upper.stl'),
            _file(r'Asha Rao\lower.stl'),
            for (var i = 0; i < 300; i++)
              _file('Imran Shaikh\\slice_$i.dcm', folder: 'CBCT', size: 500000),
          ],
        ),
      );
      await open(tester, folders, showDeviceInboxDialog);
      await snap(tester, 'inbox');

      expect(find.byType(Checkbox), findsNWidgets(3));
      for (final box in tester.widgetList<Checkbox>(find.byType(Checkbox))) {
        expect(box.value, false);
      }
      expect(find.textContaining('300 images'), findsOneWidget);
      await tester.tap(find.text('Imran Shaikh'));
      await tester.pump();
      expect(
        tester
            .widgetList<Checkbox>(find.byType(Checkbox))
            .map((b) => b.value)
            .toList(),
        [false, false, true],
      );
      await snap(tester, 'inbox_ticked');
    },
  );

  testWidgets('the devices window', (tester) async {
    await open(
      tester,
      _Folders(
        const DeviceFoldersState(
          ready: true,
          folders: [
            DeviceFolder(id: 'a', name: 'Medit', path: r'D:\Medit\Export'),
            DeviceFolder(id: 'b', name: 'RVG', path: r'\\XRAY-PC\images'),
          ],
          errors: {'b': 'Can\'t reach this folder'},
        ),
      ),
      (context, _) => showDevicesDialog(context),
    );
    await waitFor(tester, find.text('No sensor driver found on this PC'));
    await waitFor(tester, find.text('Make a CruDoc folder'));
    expect(find.text('Find them for me'), findsOneWidget);
    await snap(tester, 'devices');
  });

  group(
    'capture',
    skip: File('$_helper/crudoc_sensor32.exe').existsSync()
        ? false
        : 'helper not built',
    () {
      void sensor(String mode) => RvgSensorService.instance = RvgSensorService(
        // Answers for the simulator, so no copy of it is started.
        httpClient: MockClient(
          (q) async => http.Response('{}', q.url.path == '/health' ? 200 : 404),
        ),
        twain: TwainHelper(
          folder: _helper,
          extraArgs: ['--manager', '$_helper\\fake_twain32.dll'],
          environment: {'FAKE_SENSOR': mode},
        ),
      );

      testWidgets('takes a real X-ray and keeps it until it is saved', (
        tester,
      ) async {
        sensor('gray16');
        final folders = _Folders(const DeviceFoldersState(ready: true));
        await open(tester, folders, (c, _) => showRvgCaptureDialog(c));
        await waitFor(tester, find.text('Arm Sensor'));
        await waitFor(tester, find.textContaining('Prüf Sensor'));
        expect(folders.holds, 1);
        await snap(tester, 'capture_ready');

        await tester.tap(find.text('Arm Sensor'));
        await waitFor(tester, find.textContaining('5x3'));
        await snap(tester, 'capture_done');
        final kept = Directory('${temp.path}/sensor_captures').listSync();
        final x = img.decodePng((kept.single as File).readAsBytesSync())!;
        expect(x.getPixel(4, 2).r, 2400 << 4);
      });

      testWidgets('waits without promising the sensor is ready', (
        tester,
      ) async {
        sensor('wait');
        final folders = _Folders(const DeviceFoldersState(ready: true));
        await open(tester, folders, (c, _) => showRvgCaptureDialog(c));
        await waitFor(tester, find.textContaining('Prüf Sensor'));
        await tester.tap(find.text('Arm Sensor'));
        await waitFor(tester, find.text('Waiting for the X-ray'));
        await snap(tester, 'capture_waiting');
        expect(find.textContaining('READY FOR EXPOSURE'), findsNothing);
        expect(find.text('Trigger exposure'), findsNothing);

        await tester.tap(find.text('Disarm / Cancel'));
        await waitFor(tester, find.text('Arm Sensor'));
        await tester.tap(find.text('Close'));
        await tester.pump(const Duration(seconds: 1));
        await tester.pump(const Duration(seconds: 1));
        expect(folders.holds, 0);
      });

      testWidgets('says why there is no X-ray', (tester) async {
        sensor('offline');
        await open(
          tester,
          _Folders(const DeviceFoldersState(ready: true)),
          (c, _) => showRvgCaptureDialog(c),
        );
        await waitFor(tester, find.textContaining('Prüf Sensor'));
        await tester.tap(find.text('Arm Sensor'));
        await waitFor(tester, find.textContaining("isn't connected"));
        await snap(tester, 'capture_offline');
        expect(find.textContaining('5x3'), findsNothing);
      });
    },
  );
}
