/// Keeps posture photos and their readings in the patient's physio photo
/// sets, beside every other session photo.
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter/painting.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'package:doctor_management_app/features/dental/records/dental_photo_cloud_sync.dart';
import 'package:doctor_management_app/features/dental/records/dental_records_repo.dart';
import 'package:doctor_management_app/features/therapy/domain/physio_photos_models.dart';
import 'package:doctor_management_app/features/therapy/domain/posture_models.dart';

/// Copies the photo at [source] into [into] (or a new set for today when
/// null) as [view]. Any reading of the photo it replaces goes with it.
Future<DentalRecord> savePosturePhoto(
  WidgetRef ref, {
  required String patientId,
  required DentalRecord? into,
  required int nextNumber,
  required PostureView view,
  required String source,
}) async {
  final repo = ref.read(dentalRecordsRepoProvider);
  final save = recordSaver(ref);
  // The newest copy: a photo upload may have written to it meanwhile.
  final before = into == null ? null : await repo.byId(into.id) ?? into;
  final record =
      before ??
      DentalRecord.create(patientId, RecKind.physioPhotoSet, {
        'sessionNumber': nextNumber,
        'label': 'Session $nextNumber',
        'notes': '',
        'photos': <String, String>{},
      });

  final support = await getApplicationSupportDirectory();
  final folder = Directory(
    p.join(support.path, 'therapy', 'photos', patientId, record.id),
  );
  await folder.create(recursive: true);
  final slot = view.slot.name;
  final target = p.join(folder.path, '$slot${p.extension(source)}');
  await File(source).copy(target);
  // Same path as the photo it replaces, so the old picture is dropped.
  await FileImage(File(target)).evict();

  final photos = record.data['photos'];
  final next = record.copyWith(
    data: withPosture(
      {
        ...record.data,
        'photos': {
          if (photos is Map) ...Map<String, dynamic>.from(photos),
          slot: target,
        },
      },
      slot,
      null,
    ),
  );
  await save(next);
  // Kept here first; the cloud copy follows in the background.
  unawaited(
    DentalPhotoCloudSync.enqueuePhoto(
      record: next,
      slot: slot,
      localPath: target,
      replaced: before,
    ),
  );
  return next;
}

/// Saves [reading] with the photo it was made on.
Future<void> savePostureReading(
  WidgetRef ref,
  DentalRecord set,
  PostureReading reading,
) async {
  final repo = ref.read(dentalRecordsRepoProvider);
  final save = recordSaver(ref);
  final now = await repo.byId(set.id) ?? set;
  await save(
    now.copyWith(
      data: withPosture(
        now.data,
        reading.view.slot.name,
        reading.copyWith(at: DateTime.now()),
      ),
    ),
  );
}

/// The number the next photo session gets.
int nextPhotoSession(Iterable<PhysioPhotoSet> sets) =>
    sets.fold<int>(0, (m, s) => s.sessionNumber > m ? s.sessionNumber : m) + 1;
