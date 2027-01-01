import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:doctor_management_app/core/layout/device_layout.dart';
import 'package:doctor_management_app/core/screens/screen_windows.dart';
import 'package:doctor_management_app/core/services/low_end_mode.dart';
import 'package:doctor_management_app/core/startup/startup_cover.dart';
import 'package:doctor_management_app/core/ui/cru_route.dart';
import 'package:doctor_management_app/features/app_lock/app_lock_gate.dart';
import 'package:doctor_management_app/features/settings/data/appearance_provider.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

ThemeData withPageMotion(ThemeData t) =>
    t.copyWith(pageTransitionsTheme: CruPageMotion.theme);

/// The person's text size on top of the system's. Low-end mode reads as
/// "animations off" to everything below, the backdrop, island and
/// CruMotion.of included.
class ReadingComfort extends StatelessWidget {
  const ReadingComfort({
    super.key,
    required this.textScale,
    required this.child,
  });

  final double textScale;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    return ValueListenableBuilder<bool>(
      valueListenable: LowEndMode.enabled,
      builder: (context, lowEnd, _) => MediaQuery(
        data: media.copyWith(
          textScaler: TextScaler.linear(media.textScaler.scale(1) * textScale),
          disableAnimations: lowEnd || media.disableAnimations,
        ),
        child: child,
      ),
    );
  }
}

/// One extra window: the app's look and lock around a single page, with its
/// own dialogs. Going back on the page closes the window.
class ScreenFrame extends ConsumerWidget {
  const ScreenFrame({super.key, required this.window, required this.onSignOut});

  final ScreenWindow window;
  final Future<void> Function() onSignOut;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final textSize = ref.watch(textSizePreferenceProvider);
    final evening =
        ref.watch(resolvedAppearanceProvider) == CruAppearance.evening;
    return MaterialApp(
      navigatorKey: window.navigator,
      debugShowCheckedModeBanner: false,
      title: window.title,
      theme: withPageMotion(CruTheme.day()),
      darkTheme: withPageMotion(CruTheme.evening()),
      themeMode: evening ? ThemeMode.dark : ThemeMode.light,
      builder: (context, child) => ReadingComfort(
        textScale: textSize.scale,
        child: AppLockCover(
          onSignOut: onSignOut,
          child: ScaleToMinWidth(
            child: ScreenWindowScope(child: child ?? const SizedBox.shrink()),
          ),
        ),
      ),
      home: _Base(window),
    );
  }
}

/// Under the page, so the page's own Back has somewhere to go.
class _Base extends ConsumerStatefulWidget {
  const _Base(this.window);

  final ScreenWindow window;

  @override
  ConsumerState<_Base> createState() => _BaseState();
}

class _BaseState extends ConsumerState<_Base> {
  late final ScreenWindows _windows = ref.read(screenWindowsProvider.notifier);

  @override
  void initState() {
    super.initState();
    StartupCover.dataReady.addListener(_onData);
    WidgetsBinding.instance.addPostFrameCallback((_) => _show());
  }

  @override
  void dispose() {
    StartupCover.dataReady.removeListener(_onData);
    super.dispose();
  }

  Future<void> _show() async {
    await Navigator.of(context).push<void>(
      PageRouteBuilder(
        pageBuilder: (context, _, _) => widget.window.builder(context),
        transitionDuration: Duration.zero,
        reverseTransitionDuration: Duration.zero,
      ),
    );
    await _windows.close(widget.window.view);
  }

  /// Signed out, or moved to another clinic: its patients must not stay up.
  void _onData() {
    if (!StartupCover.dataReady.value) {
      unawaited(_windows.close(widget.window.view));
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: context.cru.canvas,
    body: const SizedBox.expand(),
  );
}
