/// Gathers the photos that already exist for one patient, from Files and the
/// orthodontic photo series. Read only: nothing here writes, moves, uploads,
/// downloads or deletes.
library;

import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import 'package:doctor_management_app/features/dental/records/dental_photo_cloud_sync.dart';
import 'package:doctor_management_app/features/dental/records/dental_records_repo.dart';
import 'package:doctor_management_app/features/dental/specialties/ortho/ortho_photos.dart';
import 'package:doctor_management_app/features/files/data/file_models.dart';
import 'package:doctor_management_app/features/files/data/file_types.dart';
import 'package:doctor_management_app/features/files/data/files_providers.dart';
import 'package:doctor_management_app/features/files/data/files_repository.dart';

enum AlbumSource { files, ortho }

class AlbumItem {
  const AlbumItem({
    required this.id,
    required this.source,
    this.date,
    this.teeth = const [],
    this.view,
    this.name = '',
    this.path,
    this.thumb = '',
    this.keys = const {},
  });

  final String id;
  final AlbumSource source;

  /// Local time. Null when the record holds none.
  final DateTime? date;

  /// FDI numbers.
  final List<int> teeth;

  /// Front, Right, Left, Upper, Lower or Face, only when the photo was
  /// filed in such a slot.
  final String? view;

  /// The slot's title, for the caption.
  final String name;

  /// The picture on this device; null when it isn't here.
  final String? path;

  /// The small synced JPEG (base64), '' when there is none.
  final String thumb;

  /// Stored paths, to spot one picture kept in two places.
  final Set<String> keys;

  AlbumItem _merge(AlbumItem o) => AlbumItem(
    id: id,
    source: source,
    date: date == null || (o.date != null && o.date!.isBefore(date!))
        ? o.date
        : date,
    teeth: {...teeth, ...o.teeth}.toList()..sort(),
    view: view ?? o.view,
    name: name.isEmpty ? o.name : name,
    path: path ?? o.path,
    thumb: thumb.isEmpty ? o.thumb : thumb,
    keys: {...keys, ...o.keys},
  );
}

const _slotViews = {
  OrthoPhotoSlot.frontal: 'Face',
  OrthoPhotoSlot.smile: 'Face',
  OrthoPhotoSlot.profile: 'Face',
  OrthoPhotoSlot.intraFrontal: 'Front',
  OrthoPhotoSlot.intraRight: 'Right',
  OrthoPhotoSlot.intraLeft: 'Left',
  OrthoPhotoSlot.occlusalUpper: 'Upper',
  OrthoPhotoSlot.occlusalLower: 'Lower',
};

/// X-rays can sit in Files as ordinary pictures: the radiology viewer saves
/// "..._marked.png", and people name uploads after the film.
// shortcut: goes by the file name, so an X-ray called IMG_12.jpg still shows;
// needs an X-ray flag on PatientFile to be exact.
final _xrayName = RegExp(
  r'_marked\.png$|(^|[^a-z])(x[\s_-]?rays?|opg|iopa|rvg|cbct|ceph|bitewing|radiograph|tmj)([^a-z]|$)',
  caseSensitive: false,
);

bool albumTakesFile(PatientFile f) =>
    !f.isDeleted &&
    !f.isProfilePhoto &&
    PatientFileTypes.isViewableImage(f.contentType) &&
    !_xrayName.hasMatch(f.name);

DateTime? _local(DateTime? d) =>
    d == null || d.millisecondsSinceEpoch <= 0 ? null : d.toLocal();

/// [localCopies] maps a file id to its picture on this device.
List<AlbumItem> gatherAlbum({
  required List<PatientFile> files,
  required Map<String, String> localCopies,
  required List<DentalRecord> photoSets,
  required bool Function(String path) exists,
}) {
  final all = <AlbumItem>[
    for (final f in files)
      if (albumTakesFile(f))
        AlbumItem(
          id: f.id,
          source: AlbumSource.files,
          date: _local(f.createdAt),
          teeth: f.teeth,
          path: localCopies[f.id],
          thumb: f.thumb,
          keys: {
            if (f.storagePath.isNotEmpty) f.storagePath,
            if (localCopies[f.id] != null) p.normalize(localCopies[f.id]!),
          },
        ),
  ];
  for (final r in photoSets) {
    final photos = r.data['photos'];
    if (photos is! Map) continue;
    for (final slot in OrthoPhotoSlot.values) {
      final path = photos[slot.name];
      if (path is! String || path.isEmpty) continue;
      final stored = DentalPhotoCloudSync.pathFor(r, slot.name);
      all.add(
        AlbumItem(
          id: '${r.id}/${slot.name}',
          source: AlbumSource.ortho,
          date: _local(r.recordedAt),
          view: _slotViews[slot],
          name: slot.title,
          path: exists(path) ? path : null,
          keys: {p.normalize(path), ?stored},
        ),
      );
    }
  }
  final out = <AlbumItem>[];
  final at = <String, int>{};
  for (final item in all) {
    final keys = {'id:${item.id}', ...item.keys};
    final found = keys.map((k) => at[k]).nonNulls.firstOrNull;
    final i = found ?? out.length;
    if (found == null) {
      out.add(item);
    } else {
      out[i] = out[i]._merge(item);
    }
    for (final k in keys) {
      at[k] = i;
    }
  }
  return out;
}

/// One visit: the photos of one local day. [day] is null for "No date".
typedef AlbumDay = ({DateTime? day, List<AlbumItem> items});

/// Newest day first, newest photo first; photos with no date last.
List<AlbumDay> albumDays(List<AlbumItem> items) {
  final dated = [
    for (final i in items)
      if (i.date != null) i,
  ]..sort((a, b) => b.date!.compareTo(a.date!));
  final days = <AlbumDay>[];
  for (final i in dated) {
    final d = i.date!;
    final day = DateTime(d.year, d.month, d.day);
    if (days.isEmpty || days.last.day != day) {
      days.add((day: day, items: []));
    }
    days.last.items.add(i);
  }
  final undated = [
    for (final i in items)
      if (i.date == null) i,
  ];
  if (undated.isNotEmpty) days.add((day: null, items: undated));
  return days;
}

/// A chip: a view, a tooth, or (both null) everything.
typedef AlbumFilter = ({String? view, int? tooth});

const AlbumFilter albumAll = (view: null, tooth: null);

/// All, then only the views and teeth that are there.
List<AlbumFilter> albumFilters(List<AlbumItem> items) {
  final teeth = {for (final i in items) ...i.teeth}.toList()..sort();
  return [
    albumAll,
    for (final v in const ['Face', 'Front', 'Right', 'Left', 'Upper', 'Lower'])
      if (items.any((i) => i.view == v)) (view: v, tooth: null),
    for (final t in teeth) (view: null, tooth: t),
  ];
}

List<AlbumItem> albumFiltered(List<AlbumItem> items, AlbumFilter f) => [
  for (final i in items)
    if ((f.view == null || i.view == f.view) &&
        (f.tooth == null || i.teeth.contains(f.tooth)))
      i,
];

/// Every photo of one patient. Files already hides what this person may not
/// see.
final patientAlbumProvider = FutureProvider.autoDispose
    .family<List<AlbumItem>, String>((ref, patientId) async {
      final filesFuture = ref.watch(patientFilesProvider(patientId).future);
      final setsFuture = ref.watch(
        patientRecordsProvider((
          patientId: patientId,
          kind: RecKind.photoSet,
        )).future,
      );
      final files = await filesFuture;
      final sets = await setsFuture;
      final repo = FilesRepository.instance;
      final local = <String, String>{};
      await Future.wait([
        for (final f in files)
          if (albumTakesFile(f))
            () async {
              final copy =
                  await repo.existingLocalCopy(f) ??
                  await repo.existingViewCopy(f);
              if (copy != null) local[f.id] = copy.path;
            }(),
      ]);
      return gatherAlbum(
        files: files,
        localCopies: local,
        photoSets: sets,
        exists: (path) => File(path).existsSync(),
      );
    });
