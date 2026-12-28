import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show AppLifecycleState;
import 'package:local_auth/local_auth.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The phone's own lock (fingerprint, face, PIN, pattern, Windows Hello).
class AppLockAuth {
  const AppLockAuth();

  /// Whether this device has a screen lock at all. Gives up after a moment:
  /// until it answers the app is covered with nothing to press.
  Future<bool> isSupported() => LocalAuthentication()
      .isDeviceSupported()
      .timeout(const Duration(seconds: 5));

  /// Throws [LocalAuthException] when the prompt could not finish.
  Future<bool> authenticate(String reason) => LocalAuthentication()
      .authenticate(localizedReason: reason, biometricOnly: false);
}

/// When the app is locked, and what unlocks it. No widgets here: the gate
/// feeds it the lifecycle and sign-in, and draws what it says.
class AppLockController extends ChangeNotifier {
  AppLockController({this.auth = const AppLockAuth(), DateTime Function()? now})
    : _now = now ?? DateTime.now;

  final AppLockAuth auth;
  final DateTime Function() _now;

  /// How long the app may be away without locking: long enough for a photo,
  /// a file, a call or a UPI payment.
  static const grace = Duration(minutes: 1);

  /// This device's choice. On until switched off.
  static const prefKey = 'security.appLock';

  /// The app's lock, while its gate is on screen.
  static AppLockController? active;

  /// Runs [action] now, or once the app is unlocked (notification and widget
  /// taps). Dropped if the person signs out from the lock screen.
  static void runWhenUnlocked(VoidCallback action) {
    final lock = active;
    if (lock == null || !lock.locked) return action();
    lock._waiting.add(action);
  }

  /// Completes true once unlocked (at once when not locked), false if the
  /// person signed out instead.
  static Future<bool> whenUnlocked() {
    final lock = active;
    if (lock == null || !lock.locked) return Future.value(true);
    final done = Completer<bool>();
    lock._waiting.add(() => done.complete(true));
    lock._dropped.add(() => done.complete(false));
    return done.future;
  }

  bool? _signedIn;
  bool _enabled = true;
  bool _supported = false;
  bool _loaded = false;
  bool _resolved = false;
  bool _locked = false;
  bool _covered = false;
  bool _resumed = true;
  bool _prompting = false;
  bool _promptOnResume = false;
  bool _disposed = false;
  DateTime? _leftAt;
  String? _message;
  final _waiting = <VoidCallback>[];
  final _dropped = <VoidCallback>[];

  /// Locked, or not yet known: nothing underneath may be seen or used.
  bool get locked => !_resolved || _locked;

  /// Whether the lock screen is drawn (also while away in the background).
  bool get showCover => locked || _covered;

  /// Still finding out whether to lock: no buttons yet.
  bool get resolving => !_resolved;

  bool get prompting => _prompting;
  bool get enabled => _enabled;
  bool get deviceHasLock => _supported;

  /// Plain words for why the last try failed.
  String? get message => _message;

  bool get _guarding => (_signedIn ?? false) && _enabled;

  Future<void> load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      _enabled = prefs.getBool(prefKey) ?? true;
    } catch (e) {
      debugPrint('[AppLock] could not read the setting: $e');
    }
    await refreshSupport();
    _loaded = true;
    _resolve();
  }

  /// Asks again whether the device has a screen lock.
  Future<void> refreshSupport() async {
    try {
      _supported = await auth.isSupported();
    } catch (e) {
      // Unknown: keep what was known. The prompt asks again.
      debugPrint('[AppLock] could not check the screen lock: $e');
    }
    _changed();
  }

  void setSignedIn(bool signedIn) {
    _signedIn = signedIn;
    if (!signedIn) {
      _locked = false;
      _covered = false;
      _promptOnResume = false;
      _message = null;
      _leftAt = null;
      _waiting.clear();
      for (final drop in _dropped) {
        drop();
      }
      _dropped.clear();
    }
    _resolve();
    _changed();
  }

  /// The cold start: locks when someone is already signed in.
  void _resolve() {
    if (_resolved || !_loaded || _signedIn == null) return;
    _resolved = true;
    if (_guarding) {
      _lock();
    } else {
      _runWaiting();
    }
    _changed();
  }

  /// Hides the screen while the app is leaving (not yet locked).
  void cover() {
    if (!_guarding || !_supported || _covered) return;
    _covered = true;
    _changed();
  }

  void onLifecycle(AppLifecycleState state) {
    switch (state) {
      case AppLifecycleState.resumed:
        _resumed = true;
        _covered = false;
        unawaited(refreshSupport());
        if (_promptOnResume) {
          _promptOnResume = false;
          unawaited(unlock());
        }
        _judgeReturn();
      case AppLifecycleState.inactive:
        _resumed = false;
      case AppLifecycleState.hidden:
      case AppLifecycleState.paused:
        _resumed = false;
        _leftAt ??= _now();
        cover();
      case AppLifecycleState.detached:
        break;
    }
    _changed();
  }

  /// Back in front: locks if the app was away too long. While a prompt is up
  /// the leaving is the prompt's own doing, judged only if it then fails.
  void _judgeReturn() {
    if (!_resumed || _prompting) return;
    final left = _leftAt;
    _leftAt = null;
    if (left == null || _locked || !_resolved || !_guarding) return;
    final away = _now().difference(left);
    if (away > grace || away.isNegative) _lock();
  }

  /// Locks and asks once. After a cancel, only the button asks again, so the
  /// prompt can never loop.
  void _lock() {
    _locked = true;
    _message = null;
    if (_resumed) {
      unawaited(unlock());
    } else {
      _promptOnResume = true;
    }
  }

  void _open() {
    _locked = false;
    _message = null;
    _leftAt = null;
    _runWaiting();
  }

  void _runWaiting() {
    final actions = [..._waiting];
    _waiting.clear();
    _dropped.clear();
    for (final action in actions) {
      scheduleMicrotask(action);
    }
  }

  /// Shows the phone's prompt. A device with no screen lock opens: nobody
  /// may be shut out of their own app.
  Future<void> unlock() async {
    if (_prompting || !_locked) return;
    final inFront = _resumed;
    _prompting = true;
    _message = null;
    _changed();
    try {
      _supported = await auth.isSupported();
      if (_supported && inFront && !_resumed) {
        // Left while that was checked. Android never answers a prompt started
        // now, so ask when the app is back.
        _promptOnResume = true;
        return;
      }
      if (!_supported || await auth.authenticate('Unlock CruDoc')) _open();
    } on LocalAuthException catch (e) {
      if (e.code == LocalAuthExceptionCode.noCredentialsSet) {
        _supported = false;
        _open();
      } else {
        _message = messageFor(e.code);
      }
    } catch (e) {
      debugPrint('[AppLock] unlock failed: $e');
      _message = messageFor(LocalAuthExceptionCode.unknownError);
    } finally {
      _prompting = false;
      _judgeReturn();
      _changed();
    }
  }

  /// Switches the lock on, or off after the person unlocks. Returns why it
  /// stayed on, when there is something to say.
  Future<String?> setEnabled(bool on) async {
    if (!on) {
      if (_prompting) return null;
      _prompting = true;
      var ok = false;
      String? why;
      try {
        ok = await auth.authenticate('Turn off App lock');
      } on LocalAuthException catch (e) {
        why = messageFor(e.code);
      } catch (e) {
        debugPrint('[AppLock] could not turn off: $e');
        why = messageFor(LocalAuthExceptionCode.unknownError);
      } finally {
        _prompting = false;
      }
      if (ok) _leftAt = null;
      _judgeReturn();
      if (!ok) return why;
    }
    _enabled = on;
    _changed();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(prefKey, on);
    } catch (e) {
      debugPrint('[AppLock] could not save the setting: $e');
      return "Couldn't save this. Try again.";
    }
    return null;
  }

  /// Null when there is nothing to say (the person closed the prompt).
  static String? messageFor(LocalAuthExceptionCode code) => switch (code) {
    LocalAuthExceptionCode.userCanceled ||
    LocalAuthExceptionCode.systemCanceled ||
    LocalAuthExceptionCode.timeout ||
    LocalAuthExceptionCode.authInProgress ||
    LocalAuthExceptionCode.userRequestedFallback => null,
    LocalAuthExceptionCode.temporaryLockout =>
      'Too many tries. Wait a moment, then try again.',
    LocalAuthExceptionCode.biometricLockout =>
      'Too many tries. Lock this device, open it with its PIN, then try again.',
    _ => "Couldn't use this device's lock. Try again, or sign out.",
  };

  void _changed() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
