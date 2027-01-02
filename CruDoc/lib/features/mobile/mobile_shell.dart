import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:doctor_management_app/core/services/feature_usage_service.dart';
import 'package:doctor_management_app/core/services/low_end_mode.dart';
import 'package:doctor_management_app/core/startup/startup_cover.dart';
import 'package:doctor_management_app/features/mobile/mobile_schedule_backdrop.dart';
import 'package:doctor_management_app/core/utils/doctor_feature_guard.dart';
import 'package:doctor_management_app/features/dashboard/data/providers/dashboard_providers.dart';
import 'package:doctor_management_app/features/dental/records/dental_records_repo.dart';
import 'package:doctor_management_app/features/inventory/presentation/inventory_alert_listener.dart';
import 'package:doctor_management_app/features/mobile/mobile_backdrop.dart';
import 'package:doctor_management_app/features/mobile/mobile_entrance.dart';
import 'package:doctor_management_app/features/mobile/mobile_home.dart';
import 'package:doctor_management_app/features/mobile/mobile_kit.dart';
import 'package:doctor_management_app/features/mobile/mobile_more.dart';
import 'package:doctor_management_app/features/mobile/mobile_nav_bar.dart';
import 'package:doctor_management_app/features/mobile/mobile_patients.dart';
import 'package:doctor_management_app/features/mobile/mobile_schedule.dart';
import 'package:doctor_management_app/features/mobile/mobile_tasks.dart';
import 'package:doctor_management_app/features/shell/components/mobile_feature_disabled_view.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';
import 'package:doctor_management_app/shared/widgets/search_lift.dart';
import 'package:doctor_management_app/core/clinic/clinic_session.dart';
import 'package:doctor_management_app/core/clinic/clinic_tabs.dart';
import 'package:doctor_management_app/features/team/presentation/not_available_view.dart';
import 'package:doctor_management_app/features/tutorial/presentation/tutorial_target.dart';

/// The phone app: five tabs that swipe sideways, the floating ink-blue
/// nav, and (from the app root) the island at the top.
class MobileShell extends ConsumerStatefulWidget {
  const MobileShell({super.key});

  @override
  ConsumerState<MobileShell> createState() => _MobileShellState();
}

class _MobileShellState extends ConsumerState<MobileShell> {
  late final _pages = PageController()..addListener(_checkBar);

  // Keeps the tabs' state when Low-end mode swaps the fade on or off.
  final _tabsKey = GlobalKey();

  /// Created once so rebuilds don't resubscribe to Firestore.
  final Stream<List<String>> _enabledModules =
      DoctorFeatureGuard.watchEnabledModules();

  int _index = MobileTab.home;

  /// How many tabs either side of the open one are built. None at first, so
  /// the app opens as light as it can; then the others one at a time while
  /// nothing moves, so no tab is built during its first slide.
  int _near = 0;
  Timer? _warm;

  /// The tabs scrolled up under the status bar, and whether one of them is
  /// on screen.
  final _scrolled = <int>{};
  final _underBar = ValueNotifier<bool>(false);

  static const _items = [
    // Same glyphs as the desktop sidebar, so both feel like one app.
    MobileNavItem(
      'Home',
      CruIcons.dashboard,
      tutorialTarget: TutorialTarget.navHome,
    ),
    MobileNavItem(
      'Schedule',
      CruIcons.calendar,
      tutorialTarget: TutorialTarget.navSchedule,
    ),
    MobileNavItem(
      'Patients',
      CruIcons.patients,
      tutorialTarget: TutorialTarget.navPatients,
    ),
    MobileNavItem(
      'Tasks',
      RecIcons.checklist,
      tutorialTarget: TutorialTarget.navTasks,
    ),
    MobileNavItem(
      'More',
      CruIcons.more,
      tutorialTarget: TutorialTarget.navMore,
    ),
  ];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      ref.read(mobileTabSwitcherProvider.notifier).state = (tab) {
        if (mounted) _goTo(tab);
      };
      _warmLater(const Duration(milliseconds: 1500));
    });
  }

  void _warmLater(Duration wait) => _warm = Timer(wait, () {
    if (!mounted) return;
    final busy =
        StartupCover.covering.value ||
        !_pages.hasClients ||
        _pages.position.isScrollingNotifier.value ||
        !(ModalRoute.isCurrentOf(context) ?? true);
    if (!busy) setState(() => _near++);
    if (_near < MobileTab.count - 1) {
      _warmLater(const Duration(milliseconds: 500));
    }
  });

  void _onTabScroll(int tab, ScrollMetrics m) {
    if (m.axis != Axis.vertical) return;
    if (m.extentBefore > 0.5 ? _scrolled.add(tab) : _scrolled.remove(tab)) {
      _checkBar();
    }
  }

  void _checkBar() {
    final page = _pages.hasClients
        ? _pages.page ?? _index.toDouble()
        : _index.toDouble();
    _underBar.value = _scrolled.any((t) => (t - page).abs() < 1);
  }

  @override
  void dispose() {
    _warm?.cancel();
    _pages.dispose();
    _underBar.dispose();
    super.dispose();
  }

  void _goTo(int tab) {
    if (!_pages.hasClients) return;
    _pages.animateToPage(
      tab.clamp(0, MobileTab.count - 1),
      duration: const Duration(milliseconds: 340),
      curve: Curves.easeOutCubic,
    );
  }

  Widget _tab(int index, List<String> modules) {
    final (moduleKeys, title, icon) = switch (index) {
      MobileTab.schedule => (
        const ['appointments', 'queue'],
        'Schedule',
        PhosphorIconsRegular.calendarBlank,
      ),
      MobileTab.patients => (
        const ['patients'],
        'Patient Records',
        PhosphorIconsRegular.usersThree,
      ),
      // Tasks gathers what this person has; each source is gated inside.
      _ => (const <String>[], '', PhosphorIconsRegular.squaresFour),
    };
    final access = ref.watch(clinicAccessProvider).value;
    if (!clinicAllowsMobileTab(access, index)) {
      return NotAvailableView(
        featureTitle: title,
        inPlan: true,
        onBackToDashboard: () => _goTo(MobileTab.home),
      );
    }
    final enabled =
        moduleKeys.isEmpty ||
        moduleKeys.any((k) => DoctorFeatureGuard.isEnabled(modules, k));
    if (!enabled) {
      if (access != null && !access.isOwner) {
        return NotAvailableView(
          featureTitle: title,
          inPlan: false,
          onBackToDashboard: () => _goTo(MobileTab.home),
        );
      }
      return MobileFeatureDisabledView(
        featureTitle: title,
        icon: icon,
        onBackToDashboard: () => _goTo(MobileTab.home),
      );
    }
    // Home, Tasks and More show only what this person's role allows.
    if (access != null) {
      modules = [
        for (final m in modules)
          if (access.allowsModule(m)) m,
      ];
    }
    return switch (index) {
      MobileTab.home => MobileHomeScreen(enabledModules: modules),
      MobileTab.schedule => MobileScheduleScreen(enabledModules: modules),
      MobileTab.patients => const MobilePatientsScreen(),
      MobileTab.tasks => MobileTasksScreen(enabledModules: modules),
      _ => MobileMoreScreen(enabledModules: modules),
    };
  }

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    final waiting = ref.watch(waitingNowCountProvider);
    // Remembers the day's times from now on, before Schedule first opens.
    ref.watch(scheduleSeenProvider);
    // More showing Revenue in place: Back closes Revenue first.
    final revenueOpen =
        _index == MobileTab.more && ref.watch(mobileRevenueOpenProvider);
    // Light status bar icons on a dark top (Evening, and the dark Day
    // looks), dark ones on a light Day top.
    final darkTop = c.isEvening || kMobileDayLook.darkHeader;
    // The opening animation, once per mount of the shell.
    return MobileEntrance(
      child: AnnotatedRegion<SystemUiOverlayStyle>(
        value:
            (darkTop ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark)
                .copyWith(
                  statusBarColor: Colors.transparent,
                  systemNavigationBarColor: Colors.transparent,
                  systemNavigationBarContrastEnforced: false,
                ),
        // Back on another tab returns Home before it leaves the app.
        child: ValueListenableBuilder<SearchLiftState?>(
          valueListenable: SearchLift.open,
          builder: (context, search, shellChild) => PopScope(
            canPop: _index == MobileTab.home && !revenueOpen && search == null,
            onPopInvokedWithResult: (didPop, _) {
              if (didPop) return;
              // An open search closes first; back never leaves the page then.
              if (search != null) {
                search.cancel();
                return;
              }
              final revenue = ref.read(mobileRevenueOpenProvider.notifier);
              if (_index == MobileTab.more && revenue.state) {
                revenue.state = false;
                return;
              }
              _goTo(MobileTab.home);
            },
            child: shellChild!,
          ),
          child: InventoryAlertListener(
            child: Scaffold(
              backgroundColor: c.canvas,
              extendBody: true,
              resizeToAvoidBottomInset: false,
              body: StreamBuilder<List<String>>(
                stream: _enabledModules,
                builder: (context, snapshot) {
                  final modules =
                      snapshot.data ?? DoctorFeatureGuard.offlineFallback;
                  // Touches feed the Day dots (a tap's shockwave, a
                  // hold's halo, a drag's trail); they only listen.
                  final fx = MobileDotsFx.instance;
                  return Listener(
                    behavior: HitTestBehavior.translucent,
                    onPointerDown: fx.down,
                    onPointerMove: fx.move,
                    onPointerUp: fx.up,
                    onPointerCancel: fx.cancel,
                    child: Stack(
                      children: [
                        Positioned.fill(child: MobileBackdrop(pages: _pages)),
                        // Schedule's blue, outside the status-bar fade below.
                        Positioned.fill(
                          child: MobileScheduleBackdrop(
                            pages: _pages,
                            index: _index,
                          ),
                        ),
                        // Content fades out as it scrolls up under the status
                        // bar, so text never runs into the clock or island.
                        ValueListenableBuilder<bool>(
                          valueListenable: LowEndMode.enabled,
                          // Low-end mode skips the fade (an offscreen layer
                          // and a shader every frame); the keyed child keeps
                          // the tabs' state when it flips.
                          builder: (context, lowEnd, tabs) => lowEnd
                              ? tabs!
                              : _TopFade(
                                  on: _underBar,
                                  shaderCallback: (rect) {
                                    final top = MediaQuery.paddingOf(
                                      context,
                                    ).top;
                                    double at(double y) =>
                                        (y / rect.height).clamp(0.0, 1.0);
                                    return LinearGradient(
                                      begin: Alignment.topCenter,
                                      end: Alignment.bottomCenter,
                                      colors: const [
                                        Colors.transparent,
                                        Colors.transparent,
                                        Colors.black,
                                      ],
                                      stops: [0, at(top - 6), at(top + 10)],
                                    ).createShader(rect);
                                  },
                                  child: tabs,
                                ),
                          child: KeyedSubtree(
                            key: _tabsKey,
                            child: MobileTabSurface(
                              child: PageView.builder(
                                controller: _pages,
                                allowImplicitScrolling: _near > 0,
                                scrollCacheExtent: ScrollCacheExtent.viewport(
                                  _near.toDouble(),
                                ),
                                // Revenue (inside More) holds the screen: no
                                // swiping to other tabs until it closes.
                                physics: revenueOpen
                                    ? const NeverScrollableScrollPhysics()
                                    : null,
                                itemCount: MobileTab.count,
                                onPageChanged: (i) {
                                  setState(() => _index = i);
                                  FeatureUsageService.log(
                                    const [
                                      'Home',
                                      'Schedule',
                                      'Patients',
                                      'Tasks',
                                      'More',
                                    ][i],
                                  );
                                  ref
                                          .read(
                                            mobileCurrentTabProvider.notifier,
                                          )
                                          .state =
                                      i;
                                  FocusManager.instance.primaryFocus?.unfocus();
                                },
                                itemBuilder: (context, i) => MobileKeepAlive(
                                  // A search field rises to the top; the
                                  // keyboard overlays this scaffold, so
                                  // the page makes room for it.
                                  child: SearchLift(
                                    top:
                                        MediaQuery.paddingOf(context).top +
                                        CruSpace.s16,
                                    avoidKeyboard: true,
                                    handleBack: false,
                                    child: _TabScroll(
                                      onScroll: (m) => _onTabScroll(i, m),
                                      child: _tab(i, modules),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                        MobileNavBlur(visible: !revenueOpen),
                        Positioned(
                          left: MobileMetrics.gutter,
                          right: MobileMetrics.gutter,
                          bottom: MobileMetrics.navBottom(context),
                          // The nav slides away while Revenue is open.
                          child: IgnorePointer(
                            ignoring: revenueOpen,
                            child: AnimatedSlide(
                              offset: revenueOpen
                                  ? const Offset(0, 1.6)
                                  : Offset.zero,
                              duration: CruMotion.of(
                                context,
                                CruMotion.standard,
                              ),
                              curve: CruMotion.curve,
                              // The tour points here for hold-to-talk.
                              child: TutorialAnchor(
                                target: TutorialTarget.voiceNav,
                                shape: TutorialShape.stadium,
                                // Last and from below: it is the
                                // bottom of the screen.
                                child: MobileEntranceItem(
                                  order: 6,
                                  child: MobileNavBar(
                                    controller: _pages,
                                    items: _items,
                                    badges: {MobileTab.schedule: waiting},
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Tells how far the page inside is scrolled, from the start and whenever it
/// moves. Lists inside that page do not count.
class _TabScroll extends StatelessWidget {
  const _TabScroll({required this.onScroll, required this.child});

  final ValueChanged<ScrollMetrics> onScroll;
  final Widget child;

  @override
  Widget build(BuildContext context) =>
      NotificationListener<ScrollMetricsNotification>(
        onNotification: (n) {
          if (n.depth == 0) onScroll(n.metrics);
          return false;
        },
        child: NotificationListener<ScrollUpdateNotification>(
          onNotification: (n) {
            if (n.depth == 0) onScroll(n.metrics);
            return false;
          },
          child: child,
        ),
      );
}

/// A mask over the whole screen costs a second screen's worth of drawing in
/// every frame. This one is only there while [on]: with nothing scrolled up
/// to the clock there is nothing to fade.
class _TopFade extends SingleChildRenderObjectWidget {
  const _TopFade({
    required this.on,
    required this.shaderCallback,
    required super.child,
  });

  final ValueNotifier<bool> on;
  final ShaderCallback shaderCallback;

  @override
  _RenderTopFade createRenderObject(BuildContext context) =>
      _RenderTopFade(on: on, shaderCallback: shaderCallback);

  @override
  void updateRenderObject(BuildContext context, _RenderTopFade renderObject) =>
      renderObject.shaderCallback = shaderCallback;
}

class _RenderTopFade extends RenderShaderMask {
  _RenderTopFade({required this.on, required super.shaderCallback})
    : super(blendMode: BlendMode.dstIn);

  final ValueNotifier<bool> on;

  void _onChanged() {
    markNeedsCompositingBitsUpdate();
    markNeedsPaint();
  }

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    on.addListener(_onChanged);
  }

  @override
  void detach() {
    on.removeListener(_onChanged);
    super.detach();
  }

  @override
  bool get alwaysNeedsCompositing => on.value && super.alwaysNeedsCompositing;

  @override
  void paint(PaintingContext context, Offset offset) {
    if (on.value) return super.paint(context, offset);
    layer = null;
    if (child case final child?) context.paintChild(child, offset);
  }
}
