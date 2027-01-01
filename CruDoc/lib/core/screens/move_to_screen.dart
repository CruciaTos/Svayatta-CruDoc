import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:doctor_management_app/core/screens/screen_windows.dart';
import 'package:doctor_management_app/core/utils/app_notice.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

/// Puts a page on another monitor. Shows nothing where that can't be done:
/// off Windows, or on a page that is already in an extra window.
class MoveToScreenButton extends ConsumerWidget {
  const MoveToScreenButton({
    super.key,
    required this.id,
    required this.title,
    required this.page,
    this.leave,
    this.size = CruSize.actionButton,
  });

  /// See [ScreenWindow.id].
  final String id;
  final String title;
  final WidgetBuilder page;

  /// Saves and closes the page here; false when it stayed open. Done before
  /// the window opens, so the same work is never open twice. Null leaves
  /// this page where it is.
  final Future<bool> Function()? leave;
  final double size;

  static bool shownIn(BuildContext context) =>
      ScreenWindows.supported && !ScreenWindowScope.has(context);

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!shownIn(context)) return const SizedBox.shrink();
    return CruIconButton(
      icon: CruIcons.otherScreen,
      size: size,
      semanticLabel: 'Open on another screen',
      tooltip: 'Open on another screen',
      onPressed: () => _move(context, ref),
    );
  }

  Future<void> _move(BuildContext context, WidgetRef ref) async {
    final windows = ref.read(screenWindowsProvider.notifier);
    final root = Navigator.of(context, rootNavigator: true).context;
    final open = ref.read(screenWindowsProvider).any((w) => w.id == id);
    if (windows.full && !open) {
      AppNotice.error(
        context,
        'CruDoc is already on ${ScreenWindows.most + 1} screens. Close one '
        'of them first.',
      );
      return;
    }
    if (leave != null && !await leave!()) return;
    final result = await windows.open(id: id, title: title, builder: page);
    if (result == ScreenOpened.failed && root.mounted) {
      AppNotice.error(root, 'Couldn’t open another window. Try again.');
    }
  }
}

/// A sidebar page that may have been moved to another monitor: then only a
/// way to it is shown here, under [top].
class UnlessOnOtherScreen extends ConsumerWidget {
  const UnlessOnOtherScreen({
    super.key,
    required this.id,
    required this.top,
    required this.child,
  });

  /// See [ScreenWindow.id].
  final String id;
  final Widget top;
  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final moved = ref.watch(
      screenWindowsProvider.select((all) => all.any((w) => w.id == id)),
    );
    if (!moved || ScreenWindowScope.has(context)) return child;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        top,
        Expanded(
          child: Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const CruIconTile(icon: CruIcons.otherScreen),
                const SizedBox(height: CruSpace.s16),
                Text(
                  'Open on another screen',
                  style: CruType.headline.tint(context.cru.label),
                ),
                const SizedBox(height: CruSpace.s16),
                CruButton(
                  label: 'Show it',
                  kind: CruButtonKind.secondary,
                  onPressed: () => ScreenWindows.showIfOpen(context, id),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}
