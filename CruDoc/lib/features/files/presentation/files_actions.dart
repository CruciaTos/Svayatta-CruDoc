import 'package:doctor_management_app/core/ui/cru_route.dart';
import 'package:doctor_management_app/core/utils/app_notice.dart';
import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart' hide Dialog, showDialog;
import 'package:doctor_management_app/core/ui/adaptive_alerts.dart';
import 'package:doctor_management_app/core/ui/pop_from_below.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import 'package:doctor_management_app/core/providers/specialty_provider.dart';
import 'package:doctor_management_app/features/dashboard/presentation/dashboard_actions.dart';
import 'package:doctor_management_app/features/devices/device_folders.dart';
import 'package:doctor_management_app/features/devices/presentation/scan_to_files_dialog.dart';
import 'package:doctor_management_app/features/files/data/file_models.dart';
import 'package:doctor_management_app/features/files/data/file_types.dart';
import 'package:doctor_management_app/features/files/data/files_providers.dart';
import 'package:doctor_management_app/features/files/data/files_repository.dart';
import 'package:doctor_management_app/features/files/domain/files_models.dart';
import 'package:doctor_management_app/features/files/presentation/add_files_dialog.dart';
import 'package:doctor_management_app/features/files/presentation/file_viewer.dart';
import 'package:doctor_management_app/features/files/presentation/files_dialogs.dart';
import 'package:doctor_management_app/features/appointments/presentation/patient_picker_dialog.dart';
import 'package:doctor_management_app/features/patients/presentation/widgets/patient_dialogs.dart';
import 'package:doctor_management_app/features/mobile/mobile_more.dart';
import 'package:doctor_management_app/features/patients/data/providers/patient_providers.dart';
import 'package:doctor_management_app/features/radiology/open_dicom_file.dart';
import 'package:doctor_management_app/features/radiology/cbct/scan_viewer_screen.dart';
import 'package:doctor_management_app/features/scan/data/scan_capture.dart';
import 'package:doctor_management_app/features/scan/presentation/scan_flow.dart';
import 'package:doctor_management_app/features/files/presentation/send_sheet.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';
import 'package:doctor_management_app/shared/widgets/stage_page.dart';

/// What the Files screen and the patient's Files card can do. Dialogs open
/// from the root navigator, like the other screens' actions.
abstract final class FilesActions {
  static BuildContext _root(BuildContext context) =>
      Navigator.of(context, rootNavigator: true).context;

  static void say(BuildContext context, String text) =>
      ScaffoldMessenger.maybeOf(context)?.showIsland(
        SnackBar(content: Text(text), behavior: SnackBarBehavior.floating),
      );

  static Future<void> _guard(
    BuildContext context,
    Future<void> Function() action,
  ) async {
    try {
      await action();
    } on FilesException catch (e) {
      if (context.mounted) say(context, e.message);
    } catch (e) {
      debugPrint('[Files] $e');
      if (context.mounted) say(context, 'That didn’t work. Try again.');
    }
  }

  // ───────────────────────────── Opening ─────────────────────────────

  /// Opens a file straight away: pictures and PDFs inside CruDoc, DICOM in
  /// CruDoc's X-ray viewer, anything else in the computer's own app. Downloads it first when this device
  /// doesn't have it yet.
  static Future<void> open(
    BuildContext context,
    PatientFile file, {
    required String patientName,
  }) async {
    // A double tap reaches here twice; the second must not open it again.
    if (_opening) return;
    _opening = true;
    try {
      await _open(context, file, patientName: patientName);
    } finally {
      _opening = false;
    }
  }

  static bool _opening = false;

  static Future<void> _open(
    BuildContext context,
    PatientFile file, {
    required String patientName,
  }) async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    final navigator = Navigator.of(context, rootNavigator: true);
    // Pictures and PDFs open at once on their thumbnail and load inside.
    if (PatientFileTypes.isViewableImage(file.contentType) ||
        file.contentType == 'application/pdf') {
      await navigator.push(
        CruPageRoute<void>(
          builder: (_) => FileViewerPage(file: file, patientName: patientName),
        ),
      );
      return;
    }
    if (file.localPath.isEmpty && file.storagePath.isNotEmpty) {
      messenger?.showIsland(
        SnackBar(
          content: Text('Downloading ${file.name}…'),
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
    try {
      final local = await FilesRepository.instance.localCopy(file);
      messenger?.hideCurrentSnackBar();
      // DICOM opens in CruDoc's own X-ray viewer, not another app.
      if (file.contentType == PatientFileTypes.dicom &&
          !kIsWeb &&
          context.mounted) {
        final shown = await openDicomFileInViewer(
          context,
          file: file,
          local: local,
          patientName: patientName,
        );
        if (shown) return;
      }
      if (const [
            '.stl',
            '.ply',
            '.obj',
          ].contains(p.extension(file.name).toLowerCase()) &&
          !kIsWeb &&
          context.mounted) {
        await Navigator.of(context).push(
          StageRoute<void>(
            builder: (_) => ScanViewerScreen(
              filePath: local.path,
              fileName: file.name,
              title: patientName,
            ),
          ),
        );
        return;
      }
      final opened = await launchUrl(Uri.file(local.path));
      if (!opened) {
        messenger?.showIsland(
          SnackBar(
            content: Text(
              filesOnDesktop
                  ? 'No app on this computer opens ${file.name}.'
                  : 'Open ${file.name} on the clinic computer.',
            ),
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    } on FilesException catch (e) {
      messenger?.hideCurrentSnackBar();
      messenger?.showIsland(
        SnackBar(content: Text(e.message), behavior: SnackBarBehavior.floating),
      );
    } catch (e) {
      debugPrint('[Files] opening ${file.id}: $e');
      messenger?.hideCurrentSnackBar();
      messenger?.showIsland(
        SnackBar(
          content: Text("Couldn't open ${file.name}."),
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }

  /// Opens the file's patient.
  static void openPatient(BuildContext context, WidgetRef ref, String id) {
    final patients = ref.read(patientsStreamProvider).value ?? const [];
    for (final p in patients) {
      if (p.id == id) {
        DashboardActions.openPatient(context, p);
        return;
      }
    }
    say(context, "This patient isn't in your patient list.");
  }

  /// The Files screen limited to one patient ("See all").
  static void showForPatient(
    BuildContext context,
    WidgetRef ref,
    String patientId,
  ) {
    ref.read(filesControllerProvider.notifier).showPatient(patientId);
    final navigate = ref.read(shellNavigatorProvider);
    if (navigate != null && navigate(DesktopTab.files)) return;
    openMobileDestination(context, DesktopTab.files);
  }

  // ───────────────────────────── Adding ─────────────────────────────

  /// Chooses files from the computer or phone, then asks who they're for.
  static Future<void> pickAndAdd(
    BuildContext context, {
    String? patientId,
    String folderId = '',
  }) async {
    // On a phone the doctor often photographs a paper report there and then.
    if (_onPhone) {
      final source = await _askSource(context);
      if (source == null || !context.mounted) return;
      switch (source) {
        case _AddSource.scan:
          await _scanAndAdd(context, patientId: patientId, folderId: folderId);
          return;
        case _AddSource.photo:
          await _takePhotoAndAdd(
            context,
            patientId: patientId,
            folderId: folderId,
          );
          return;
        case _AddSource.files:
          break;
      }
    }
    final result = await FilePicker.pickFiles(
      allowMultiple: true,
      withData: kIsWeb,
    );
    if (result == null || result.files.isEmpty || !context.mounted) return;
    final sources = [
      for (final f in result.files)
        FileSource(
          name: f.name,
          sizeBytes: f.size,
          path: kIsWeb ? null : f.path,
          bytes: f.bytes,
        ),
    ];
    await addSources(
      context,
      sources,
      patientId: patientId,
      folderId: folderId,
    );
  }

  static bool get _onPhone => !kIsWeb && (Platform.isAndroid || Platform.isIOS);

  /// Scan, photo or files; null when dismissed.
  static Future<_AddSource?> _askSource(BuildContext context) async {
    _AddSource? picked;
    await showCruActions(
      context,
      actions: [
        CruAction(
          label: 'Scan a document',
          icon: PhosphorIconsRegular.scan,
          onTap: () => picked = _AddSource.scan,
        ),
        CruAction(
          label: 'Take a photo',
          icon: PhosphorIconsRegular.camera,
          onTap: () => picked = _AddSource.photo,
        ),
        CruAction(
          label: 'Choose files',
          icon: PhosphorIconsRegular.folderOpen,
          onTap: () => picked = _AddSource.files,
        ),
      ],
    );
    return picked;
  }

  /// Pages from the document camera, filed as "Scan 30 Oct 2026 19.30.jpg"
  /// (or "(1 of 3)" for several pages).
  static Future<void> _scanAndAdd(
    BuildContext context, {
    String? patientId,
    String folderId = '',
  }) async {
    final List<ScannedPage> pages;
    try {
      pages = await ScanCapture.capture(context);
    } on ScanCaptureException catch (e) {
      if (context.mounted) say(context, e.message);
      return;
    }
    if (pages.isEmpty || !context.mounted) return;
    final now = DateTime.now();
    String two(int n) => n.toString().padLeft(2, '0');
    final base =
        'Scan ${now.year}-${two(now.month)}-${two(now.day)} '
        '${two(now.hour)}.${two(now.minute)}.${two(now.second)}';
    await addSources(
      context,
      scanFileSources(pages, base),
      patientId: patientId,
      folderId: folderId,
    );
  }

  /// Pictures from a TWAIN scanner or sensor on this PC, named like
  /// [_scanAndAdd]'s pages.
  static Future<void> scanFromDevice(
    BuildContext context, {
    String? patientId,
    String folderId = '',
  }) async {
    final providers = ProviderScope.containerOf(context, listen: false);
    // Outlives the card or screen the button was on.
    final root = _root(context);
    // A dentist's pictures wait with the other new device files until they
    // are added, so an X-ray is never lost. Held back while this is open.
    final inbox = providers.read(isDentalProvider)
        ? providers.read(deviceFoldersProvider.notifier)
        : null;
    inbox?.holdCaptures(true);
    try {
      final files = await showTwainScanDialog(root);
      if (files == null) return;
      try {
        final now = DateTime.now();
        String two(int n) => n.toString().padLeft(2, '0');
        final base =
            'Scan ${now.year}-${two(now.month)}-${two(now.day)} '
            '${two(now.hour)}.${two(now.minute)}.${two(now.second)}';
        final sources = [
          for (var i = 0; i < files.length; i++)
            FileSource(
              name: files.length == 1
                  ? '$base.png'
                  : '$base (${i + 1} of ${files.length}).png',
              sizeBytes: await files[i].length(),
              path: files[i].path,
            ),
        ];
        if (!root.mounted) return;
        await addSources(
          root,
          sources,
          patientId: patientId,
          folderId: folderId,
          onAdded: inbox == null ? null : _deleteAdded,
        );
      } finally {
        // No inbox: the whole temporary folder goes, added or not.
        if (inbox == null) await _delete(files.first.parent);
      }
    } finally {
      inbox?.holdCaptures(false);
    }
  }

  static void _deleteAdded(List<FileSource> added) {
    for (final s in added) {
      unawaited(_delete(File(s.path!)));
    }
  }

  static Future<void> _delete(FileSystemEntity entity) async {
    try {
      await entity.delete(recursive: true);
    } on FileSystemException catch (e) {
      debugPrint('[Files] removing a scan: $e');
    }
  }

  static Future<void> _takePhotoAndAdd(
    BuildContext context, {
    String? patientId,
    String folderId = '',
  }) async {
    final XFile? photo;
    try {
      photo = await ImagePicker().pickImage(
        source: ImageSource.camera,
        imageQuality: 85,
      );
    } catch (e) {
      debugPrint('[Files] camera: $e');
      if (context.mounted) say(context, 'The camera couldn’t be opened.');
      return;
    }
    if (photo == null) return;
    final size = await File(photo.path).length();
    if (!context.mounted) return;
    final now = DateTime.now();
    String two(int n) => n.toString().padLeft(2, '0');
    final dot = photo.path.lastIndexOf('.');
    final ext = dot >= 0 ? photo.path.substring(dot) : '.jpg';
    final name =
        'Photo ${now.year}-${two(now.month)}-${two(now.day)} '
        '${two(now.hour)}.${two(now.minute)}.${two(now.second)}$ext';
    await addSources(
      context,
      [FileSource(name: name, sizeBytes: size, path: photo.path)],
      patientId: patientId,
      folderId: folderId,
    );
  }

  /// Files dropped on the screen.
  static Future<void> addPaths(
    BuildContext context,
    List<String> paths, {
    String? patientId,
    String folderId = '',
  }) async {
    final sources = [
      for (final path in paths) ?await FileSource.fromPath(path),
    ];
    if (sources.isEmpty) {
      if (context.mounted) {
        say(context, 'Folders can’t be dropped. Drop the files inside them.');
      }
      return;
    }
    if (!context.mounted) return;
    await addSources(
      context,
      sources,
      patientId: patientId,
      folderId: folderId,
    );
  }

  static Future<void> addSources(
    BuildContext context,
    List<FileSource> sources, {
    String? patientId,
    String folderId = '',
    void Function(List<FileSource> added)? onAdded,
  }) async {
    final added = await showAddFilesDialog(
      _root(context),
      sources: sources,
      patientId: patientId,
      folderId: folderId,
      onAdded: onAdded,
    );
    if (added != null && added > 0 && context.mounted) {
      say(context, added == 1 ? 'File added.' : '$added files added.');
    }
  }

  // ───────────────────────────── Folders ─────────────────────────────

  static Future<void> newFolder(
    BuildContext context, {
    String parentId = '',
  }) async {
    final name = await showFilesNameDialog(
      _root(context),
      title: 'New folder',
      submitLabel: 'Create folder',
    );
    if (name == null || !context.mounted) return;
    await _guard(
      context,
      () => FilesRepository.instance.createFolder(name, parentId: parentId),
    );
  }

  static Future<void> renameFolder(
    BuildContext context,
    FolderEntry entry,
  ) async {
    final name = await showFilesNameDialog(
      _root(context),
      title: 'Rename folder',
      submitLabel: 'Rename',
      initial: entry.folder.name,
    );
    if (name == null || !context.mounted) return;
    await _guard(
      context,
      () => FilesRepository.instance.renameFolder(entry.id, name),
    );
  }

  static Future<void> moveFolder(
    BuildContext context,
    WidgetRef ref,
    FolderEntry entry,
  ) async {
    final folders = ref.read(filesViewProvider).value?.allFolders ?? const [];
    final target = await showMoveToFolderDialog(
      _root(context),
      folders: folders,
      currentFolderId: entry.folder.parentId,
      title: 'Move “${entry.folder.name}”',
      exclude: entry.id,
    );
    if (target == null || !context.mounted) return;
    await _guard(
      context,
      () => FilesRepository.instance.moveFolder(entry.id, target),
    );
  }

  static Future<void> shareFolder(BuildContext context, FolderEntry entry) =>
      showShareFolderDialog(_root(context), folder: entry.folder);

  static Future<void> deleteFolder(
    BuildContext context,
    WidgetRef ref,
    FolderEntry entry,
  ) async {
    final contents = await FilesRepository.instance.folderContents(entry.id);
    if (!context.mounted) return;
    final parts = [
      if (contents.folders > 0)
        contents.folders == 1 ? '1 folder' : '${contents.folders} folders',
      if (contents.files > 0)
        contents.files == 1 ? '1 file' : '${contents.files} files',
    ];
    final ok = await confirmFilesDelete(
      _root(context),
      title: 'Delete “${entry.folder.name}”?',
      body: parts.isEmpty
          ? 'The folder is empty.'
          : 'The ${parts.join(' and ')} inside it will be deleted too, for '
                'everyone it is shared with.',
    );
    if (!ok || !context.mounted) return;
    final controller = ref.read(filesControllerProvider.notifier);
    final open = ref.read(filesControllerProvider).folderId;
    await _guard(context, () async {
      await FilesRepository.instance.deleteFolder(entry.id);
      if (open == entry.id) controller.openFolder(entry.folder.parentId);
    });
  }

  // ───────────────────────────── Files ─────────────────────────────

  static Future<void> renameFile(BuildContext context, FileEntry entry) async {
    final name = await showFilesNameDialog(
      _root(context),
      title: 'Rename file',
      submitLabel: 'Rename',
      initial: entry.file.name,
      icon: CruIcons.fileText,
    );
    if (name == null || !context.mounted) return;
    await _guard(
      context,
      () => FilesRepository.instance.renameFile(entry.id, name),
    );
  }

  static Future<void> moveFile(
    BuildContext context,
    WidgetRef ref,
    FileEntry entry,
  ) async {
    final folders = ref.read(filesViewProvider).value?.allFolders ?? const [];
    final target = await showMoveToFolderDialog(
      _root(context),
      folders: folders,
      currentFolderId: entry.file.folderId,
      title: 'Move “${entry.file.name}”',
    );
    if (target == null || !context.mounted) return;
    await _guard(
      context,
      () => FilesRepository.instance.moveFiles([entry.id], target),
    );
  }

  /// Drag and drop onto a folder.
  static Future<void> dropOnFolder(
    BuildContext context,
    FileEntry entry,
    String folderId,
  ) async {
    if (!entry.canManage) {
      say(context, 'Only the person who added this file can move it.');
      return;
    }
    await _guard(
      context,
      () => FilesRepository.instance.moveFiles([entry.id], folderId),
    );
  }

  static Future<void> changePatient(
    BuildContext context,
    FileEntry entry,
  ) async {
    final p = await showPatientPickerDialog(
      _root(context),
      title: 'Who is “${entry.file.name}” for?',
    );
    if (p == null || !context.mounted) return;
    await _guard(
      context,
      () => FilesRepository.instance.changePatient(entry.id, p.id),
    );
  }

  static Future<void> deleteFile(BuildContext context, FileEntry entry) async {
    final ok = await confirmFilesDelete(
      _root(context),
      title: 'Delete “${entry.file.name}”?',
      body: entry.file.visibleTo.length > 1
          ? 'It will be gone for everyone it is shared with.'
          : 'It will be gone from every device.',
    );
    if (!ok || !context.mounted) return;
    await _guard(context, () => FilesRepository.instance.deleteFile(entry.id));
  }

  static Future<void> sendToColleague(
    BuildContext context,
    WidgetRef ref,
    List<PatientFile> files,
  ) async {
    if (files.isEmpty) return;
    await showSendToColleagueSheet(context, ref, files);
  }

  /// Opens the system share sheet (AirDrop, Messages, Mail…) for [file].
  static Future<void> shareOutside(
    BuildContext context,
    PatientFile file,
  ) async {
    final box = context.findRenderObject() as RenderBox?;
    final origin = box == null
        ? null
        : box.localToGlobal(Offset.zero) & box.size; // iPad needs this
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => PatientDialog(
        title: 'Share outside CruDoc?',
        cancelLabel: 'Cancel',
        confirmLabel: 'Share',
        onConfirm: () => Navigator.of(ctx).pop(true),
        body: Text(
          'A shared copy leaves CruDoc\'s protection. Share it only with '
          'someone who is allowed to see this patient\'s record.',
          style: CruType.text.tint(ctx.cru.label2),
        ),
      ),
    );
    if (ok != true || !context.mounted) return;
    final messenger = ScaffoldMessenger.maybeOf(context);
    File? temp;
    try {
      final local = await FilesRepository.instance.localCopy(file);
      final dir = await getTemporaryDirectory();
      temp = await File(
        '${dir.path}/${file.name}',
      ).writeAsBytes(await local.readAsBytes(), flush: true);
      await SharePlus.instance.share(
        ShareParams(
          files: [XFile(temp.path, mimeType: file.contentType)],
          sharePositionOrigin: origin,
        ),
      );
    } catch (_) {
      messenger?.showIsland(
        const SnackBar(
          content: Text("Couldn't share this file. Try again."),
          behavior: SnackBarBehavior.floating,
        ),
      );
    } finally {
      try {
        await temp?.delete();
      } catch (_) {}
    }
  }
}

enum _AddSource { scan, photo, files }
