import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:doctor_management_app/core/services/low_end_mode.dart';
import 'package:doctor_management_app/core/theme/cru_theme.dart';
import 'package:doctor_management_app/features/onboarding/presentation/onboarding_art.dart';
import 'package:doctor_management_app/features/settings/data/appearance_provider.dart';

/// What the opening splash and the app tell each other while the app starts.
///
/// The splash ([StartupHost]) covers the app from the first frame. The first
/// screen (the dashboard, or sign-in) is built underneath it, calls
/// [release] once it has settled, and the splash then fades away over it.
/// Without a [StartupHost] (tests) nothing here holds anything back.
abstract final class StartupCover {
  /// True while the splash covers the app, until its fade begins.
  static final ValueNotifier<bool> covering = ValueNotifier<bool>(false);

  /// This person's local data is open (see main.dart). The dashboard waits for
  /// it while the splash is up, so its first build and first queries don't
  /// race the database opening.
  static final ValueNotifier<bool> dataReady = ValueNotifier<bool>(false);

  static final ValueNotifier<bool> _holdGaveUp = ValueNotifier<bool>(false);
  static final ValueNotifier<bool> _released = ValueNotifier<bool>(false);
  static final Completer<void> _revealed = Completer<void>();
  static bool _active = false;

  /// Rebuilds whoever decides [firstScreenMayBuild].
  static final Listenable gate = Listenable.merge([
    covering,
    dataReady,
    _holdGaveUp,
  ]);

  /// Whether the first screen may be built yet. Always true once the splash
  /// has gone, with nobody signed in, and when the data never opens (a cap).
  static bool get firstScreenMayBuild =>
      !covering.value || dataReady.value || _holdGaveUp.value;

  /// The first screen is up and settled: the splash may fade (after its own
  /// minimum time). Safe to call any number of times, from anywhere.
  static void release() {
    if (_active && !_released.value) _released.value = true;
  }

  /// Completes once the splash has faded (at once without one). Work that
  /// would compete with the fade, like starting sync, waits for it.
  static Future<void> get afterReveal =>
      !_active || _revealed.isCompleted ? Future.value() : _revealed.future;
}

/// Wraps the whole app so the splash can start on the very first frame,
/// while Firebase and the rest are still starting ([boot]), and carry on over
/// the app until it is ready. One splash for the whole opening: it never
/// restarts when the app takes over.
class StartupHost extends ConsumerStatefulWidget {
  const StartupHost({super.key, required this.boot, required this.app});

  /// Everything that must finish before [app] can be built.
  final Future<void> boot;
  final Widget app;

  @override
  ConsumerState<StartupHost> createState() => _StartupHostState();
}

/// The splash is never up for less than this, so its animation can finish
/// instead of being cut off by a fast start.
const Duration _minShow = Duration(milliseconds: 1500);
const Duration _minShowReduced = Duration(milliseconds: 350);

/// The slow cross-fade into the first screen.
const Duration _fadeLength = Duration(milliseconds: 900);
const Duration _fadeLengthReduced = Duration(milliseconds: 200);

/// Give up waiting: the first screen is built anyway after this, and the
/// splash fades after [_capShow] whatever the app has said.
const Duration _holdCap = Duration(milliseconds: 4500);
const Duration _capShow = Duration(seconds: 7);

class _StartupHostState extends ConsumerState<StartupHost>
    with SingleTickerProviderStateMixin {
  late final AnimationController _fade = AnimationController(vsync: this);
  late final Animation<double> _bgOpacity = ReverseAnimation(
    CurvedAnimation(parent: _fade, curve: Curves.easeInOutCubic),
  );
  late final Animation<double> _markOpacity = ReverseAnimation(
    CurvedAnimation(
      parent: _fade,
      curve: const Interval(0, 0.65, curve: Curves.easeInOut),
    ),
  );
  late final Animation<double> _markScale = Tween<double>(begin: 1, end: 1.14)
      .animate(CurvedAnimation(parent: _fade, curve: Curves.easeInCubic));

  final Stopwatch _clock = Stopwatch()..start();
  Timer? _minTimer;
  bool _minElapsed = false;
  Timer? _holdTimer;
  Timer? _capTimer;
  bool _booted = false;
  bool _fading = false;
  bool _gone = false;

  ThemeData? _day;
  ThemeData? _evening;

  bool get _reduced =>
      LowEndMode.enabled.value ||
      ui.PlatformDispatcher.instance.accessibilityFeatures.disableAnimations;

  @override
  void initState() {
    super.initState();
    StartupCover._active = true;
    StartupCover.covering.value = true;
    StartupCover._released.addListener(_maybeFade);
    _holdTimer = Timer(_holdCap, () => StartupCover._holdGaveUp.value = true);
    _capTimer = Timer(_capShow, StartupCover.release);
    _minTimer = Timer(_minShow, _onMinElapsed);
    widget.boot.then((_) {
      if (!mounted) return;
      // Low-end mode and reduced motion are known only once boot is done:
      // they get a much shorter splash.
      if (_reduced && !_minElapsed) {
        _minTimer?.cancel();
        final left = _minShowReduced - _clock.elapsed;
        if (left > Duration.zero) {
          _minTimer = Timer(left, _onMinElapsed);
        } else {
          _minElapsed = true;
        }
      }
      setState(() => _booted = true);
      _maybeFade();
    });
  }

  @override
  void dispose() {
    StartupCover._released.removeListener(_maybeFade);
    _minTimer?.cancel();
    _holdTimer?.cancel();
    _capTimer?.cancel();
    _fade.dispose();
    super.dispose();
  }

  void _onMinElapsed() {
    _minElapsed = true;
    _maybeFade();
  }

  /// Fades once the app has asked, and the splash has been up long enough.
  void _maybeFade() {
    if (!_booted || _fading || !_minElapsed || !StartupCover._released.value) {
      return;
    }
    _startFade();
  }

  void _startFade() {
    if (!mounted || _fading) return;
    _fading = true;
    _holdTimer?.cancel();
    _capTimer?.cancel();
    // Home's entrance begins here, so it arrives as the splash lifts.
    StartupCover.covering.value = false;
    _fade.duration = _reduced ? _fadeLengthReduced : _fadeLength;
    setState(() {});
    _fade.forward().whenComplete(() {
      if (mounted) setState(() => _gone = true);
      if (!StartupCover._revealed.isCompleted) StartupCover._revealed.complete();
    });
  }

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.ltr,
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (_booted)
            KeyedSubtree(key: const ValueKey('startup-app'), child: widget.app),
          if (!_gone)
            Positioned.fill(
              key: const ValueKey('startup-splash'),
              // Nothing underneath can be touched until the fade begins.
              child: IgnorePointer(ignoring: _fading, child: _splash(context)),
            ),
        ],
      ),
    );
  }

  Widget _splash(BuildContext context) {
    final evening = ref.watch(resolvedAppearanceProvider) == CruAppearance.evening;
    final colors = evening ? CruColors.evening : CruColors.day;
    final theme = evening
        ? (_evening ??= CruTheme.evening())
        : (_day ??= CruTheme.day());
    return MediaQuery.fromView(
      view: View.of(context),
      child: Theme(
        data: theme,
        child: AnnotatedRegion<SystemUiOverlayStyle>(
          value:
              (evening ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark)
                  .copyWith(
                    statusBarColor: Colors.transparent,
                    systemNavigationBarColor: Colors.transparent,
                    systemNavigationBarContrastEnforced: false,
                  ),
          child: RepaintBoundary(
            child: FadeTransition(
              opacity: _bgOpacity,
              child: ColoredBox(
                color: colors.canvas,
                child: Center(
                  child: Semantics(
                    label: 'Opening CruDoc',
                    child: ExcludeSemantics(
                      child: FadeTransition(
                        opacity: _markOpacity,
                        child: ScaleTransition(
                          scale: _markScale,
                          child: const _SplashMark(),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The Svayatta mark filling with ink, in two beats (full by about 1.4 s,
/// before the splash's minimum time is up), then waving gently until the
/// first screen is ready.
class _SplashMark extends StatefulWidget {
  const _SplashMark();

  @override
  State<_SplashMark> createState() => _SplashMarkState();
}

class _SplashMarkState extends State<_SplashMark>
    with SingleTickerProviderStateMixin {
  late final AnimationController _in = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 500),
  );
  late final Animation<double> _eased = CurvedAnimation(
    parent: _in,
    curve: Curves.easeOutCubic,
  );
  Timer? _first;
  Timer? _second;
  double _progress = 0;
  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    if (!onboardingMotionOn(context)) {
      // Reduced motion: the finished mark, simply there.
      _progress = 1;
      _in.value = 1;
      return;
    }
    _in.forward();
    _first = Timer(const Duration(milliseconds: 200), () {
      if (mounted) setState(() => _progress = 0.55);
    });
    _second = Timer(const Duration(milliseconds: 650), () {
      if (mounted) setState(() => _progress = 1);
    });
  }

  @override
  void dispose() {
    _first?.cancel();
    _second?.cancel();
    _in.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return FadeTransition(
      opacity: _eased,
      child: ScaleTransition(
        scale: Tween<double>(begin: 0.9, end: 1).animate(_eased),
        // Not a button here: a tap shouldn't spin it.
        child: IgnorePointer(child: SvayattaMark(progress: _progress, height: 96)),
      ),
    );
  }
}
