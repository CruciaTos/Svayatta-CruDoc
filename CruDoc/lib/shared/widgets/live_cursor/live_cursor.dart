import 'package:flutter/widgets.dart';

/// Master switch for the live cursor. Set to false and every
/// [LiveCursor.pressOn] just runs its action at once.
const bool kLiveCursorEnabled = true;

/// Ids of the targets the app registers.
abstract final class LiveCursorIds {
  /// A PC sidebar item, by `DesktopTab` index.
  static String desktopTab(int tab) => 'nav.desktop.$tab';

  /// A phone nav-bar tab, by `MobileTab` index.
  static String mobileTab(int tab) => 'nav.mobile.$tab';
}

/// What the overlay offers the controller. One overlay is mounted at the
/// app root.
abstract interface class LiveCursorHost {
  /// Where [key]'s box is centred, in the overlay's own coordinates; null
  /// when it isn't laid out or isn't on screen.
  Offset? centerOf(GlobalKey key);

  /// Glides to [target], presses, then runs [action]. Runs [action] exactly
  /// once, whatever happens on the way.
  Future<void> pressAt(Offset target, VoidCallback action);
}

/// A virtual pointer that glides to a button the app is about to press for
/// the person (the voice assistant opening a screen) and taps it.
///
/// It can only reach what is wrapped in a [LiveCursorTarget]; text fields
/// are refused, so it never moves to, taps or focuses one.
abstract final class LiveCursor {
  static final Map<String, List<GlobalKey>> _targets = {};
  static LiveCursorHost? _host;

  static void attachHost(LiveCursorHost host) => _host = host;

  static void detachHost(LiveCursorHost host) {
    if (identical(_host, host)) _host = null;
  }

  static void _register(String id, GlobalKey key) =>
      (_targets[id] ??= []).add(key);

  static void _unregister(String id, GlobalKey key) {
    final keys = _targets[id];
    if (keys == null) return;
    keys.remove(key);
    if (keys.isEmpty) _targets.remove(id);
  }

  /// Whether a button is registered under [id] right now.
  static bool hasTarget(String id) => _find(id) != null;

  /// Glides the cursor to the button registered as [targetId], taps it, then
  /// runs [action] (the real navigation). With no cursor to show (switched
  /// off, reduced motion, the button isn't registered or on screen) it runs
  /// [action] straight away. Never delays it by more than about 400 ms.
  ///
  /// [wait] off: [action] runs at once and the cursor glides meanwhile.
  static Future<void> pressOn(
    String targetId,
    VoidCallback action, {
    bool wait = true,
  }) async {
    final host = _host;
    final key = kLiveCursorEnabled && host != null ? _find(targetId) : null;
    Offset? center;
    if (key != null) {
      try {
        center = host!.centerOf(key);
      } catch (_) {
        center = null;
      }
    }
    if (host == null || center == null) {
      action();
      return;
    }
    if (!wait) {
      action();
      await host.pressAt(center, () {});
      return;
    }
    await host.pressAt(center, action);
  }

  static GlobalKey? _find(String id) {
    final keys = _targets[id];
    if (keys == null) return null;
    for (final key in keys.reversed) {
      final context = key.currentContext;
      if (context == null || !context.mounted) continue;
      if (_holdsTextInput(context)) continue;
      return key;
    }
    return null;
  }

  /// A text field inside a target would make the cursor land on typing
  /// space; such a target is never used.
  static bool _holdsTextInput(BuildContext context) {
    var found = false;
    void visit(Element element) {
      if (found) return;
      if (element.widget is EditableText) {
        found = true;
        return;
      }
      element.visitChildren(visit);
    }

    (context as Element).visitChildren(visit);
    return found;
  }
}

/// Marks a button or nav item the live cursor may glide to and tap.
///
/// Wrap buttons and navigation only, never a text field: the registry
/// refuses a target that holds one (and asserts in debug builds).
class LiveCursorTarget extends StatefulWidget {
  const LiveCursorTarget({super.key, required this.id, required this.child});

  final String id;
  final Widget child;

  @override
  State<LiveCursorTarget> createState() => _LiveCursorTargetState();
}

class _LiveCursorTargetState extends State<LiveCursorTarget> {
  final GlobalKey _key = GlobalKey(debugLabel: 'LiveCursorTarget');

  @override
  void initState() {
    super.initState();
    LiveCursor._register(widget.id, _key);
    assert(() {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        assert(
          !LiveCursor._holdsTextInput(_key.currentContext ?? context),
          'LiveCursorTarget "${widget.id}" wraps a text field. The live '
          'cursor only presses buttons and navigation.',
        );
      });
      return true;
    }());
  }

  @override
  void didUpdateWidget(LiveCursorTarget old) {
    super.didUpdateWidget(old);
    if (old.id != widget.id) {
      LiveCursor._unregister(old.id, _key);
      LiveCursor._register(widget.id, _key);
    }
  }

  @override
  void dispose() {
    LiveCursor._unregister(widget.id, _key);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      KeyedSubtree(key: _key, child: widget.child);
}
