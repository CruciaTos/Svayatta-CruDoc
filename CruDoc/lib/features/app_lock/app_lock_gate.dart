import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:doctor_management_app/features/app_lock/app_lock_controller.dart';
import 'package:doctor_management_app/features/voice/presentation/voice_hold.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

/// Phones and PCs with their own screen lock. The web has none.
bool get appLockPlatform =>
    !kIsWeb &&
    const {
      TargetPlatform.android,
      TargetPlatform.iOS,
      TargetPlatform.macOS,
      TargetPlatform.windows,
    }.contains(defaultTargetPlatform);

/// Sits outermost in the app: while locked it covers every page, dialog,
/// sheet and overlay. The app underneath stays alive, so nothing typed is
/// lost.
class AppLockGate extends StatefulWidget {
  const AppLockGate({
    super.key,
    required this.child,
    required this.onSignOut,
    this.controller,
  });

  final Widget child;
  final Future<void> Function() onSignOut;

  /// For tests; already loaded. The gate makes its own otherwise.
  final AppLockController? controller;

  @override
  State<AppLockGate> createState() => _AppLockGateState();
}

class _AppLockGateState extends State<AppLockGate> with WidgetsBindingObserver {
  /// MainActivity says when Android pauses it (early enough to still draw
  /// the cover) and keeps the app switcher from picturing the screen.
  static const _channel = MethodChannel('crudoc/app_lock');

  AppLockController? _lock;
  StreamSubscription<User?>? _auth;
  bool _wasLocked = false;
  bool? _recentsHidden;

  bool get _android =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  @override
  void initState() {
    super.initState();
    if (widget.controller == null && !appLockPlatform) return;
    final lock = _lock = widget.controller ?? AppLockController();
    AppLockController.active = lock;
    lock.addListener(_onChange);
    WidgetsBinding.instance.addObserver(this);
    if (widget.controller != null) return;
    if (_android) {
      _channel.setMethodCallHandler((call) async {
        if (call.method == 'paused') lock.cover();
      });
    }
    if (FirebaseAuth.instance.currentUser != null) lock.setSignedIn(true);
    _auth = FirebaseAuth.instance.authStateChanges().listen(
      (user) => lock.setSignedIn(user != null),
    );
    unawaited(lock.load());
  }

  @override
  void dispose() {
    _auth?.cancel();
    final lock = _lock;
    if (lock != null) {
      WidgetsBinding.instance.removeObserver(this);
      lock.removeListener(_onChange);
      if (AppLockController.active == lock) AppLockController.active = null;
      if (widget.controller == null) lock.dispose();
    }
    super.dispose();
  }

  void _onChange() {
    final lock = _lock!;
    // A voice session left listening must not go on behind the lock.
    if (lock.locked && !_wasLocked) VoiceHold.stop();
    _wasLocked = lock.locked;
    final hide = lock.enabled && lock.deviceHasLock;
    if (_android && hide != _recentsHidden) {
      _recentsHidden = hide;
      unawaited(
        _channel
            .invokeMethod<void>('hideRecents', hide)
            .catchError((Object e) => debugPrint('[AppLock] recents: $e')),
      );
    }
    if (mounted) setState(() {});
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // iOS pictures the app for its switcher while it is only inactive.
    if (state == AppLifecycleState.inactive &&
        defaultTargetPlatform == TargetPlatform.iOS) {
      _lock?.cover();
    }
    _lock?.onLifecycle(state);
  }

  /// The back button must not turn pages behind the lock.
  @override
  Future<bool> didPopRoute() async => _lock?.showCover ?? false;

  @override
  Widget build(BuildContext context) {
    final lock = _lock;
    if (lock == null) return widget.child;
    return _Covered(
      lock: lock,
      onSignOut: widget.onSignOut,
      child: widget.child,
    );
  }
}

/// The same lock over a window on another monitor. The gate in the main
/// window is the one that decides.
class AppLockCover extends StatelessWidget {
  const AppLockCover({super.key, required this.child, required this.onSignOut});

  final Widget child;
  final Future<void> Function() onSignOut;

  @override
  Widget build(BuildContext context) {
    final lock = AppLockController.active;
    if (lock == null) return child;
    return ListenableBuilder(
      listenable: lock,
      builder: (context, child) =>
          _Covered(lock: lock, onSignOut: onSignOut, child: child!),
      child: child,
    );
  }
}

class _Covered extends StatelessWidget {
  const _Covered({
    required this.lock,
    required this.onSignOut,
    required this.child,
  });

  final AppLockController lock;
  final Future<void> Function() onSignOut;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final locked = lock.locked;
    final shown = lock.showCover;
    return Stack(
      fit: StackFit.expand,
      children: [
        ExcludeSemantics(
          excluding: shown,
          child: ExcludeFocus(
            excluding: locked,
            child: IgnorePointer(ignoring: shown, child: child),
          ),
        ),
        if (shown)
          BlockSemantics(
            child: _LockScreen(lock: lock, onSignOut: onSignOut),
          ),
      ],
    );
  }
}

class _LockScreen extends StatelessWidget {
  const _LockScreen({required this.lock, required this.onSignOut});

  final AppLockController lock;
  final Future<void> Function() onSignOut;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    final message = lock.message;
    // While only covering (in the background) there is nothing to press.
    final buttons = lock.locked && !lock.resolving;
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: c.isEvening
          ? SystemUiOverlayStyle.light
          : SystemUiOverlayStyle.dark,
      child: Material(
        color: c.canvas,
        child: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(CruSpace.s32),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Semantics(
                    label: 'CruDoc is locked',
                    child: Container(
                      width: CruSize.appMark * 2,
                      height: CruSize.appMark * 2,
                      alignment: Alignment.center,
                      decoration: ShapeDecoration(
                        color: c.accent,
                        shape: cruShape(CruRadius.card),
                      ),
                      child: CruIcon(
                        CruIcons.plus,
                        size: 32,
                        strokeWidth: 3.4,
                        color: c.onAccent,
                      ),
                    ),
                  ),
                  if (buttons) ...[
                    const SizedBox(height: CruSpace.s32),
                    if (message != null) ...[
                      Semantics(
                        liveRegion: true,
                        child: Text(
                          message,
                          textAlign: TextAlign.center,
                          style: CruType.text.tint(c.label2),
                        ),
                      ),
                      const SizedBox(height: CruSpace.s16),
                    ],
                    CruButton(
                      label: 'Unlock',
                      large: true,
                      onPressed: lock.prompting ? null : lock.unlock,
                    ),
                    const SizedBox(height: CruSpace.s12),
                    CruButton(
                      label: 'Sign out',
                      kind: CruButtonKind.inset,
                      onPressed: () => unawaited(onSignOut()),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
