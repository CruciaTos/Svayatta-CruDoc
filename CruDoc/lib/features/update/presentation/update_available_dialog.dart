// lib/features/update/presentation/update_available_dialog.dart

import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart' hide Dialog, showDialog;
import 'package:doctor_management_app/core/ui/pop_from_below.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:doctor_management_app/core/update/models/app_release.dart';
import 'package:doctor_management_app/core/update/models/update_progress.dart';
import 'package:doctor_management_app/features/update/controllers/update_controller.dart';
import 'package:doctor_management_app/features/update/presentation/update_progress_sheet.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

/// Opens [UpdateAvailableDialog] for [release].
///
/// Non-dismissible (no tap-outside, no back button) when
/// `release.manifest?.forceUpdate` is true — design principle #5 in the
/// architecture doc: no unattended overwriting, but a clearly-flagged
/// force path for critical fixes is allowed to block the user from
/// continuing on an unpatched version.
Future<void> showUpdateAvailableDialog(
  BuildContext context,
  AppRelease release,
) {
  return showDialog<void>(
    context: context,
    barrierDismissible: !_isForceUpdate(release),
    builder: (_) => UpdateAvailableDialog(release: release),
  );
}

bool _isForceUpdate(AppRelease release) =>
    release.manifest?.forceUpdate ?? false;

/// Android (non-forced): the download continues in the background instead
/// of behind the modal progress sheet. Windows and a forced update keep
/// the blocking sheet.
bool _runsInBackground(AppRelease release) =>
    !kIsWeb && Platform.isAndroid && !_isForceUpdate(release);

/// Modal shown when [UpdateController] finds a newer release: version,
/// changelog, and Update now / Later / Skip actions. Later and Skip are
/// hidden entirely for a force update — there's nothing to defer.
class UpdateAvailableDialog extends ConsumerWidget {
  const UpdateAvailableDialog({super.key, required this.release});

  final AppRelease release;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final forceUpdate = _isForceUpdate(release);
    final c = context.cru;

    // Guards against reopening this dialog (e.g. from UpdateBanner)
    // while a previous "Update now" tap is still downloading.
    final progress = ref.watch(updateControllerProvider).progress;
    final isBusy =
        progress != null && progress.state != UpdateProgressState.failed;

    return PopScope(
      canPop: !forceUpdate,
      child: AlertDialog(
        backgroundColor: c.surface,
        titlePadding: const EdgeInsets.fromLTRB(24, 24, 24, 0),
        contentPadding: const EdgeInsets.fromLTRB(24, 16, 24, 0),
        actionsPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        title: Row(
          children: [
            const ToneTile(
              icon: CruIconData.glyph(PhosphorIconsRegular.arrowCircleUp),
              tone: TileTone.story,
            ),
            const SizedBox(width: CruSpace.s12),
            Expanded(
              child: Text(
                'Update available',
                style: CruType.title2.tint(c.label),
              ),
            ),
          ],
        ),
        content: SizedBox(
          width: 340,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const SizedBox(height: 12),
              Text(
                'Version ${release.version} is ready to install.',
                style: CruType.text.tint(c.label),
              ),
              if (forceUpdate) ...[
                const SizedBox(height: 10),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    CruIcon(CruIcons.warning, size: 16, color: c.amberText),
                    const SizedBox(width: CruSpace.s8),
                    Expanded(
                      child: Text(
                        'This update is required to keep using CruDoc.',
                        style: CruType.caption.tint(c.amberText),
                      ),
                    ),
                  ],
                ),
              ],
              if (release.notes.isNotEmpty) ...[
                const SizedBox(height: 16),
                Text("What's new", style: CruType.callout.w600.tint(c.label)),
                const SizedBox(height: 6),
                Text(release.notes, style: CruType.subhead.tint(c.label2)),
              ],
              const SizedBox(height: 8),
            ],
          ),
        ),
        actions: [
          if (!forceUpdate)
            CruButton(
              label: 'Skip',
              kind: CruButtonKind.inset,
              onPressed: isBusy
                  ? null
                  : () {
                      ref
                          .read(updateControllerProvider.notifier)
                          .skipThisVersion();
                      Navigator.pop(context);
                    },
            ),
          if (!forceUpdate)
            CruButton(
              label: 'Later',
              kind: CruButtonKind.inset,
              onPressed: isBusy
                  ? null
                  : () {
                      ref.read(updateControllerProvider.notifier).remindLater();
                      Navigator.pop(context);
                    },
            ),
          CruButton(
            label: 'Update now',
            onPressed: isBusy
                ? null
                : () {
                    if (_runsInBackground(release)) {
                      // Android downloads in the background: close the
                      // pop-up and let the person keep working.
                      final messenger = ScaffoldMessenger.maybeOf(context);
                      Navigator.pop(context);
                      unawaited(
                        ref
                            .read(updateControllerProvider.notifier)
                            .startUpdate(release),
                      );
                      messenger?.showSnackBar(
                        const SnackBar(
                          content: Text(
                            'Downloading the update. You can keep working — '
                            'progress is in your notifications.',
                          ),
                        ),
                      );
                      return;
                    }
                    Navigator.pop(context);
                    showUpdateProgressSheet(context, release);
                  },
          ),
        ],
      ),
    );
  }
}
