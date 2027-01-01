import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:doctor_management_app/core/screens/screen_windows.dart';

/// Something was changed again after the action, so undoing it would
/// overwrite that newer change.
class UndoStaleException implements Exception {
  const UndoStaleException();
}

/// One short message for the top island (what a SnackBar used to show),
/// with an optional action such as Undo.
class AppNotice {
  AppNotice({
    required this.text,
    this.actionLabel,
    this.onAction,
    this.from,
    this.to,
    this.duration = const Duration(seconds: 4),
    this.buzz = false,
    this.countdown = false,
    this.secondLabel,
    this.onSecond,
    bool waits = false,
  }) : waits = waits || buzz;

  final String text;
  final String? actionLabel;
  final VoidCallback? onAction;

  /// For a change (a visit moved): what it was and what it is now.
  final String? from;
  final String? to;
  final Duration duration;

  /// News from outside (a push that arrived while the app was open): the
  /// phone vibrates first and the island grows a moment later, so the eye
  /// is already on it. Off for the app's own replies (Saved, Undo...),
  /// which follow a tap and need no warning.
  final bool buzz;

  /// The action can only be taken while the notice shows: a light travels
  /// round the island's edge once in [duration].
  final bool countdown;

  /// A quieter action beside the main one (Tell patient, beside Undo).
  final String? secondLabel;
  final VoidCallback? onSecond;

  /// Nobody asked for this one (a push, a suggestion): it lets a
  /// [countdown] notice finish first instead of taking its place.
  final bool waits;

  AppNotice withoutBuzz() => AppNotice(
    text: text,
    actionLabel: actionLabel,
    onAction: onAction,
    from: from,
    to: to,
    duration: duration,
    countdown: countdown,
    secondLabel: secondLabel,
    onSecond: onSecond,
    waits: true,
  );

  /// Shows only [message] to the user; the raw [error] and [stack] go to the
  /// debug log. Adds a "Try again" action when [onRetry] is given.
  static void error(
    BuildContext context,
    String message, {
    Object? error,
    StackTrace? stack,
    VoidCallback? onRetry,
  }) {
    if (error != null) debugPrint('AppNotice.error: $message | $error');
    if (stack != null) debugPrint('$stack');
    final messenger = ScaffoldMessenger.maybeOf(context);
    if (AppNotices.hostedFor(context)) {
      AppNotices.show(
        AppNotice(
          text: message,
          actionLabel: onRetry == null ? null : 'Try again',
          onAction: onRetry,
          duration: const Duration(seconds: 5),
        ),
      );
    } else {
      messenger?.showSnackBar(
        SnackBar(
          content: Text(message),
          action: onRetry == null
              ? null
              : SnackBarAction(label: 'Try again', onPressed: onRetry),
        ),
      );
    }
  }
}

/// The message the island is showing now, if any. The island (the voice
/// strip on desktop, the status-bar island on phones) listens and grows to
/// show it.
abstract final class AppNotices {
  static final current = ValueNotifier<AppNotice?>(null);

  /// An island is on screen to show notices. When none is (e.g. the
  /// sign-in screen) messages fall back to a normal SnackBar.
  static bool get hosted => _hosted;
  static bool _hosted = false;
  static set hosted(bool on) {
    _hosted = on;
    if (on) return;
    // Signed out: nothing kept back may reach the next person.
    _lead?.cancel();
    _waiting.clear();
  }

  /// The island is in the main window: a page on another monitor says it on
  /// its own window instead.
  static bool hostedFor(BuildContext? context) =>
      hosted && (context == null || !ScreenWindowScope.has(context));

  static Timer? _timer;
  static Timer? _lead;
  static final _waiting = <AppNotice>[];

  /// How long an Undo can be tapped.
  static const undoTime = Duration(seconds: 7);

  /// How long the vibration leads a [AppNotice.buzz] notice.
  static const buzzLead = Duration(seconds: 1);

  static void show(AppNotice n) {
    if (n.waits && (current.value?.countdown ?? false)) {
      _waiting.add(n);
      return;
    }
    if (n.buzz) {
      HapticFeedback.vibrate();
      _lead?.cancel();
      _lead = Timer(buzzLead, () => show(n.withoutBuzz()));
      return;
    }
    _timer?.cancel();
    current.value = n;
    _timer = Timer(n.duration, clear);
  }

  static void clear() {
    _timer?.cancel();
    current.value = null;
    if (_waiting.isNotEmpty) show(_waiting.removeAt(0));
  }

  /// Says [text] with an Undo button for [undoTime]. [also] is a second,
  /// quieter action. Without an [undo] it is a plain message.
  static void undo(
    String text,
    Future<void> Function()? undo, {
    ScaffoldMessengerState? messenger,
    SnackBarAction? also,
    String? from,
    String? to,
  }) {
    final island = hostedFor(
      messenger?.mounted ?? false ? messenger!.context : null,
    );
    void say(String text) {
      if (island) {
        show(AppNotice(text: text));
      } else if (messenger?.mounted ?? false) {
        messenger!.showSnackBar(SnackBar(content: Text(text)));
      }
    }

    Future<void> run() async {
      try {
        await undo!();
      } on UndoStaleException {
        say("Can't undo. It has been changed since.");
      } catch (e, st) {
        debugPrint('undo failed: $e\n$st');
        say("Couldn't undo. Try again.");
      }
    }

    if (island) {
      show(
        AppNotice(
          text: text,
          actionLabel: undo == null ? also?.label : 'Undo',
          onAction: undo == null ? also?.onPressed : run,
          secondLabel: undo == null ? null : also?.label,
          onSecond: undo == null ? null : also?.onPressed,
          countdown: undo != null,
          duration: undo == null ? const Duration(seconds: 4) : undoTime,
          from: from,
          to: to,
        ),
      );
    } else if (messenger?.mounted ?? false) {
      messenger!
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text(text),
            behavior: SnackBarBehavior.floating,
            duration: undo == null ? const Duration(seconds: 4) : undoTime,
            action: undo == null
                ? also
                : SnackBarAction(label: 'Undo', onPressed: run),
          ),
        );
    }
  }
}

extension IslandSnackBar on ScaffoldMessengerState {
  /// Same call as [showSnackBar], but the message appears in the island.
  /// A SnackBar whose content isn't plain text, or no island on screen,
  /// shows as a normal SnackBar.
  ///
  /// An Undo action always gets [AppNotices.undoTime] and the countdown.
  /// [waits]: see [AppNotice.waits].
  void showIsland(
    SnackBar bar, {
    String? from,
    String? to,
    bool waits = false,
  }) {
    final content = bar.content;
    final text = content is Text
        ? (content.data ?? content.textSpan?.toPlainText())
        : null;
    if (text == null || !AppNotices.hostedFor(context)) {
      showSnackBar(bar);
      return;
    }
    final action = bar.action;
    final undo = action?.label == 'Undo';
    AppNotices.show(
      AppNotice(
        text: text,
        actionLabel: action?.label,
        onAction: action?.onPressed,
        from: from,
        to: to,
        duration: undo ? AppNotices.undoTime : bar.duration,
        countdown: undo,
        waits: waits,
      ),
    );
  }
}
