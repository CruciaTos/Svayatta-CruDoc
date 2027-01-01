@TestOn('windows')
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

import 'package:doctor_management_app/features/devices/twain_helper.dart';

/// Runs the real sensor helper against a stand-in driver
/// (windows/sensor_helper/test/fake_twain.cpp). Build both once, from CruDoc/:
///
///   cmake -S windows/sensor_helper -B build/sensor_test/32 -A Win32 -DFAKE_SENSOR=ON
///   cmake --build build/sensor_test/32 --config Release
///
/// and the same with 64 and x64. Skipped for a size that isn't built.
void main() {
  for (final bits in const [32, 64]) {
    final folder = Directory('build/sensor_test/$bits/Release').absolute.path;
    final built = File('$folder\\crudoc_sensor$bits.exe').existsSync();

    group('$bits-bit', skip: built ? false : 'helper not built', () {
      late Directory into;
      setUp(() => into = Directory.systemTemp.createTempSync('twain é '));
      tearDown(() => into.deleteSync(recursive: true));

      TwainHelper helper(String mode) => TwainHelper(
        folder: folder,
        extraArgs: ['--manager', '$folder\\fake_twain$bits.dll'],
        environment: {'FAKE_SENSOR': mode},
      );

      Future<TwainResult> capture(
        String mode, {
        bool show = true,
        bool many = false,
      }) async {
        final h = helper(mode);
        final c = await h.capture(
          (await h.list()).single,
          into: into,
          showDriver: show,
          many: many,
        );
        return c.result.timeout(const Duration(seconds: 20));
      }

      test('lists the driver, odd letters and all', () async {
        final s = (await helper('gray8').list()).single;
        expect(s.name, startsWith('Prüf Sensor '));
        expect(s.name.length, 34);
        expect(s.maker, 'Test "maker"');
        expect(s.bits, bits);
      });

      test('a 12-bit X-ray keeps every grey, the right way up', () async {
        final r = await capture('gray16');
        final x = img.decodePng(r.files.single.readAsBytesSync())!;
        expect((x.width, x.height, x.bitsPerChannel), (5, 3, 16));
        for (var y = 0; y < 3; y++) {
          for (var i = 0; i < 5; i++) {
            expect(x.getPixel(i, y).r, (y * 1000 + i * 100) << 4);
          }
        }
        // Only the PNG is left.
        expect(into.listSync().length, 1);
      });

      test('a sensor whose low values are white is turned round', () async {
        final r = await capture('white16');
        final x = img.decodePng(r.files.single.readAsBytesSync())!;
        expect(x.getPixel(0, 0).r, 4095 << 4);
        expect(x.getPixel(4, 2).r, (4095 - 2400) << 4);
      });

      test('an 8-bit picture comes through unchanged', () async {
        final r = await capture('gray8', show: false);
        final x = img.decodePng(r.files.single.readAsBytesSync())!;
        expect((x.width, x.height), (5, 3));
        expect(x.getPixel(3, 2).r, 130);
      });

      test('a stack of pages comes whole, in order', () async {
        final r = await capture('pages', many: true);
        expect(r.error, isNull);
        expect(
          [
            for (final f in r.files)
              img.decodePng(f.readAsBytesSync())!.getPixel(0, 0).r,
          ],
          [0, 1, 2],
        );
        expect((await capture('pages')).files.length, 1);
      });

      test('a jam keeps the pages before it and says so', () async {
        final r = await capture('jam', many: true);
        expect(r.files.length, 1);
        expect(r.error, contains('jammed'));
      });

      test('black and white and colour pages look right', () async {
        final line = img
            .decodePng((await capture('line')).files.single.readAsBytesSync())!
            .convert(numChannels: 3, format: img.Format.uint8);
        expect((line.width, line.height), (9, 2));
        expect(
          [for (var x = 0; x < 9; x++) line.getPixel(x, 0).r],
          [255, 0, 0, 0, 0, 0, 0, 0, 0],
        );
        expect(line.getPixel(8, 1).r, 255);
        final c = img.decodePng(
          (await capture('colour')).files.single.readAsBytesSync(),
        )!;
        expect((c.getPixel(0, 0).r, c.getPixel(0, 0).b), (200, 0));
        expect((c.getPixel(2, 0).r, c.getPixel(2, 0).b), (0, 90));
      });

      test('a TWAIN 2 manager is answered its own way', () async {
        final r = await capture('two2');
        expect(r.error, isNull);
        expect(r.files.length, 2);
        expect((await capture('closed2')).cancelled, isTrue);
        final c = await helper(
          'wait2',
        ).capture((await helper('wait2').list()).single, into: into);
        await c.stages.firstWhere((s) => s == TwainStage.waiting);
        final clock = Stopwatch()..start();
        c.cancel();
        expect((await c.result).cancelled, isTrue);
        expect(clock.elapsed, lessThan(const Duration(seconds: 3)));
      });

      test('every picture the driver sends is kept', () async {
        expect((await capture('two')).files.length, 2);
        expect((await capture('more')).files.length, 1);
      });

      test('no picture is ever made up', () async {
        final offline = await capture('offline');
        expect(offline.files, isEmpty);
        expect(offline.error, contains("isn't connected"));

        final crash = await capture('crash');
        expect(crash.files, isEmpty);
        expect(crash.error, contains('stopped working'));

        final broken = await capture('broken');
        expect(broken.files, isEmpty);
        expect(broken.error, contains('damaged'));

        expect((await capture('closed')).cancelled, isTrue);
        expect(into.listSync(), isEmpty);
      });

      test('cancel stops a waiting sensor and a hung one', () async {
        for (final mode in const ['wait', 'hang']) {
          final h = helper(mode);
          final c = await h.capture((await h.list()).single, into: into);
          await c.stages.firstWhere((s) => s == TwainStage.waiting);
          await Future<void>.delayed(const Duration(milliseconds: 600));
          c.cancel();
          final r = await c.result.timeout(const Duration(seconds: 10));
          expect(r.cancelled, isTrue, reason: mode);
        }
      });
    });
  }
}
