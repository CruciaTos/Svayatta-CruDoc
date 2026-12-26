import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:doctor_management_app/features/shell/components/upload_failure_notice.dart';
import 'package:doctor_management_app/features/advisor/presentation/advice_island_watcher.dart';
import 'package:doctor_management_app/core/services/standing_notice.dart';
import 'package:doctor_management_app/features/update/presentation/update_launcher.dart';
import 'package:doctor_management_app/features/todos/presentation/todo_reminder_watcher.dart';
import 'package:doctor_management_app/core/clinic/clinic_session.dart';
import 'package:doctor_management_app/core/layout/device_layout.dart';
import 'package:doctor_management_app/core/services/demo_session_service.dart';
import 'package:doctor_management_app/core/startup/startup_cover.dart';
import 'package:doctor_management_app/features/dashboard/data/providers/doctor_identity_provider.dart';
import 'package:doctor_management_app/features/dental/referrals/referral_network_watcher.dart';
import 'package:doctor_management_app/features/mobile/home_widgets.dart';
import 'package:doctor_management_app/features/mobile/mobile_shell.dart';
import 'package:doctor_management_app/features/onboarding/data/loyalty_card.dart';
import 'package:doctor_management_app/features/onboarding/presentation/onboarding_art.dart'
    show SvayattaMark;
import 'package:doctor_management_app/features/onboarding/presentation/onboarding_flow.dart';
import 'package:doctor_management_app/features/revenue/presentation/bank_sms_watcher.dart';
import 'package:doctor_management_app/features/revenue/presentation/collect_due_watcher.dart';
import 'package:doctor_management_app/features/revenue/presentation/online_payments_watcher.dart';
import 'package:doctor_management_app/features/shell/presentation/desktop_shell.dart';
import 'package:doctor_management_app/features/support/presentation/support_ticket_watcher.dart';
import 'package:doctor_management_app/features/team/presentation/clinic_invite_watcher.dart';
import 'package:doctor_management_app/features/tutorial/domain/tutorial_step.dart';
import 'package:doctor_management_app/features/tutorial/presentation/tutorial_gate.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';
import 'package:doctor_management_app/features/therapy/data/home_report_sync.dart';

/// Picks between the phone [MobileShell] and [DesktopShell] by device type
/// ([usesDesktopLayout]): phones get the phone layout, tablets (any
/// orientation) and PCs get the desktop one, scaled down below
/// [kDesktopLayoutMinWidth]. A new doctor (no specialty, never onboarded) sees
/// [OnboardingFlow] first. Clinic invites pop up over all of it
/// ([ClinicInviteWatcher]), referrals from other doctors are announced
/// ([ReferralNetworkWatcher]), and so is a resolved bug report or feedback
/// ([SupportTicketWatcher]).
class ResponsiveShell extends ConsumerStatefulWidget {
  const ResponsiveShell({super.key});

  @override
  ConsumerState<ResponsiveShell> createState() => _ResponsiveShellState();
}

class _ResponsiveShellState extends ConsumerState<ResponsiveShell> {
  bool _onboarded = false;

  /// Set once the flow is shown, so it stays up while its own save
  /// updates the profile (until the doctor taps Open CruDoc).
  bool _onboarding = false;
  bool _stampChecked = false;
  bool _revealScheduled = false;

  /// Joined a clinic, or someone a clinic added (they skip onboarding).
  static bool _isClinicMember(Map<String, dynamic>? profile) =>
      profile?['memberKind'] == 'doctor' || profile?['memberKind'] == 'staff';

  bool _needsOnboarding(Map<String, dynamic>? profile) {
    if (_onboarded || DemoSessionService.isDemoMode) return false;
    if (_onboarding) return true;
    // No profile yet (still being created, or unreachable): don't guess.
    if (profile == null || profile['onboarding'] != null) return false;
    if (_isClinicMember(profile)) return false;
    final specialty = (profile['specialty'] as String?)?.trim() ?? '';
    return specialty.isEmpty;
  }

  @override
  Widget build(BuildContext context) => ClinicInviteWatcher(
    // Joining from the pop-up (or the Join step) leaves onboarding.
    onJoined: () => setState(() {
      _onboarded = true;
      _stampChecked = true;
    }),
    // Referrals other doctors send arrive (and are announced) anywhere.
    child: ReferralNetworkWatcher(
      // A resolved bug report or feedback is announced anywhere too.
      child: SupportTicketWatcher(
        // To-do reminders are scheduled on every device.
        child: TodoReminderWatcher(
          // The one quiet "today at the clinic" card (Android).
          child: StandingNoticeWatcher(
            // Urgent suggestions are announced in the island.
            child: AdviceIslandWatcher(
              // Online payments reach the bill and Revenue from anywhere.
              child: OnlinePaymentsWatcher(
                // Bank SMS kept while the collect screen was closed.
                child: BankSmsWatcher(
                  // New GitHub releases are offered on Windows and Android.
                  // A file that gives up uploading is said once.
                  child: UploadFailureNotice(
                    child: UpdateLauncher(
                      // A finished visit still to be paid for is followed up.
                      child: CollectDueWatcher(
                        // What patients marked on their exercise page.
                        child: HomeReportWatcher(child: _content(context)),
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

  Widget _content(BuildContext context) {
    final profileAsync = ref.watch(doctorProfileProvider);
    // Loading or offline: open the app rather than block on the profile.
    if (profileAsync.hasValue) {
      final profile = profileAsync.value;
      if (_needsOnboarding(profile)) {
        return _onboardingFlow(profile);
      }
      // Doctors who joined before the loyalty card get their first stamp
      // on entering. The card is the clinic owner's, not their team's.
      if (!_stampChecked && !DemoSessionService.isDemoMode) {
        _stampChecked = true;
        if (profile != null &&
            profile['loyalty'] == null &&
            !_isClinicMember(profile)) {
          LoyaltyService.stampThisMonth().catchError((_) => null);
        }
      }
    }
    // Open the app once it knows which clinic this person works in, and
    // rebuild every screen when that changes (joining a clinic).
    final access = ref.watch(clinicAccessProvider).value;
    final signedIn =
        !DemoSessionService.isDemoMode &&
        FirebaseAuth.instance.currentUser != null;
    if (access == null && signedIn) return _loading(context);
    // At startup the opening splash covers all of this. The dashboard is built
    // under it only once the local data is open, so its first build and first
    // queries never race the database opening; it is then given a moment to
    // settle before the splash fades away over it.
    return ListenableBuilder(
      listenable: StartupCover.gate,
      builder: (context, _) {
        if (signedIn && !StartupCover.firstScreenMayBuild) {
          return _loading(context);
        }
        _revealWhenSettled();
        return KeyedSubtree(
          key: ValueKey(access?.clinicId),
          // Feeds the phone's home-screen widgets and answers their taps.
          child: HomeWidgetsHost(
            // The first-run tour, separately per layout.
            child: usesDesktopLayout(context)
                ? const TutorialGate(
                    key: ValueKey(TutorialPlatform.desktop),
                    platform: TutorialPlatform.desktop,
                    child: DesktopShell(),
                  )
                : const TutorialGate(
                    key: ValueKey(TutorialPlatform.mobile),
                    platform: TutorialPlatform.mobile,
                    child: MobileShell(),
                  ),
          ),
        );
      },
    );
  }

  /// Tells the opening splash the first screen is up, after a few frames and
  /// a short pause for its first data. Once only.
  void _revealWhenSettled() {
    if (_revealScheduled || !StartupCover.covering.value) return;
    _revealScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      Timer(const Duration(milliseconds: 400), StartupCover.release);
    });
  }

  Widget _onboardingFlow(Map<String, dynamic>? profile) {
    _onboarding = true;
    _revealWhenSettled();
    return OnboardingFlow(
      initialName: switch (profile?['displayName']) {
        final String n when n != 'Doctor' => n,
        _ => null,
      },
      onDone: () => setState(() {
        _onboarded = true;
        _stampChecked = true;
      }),
    );
  }

  /// Waiting for the clinic (or, at startup, for the local data). Under the
  /// opening splash it is just the canvas; after a sign-in, where there is no
  /// splash, it is the same Svayatta mark, so waiting looks like the app.
  Widget _loading(BuildContext context) => Scaffold(
    backgroundColor: context.cru.canvas,
    body: StartupCover.covering.value
        ? const SizedBox.expand()
        : const Center(
            child: ExcludeSemantics(
              child: IgnorePointer(
                child: SvayattaMark(progress: 1, height: 72),
              ),
            ),
          ),
  );
}
