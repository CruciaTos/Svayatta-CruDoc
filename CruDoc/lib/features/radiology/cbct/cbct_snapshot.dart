import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import 'package:doctor_management_app/features/radiology/data/radiology_models.dart';
import 'package:doctor_management_app/features/radiology/data/radiology_providers.dart';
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
