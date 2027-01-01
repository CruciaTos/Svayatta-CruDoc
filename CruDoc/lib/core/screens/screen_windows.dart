import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// A CruDoc window on one of the doctor's other monitors.
class ScreenWindow {
  ScreenWindow({
    required this.view,
    required this.id,
    required this.title,
    required this.builder,
  });

  /// The engine's number for it.
  final int view;

  /// What it shows, such as `xray:<study>`: opening the same thing again
  /// brings its window forward. The part before the colon is the kind, whose
  /// place on the monitors is remembered.
  final String id;
  final String title;
  final WidgetBuilder builder;

  /// Its own pages and dialogs.
  final navigator = GlobalKey<NavigatorState>();

  static String _placeKey(String id) => 'screen_place_${id.split(':').first}';
}

bool get screenWindowsPlatform =>
    !kIsWeb && defaultTargetPlatform == TargetPlatform.windows;

enum ScreenOpened { opened, already, full, failed }

/// Marks everything inside an extra window.
class ScreenWindowScope extends InheritedWidget {
  const ScreenWindowScope({super.key, required super.child});

  static bool has(BuildContext context) =>
      context.getInheritedWidgetOfExactType<ScreenWindowScope>() != null;

  @override
  bool updateShouldNotify(ScreenWindowScope oldWidget) => false;
}

/// CruDoc's extra windows. They are part of the one running app (see
/// windows/runner/screen_windows.h), so they share its sign-in, database and
/// providers, and a change made in one shows in all.
class ScreenWindows extends Notifier<List<ScreenWindow>> {
  /// With the main window, four screens.
  static const most = 3;

  static const _channel = MethodChannel('crudoc/screens');

  static bool _supported = false;
  static bool get supported => _supported;

  @visibleForTesting
  static set supported(bool value) => _supported = value;

  /// Asks once, at start, whether this build can open more windows.
  static Future<void> prepare() async {
    if (!screenWindowsPlatform) return;
    try {
      _supported = await _channel.invokeMethod<bool>('supported') ?? false;
    } catch (e) {
      debugPrint('[Screens] $e');
    }
  }

  /// Opening takes turns, so two quick taps can't pass the limit.
  Future<void> _turn = Future.value();

  @override
  List<ScreenWindow> build() {
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'closing') await _leave(call.arguments as int);
    });
    return const [];
  }

  /// True when [id] is already on another monitor, now brought forward:
  /// asked before opening it in the main window, so that nothing is edited
  /// in two places.
  static bool showIfOpen(BuildContext context, String id) {
    if (!supported || ScreenWindowScope.has(context)) return false;
    final windows = ProviderScope.containerOf(context, listen: false);
    final window = windows
        .read(screenWindowsProvider)
        .where((w) => w.id == id)
        .firstOrNull;
    if (window == null) return false;
    unawaited(_channel.invokeMethod<void>('front', {'view': window.view}));
    return true;
  }

  /// Shows the main window, when asked from one of the others.
  static Future<void> showMain() async {
    if (supported) await _channel.invokeMethod<void>('main');
  }

  bool get full => state.length >= most;

  Future<ScreenOpened> open({
    required String id,
    required String title,
    required WidgetBuilder builder,
  }) {
    final done = _turn.then((_) => _open(id, title, builder));
    _turn = done.then<void>((_) {}, onError: (_) {});
    return done;
  }

  Future<ScreenOpened> _open(
    String id,
    String title,
    WidgetBuilder builder,
  ) async {
    for (final w in state) {
      if (w.id != id) continue;
      await _channel.invokeMethod<void>('front', {'view': w.view});
      return ScreenOpened.already;
    }
    if (full) return ScreenOpened.full;
    try {
      final prefs = await SharedPreferences.getInstance();
      final place = prefs.getStringList(ScreenWindow._placeKey(id));
      final view = await _channel.invokeMethod<int>('open', {
        'engine': PlatformDispatcher.instance.engineId,
        'title': '$title - CruDoc',
        if (place != null)
          'place': Int32List.fromList([for (final n in place) int.parse(n)]),
      });
      if (view == null) return ScreenOpened.failed;
      // The window exists a moment before Dart hears of its view.
      for (var i = 0; PlatformDispatcher.instance.view(id: view) == null; i++) {
        if (i == 100) {
          await _channel.invokeMethod<void>('close', {'view': view});
          return ScreenOpened.failed;
        }
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      state = [
        ...state,
        ScreenWindow(view: view, id: id, title: title, builder: builder),
      ];
      return ScreenOpened.opened;
    } catch (e) {
      debugPrint('[Screens] opening $id: $e');
      return ScreenOpened.failed;
    }
  }

  /// The window's X: the same as going back on its page, which may save, or
  /// ask something and stay.
  Future<void> _leave(int view) async {
    final window = state.where((w) => w.view == view).firstOrNull;
    final pages = window?.navigator.currentState;
    if (pages == null) return close(view);
    while (pages.mounted && pages.canPop()) {
      Route<void>? before, after;
      pages.popUntil((r) {
        before = r;
        return true;
      });
      await pages.maybePop();
      if (!pages.mounted) return;
      pages.popUntil((r) {
        after = r;
        return true;
      });
      if (before == after || (after != null && after is! PageRoute)) return;
    }
  }

  Future<void> close(int view) async {
    final window = state.where((w) => w.view == view).firstOrNull;
    if (window == null) return;
    state = [
      for (final w in state)
        if (w.view != view) w,
    ];
    // Its widgets must be gone before the window they draw into.
    WidgetsBinding.instance.scheduleFrame();
    await WidgetsBinding.instance.endOfFrame;
    final place = await _channel.invokeListMethod<int>('close', {'view': view});
    if (place == null) return;
    await (await SharedPreferences.getInstance()).setStringList(
      ScreenWindow._placeKey(window.id),
      [for (final n in place) '$n'],
    );
  }

  Future<void> closeAll() async {
    for (final w in [...state]) {
      await close(w.view);
    }
  }
}

final screenWindowsProvider =
    NotifierProvider<ScreenWindows, List<ScreenWindow>>(ScreenWindows.new);

/// Draws the extra windows beside [child], the main one. [frame] wraps each
/// window's content in an app of its own (theme, navigator, lock).
class ScreenWindowsHost extends ConsumerWidget {
  const ScreenWindowsHost({
    super.key,
    required this.frame,
    required this.child,
  });

  final Widget Function(ScreenWindow window) frame;
  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!screenWindowsPlatform) return child;
    final windows = ref.watch(screenWindowsProvider);
    return ViewAnchor(
      view: ViewCollection(
        views: [
          for (final w in windows)
            if (PlatformDispatcher.instance.view(id: w.view) case final view?)
              View(key: ValueKey(w.view), view: view, child: frame(w)),
        ],
      ),
      child: child,
    );
  }
}
