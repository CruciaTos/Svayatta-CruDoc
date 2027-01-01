import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:doctor_management_app/core/providers/specialty_provider.dart';
import 'package:doctor_management_app/core/utils/app_notice.dart';
import 'package:doctor_management_app/features/devices/device_folders.dart';
import 'package:doctor_management_app/features/devices/presentation/device_inbox_dialog.dart';

/// Says once when a scanner or X-ray program has saved new files, so a
/// dentist hears of them on whatever screen they are on.
class DeviceInboxListener extends ConsumerStatefulWidget {
  const DeviceInboxListener({super.key, required this.child});

  final Widget child;

  @override
  ConsumerState<DeviceInboxListener> createState() =>
      _DeviceInboxListenerState();
}

class _DeviceInboxListenerState extends ConsumerState<DeviceInboxListener> {
  final _announced = <String>{};
  Timer? _batch;

  @override
  void dispose() {
    _batch?.cancel();
    super.dispose();
  }

  void _announce() {
    if (!mounted) return;
    final fresh = [
      for (final f in ref.read(deviceFoldersProvider).pending)
        if (_announced.add('${f.folderId}|${f.key}')) f,
    ];
    if (fresh.isEmpty) return;
    final names = {for (final f in fresh) f.folderName};
    final from = names.length == 1 ? names.first : 'your devices';
    final count = fresh.length == 1
        ? '1 new file'
        : '${fresh.length} new files';
    ScaffoldMessenger.maybeOf(context)?.showIsland(
      SnackBar(
        content: Text('$count from $from'),
        duration: const Duration(seconds: 8),
        action: SnackBarAction(
          label: 'Add',
          onPressed: () {
            if (mounted) showDeviceInboxDialog(context, ref);
          },
        ),
      ),
      waits: true,
    );
  }

  @override
  Widget build(BuildContext context) {
    if (devicesSupported && ref.watch(isDentalProvider)) {
      ref.listen(deviceFoldersProvider, (_, next) {
        if (next.pending.isEmpty) return;
        // Folders settle a moment apart: gather them into one notice.
        _batch?.cancel();
        _batch = Timer(const Duration(seconds: 2), _announce);
      });
    }
    return widget.child;
  }
}
