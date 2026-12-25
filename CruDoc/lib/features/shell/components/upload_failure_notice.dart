import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:doctor_management_app/core/providers/storage_sync_providers.dart';
import 'package:doctor_management_app/core/router/app_router.dart';
import 'package:doctor_management_app/core/services/storage_sync_queue.dart';
import 'package:doctor_management_app/core/startup/startup_cover.dart';
import 'package:doctor_management_app/core/utils/app_notice.dart';
import 'package:doctor_management_app/features/app_lock/app_lock_controller.dart';
import 'package:doctor_management_app/features/shell/components/sync_status_line.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

/// On phones, says in the island when a file gives up uploading, once per
/// file (remembered across restarts). PCs show it in the sidebar.
class UploadFailureNotice extends ConsumerStatefulWidget {
  const UploadFailureNotice({super.key, required this.child});

  final Widget child;

  /// Failures already announced.
  static const seenKey = 'uploads.failuresSaid';

  @override
  ConsumerState<UploadFailureNotice> createState() =>
      _UploadFailureNoticeState();
}

class _UploadFailureNoticeState extends ConsumerState<UploadFailureNotice> {
  @override
  void initState() {
    super.initState();
    ref.listenManual(failedUploadsProvider, (_, next) {
      final failed = next.value;
      if (failed != null) _say(failed);
    }, fireImmediately: true);
  }

  Future<void> _say(List<PendingUpload> failed) async {
    if (failed.isEmpty) return;
    // Not before the splash has gone and the island can show it.
    await StartupCover.afterReveal;
    if (!mounted || !cruIsPhone(context)) return;
    if (!await AppLockController.whenUnlocked() || !mounted) return;
    if (!AppNotices.hosted) return;
    final prefs = await SharedPreferences.getInstance();
    final said = prefs.getStringList(UploadFailureNotice.seenKey) ?? const [];
    final fresh = failed.where((f) => !said.contains(f.id)).length;
    if (fresh == 0 || !mounted) return;
    // Only those still failed are kept, so the list stays short.
    await prefs.setStringList(UploadFailureNotice.seenKey, [
      for (final f in failed) f.id,
    ]);
    AppNotices.show(
      AppNotice(
        text: '$fresh ${fresh == 1 ? 'file' : 'files'} failed to upload',
        actionLabel: 'View',
        onAction: () {
          final context = appRouter.routerDelegate.navigatorKey.currentContext;
          if (context != null) showSyncIssuesDialog(context);
        },
        duration: const Duration(seconds: 6),
        buzz: true,
      ),
    );
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
