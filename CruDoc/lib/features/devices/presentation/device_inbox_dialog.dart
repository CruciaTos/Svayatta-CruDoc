import 'dart:io';

import 'package:flutter/material.dart' hide Dialog, showDialog;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'package:doctor_management_app/core/providers/specialty_provider.dart';
import 'package:doctor_management_app/core/ui/adaptive_alerts.dart';
import 'package:doctor_management_app/core/ui/pop_from_below.dart';
import 'package:doctor_management_app/features/dental/presentation/desktop/dental_ui.dart';
import 'package:doctor_management_app/features/devices/device_folders.dart';
import 'package:doctor_management_app/features/devices/patient_hint.dart';
import 'package:doctor_management_app/features/files/data/file_types.dart';
import 'package:doctor_management_app/features/files/data/files_repository.dart';
import 'package:doctor_management_app/features/patients/data/models/patient.dart';
import 'package:doctor_management_app/features/patients/data/providers/patient_providers.dart';
import 'package:doctor_management_app/features/radiology/imaging/rad_import.dart';
import 'package:doctor_management_app/features/radiology/presentation/rad_import_flow.dart';
import 'package:doctor_management_app/features/radiology/presentation/radiology_dialogs.dart';
import 'package:doctor_management_app/features/radiology/presentation/radiology_ui.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

bool _open = false;

/// The files waiting in the watched folders, to be put on a patient.
Future<void> showDeviceInboxDialog(BuildContext context, WidgetRef ref) async {
  final state = ref.read(deviceFoldersProvider);
  // The notice can be tapped again while the dialog is up, or after the
  // files are gone.
  if (_open || (state.ready && state.pending.isEmpty)) return;
  _open = true;
  try {
    await showDialog<void>(
      context: context,
      builder: (_) => const _InboxDialog(),
    );
  } finally {
    _open = false;
  }
}

const _rasterExt = {'.jpg', '.jpeg', '.png', '.tif', '.tiff', '.bmp'};
const _thumb = CruSpace.s32 + CruSpace.s16;

bool _isRaster(DeviceFile f) =>
    _rasterExt.contains(p.extension(f.path).toLowerCase());

/// What is ticked together: one file, or all the DICOM images in a folder (a
/// 3D X-ray is saved as hundreds of them).
List<List<DeviceFile>> deviceInboxRows(List<DeviceFile> pending) {
  final rows = <String, List<DeviceFile>>{};
  for (final f in pending) {
    final slice = f.kind == DeviceFileKind.xray && !_isRaster(f);
    (rows[slice ? p.dirname(f.path) : f.path] ??= []).add(f);
  }
  return rows.values.toList();
}

class _InboxDialog extends ConsumerStatefulWidget {
  const _InboxDialog();

  @override
  ConsumerState<_InboxDialog> createState() => _InboxDialogState();
}

class _InboxDialogState extends ConsumerState<_InboxDialog> {
  /// Null until the dentist ticks something. Files from several patients can
  /// be waiting together, so only a lone row starts ticked.
  Set<String>? _ticked;
  bool _busy = false;

  static String _id(DeviceFile f) => '${f.folderId}|${f.key}';

  List<DeviceFile> _picked(List<DeviceFile> pending) {
    final ticked = _ticked;
    if (ticked == null) {
      return deviceInboxRows(pending).length == 1 ? pending : const [];
    }
    return [
      for (final f in pending)
        if (ticked.contains(_id(f))) f,
    ];
  }

  void _toggle(List<DeviceFile> row, List<DeviceFile> pending) {
    final next = {for (final x in _picked(pending)) _id(x)};
    final ids = row.map(_id).toSet();
    next.containsAll(ids) ? next.removeAll(ids) : next.addAll(ids);
    setState(() => _ticked = next);
  }

  void _closeIfDone() {
    if (!mounted || _busy) return;
    // Not while a patient picker or an import form is on top.
    if (!(ModalRoute.of(context)?.isCurrent ?? false)) return;
    final state = ref.read(deviceFoldersProvider);
    if (state.ready && state.pending.isEmpty) Navigator.of(context).pop();
  }

  Future<void> _ignore(List<DeviceFile> picked) async {
    final notifier = ref.read(deviceFoldersProvider.notifier);
    final captures = picked.any((f) => f.folderId == kCapturesFolderId);
    final others = picked.any((f) => f.folderId != kCapturesFolderId);
    setState(() => _busy = true);
    try {
      final ok = await showCruConfirm(
        context,
        title: picked.length == 1
            ? 'Ignore this file?'
            : 'Ignore ${picked.length} files?',
        message: [
          if (captures)
            'The X-ray from your sensor will be deleted from this PC for good.',
          if (others) 'Files in your folders stay where they are.',
        ].join(' '),
        confirmLabel: 'Ignore',
        destructive: captures,
      );
      if (ok) await notifier.markDone(picked);
    } catch (e, st) {
      debugPrint('[DeviceInbox] ignore: $e\n$st');
      if (mounted) radToast(context, 'Couldn\'t ignore that. Try again.');
    } finally {
      if (mounted) {
        setState(() => _busy = false);
        _closeIfDone();
      }
    }
  }

  List<Patient> get _patients =>
      ref.read(patientsStreamProvider).value ?? const [];

  Future<void> _add(List<DeviceFile> picked) async {
    setState(() => _busy = true);
    var threeShape = 0;
    try {
      final there = [
        for (final f in picked)
          if (await File(f.path).exists()) f,
      ];
      final here = [
        for (final f in there)
          if (!await is3ShapeFile(f.path)) f,
      ];
      threeShape = there.length - here.length;
      if (!mounted) return;
      if (there.length < picked.length) {
        radToast(context, 'Some files are no longer there.');
        await ref.read(deviceFoldersProvider.notifier).lookNow();
      }
      // Without radiology there is no worklist to find an X-ray in, so it
      // goes to the patient's Files like a scan.
      final worklist = ref.read(hasDentalRadiologyProvider);
      bool isStudy(DeviceFile f) => worklist && f.kind == DeviceFileKind.xray;
      final files = [
        for (final f in here)
          if (!isStudy(f)) f,
      ];
      final xrays = [
        for (final f in here)
          if (isStudy(f)) f,
      ];
      if (files.isNotEmpty && !await _addToFiles(files)) return;
      if (xrays.isNotEmpty && mounted) await _addXrays(xrays);
    } catch (e, st) {
      debugPrint('[DeviceInbox] add: $e\n$st');
      if (mounted) {
        radToast(context, 'Couldn\'t add the files. They are still waiting.');
      }
    } finally {
      if (mounted) {
        // Said last, so a later message doesn't cover it.
        if (threeShape > 0) {
          radToast(
            context,
            'This is a 3Shape file. Export the scan as STL or PLY, then it '
            'will come in.',
          );
        }
        setState(() => _busy = false);
        _closeIfDone();
      }
    }
  }

  /// False when no patient was picked, which stops the whole run.
  Future<bool> _addToFiles(List<DeviceFile> files) async {
    final notifier = ref.read(deviceFoldersProvider.notifier);
    final patient = await pickRadPatient(
      context,
      title: files.length == 1
          ? 'Whose file is this?'
          : 'Whose files are these?',
      subtitle: 'Saved in the patient\'s Files',
      initialQuery:
          patientHint([
            for (final f in files) f.relative,
          ], _patients)?.fullName ??
          '',
    );
    if (patient == null) return false;
    final refused = <String>[];
    var saved = 0;
    // One at a time, so each file is known to have been taken.
    for (final f in files) {
      final source = await FileSource.fromPath(f.path);
      if (source == null) continue;
      final problem = source.problem;
      if (problem != null) {
        refused.add('${source.name}: $problem');
        continue;
      }
      final ids = await FilesRepository.instance.addFilesWithIds([
        source,
      ], patientId: patient.id);
      if (ids.isEmpty) continue;
      saved++;
      await notifier.markDone([f]);
    }
    if (!mounted) return false;
    if (refused.isNotEmpty) {
      radToast(context, refused.join('. '));
    } else if (saved > 0) {
      radToast(context, 'Saved in ${patient.fullName}\'s files');
    }
    return true;
  }

  Future<void> _addXrays(List<DeviceFile> xrays) async {
    final notifier = ref.read(deviceFoldersProvider.notifier);
    // Pictures go in together as one study. DICOM goes in one study at a
    // time, so what was saved is known when one of them is cancelled.
    final pictures = xrays.where(_isRaster).toList();
    final dicom = <String, List<DeviceFile>>{};
    for (final f in xrays.where((f) => !_isRaster(f))) {
      (dicom[p.dirname(f.path)] ??= []).add(f);
    }
    final temp = await getTemporaryDirectory();
    final work = Directory(
      p.join(
        temp.path,
        'crudoc_devices_${DateTime.now().microsecondsSinceEpoch}',
      ),
    );
    var unread = 0;
    try {
      for (final files in [
        if (pictures.isNotEmpty) pictures,
        ...dicom.values,
      ]) {
        final byPath = {for (final f in files) f.path: f};
        final scan = await scanForImport(
          byPath.keys.toList(),
          tempDir: work.path,
        );
        unread += scan.skipped;
        for (final group in scan.groups) {
          if (!mounted) return;
          final paths = [for (final f in group.files) f.sourcePath];
          final hint = patientHint([
            for (final x in paths) ?byPath[x]?.relative,
            group.patientName,
          ], _patients);
          final added = await runRadImport(
            context,
            ref,
            paths: paths,
            suggestedName: hint?.fullName,
          );
          if (added > 0) {
            await notifier.markDone([for (final x in paths) ?byPath[x]]);
          }
        }
      }
    } finally {
      try {
        await work.delete(recursive: true);
      } on FileSystemException {
        // Never made.
      }
    }
    if (unread > 0 && mounted) {
      radToast(
        context,
        unread == 1
            ? 'CruDoc can\'t read 1 of these files. It is still waiting.'
            : 'CruDoc can\'t read $unread of these files. They are still waiting.',
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(deviceFoldersProvider, (_, _) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _closeIfDone());
    });
    final pending = ref.watch(deviceFoldersProvider).pending;
    final picked = _picked(pending);
    final ids = {for (final f in picked) _id(f)};

    return DentalPanelDialog(
      title: 'New from your devices',
      leading: const CruIconTile(icon: RadIcons.import),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final row in deviceInboxRows(pending))
            _FileRow(
              files: row,
              ticked: row.every((f) => ids.contains(_id(f))),
              onTap: _busy ? null : () => _toggle(row, pending),
            ),
        ],
      ),
      footer: Row(
        mainAxisAlignment: MainAxisAlignment.end,
        children: [
          CruButton(
            label: 'Ignore',
            kind: CruButtonKind.secondary,
            onPressed: _busy || picked.isEmpty ? null : () => _ignore(picked),
          ),
          const SizedBox(width: CruSpace.s8),
          CruButton(
            label: 'Add to a patient',
            onPressed: _busy || picked.isEmpty ? null : () => _add(picked),
          ),
        ],
      ),
    );
  }
}

class _FileRow extends StatelessWidget {
  const _FileRow({
    required this.files,
    required this.ticked,
    required this.onTap,
  });

  final List<DeviceFile> files;
  final bool ticked;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    final file = files.first;
    final many = files.length > 1;
    final folder = p.dirname(file.relative);
    final title = !many
        ? file.relative
        : folder == '.'
        ? file.folderName
        : folder;
    final size = files.fold<int>(0, (n, f) => n + f.size);
    final icon = CruIconTile(
      icon: switch (file.kind) {
        DeviceFileKind.scan3d => RadIcons.cube,
        DeviceFileKind.xray => RadIcons.xray,
        DeviceFileKind.report => RadIcons.report,
      },
    );
    return DentalListRow(
      semanticLabel: title,
      onTap: onTap,
      minHeight: 64,
      child: Row(
        children: [
          Checkbox(
            value: ticked,
            onChanged: onTap == null ? null : (_) => onTap!(),
            activeColor: c.accent,
            checkColor: c.onAccent,
            side: BorderSide(color: c.separator, width: 1.5),
          ),
          const SizedBox(width: CruSpace.s8),
          SizedBox(
            width: _thumb,
            height: _thumb,
            child: _isRaster(file)
                ? ClipRRect(
                    borderRadius: BorderRadius.circular(CruRadius.control),
                    child: Image.file(
                      File(file.path),
                      fit: BoxFit.cover,
                      cacheWidth: _thumb.toInt() * 2,
                      errorBuilder: (_, _, _) => Center(child: icon),
                    ),
                  )
                : Center(child: icon),
          ),
          const SizedBox(width: CruSpace.s12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: CruType.callout.tint(c.label),
                ),
                Text(
                  [
                    file.folderName,
                    if (many) RadFormat.images(files.length),
                    RadFormat.dateTime(file.modified),
                    PatientFileTypes.sizeLabel(size),
                  ].join(' · '),
                  style: CruType.caption.tabular.tint(c.label2),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
