import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import 'package:doctor_management_app/features/radiology/data/radiology_cloud_sync.dart';
import 'package:doctor_management_app/features/radiology/data/radiology_models.dart';
import 'package:doctor_management_app/features/radiology/data/radiology_providers.dart';
import 'package:doctor_management_app/features/radiology/imaging/rad_import.dart';
import 'package:doctor_management_app/features/radiology/presentation/radiology_ui.dart';
import 'package:doctor_management_app/features/radiology/presentation/reports/report_share.dart';

final _snapName = RegExp(r'^snap_\d{1,9}\.png$');

/// Moves the page's snapshot `{packDir}/[file]` into the study as a key
/// image named `cbct.<view>` and shows a short confirmation.
///
/// The 2D viewer's key-image writer renders a 2D pane, which a 3D snapshot
/// doesn't have, so this does the smallest equivalent: the PNG goes to
/// `keys/<id>.png` in the study folder, a [RadKeyImage] is appended and the
/// study is saved through the same controller (with the same audit entry).
Future<void> saveCbctSnapshot({
  required BuildContext context,
  required WidgetRef ref,
  required String studyId,
  required Directory packDir,
  required String file,
  required String view,
}) async {
  try {
    if (!_snapName.hasMatch(file)) return;
    final src = File(p.join(packDir.path, file));
    if (!await src.exists()) return;
    final ctl = ref.read(radiologyProvider);
    final study = await ref.read(radStudyProvider(studyId).future);
    if (study == null) return;
    final id = radId('key_');
    final rel = 'keys/$id.png';
    final dir = await ctl.studyDir(study.id);
    final dest = File(p.join(dir.path, rel));
    await dest.parent.create(recursive: true);
    try {
      await src.rename(dest.path);
    } on FileSystemException {
      await src.copy(dest.path);
      await src.delete();
    }
    final safeView = view.replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '');
    final key = RadKeyImage(
      id: id,
      imageId: 'cbct.$safeView',
      pngPath: rel,
      createdAt: DateTime.now(),
    );
    final latest = await ref.read(radStudyProvider(studyId).future) ?? study;
    await ctl.saveStudy(
      latest.copyWith(keyImages: [...latest.keyImages, key]),
      auditAction: 'Marked key image',
      detail: '${study.modality == RadModality.cbct ? "CBCT" : "3D"} $safeView',
    );
    if (context.mounted) radToast(context, 'Saved key image');
  } on Object catch (e) {
    debugPrint('[cbct] snapshot failed: $e');
    if (context.mounted) radToast(context, "Couldn't save the key image");
  }
}

final _meshName = RegExp(r'^mesh_\d{1,9}\.stl$');

/// Asks where to keep the 3D model the page wrote as `{packDir}/[file]`, puts
/// it there and removes the page's copy.
Future<void> saveCbctMesh({
  required BuildContext context,
  required WidgetRef ref,
  required String studyId,
  required Directory packDir,
  required String file,
  required String what,
}) async {
  if (!_meshName.hasMatch(file)) return;
  final src = File(p.join(packDir.path, file));
  try {
    if (!await src.exists()) return;
    final ctl = ref.read(radiologyProvider);
    final study = await ref.read(radStudyProvider(studyId).future);
    if (study == null) return;
    final bytes = await src.readAsBytes();
    final path = await FilePicker.saveFile(
      dialogTitle: 'Save 3D model',
      fileName: radReportFileName(study, what: '$what 3D', type: 'stl'),
      type: FileType.custom,
      allowedExtensions: const ['stl'],
      bytes: bytes,
    );
    if (path == null) return;
    final saved = File(path);
    if (!await saved.exists() || await saved.length() == 0) {
      await saved.writeAsBytes(bytes, flush: true);
    }
    await ctl.log(
      'Exported 3D model',
      targetKind: 'study',
      targetId: study.id,
      detail: what,
    );
    if (context.mounted) radToast(context, 'Saved 3D model');
  } on Object catch (e) {
    debugPrint('[cbct] 3D model failed: $e');
    if (context.mounted) radToast(context, "Couldn't save the 3D model");
  } finally {
    if (await src.exists()) await src.delete();
  }
}

/// Imports a side or front ortho projection `{packDir}/[file]` as a normal
/// [RadModality.ceph] study of the same patient through the app's existing
/// import path ([copyIntoStudy]), marked "Made from a 3D scan" with its true
/// [mmPerPx] scale preset. Returns the created study, or null on failure.
Future<RadStudy?> saveCbctOrthoCeph({
  required BuildContext context,
  required WidgetRef ref,
  required String studyId,
  required Directory packDir,
  required String file,
  required String viewKind,
  required double mmPerPx,
  int width = 0,
  int height = 0,
  String coverageNote = '',
}) async {
  if (!_snapName.hasMatch(file) || mmPerPx <= 0 || !mmPerPx.isFinite) {
    return null;
  }
  final src = File(p.join(packDir.path, file));
  try {
    if (!await src.exists()) return null;
    final ctl = ref.read(radiologyProvider);
    final source = await ref.read(radStudyProvider(studyId).future);
    if (source == null) return null;

    final safeKind = viewKind == 'front' ? 'front' : 'side';
    final kindLabel = safeKind == 'front' ? 'Front' : 'Side';
    final desc = 'Made from a 3D scan · $kindLabel';
    final group = RadImportGroup(
      key: 'cbct_ortho_$safeKind',
      modality: RadModality.ceph,
      patientName: source.patientName,
      patientExternalId: source.patientExternalId,
      patientSex: source.patientSex,
      patientDob: source.patientDob,
      studyDate: source.studyDate,
      description: desc,
      equipment: source.equipment,
      bodyPart: source.bodyPart,
      files: [
        RadImportFile(
          sourcePath: src.path,
          kind: RadFileKind.raster,
          width: width,
          height: height,
          seriesUid: 'ortho_$safeKind',
          seriesDescription: '$kindLabel ceph · Made from a 3D scan',
          pixelSpacingMm: mmPerPx,
        ),
      ],
    );

    final id = radId('study_');
    final dir = await ctl.studyDir(id);
    final images = await copyIntoStudy(group, dir.path);
    final now = DateTime.now();
    final created = RadStudy(
      id: id,
      patientId: source.patientId,
      patientName: source.patientName,
      patientSex: source.patientSex,
      patientDob: source.patientDob,
      patientExternalId: source.patientExternalId,
      modality: RadModality.ceph,
      studyDate: source.studyDate,
      receivedAt: now,
      description: desc,
      referrerId: source.referrerId,
      dueAt: await ctl.dueFor(RadPriority.routine, now),
      images: images,
      equipment: source.equipment,
      bodyPart: source.bodyPart,
      extras: {
        'madeFrom3dScan': true,
        'fromCbctStudyId': source.id,
        'orthoView': safeKind,
        if (coverageNote.trim().isNotEmpty)
          'orthoCoverageNote': coverageNote.trim(),
      },
      createdAt: now,
      updatedAt: now,
    );

    await ctl.saveStudy(
      created,
      auditAction: 'Imported',
      detail: '${source.patientName} · Ceph ($desc)',
    );
    unawaited(
      RadiologyCloudSync.enqueueStudyImages(
        ctrl: ctl,
        study: created,
        studyDir: dir.path,
      ).catchError((Object e) {
        debugPrint('[cbct] ortho ceph sync: $e');
        return const RadCloudSyncSummary();
      }),
    );
    if (context.mounted) radToast(context, 'Saved $kindLabel ceph');
    return created;
  } on Object catch (e) {
    debugPrint('[cbct] ortho ceph failed: $e');
    if (context.mounted) radToast(context, "Couldn't save the ceph picture");
    return null;
  } finally {
    if (await src.exists()) {
      try {
        await src.delete();
      } on Object {
        // Best-effort cleanup of temp snapshot file.
      }
    }
  }
}
