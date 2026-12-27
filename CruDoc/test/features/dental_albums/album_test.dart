import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'package:doctor_management_app/core/clinic/clinic_access.dart';
import 'package:doctor_management_app/core/clinic/clinic_session.dart';
import 'package:doctor_management_app/features/dental/albums/album_items.dart';
import 'package:doctor_management_app/features/dental/albums/album_screen.dart';
import 'package:doctor_management_app/features/dental/domain/tooth_numbering.dart';
import 'package:doctor_management_app/features/dental/records/dental_records_repo.dart';
import 'package:doctor_management_app/features/files/data/file_models.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

/// Pictures of the screen:
///   flutter test test/features/dental_albums/album_test.dart --dart-define=OUT=dir
const _out = String.fromEnvironment('OUT');

PatientFile _file(
  String id, {
  String? name,
  DateTime? at,
  List<int> teeth = const [],
  String storage = '',
  String type = 'image/jpeg',
  String note = '',
}) {
  final d = at ?? DateTime(2026, 12, 20, 10);
  return PatientFile(
    id: id,
    doctorId: 'd',
    ownerUid: 'd',
    patientId: 'p',
    folderId: '',
    rootId: '',
    name: name ?? '$id.jpg',
    contentType: type,
    sizeBytes: 1,
    visibleTo: const ['d'],
    createdAt: d,
    updatedAt: d,
    storagePath: storage,
    teeth: teeth,
    note: note,
  );
}

DentalRecord _set(
  String id,
  Map<String, String> photos, {
  DateTime? at,
  Map<String, String>? stored,
}) => DentalRecord(
  id: id,
  patientId: 'p',
  kind: RecKind.photoSet,
  data: {'photos': photos, 'photoStoragePaths': ?stored},
  recordedAt: at ?? DateTime(2026, 12, 20, 9),
  createdAt: DateTime(2026),
  updatedAt: DateTime(2026),
);

List<AlbumItem> _gather({
  List<PatientFile> files = const [],
  Map<String, String> local = const {},
  List<DentalRecord> sets = const [],
  bool Function(String)? exists,
}) => gatherAlbum(
  files: files,
  localCopies: local,
  photoSets: sets,
  exists: exists ?? (_) => true,
);

void main() {
  test('days split at local midnight, newest first, no date last', () {
    final days = albumDays(
      _gather(
        files: [
          _file('late', at: DateTime(2026, 12, 20, 23, 59, 59)),
          _file('early', at: DateTime(2026, 12, 21)),
          _file('utc', at: DateTime(2026, 12, 21, 0, 1).toUtc()),
          _file('none', at: DateTime.fromMillisecondsSinceEpoch(0)),
        ],
      ),
    );
    expect(
      [for (final d in days) d.day],
      [DateTime(2026, 12, 21), DateTime(2026, 12, 20), null],
    );
    expect([for (final i in days.first.items) i.id], ['utc', 'early']);
    expect(days.last.items.single.date, isNull);
  });

  test('one picture in two places shows once, others stay', () {
    final items = _gather(
      files: [
        _file('a', storage: 'cloud/x', teeth: [11]),
        _file('a', storage: 'cloud/x'),
        _file('b'),
        _file('c'),
      ],
      sets: [
        _set(
          's',
          {'intraFrontal': '/x.jpg', 'intraLeft': '/y.jpg'},
          stored: {'intraFrontal': 'cloud/x'},
        ),
        _set('t', {'smile': '/y.jpg'}),
      ],
    );
    expect([for (final i in items) i.id], ['a', 'b', 'c', 's/intraLeft']);
    // The kept one learns the view and the tooth.
    expect(items.first.view, 'Front');
    expect(items.first.teeth, [11]);
    // Empty stored paths never match each other.
    expect(items[1].keys, isEmpty);
  });

  test('X-rays, profile photo and documents stay out', () {
    final items = _gather(
      files: [
        _file('1', name: 'Test_OPG_2026-12-20_1_marked.png', type: 'image/png'),
        _file('2', name: 'X-ray 36.jpg'),
        _file('3', name: 'iopa_36.jpg'),
        _file('4', name: 'report.pdf', type: 'application/pdf'),
        _file('5', name: 'scan.dcm', type: 'application/dicom'),
        _file('6', note: kPatientProfilePhotoMarker),
        // Words that only contain a film's name are photos.
        _file('7', name: 'Photo of stopgap.jpg'),
      ],
    );
    expect([for (final i in items) i.id], ['7']);
  });

  test('a photo not on this device has no path', () {
    final items = _gather(
      files: [_file('a'), _file('b')],
      local: {'b': '/b.jpg'},
      sets: [
        _set('s', {'profile': '/gone.jpg', 'smile': ''}),
      ],
      exists: (_) => false,
    );
    expect([for (final i in items) i.path], [null, '/b.jpg', null]);
  });

  test('filters come from what is there, left stays left', () {
    final items = _gather(
      files: [
        _file('a', teeth: [46, 11]),
        _file('b'),
      ],
      sets: [
        _set('s', {'intraLeft': '/l.jpg', 'occlusalUpper': '/u.jpg'}),
      ],
    );
    expect(albumFilters(items), [
      albumAll,
      (view: 'Left', tooth: null),
      (view: 'Upper', tooth: null),
      (view: null, tooth: 11),
      (view: null, tooth: 46),
    ]);
    expect(
      albumFiltered(items, (view: 'Left', tooth: null)).single.id,
      's/intraLeft',
    );
    expect(albumFiltered(items, (view: null, tooth: 46)).single.id, 'a');
    expect(albumFiltered(items, albumAll), hasLength(4));
    expect(albumFilters(const []), [albumAll]);
  });

  final key = GlobalKey();

  Widget app(List<AlbumItem> items, {required bool dark}) => ProviderScope(
    overrides: [
      clinicAccessProvider.overrideWith(
        (_) => Stream.value(ClinicAccess.owner('d')),
      ),
      patientAlbumProvider('p').overrideWith((_) async => items),
      toothNumberingProvider.overrideWith((_) async => ToothNumbering.fdi),
    ],
    child: RepaintBoundary(
      key: key,
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: dark ? CruTheme.evening() : CruTheme.day(),
        home: const PatientAlbumScreen(patientId: 'p'),
      ),
    ),
  );

  testWidgets('empty, then pick two to compare', (t) async {
    await t.pumpWidget(app(const [], dark: false));
    await t.pumpAndSettle();
    expect(find.text('No photos for this patient yet.'), findsOneWidget);
    expect(find.text('Compare'), findsNothing);

    await t.pumpWidget(const SizedBox());
    await t.pumpWidget(
      app(
        _gather(
          files: [
            _file('new', at: DateTime(2026, 12, 20)),
            _file('old', at: DateTime(2026, 11, 2)),
          ],
        ),
        dark: false,
      ),
    );
    await t.pumpAndSettle();
    expect(find.text('Not on this device yet'), findsNWidgets(2));
    await t.tap(find.text('Compare'));
    await t.pumpAndSettle();
    await t.tap(find.text('Not on this device yet').first);
    await t.tap(find.text('Not on this device yet').last);
    await t.pumpAndSettle();
    // Older one first (above, or to the left).
    final older = t.getTopLeft(find.text('2 Nov 2026'));
    final newer = t.getTopLeft(find.text('20 Dec 2026'));
    expect(older.dx + older.dy, lessThan(newer.dx + newer.dy));
  });

  /// A made-up picture: a colour with two arches of light blobs.
  Future<void> paint(String path, Color colour) async {
    final rec = ui.PictureRecorder();
    final c = Canvas(rec)..drawColor(colour, BlendMode.src);
    for (var i = 0; i < 8; i++) {
      for (final y in [190.0, 320.0]) {
        c.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromLTWH(60.0 + i * 85, y, 70, 100),
            const Radius.circular(28),
          ),
          Paint()..color = const Color(0xFFF2EEE4),
        );
      }
    }
    final image = await rec.endRecording().toImage(800, 600);
    final b = await image.toByteData(format: ui.ImageByteFormat.png);
    await File(path).writeAsBytes(b!.buffer.asUint8List());
  }

  for (final (name, phone, dark) in const [
    ('pc', false, false),
    ('pc_dark', false, true),
    ('phone', true, false),
    ('phone_dark', true, true),
  ]) {
    testWidgets('pictures $name', skip: _out.isEmpty, (t) async {
      debugDefaultTargetPlatformOverride = phone
          ? TargetPlatform.android
          : TargetPlatform.windows;
      t.view
        ..physicalSize = phone ? const Size(412, 915) : const Size(1440, 900)
        ..devicePixelRatio = 1;
      final dir = Directory.systemTemp.createTempSync('album_render');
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
      final paths = <String>[];
      await t.runAsync(() async {
        const colours = [
          Color(0xFFB5656B),
          Color(0xFF7A8F5C),
          Color(0xFFC08A4E),
          Color(0xFF8C6A8F),
          Color(0xFF4F8A8B),
          Color(0xFF5C74A8),
        ];
        for (var i = 0; i < colours.length; i++) {
          paths.add(p.join(dir.path, '$i.png'));
          await paint(paths.last, colours[i]);
        }
      });
      final items = _gather(
        files: [
          _file('a', teeth: [46]),
          _file('b', teeth: [11, 21]),
          _file('gone'),
          _file('u', at: DateTime.fromMillisecondsSinceEpoch(0)),
        ],
        local: {'a': paths[0], 'b': paths[1], 'u': paths[2]},
        sets: [
          _set('s', {
            'intraFrontal': paths[3],
            'occlusalUpper': paths[4],
            'intraLeft': paths[5],
          }, at: DateTime(2026, 10, 5)),
        ],
      );

      // A file picture loads in several real reads, each needing its own
      // turn outside the test's fake clock.
      Future<void> settle() async {
        for (var i = 0; i < 30; i++) {
          await t.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 20)),
          );
          await t.pump(const Duration(milliseconds: 50));
        }
      }

      Future<void> photo(String what) async {
        await settle();
        expect(t.takeException(), isNull, reason: what);
        await t.runAsync(() async {
          final box =
              key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
          final image = await box.toImage(pixelRatio: phone ? 2 : 1);
          final b = await image.toByteData(format: ui.ImageByteFormat.png);
          Directory(_out).createSync(recursive: true);
          await File(
            '$_out/${what}_$name.png',
          ).writeAsBytes(b!.buffer.asUint8List());
          image.dispose();
        });
      }

      Finder tile(String id) => find.byKey(ValueKey(id));

      await t.pumpWidget(app(items, dark: dark));
      await photo('album');
      await t.tap(tile('b'));
      await photo('large');
      await t.tap(find.bySemanticsLabel('Close').last);
      await settle();
      await t.tap(find.text('Compare'));
      await settle();
      await t.tap(tile('s/intraFrontal'));
      await photo('picking');
      await t.tap(tile('a'));
      await photo('compare');
      await t.pumpWidget(const SizedBox());
      await t.pumpWidget(app(const [], dark: dark));
      await photo('empty');
      debugDefaultTargetPlatformOverride = null;
      t.view.reset();
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(seconds: 9));
      dir.deleteSync(recursive: true);
    });
  }
}
