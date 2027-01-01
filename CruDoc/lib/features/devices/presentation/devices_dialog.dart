import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart' hide Dialog, showDialog;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'package:doctor_management_app/core/providers/specialty_provider.dart';
import 'package:doctor_management_app/core/ui/adaptive_alerts.dart';
import 'package:doctor_management_app/core/ui/pop_from_below.dart';
import 'package:doctor_management_app/features/dental/presentation/desktop/dental_ui.dart';
import 'package:doctor_management_app/features/devices/device_folders.dart';
import 'package:doctor_management_app/features/devices/folder_finder.dart';
import 'package:doctor_management_app/features/devices/twain_helper.dart';
import 'package:doctor_management_app/features/radiology/presentation/pacs_dialogs.dart';
import 'package:doctor_management_app/features/radiology/presentation/radiology_ui.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

/// Where X-ray sensors and scanners are set up on this computer.
Future<void> showDevicesDialog(BuildContext context) =>
    showDialog<void>(context: context, builder: (_) => const _DevicesDialog());

/// For the settings row that opens the dialog.
String devicesDetail(int folders) => switch (folders) {
  0 => 'None added',
  1 => '1 folder',
  _ => '$folders folders',
};

class _DevicesDialog extends ConsumerStatefulWidget {
  const _DevicesDialog();

  @override
  ConsumerState<_DevicesDialog> createState() => _DevicesDialogState();
}

class _DevicesDialogState extends ConsumerState<_DevicesDialog> {
  /// Null while the drivers are being asked.
  List<TwainSource>? _sensors;
  bool _adding = false;

  static const _inboxName = 'CruDoc Inbox';

  /// Where the CruDoc folder is, or would be made.
  String? _inbox;

  /// Set while looking for folders.
  FolderSearch? _search;
  bool _finding = false;

  /// Null until the first look is over.
  List<FoundFolder>? _found;

  @override
  void initState() {
    super.initState();
    if (Platform.isWindows) _look();
    _locateInbox();
  }

  @override
  void dispose() {
    _search?.cancel();
    super.dispose();
  }

  Future<void> _locateInbox() async {
    try {
      final documents = await getApplicationDocumentsDirectory();
      if (mounted) {
        setState(() => _inbox = p.join(documents.path, _inboxName));
      }
    } catch (e) {
      debugPrint('[Devices] no Documents folder: $e');
    }
  }

  Future<void> _makeInbox() async {
    final path = _inbox!;
    final notifier = ref.read(deviceFoldersProvider.notifier);
    setState(() => _adding = true);
    try {
      await Directory(path).create(recursive: true);
      final refused = await notifier.add(path);
      if (refused != null && mounted) radToast(context, refused);
    } on FileSystemException catch (e) {
      debugPrint('[Devices] making the CruDoc folder: $e');
      if (mounted) radToast(context, 'Couldn\'t make that folder.');
    } finally {
      if (mounted) setState(() => _adding = false);
    }
  }

  Future<void> _find() async {
    setState(() => _finding = true);
    try {
      final env = Platform.environment;
      final home = env['USERPROFILE'] ?? env['HOME'];
      final mine = <String>[];
      // Each may be missing; the search works without it.
      for (final dir in [
        getApplicationSupportDirectory,
        getTemporaryDirectory,
      ]) {
        try {
          mine.add((await dir()).path);
        } catch (_) {}
      }
      String? downloads;
      try {
        downloads = (await getDownloadsDirectory())?.path;
      } catch (_) {}
      final drives = await localDrives();
      if (!mounted) return;
      final search = _search = FolderSearch(
        roots: drives,
        skip: [...mine, p.dirname(Platform.resolvedExecutable)],
        added: [
          for (final f in ref.read(deviceFoldersProvider).folders) f.path,
        ],
        never: [
          ?env['ProgramData'],
          ?downloads,
          if (_inbox != null) p.dirname(_inbox!),
          if (home != null) ...[
            home,
            p.dirname(home),
            for (final base in [home, p.join(home, 'OneDrive')]) ...[
              base,
              p.join(base, 'Desktop'),
              p.join(base, 'Documents'),
              p.join(base, 'Downloads'),
            ],
          ],
        ],
      );
      final found = await search.result;
      if (mounted) setState(() => _found = found);
    } finally {
      if (mounted) setState(() => _finding = false);
    }
  }

  Future<void> _addFound(FoundFolder f) async {
    final notifier = ref.read(deviceFoldersProvider.notifier);
    setState(() => _adding = true);
    try {
      final refused = await notifier.add(f.path);
      if (!mounted) return;
      if (refused != null) {
        radToast(context, refused);
      } else {
        setState(() => _found = [...?_found]..remove(f));
      }
    } finally {
      if (mounted) setState(() => _adding = false);
    }
  }

  Future<void> _look() async {
    setState(() => _sensors = null);
    final found = await TwainHelper.instance.list();
    if (mounted) setState(() => _sensors = found);
  }

  Future<void> _add() async {
    setState(() => _adding = true);
    try {
      final dir = await FilePicker.getDirectoryPath(
        dialogTitle: 'Pick the folder your scanner or X-ray program saves to',
      );
      if (dir == null || !mounted) return;
      final refused = await ref.read(deviceFoldersProvider.notifier).add(dir);
      if (refused != null && mounted) radToast(context, refused);
    } finally {
      if (mounted) setState(() => _adding = false);
    }
  }

  Future<void> _remove(DeviceFolder f) async {
    final notifier = ref.read(deviceFoldersProvider.notifier);
    final ok = await showCruConfirm(
      context,
      title: 'Remove ${f.name}?',
      message: 'CruDoc stops watching it. No files are deleted.',
      confirmLabel: 'Remove',
    );
    if (ok) await notifier.remove(f.id);
  }

  Future<void> _rename(DeviceFolder f) async {
    final notifier = ref.read(deviceFoldersProvider.notifier);
    final name = await showDialog<String>(
      context: context,
      builder: (_) => _RenameDialog(name: f.name),
    );
    if (name != null) await notifier.rename(f.id, name);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    final state = ref.watch(deviceFoldersProvider);
    final network = ref.watch(hasDentalRadiologyProvider);
    final sensors = _sensors;

    final inbox = _inbox;
    bool isInbox(DeviceFolder f) => inbox != null && p.equals(f.path, inbox);

    Widget busy(String text) => Row(
      children: [
        SizedBox(
          width: CruSpace.s16,
          height: CruSpace.s16,
          child: CircularProgressIndicator(strokeWidth: 2, color: c.accent),
        ),
        const SizedBox(width: CruSpace.s8),
        Text(text, style: CruType.subhead.tint(c.label2)),
      ],
    );

    Widget heading(String text) => Padding(
      padding: const EdgeInsets.only(top: CruSpace.s8, bottom: CruSpace.s8),
      child: Semantics(
        header: true,
        child: Text(text, style: CruType.subhead.w600.tint(c.label)),
      ),
    );

    return DentalPanelDialog(
      title: 'Scanners and sensors',
      leading: const CruIconTile(
        icon: CruIconData.glyph(PhosphorIconsRegular.plugs),
      ),
      body: Padding(
        padding: const EdgeInsets.all(CruSpace.s8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (Platform.isWindows) ...[
              heading('X-ray sensors'),
              if (sensors == null)
                busy('Looking for sensors…')
              else if (sensors.isEmpty)
                const RadNotConnected(
                  title: 'No sensor driver found on this PC',
                  body:
                      'Install the program that came with your sensor, then look again.',
                )
              else
                for (final s in sensors)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: CruSpace.s4),
                    child: Row(
                      children: [
                        const CruIconTile(icon: RadIcons.xray),
                        const SizedBox(width: CruSpace.s12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                s.name,
                                style: CruType.callout.tint(c.label),
                              ),
                              if (s.maker.isNotEmpty)
                                Text(
                                  s.maker,
                                  style: CruType.caption.tint(c.label2),
                                ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
              const SizedBox(height: CruSpace.s8),
              Align(
                alignment: Alignment.centerLeft,
                child: CruButton(
                  label: 'Look again',
                  kind: CruButtonKind.inset,
                  onPressed: sensors == null ? null : _look,
                ),
              ),
              const SizedBox(height: CruSpace.s12),
            ],
            heading('Folders'),
            Text(
              'Pick the folder your mouth scanner or X-ray program saves or exports to.',
              style: CruType.subhead.tint(c.label2),
            ),
            const SizedBox(height: CruSpace.s8),
            for (final f in state.folders)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: CruSpace.s4),
                child: Row(
                  children: [
                    const CruIconTile(icon: RadIcons.folder),
                    const SizedBox(width: CruSpace.s12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(f.name, style: CruType.callout.tint(c.label)),
                          Text(
                            f.path,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: CruType.caption.tint(c.label2),
                          ),
                          if (isInbox(f))
                            Text(
                              'Save, export or print to PDF into this folder '
                              'from any program.',
                              style: CruType.caption.tint(c.label2),
                            ),
                          if (state.errors[f.id] case final error?)
                            Text(
                              error,
                              style: CruType.caption.tint(c.amberText),
                            ),
                        ],
                      ),
                    ),
                    CruIconButton(
                      icon: CruIcons.pen,
                      semanticLabel: 'Rename ${f.name}',
                      tooltip: 'Rename',
                      onPressed: () => _rename(f),
                    ),
                    CruIconButton(
                      icon: const CruIconData.glyph(PhosphorIconsRegular.trash),
                      semanticLabel: 'Remove ${f.name}',
                      tooltip: 'Remove',
                      onPressed: () => _remove(f),
                    ),
                  ],
                ),
              ),
            const SizedBox(height: CruSpace.s8),
            Wrap(
              spacing: CruSpace.s8,
              runSpacing: CruSpace.s8,
              children: [
                CruButton(
                  label: 'Find them for me',
                  kind: CruButtonKind.inset,
                  onPressed: _finding ? null : _find,
                ),
                if (inbox != null && !state.folders.any(isInbox))
                  CruButton(
                    label: 'Make a CruDoc folder',
                    kind: CruButtonKind.inset,
                    onPressed: _adding ? null : _makeInbox,
                  ),
              ],
            ),
            if (_finding) ...[
              const SizedBox(height: CruSpace.s12),
              busy('Looking on this computer… up to a minute'),
            ] else if (_found case final found?) ...[
              const SizedBox(height: CruSpace.s12),
              if (found.isEmpty)
                Text(
                  'No scan folders found. Pick one with Add a folder.',
                  style: CruType.subhead.tint(c.label2),
                ),
              for (final f in found)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: CruSpace.s4),
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              p.basename(f.path),
                              style: CruType.callout.tint(c.label),
                            ),
                            Text(
                              f.path,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: CruType.caption.tint(c.label2),
                            ),
                            Text(
                              '${f.count == 1 ? '1 file' : '${f.count} files'}'
                              ', newest ${RadFormat.date(f.newest)}',
                              style: CruType.caption.tabular.tint(c.label2),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: CruSpace.s12),
                      CruButton(
                        label: 'Add',
                        semanticLabel: 'Add ${f.path}',
                        kind: CruButtonKind.inset,
                        onPressed: _adding ? null : () => _addFound(f),
                      ),
                    ],
                  ),
                ),
            ],
            if (network) ...[
              const SizedBox(height: CruSpace.s12),
              heading('Over the network'),
              DentalListRow(
                semanticLabel: 'OPG and CBCT machines',
                onTap: () => showRadDicomReceiverDialog(context),
                child: Row(
                  children: [
                    const CruIconTile(icon: RadIcons.cube),
                    const SizedBox(width: CruSpace.s12),
                    Expanded(
                      child: Text(
                        'OPG and CBCT machines',
                        style: CruType.callout.tint(c.label),
                      ),
                    ),
                    CruIcon(CruIcons.chevronRight, size: 16, color: c.label3),
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
      footer: Row(
        mainAxisAlignment: MainAxisAlignment.end,
        children: [
          CruButton(label: 'Add a folder', onPressed: _adding ? null : _add),
        ],
      ),
    );
  }
}

class _RenameDialog extends StatefulWidget {
  const _RenameDialog({required this.name});

  final String name;

  @override
  State<_RenameDialog> createState() => _RenameDialogState();
}

class _RenameDialogState extends State<_RenameDialog> {
  late final _name = TextEditingController(text: widget.name);

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  void _save() {
    final name = _name.text.trim();
    if (name.isNotEmpty) Navigator.of(context).pop(name);
  }

  @override
  Widget build(BuildContext context) => DentalPanelDialog(
    title: 'Rename folder',
    width: CruSize.dialog,
    body: Padding(
      padding: const EdgeInsets.all(CruSpace.s8),
      child: CruTextField(
        label: 'Name',
        controller: _name,
        autofocus: true,
        onSubmitted: (_) => _save(),
      ),
    ),
    footer: Row(
      mainAxisAlignment: MainAxisAlignment.end,
      children: [
        CruButton(
          label: 'Cancel',
          kind: CruButtonKind.secondary,
          onPressed: () => Navigator.of(context).pop(),
        ),
        const SizedBox(width: CruSpace.s8),
        CruButton(label: 'Save', onPressed: _save),
      ],
    ),
  );
}
