import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

import 'package:doctor_management_app/features/devices/device_folders.dart';
import 'package:doctor_management_app/features/devices/folder_finder.dart';

const _settle = Duration(milliseconds: 400);

void main() {
  late Directory root, support, captures, folder;
  final running = <DeviceFolderWatcher>[];

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    root = await Directory.systemTemp.createTemp('crudoc_devices_');
    support = await Directory(p.join(root.path, 'support')).create();
    captures = await Directory(p.join(root.path, 'captures')).create();
    folder = await Directory(p.join(root.path, 'Medit')).create();
  });

  tearDown(() async {
    for (final w in running) {
      await w.dispose();
    }
    running.clear();
    for (var i = 0; ; i++) {
      try {
        await root.delete(recursive: true);
        break;
      } on FileSystemException {
        // Windows lets a watched folder go a moment late.
        if (i == 10) break;
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
    }
  });

  Future<DeviceFolderWatcher> open() async {
    final w = DeviceFolderWatcher(
      supportDir: () async => support,
      capturesDir: () async => captures,
      prefs: SharedPreferences.getInstance,
      settle: _settle,
      debounce: const Duration(milliseconds: 50),
    );
    running.add(w);
    await w.start();
    return w;
  }

  Future<void> close(DeviceFolderWatcher w) async {
    running.remove(w);
    await w.dispose();
  }

  Future<void> look(DeviceFolderWatcher w) async {
    await w.lookNow();
    await Future<void>.delayed(_settle + const Duration(milliseconds: 100));
    await w.lookNow();
  }

  File put(String name, {Directory? into, String text = 'solid scan'}) {
    final f = File(p.join((into ?? folder).path, name));
    f.parent.createSync(recursive: true);
    f.writeAsStringSync(text);
    return f;
  }

  List<String> names(DeviceFolderWatcher w) =>
      [for (final f in w.state.pending) p.basename(f.path)]..sort();

  test('only files that arrive after adding are offered', () async {
    put('old.stl');
    final w = await open();
    expect(await w.add(folder.path), isNull);
    await look(w);
    expect(w.state.pending, isEmpty);

    put(p.join('Asha', 'new.stl'));
    // A copy keeps the old modified time.
    put('copied.png').setLastModifiedSync(DateTime(2015));
    await look(w);
    expect(names(w), ['copied.png', 'new.stl']);
    final scan = w.state.pending.first;
    expect(scan.relative, p.join('Asha', 'new.stl'));
    expect(scan.kind, DeviceFileKind.scan3d);
    expect(scan.folderName, 'Medit');
  });

  test('a file still being written waits', () async {
    final w = await open();
    await w.add(folder.path);
    final f = put('big.stl');
    for (var i = 0; i < 10; i++) {
      f.writeAsStringSync('more', mode: FileMode.append, flush: true);
      await w.lookNow();
      expect(w.state.pending, isEmpty);
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    await look(w);
    expect(names(w), ['big.stl']);
  });

  test(
    'files that arrive while closed are offered, done ones are not',
    () async {
      var w = await open();
      await w.add(folder.path);
      await close(w);

      final f = put('night.ply');
      w = await open();
      await look(w);
      expect(names(w), ['night.ply']);

      await w.markDone(w.state.pending);
      expect(w.state.pending, isEmpty);
      await close(w);

      w = await open();
      await look(w);
      expect(w.state.pending, isEmpty);
      expect(f.existsSync(), isTrue);
    },
  );

  test('captures are held, and deleted once done', () async {
    final w = await open();
    final f = put('shot.png', into: captures);
    put('shot.bmp', into: captures);
    w.holdCaptures(true);
    await look(w);
    expect(w.state.pending, isEmpty);
    w.holdCaptures(false);
    await look(w);
    expect(names(w), ['shot.png']);
    expect(w.state.pending.single.folderId, kCapturesFolderId);
    expect(w.state.folders, isEmpty);

    await w.markDone(w.state.pending);
    expect(f.existsSync(), isFalse);
    expect(w.state.pending, isEmpty);
  });

  test('an unreachable folder keeps what was seen', () async {
    put('old.stl');
    var w = await open();
    await w.add(folder.path);
    final id = w.state.folders.single.id;
    final seen = File(p.join(support.path, 'device_folders', '$id.json'));
    final before = seen.readAsStringSync();
    await close(w);

    final away = await folder.rename(p.join(root.path, 'away'));
    w = await open();
    await look(w);
    expect(w.state.errors[id], isNotNull);
    expect(seen.readAsStringSync(), before);

    await away.rename(folder.path);
    await look(w);
    expect(w.state.errors, isEmpty);
    expect(w.state.pending, isEmpty);
  });

  test('a lost seen list starts again from what is there', () async {
    var w = await open();
    await w.add(folder.path);
    final id = w.state.folders.single.id;
    await close(w);

    put('a.stl');
    File(
      p.join(support.path, 'device_folders', '$id.json'),
    ).writeAsStringSync('{broken');
    w = await open();
    await look(w);
    expect(w.state.pending, isEmpty);
    put('b.stl');
    await look(w);
    expect(names(w), ['b.stl']);
  });

  test('nested, repeated and whole-drive folders are refused', () async {
    final w = await open();
    expect(await w.add(folder.path), isNull);
    final inside = await Directory(p.join(folder.path, 'in')).create();
    expect(await w.add(folder.path), isNotNull);
    expect(await w.add(inside.path), isNotNull);
    expect(await w.add(root.path), isNotNull);
    expect(await w.add(p.rootPrefix(root.path)), contains('drive'));
    expect(await w.add(p.join(root.path, 'missing')), isNotNull);
    if (Platform.isWindows) {
      expect(await w.add(folder.path.toUpperCase()), isNotNull);
    }
    expect(w.state.folders, hasLength(1));

    await w.remove(w.state.folders.single.id);
    expect(w.state.folders, isEmpty);
    expect(
      Directory(p.join(support.path, 'device_folders')).listSync(),
      isEmpty,
    );
  });

  test('old PDFs are not offered in a folder saved before PDFs', () async {
    var w = await open();
    await w.add(folder.path);
    final id = w.state.folders.single.id;
    await close(w);

    put('old.pdf');
    put('waiting.stl');
    File(
      p.join(support.path, 'device_folders', '$id.json'),
    ).writeAsStringSync('[]');
    w = await open();
    await look(w);
    expect(names(w), ['waiting.stl']);
    put('report.pdf');
    await look(w);
    expect(names(w), ['report.pdf', 'waiting.stl']);
    expect(
      w.state.pending.firstWhere((f) => f.path.endsWith('pdf')).kind,
      DeviceFileKind.report,
    );
  });

  test('a 3Shape file is told from DICOM', () async {
    expect(await is3ShapeFile(put('a.dcm', text: '<HPS>').path), isTrue);
    expect(
      await is3ShapeFile(put('b.dcm', text: '${' ' * 128}DICM').path),
      isFalse,
    );
    expect(await is3ShapeFile(put('c.dcm', text: 'raw').path), isFalse);
    expect(await is3ShapeFile(put('d.stl', text: '<x>').path), isFalse);
  });

  group('finding folders', () {
    Future<List<String>> find({List<String> added = const []}) async {
      final found = await FolderSearch(
        roots: [folder.path],
        added: added,
        never: [folder.path],
      ).result;
      return [for (final f in found) p.relative(f.path, from: folder.path)]
        ..sort();
    }

    test('suggests the folder above the patient folders', () async {
      put(p.join('Export', 'Asha', 'upper.stl'));
      put(p.join('Export', 'Imran', 'scans', 'lower.ply'));
      put(p.join('Other', 'one.dcm'));
      final found = await FolderSearch(
        roots: [folder.path],
        never: [folder.path],
      ).result;
      expect(
        {for (final f in found) p.basename(f.path): f.count},
        {'Export': 2, 'Other': 1},
      );
    });

    test('never suggests a folder that is too broad', () async {
      put(p.join('Asha', 'upper.stl'));
      put(p.join('Imran', 'lower.stl'));
      expect(await find(), ['Asha', 'Imran']);
    });

    test('leaves out system, hidden and added folders', () async {
      for (final dir in [
        'Windows',
        'Program Files (x86)',
        'AppData',
        'node_modules',
        'build',
        '.cache',
        r'$Recycle.Bin',
        'Added',
      ]) {
        put(p.join(dir, 'x.stl'));
      }
      put(p.join('ProgramData', 'x.stl'));
      put(p.join('Photos', 'a.jpg'));
      put(p.join('Photos', 'b.obj'));
      put(p.join('Plain', 'image'), text: '${' ' * 128}DICM');
      expect(await find(added: [p.join(folder.path, 'Added')]), [
        'Plain',
        'ProgramData',
      ]);
    });

    test('a stopped search ends empty', () async {
      put(p.join('Export', 'x.stl'));
      final search = FolderSearch(roots: [folder.path]);
      search.cancel();
      expect(await search.result, isEmpty);
    });
  });

  test('only scans and X-rays are taken', () async {
    final w = await open();
    await w.add(folder.path);
    for (final name in [
      'notes.txt',
      '.hidden.stl',
      '~temp.stl',
      'half.stl.part',
      'half.tmp',
      'DICOMDIR',
      'plain',
    ]) {
      put(name);
    }
    put('image', text: '${' ' * 128}DICM and more');
    put('m.obj');
    await look(w);
    expect(names(w), ['image', 'm.obj']);
  });
}
