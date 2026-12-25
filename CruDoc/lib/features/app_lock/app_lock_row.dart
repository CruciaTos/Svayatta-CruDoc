import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'package:doctor_management_app/core/utils/app_notice.dart';
import 'package:doctor_management_app/features/app_lock/app_lock_controller.dart';
import 'package:doctor_management_app/features/settings/presentation/settings_kit.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

/// Settings → App lock. Shown only where [AppLockController.active] exists.
class AppLockRow extends StatefulWidget {
  const AppLockRow({super.key, this.icon});

  final CruIconData? icon;

  @override
  State<AppLockRow> createState() => _AppLockRowState();
}

class _AppLockRowState extends State<AppLockRow> {
  @override
  void initState() {
    super.initState();
    // They may have just set a screen lock.
    AppLockController.active?.refreshSupport();
  }

  Future<void> _set(AppLockController lock, bool on) async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    final why = await lock.setEnabled(on);
    if (why != null) messenger?.showIsland(SnackBar(content: Text(why)));
  }

  @override
  Widget build(BuildContext context) {
    final lock = AppLockController.active;
    if (lock == null) return const SizedBox.shrink();
    return ListenableBuilder(
      listenable: lock,
      builder: (context, _) {
        final has = lock.deviceHasLock;
        final on = has && lock.enabled;
        return SettingsRow(
          title: 'App lock',
          icon: widget.icon,
          detail: has
              ? null
              : defaultTargetPlatform == TargetPlatform.windows
              ? 'Set up Windows Hello on this computer first'
              : 'Set a screen lock on this device first',
          on: on,
          onTap: has ? () => _set(lock, !on) : null,
        );
      },
    );
  }
}
