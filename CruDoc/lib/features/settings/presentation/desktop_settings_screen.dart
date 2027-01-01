import 'package:doctor_management_app/features/app_lock/app_lock_controller.dart';
import 'package:doctor_management_app/features/app_lock/app_lock_row.dart';
import 'package:doctor_management_app/core/config/money_tracking.dart';
import 'package:doctor_management_app/core/ui/cru_route.dart';
import 'package:doctor_management_app/core/utils/app_notice.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart' hide Dialog, showDialog;
import 'package:doctor_management_app/core/ui/pop_from_below.dart';
import 'package:doctor_management_app/core/people/crudoc_id.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import 'package:doctor_management_app/features/dental/domain/tooth_numbering.dart';
import 'package:doctor_management_app/features/dental/presentation/dental_features_picker.dart';
import 'package:doctor_management_app/features/dental/specialties/pedo/large_mode.dart';
import 'package:doctor_management_app/features/radiology/presentation/radiology_settings_section.dart';
import 'package:doctor_management_app/core/clinic/clinic_permission.dart';
import 'package:doctor_management_app/core/clinic/clinic_session.dart';
import 'package:doctor_management_app/features/dashboard/presentation/dashboard_actions.dart';
import 'package:doctor_management_app/features/mobile/mobile_kit.dart'
    show MobileSheetAction, showMobileActionSheet;
import 'package:doctor_management_app/features/mobile/mobile_more.dart';
import 'package:doctor_management_app/features/shell/components/cru_sidebar.dart';
import 'package:doctor_management_app/core/models/device_session.dart';
import 'package:doctor_management_app/core/providers/specialty_provider.dart';
import 'package:doctor_management_app/core/services/auth_providers.dart';
import 'package:doctor_management_app/core/services/auth_service.dart';
import 'package:doctor_management_app/core/services/device_session_service.dart';
import 'package:doctor_management_app/core/services/home_widget_channel.dart';
import 'package:doctor_management_app/core/update/models/app_release.dart';
import 'package:doctor_management_app/features/update/presentation/update_progress_sheet.dart';
import 'package:doctor_management_app/core/update/models/update_check_result.dart';
import 'package:doctor_management_app/core/utils/device_info_helper.dart';
import 'package:doctor_management_app/core/utils/doctor_profile_helper.dart';
import 'package:doctor_management_app/features/dashboard/data/providers/doctor_identity_provider.dart';
import 'package:doctor_management_app/features/messaging/data/providers/gmail_auth_providers.dart';
import 'package:doctor_management_app/features/calendar_sync/calendar_sync_providers.dart';
import 'package:doctor_management_app/features/calendar_sync/calendar_sync_service.dart';
import 'package:doctor_management_app/features/calendar_sync/connect_calendar_sheet.dart';
import 'package:doctor_management_app/features/campaigns/presentation/reminders_panel.dart';
import 'package:doctor_management_app/features/onboarding/presentation/doctor_loyalty_card.dart';
import 'package:doctor_management_app/features/subscription/data/doctor_subscription_service.dart';
import 'package:doctor_management_app/features/subscription/presentation/subscription_billing_page.dart';
import 'package:doctor_management_app/features/settings/data/appearance_preferences.dart';
import 'package:doctor_management_app/features/settings/data/appearance_provider.dart';
import 'package:doctor_management_app/features/settings/presentation/import_export_section.dart';
import 'package:doctor_management_app/features/settings/presentation/storage_section.dart';
import 'package:doctor_management_app/features/settings/presentation/call_forwarding_section.dart';
import 'package:doctor_management_app/features/files/presentation/nearby_sharing_settings.dart';
import 'package:doctor_management_app/features/team/presentation/team_and_invites_section.dart';
import 'package:doctor_management_app/features/team/presentation/team_section.dart';
import 'package:doctor_management_app/features/tutorial/domain/tutorial_step.dart';
import 'package:doctor_management_app/features/tutorial/presentation/tutorial_controller.dart';
import 'package:doctor_management_app/features/tutorial/presentation/tutorial_target.dart';
import 'package:doctor_management_app/features/update/controllers/update_controller.dart';
import 'package:doctor_management_app/core/widgets/legal_links_row.dart';
import 'package:doctor_management_app/features/settings/presentation/delete_account_dialog.dart';
import 'package:doctor_management_app/features/settings/presentation/documents/documents_settings_section.dart';
import 'package:doctor_management_app/features/settings/presentation/ai_assistance_section.dart';
import 'package:doctor_management_app/features/settings/presentation/note_headings_section.dart';
import 'package:doctor_management_app/features/settings/presentation/online_payments_section.dart';
import 'package:doctor_management_app/features/settings/presentation/receive_money_section.dart';
import 'package:doctor_management_app/features/settings/presentation/settings_kit.dart';
import 'package:doctor_management_app/features/devices/device_folders.dart';
import 'package:doctor_management_app/features/devices/presentation/devices_dialog.dart';
import 'package:doctor_management_app/features/advisor/presentation/hours_editor.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';
import 'package:doctor_management_app/features/queue/data/provider/queue_providers.dart';

/// The Settings sections, in sidebar order. Every entry does something
/// real: nothing here is a placeholder switch.
enum SettingsSection {
  profile('Profile', TileTone.people),
  plan('Plan & billing', TileTone.money),

  /// The clinic's own Razorpay account. Owner only.
  onlinePayments('Online payments', TileTone.money),

  /// The clinic's UPI ID and bank account, and their QR codes.
  receiveMoney('Receive money', TileTone.money),
  clinic('Clinic & documents', TileTone.papers),

  /// When the clinic sees patients.
  workingHours('Working hours', TileTone.people),

  /// Everyone: their own invites; the clinic's team for those who manage it.
  team('Team & invites', TileTone.people),

  /// Someone working in another person's clinic.
  myFeatures('My features', TileTone.papers),

  accounts('Accounts & devices', TileTone.people),
  appearance('Appearance', TileTone.papers),

  /// The headings offered in the patient note.
  noteHeadings('Note headings', TileTone.papers),

  /// AI assistance features, dictation, intelligence tools & safety.
  aiAssistance('AI assistance', TileTone.ai),

  /// Bring patients in from Excel or CSV; take them out as a file.
  importExport('Import & export', TileTone.files),

  /// Not on the web, which keeps nothing on the device.
  storage('Storage', TileTone.files),

  /// Automatic appointment reminders and recalls: what goes out, which
  /// channel goes first, the email wording and what was sent. The server
  /// is the sender, so this is the whole of the clinic-side control.
  reminders('Reminders & recalls', TileTone.messages),

  /// Forwards the doctor's number to the clinic's AI receptionist. People
  /// who may use the AI ('ai'), which is also what the line's rules ask.
  callForwarding('Call forwarding', TileTone.messages),

  /// Dentists and dental specialists only.
  dental('Dental', TileTone.body),

  /// Oral & Maxillofacial Radiologists only.
  radiology('Radiology', TileTone.files),
  about('About CruDoc', TileTone.papers);

  const SettingsSection(this.label, this.tone);
  final String label;
  final TileTone tone;
}

/// Whether [s] is listed for the signed-in person (desktop and phone).
bool showSettingsSection(WidgetRef ref, SettingsSection s) {
  final access = ref.watch(clinicAccessProvider).value;
  final isOwner = access == null || access.isOwner;
  return switch (s) {
    SettingsSection.plan => access == null || access.isOwner,
    SettingsSection.onlinePayments =>
      autoMoneyTracking && (access == null || access.isOwner),
    // The permission the clinic document settings are saved under.
    SettingsSection.receiveMoney =>
      access == null || access.can(ClinicPermission.settings),
    SettingsSection.radiology => ref.watch(hasDentalRadiologyProvider),
    SettingsSection.dental =>
      ref.watch(isDentalProvider) &&
          (access == null || access.can(ClinicPermission.clinicalView)),
    // Clinic & documents moved to the Documents page in the sidebar.
    SettingsSection.clinic => false,
    SettingsSection.myFeatures => !isOwner,
    SettingsSection.noteHeadings =>
      access == null || access.can(ClinicPermission.clinicalView),
    SettingsSection.storage => !kIsWeb,
    SettingsSection.importExport =>
      access == null || access.can(ClinicPermission.patientsEdit),
    // The clinic's own automatic messages: the owner decides what goes out.
    SettingsSection.reminders => isOwner,
    // Forwards calls to the AI receptionist: the AI Calling module.
    SettingsSection.callForwarding =>
      (access == null || access.can(ClinicPermission.ai)) &&
          ref.watch(isAiCallingFeatureEnabledProvider),
    SettingsSection.aiAssistance =>
      access == null || access.can(ClinicPermission.ai),
    _ => true,
  };
}

/// The open section. The account menu sets it ("Profile" opens Profile).
final settingsSectionProvider = StateProvider<SettingsSection>(
  (ref) => SettingsSection.profile,
);

/// Width of the section list.
const double _kNavWidth = 248;

/// Section content never gets wider than this, so fields stay readable.
const double _kContentMaxWidth = 760;

/// The Settings tab, inside the desktop shell: a section list on the left
/// and the open section's cards on the right. Built on the Calm Clinical
/// tokens, so it follows Day / Evening. Pads itself like the other
/// redesigned screens.
class DesktopSettingsScreen extends ConsumerWidget {
  const DesktopSettingsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.cru;
    // Shared with the dashboard: one subscription to the profile document.
    final user = ref.watch(authStateProvider).value;
    final profile = ref.watch(doctorProfileProvider).value;
    final section = ref.watch(settingsSectionProvider);
    final width = MediaQuery.sizeOf(context).width;
    final padding = width < CruBreakpoint.compact
        ? CruSpace.mainPaddingCompact
        : CruSpace.mainPadding;

    final name = DoctorProfileHelper.formatDoctorName(user, profile);
    final email = user?.email;
    Widget body(SettingsSection section) => switch (section) {
      SettingsSection.profile => _ProfileSection(user: user, profile: profile),
      SettingsSection.plan => const _PlanSection(),
      SettingsSection.onlinePayments => const OnlinePaymentsSection(),
      SettingsSection.receiveMoney => const ReceiveMoneySection(),
      SettingsSection.clinic => const DocumentsSettingsSection(),
      SettingsSection.workingHours => const WorkingHoursSettingsSection(),
      SettingsSection.team => const TeamAndInvitesSection(),
      SettingsSection.myFeatures => const MyFeaturesSection(),
      SettingsSection.accounts => _AccountsDevicesSection(user: user),
      SettingsSection.appearance => const _AppearanceSection(),
      SettingsSection.noteHeadings => const NoteHeadingsSection(),
      SettingsSection.importExport => const ImportExportSection(),
      SettingsSection.storage => const StorageSection(),
      SettingsSection.reminders => const RemindersPanel(),
      SettingsSection.callForwarding => const CallForwardingSection(),
      SettingsSection.dental => const _DentalSection(),
      SettingsSection.radiology => const RadSettingsSection(),
      SettingsSection.aiAssistance => const AiAssistanceSection(),
      SettingsSection.about => const _AboutSection(),
    };
    if (cruIsPhone(context)) {
      // Phone: one section per page (the phone lists them in More).
      return SingleChildScrollView(
        padding: CruSpace.mainPaddingPhone,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Semantics(
              header: true,
              child: Text(
                section.label,
                style: CruType.largeTitle.copyWith(fontSize: 28).tint(c.label),
              ),
            ),
            const SizedBox(height: CruSpace.s16),
            body(section),
            const SizedBox(height: CruSpace.s24),
            const Center(child: LegalLinksRow()),
            const SizedBox(height: CruSpace.s16),
          ],
        ),
      );
    }
    return Padding(
      padding: padding,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Semantics(
            header: true,
            child: Text('Settings', style: CruType.largeTitle.tint(c.label)),
          ),
          const SizedBox(height: CruSpace.s2),
          Text(
            [name, if (email != null && email.isNotEmpty) email].join(' · '),
            style: CruType.text.tint(c.accentText),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          const SizedBox(height: CruSpace.cardGap),
          Expanded(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  width: _kNavWidth,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      TutorialAnchor(
                        target: TutorialTarget.settingsSections,
                        radius: CruRadius.card,
                        child: _SectionList(
                          sections: [
                            for (final s in SettingsSection.values)
                              if (showSettingsSection(ref, s)) s,
                          ],
                          selected: section,
                          onSelect: (s) =>
                              ref.read(settingsSectionProvider.notifier).state =
                                  s,
                        ),
                      ),
                      const SizedBox(height: CruSpace.s16),
                      const Center(child: LegalLinksRow()),
                    ],
                  ),
                ),
                const SizedBox(width: CruSpace.cardGap),
                Expanded(
                  child: SingleChildScrollView(
                    child: Align(
                      alignment: Alignment.topLeft,
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(
                          maxWidth: _kContentMaxWidth,
                        ),
                        child: AnimatedSwitcher(
                          duration: CruMotion.of(context, CruMotion.fast),
                          switchInCurve: CruMotion.curve,
                          switchOutCurve: CruMotion.curve,
                          layoutBuilder: (current, previous) => Stack(
                            alignment: Alignment.topLeft,
                            children: [...previous, ?current],
                          ),
                          child: KeyedSubtree(
                            key: ValueKey(section),
                            child: body(section),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

// =============================================================================
// SECTION LIST
// =============================================================================

class _SectionList extends StatelessWidget {
  const _SectionList({
    required this.sections,
    required this.selected,
    required this.onSelect,
  });

  final List<SettingsSection> sections;
  final SettingsSection selected;
  final ValueChanged<SettingsSection> onSelect;

  @override
  Widget build(BuildContext context) {
    return CruCard(
      semanticLabel: 'Settings sections',
      padding: const EdgeInsets.all(CruSpace.s8),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final s in sections)
            _SectionItem(
              section: s,
              selected: s == selected,
              onTap: () => onSelect(s),
            ),
        ],
      ),
    );
  }
}

class _SectionItem extends StatelessWidget {
  const _SectionItem({
    required this.section,
    required this.selected,
    required this.onTap,
  });

  final SettingsSection section;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    return Semantics(
      selected: selected,
      child: CruPressable(
        onTap: onTap,
        semanticLabel: section.label,
        scaleOnPress: false,
        builder: (context, hovered) => AnimatedContainer(
          duration: CruMotion.of(context, CruMotion.fast),
          curve: CruMotion.curve,
          height: CruSize.navItem,
          padding: const EdgeInsets.symmetric(horizontal: CruSpace.s12),
          decoration: ShapeDecoration(
            color: selected
                ? c.inset
                : (hovered ? c.hoverFill : c.inset.withValues(alpha: 0)),
            shape: cruShape(CruRadius.control),
          ),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  section.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: (selected ? CruType.nav.w600 : CruType.nav).tint(
                    c.label,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// =============================================================================
// SHARED PIECES
// =============================================================================

/// Cards stacked with the standard gap.
class _Stack extends StatelessWidget {
  const _Stack(this.children);

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var i = 0; i < children.length; i++) ...[
          if (i > 0) const SizedBox(height: CruSpace.cardGap),
          children[i],
        ],
      ],
    );
  }
}

void _toast(BuildContext context, String message) {
  final c = context.cru;
  ScaffoldMessenger.of(context).showIsland(
    SnackBar(
      content: Text(message, style: CruType.text.tint(c.surface)),
      backgroundColor: c.label,
      behavior: SnackBarBehavior.floating,
      shape: cruShape(CruRadius.control),
      margin: const EdgeInsets.all(CruSpace.s16),
      duration: const Duration(seconds: 3),
    ),
  );
}

/// A small token dialog: title, one paragraph, Keep / confirm.
Future<bool> _confirm(
  BuildContext context, {
  required String title,
  required String message,
  required String confirmLabel,
}) async {
  final result = await showDialog<bool>(
    context: context,
    builder: (ctx) {
      final c = ctx.cru;
      return Dialog(
        backgroundColor: c.surface,
        surfaceTintColor: c.surface.withValues(alpha: 0),
        shape: cruShape(CruRadius.card),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: CruSize.dialog),
          child: Padding(
            padding: const EdgeInsets.all(CruSpace.s24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: CruType.headline.tint(c.label)),
                const SizedBox(height: CruSpace.s8),
                Text(message, style: CruType.text.tint(c.label2)),
                const SizedBox(height: CruSpace.s24),
                Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    CruButton(
                      label: 'Cancel',
                      kind: CruButtonKind.inset,
                      onPressed: () => Navigator.of(ctx).pop(false),
                    ),
                    const SizedBox(width: CruSpace.s10),
                    CruButton(
                      label: confirmLabel,
                      onPressed: () => Navigator.of(ctx).pop(true),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      );
    },
  );
  return result ?? false;
}

// =============================================================================
// PROFILE
// =============================================================================

class _ProfileSection extends ConsumerStatefulWidget {
  const _ProfileSection({required this.user, required this.profile});

  final User? user;
  final Map<String, dynamic>? profile;

  @override
  ConsumerState<_ProfileSection> createState() => _ProfileSectionState();
}

class _ProfileSectionState extends ConsumerState<_ProfileSection> {
  Future<void> _sendPasswordReset(String email) async {
    try {
      await FirebaseAuth.instance.sendPasswordResetEmail(email: email);
      if (mounted) _toast(context, 'Password reset link sent to $email.');
    } catch (e) {
      if (mounted) _toast(context, 'Could not send the reset link: $e');
    }
  }

  Future<void> _signOut() async {
    final ok = await _confirm(
      context,
      title: 'Sign out of CruDoc?',
      message: 'You will need to sign in again on this computer.',
      confirmLabel: 'Sign out',
    );
    if (!ok) return;
    try {
      await AuthService().signOut();
    } catch (_) {}
    if (mounted) context.go('/auth');
  }

  Future<void> _deleteAccount() async {
    final deleted = await showDeleteAccountDialog(context, ref);
    if (deleted && mounted) {
      context.go('/auth');
    }
  }

  @override
  Widget build(BuildContext context) {
    final user = widget.user;
    final specialty = ref.watch(activeDoctorSpecialtyProvider).value;
    final providers =
        user?.providerData.map((p) => p.providerId).toSet() ?? const {};
    final email = user?.email;
    final canResetPassword =
        providers.contains('password') && email != null && email.isNotEmpty;

    return _Stack([
      const DoctorLoyaltyCard(),
      SettingsGroup(
        children: [
          SettingsRow(
            icon: const CruIconData.glyph(PhosphorIconsRegular.stethoscope),
            title: 'Specialty',
            value: specialty?.label ?? 'Loading…',
          ),
        ],
      ),
      const CrudocIdCard(),
      SettingsGroup(
        title: 'Sign-in',
        children: [
          if (canResetPassword)
            SettingsRow(
              icon: const CruIconData.glyph(PhosphorIconsRegular.key),
              title: 'Reset password',
              detail: 'Sends a link to $email',
              chevron: true,
              onTap: () => _sendPasswordReset(email),
            ),
          SettingsRow(
            icon: CruIcons.logout,
            title: 'Sign out',
            chevron: true,
            onTap: _signOut,
          ),
          SettingsRow(
            icon: const CruIconData.glyph(PhosphorIconsRegular.trash),
            tone: TileTone.allergy,
            title: 'Delete account',
            titleColor: context.cru.redText,
            chevron: true,
            onTap: _deleteAccount,
          ),
        ],
      ),
    ]);
  }
}

// =============================================================================
// PLAN & BILLING
// =============================================================================

class _PlanSection extends ConsumerStatefulWidget {
  const _PlanSection();

  @override
  ConsumerState<_PlanSection> createState() => _PlanSectionState();
}

class _PlanSectionState extends ConsumerState<_PlanSection> {
  final _service = DoctorSubscriptionService();
  bool _busy = false;

  Future<void> _cancelSubscription(DateTime? expiresDate) async {
    final expiry = expiresDate != null
        ? DateFormat('d MMM y').format(expiresDate)
        : 'the end of your billing cycle';
    final ok = await _confirm(
      context,
      title: 'Cancel subscription?',
      message:
          'Your plan stays on until $expiry. After that, paid features turn off and we won\'t remind you to renew.',
      confirmLabel: 'Cancel subscription',
    );
    if (!ok) return;

    setState(() => _busy = true);
    try {
      await _service.setCancelled(true);
      if (mounted) _toast(context, 'Subscription cancelled.');
    } catch (e) {
      if (mounted) _toast(context, 'Could not cancel subscription: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _resumeSubscription() async {
    setState(() => _busy = true);
    try {
      await _service.setCancelled(false);
      if (mounted) _toast(context, 'Subscription resumed.');
    } catch (e) {
      if (mounted) _toast(context, 'Could not resume subscription: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final info = ref.watch(subscriptionInfoProvider).value;
    if (info == null) {
      return const SizedBox.shrink();
    }

    final expiry = info.expiresDate != null
        ? DateFormat('d MMM y').format(info.expiresDate!)
        : null;
    final isCancelled = info.isCancelled;
    final isActive = info.doctorStatus.toLowerCase() == 'active';

    return _Stack([
      SettingsGroup(
        children: [
          SettingsRow(
            icon: CruIcons.wallet,
            title: 'Plan',
            value: info.planName,
          ),
          if (info.doctorStatus.isNotEmpty)
            SettingsRow(
              icon: CruIcons.check,
              title: 'Status',
              value: isCancelled
                  ? (expiry != null ? 'Cancelled · ends $expiry' : 'Cancelled')
                  : toBeginningOfSentenceCase(info.doctorStatus),
            ),
          if (expiry != null && !isCancelled)
            SettingsRow(
              icon: CruIcons.calendar,
              title: 'Expires',
              value: expiry,
            ),
        ],
      ),
      CruButton(
        label: 'Choose features',
        large: true,
        expand: true,
        onPressed: () => Navigator.push(
          context,
          CruPageRoute(builder: (_) => const SubscriptionBillingPage()),
        ),
      ),
      if (isCancelled || isActive)
        SettingsGroup(
          children: [
            SettingsRow(
              title: isCancelled
                  ? 'Resume subscription'
                  : 'Cancel subscription',
              chevron: true,
              onTap: _busy
                  ? null
                  : isCancelled
                  ? _resumeSubscription
                  : () => _cancelSubscription(info.expiresDate),
            ),
          ],
        ),
    ]);
  }
}

// =============================================================================
// GMAIL
// =============================================================================

class _AccountsSection extends ConsumerWidget {
  const _AccountsSection();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.cru;
    final gmail = ref.watch(gmailConnectionProvider);
    final notifier = ref.read(gmailConnectionProvider.notifier);
    final email = gmail.value;

    final Widget action;
    final String status;
    if (gmail.isLoading) {
      status = 'Checking…';
      action = SizedBox.square(
        dimension: CruSpace.s20,
        child: CircularProgressIndicator(strokeWidth: 2, color: c.accent),
      );
    } else if (email != null) {
      status = email;
      action = CruButton(
        label: 'Disconnect',
        kind: CruButtonKind.inset,
        onPressed: notifier.disconnect,
      );
    } else {
      status = gmail.hasError
          ? 'Could not connect. Try again.'
          : 'Not connected';
      action = CruButton(
        label: 'Connect',
        semanticLabel: 'Connect Gmail',
        kind: CruButtonKind.tinted,
        onPressed: notifier.connect,
      );
    }

    // Tablets use this layout too; the phone's own calendars live there.
    final cal = CalendarSync.supported
        ? ref.watch(calendarSyncSettingsProvider)
        : null;
    return SettingsGroup(
      title: 'Connected accounts',
      children: [
        SettingsRow(
          icon: const CruIconData.glyph(PhosphorIconsRegular.envelopeSimple),
          title: 'Gmail',
          detail: status,
          trailing: action,
        ),
        if (cal != null)
          SettingsRow(
            icon: CruIcons.calendar,
            title: 'Calendar',
            detail: cal.connected
                ? (cal.calendarName ?? 'Connected')
                : 'Not connected',
            chevron: true,
            onTap: () => ConnectCalendarSheet.show(context),
          ),
      ],
    );
  }
}

/// Settings → Accounts & devices: the Gmail card, then the signed-in devices.
class _AccountsDevicesSection extends StatelessWidget {
  const _AccountsDevicesSection({required this.user});

  final User? user;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const _AccountsSection(),
        const SizedBox(height: CruSpace.cardGap),
        // Phones have it in the Settings list (mobile_more.dart).
        if (AppLockController.active != null && !cruIsPhone(context)) ...[
          const SettingsGroup(
            children: [
              AppLockRow(
                icon: CruIconData.glyph(PhosphorIconsRegular.lockSimple),
              ),
            ],
          ),
          const SizedBox(height: CruSpace.cardGap),
        ],
        _DevicesSection(user: user),
      ],
    );
  }
}

// =============================================================================
// DEVICES
// =============================================================================

class _DevicesSection extends StatefulWidget {
  const _DevicesSection({required this.user});

  final User? user;

  @override
  State<_DevicesSection> createState() => _DevicesSectionState();
}

class _DevicesSectionState extends State<_DevicesSection> {
  /// Kept so a rebuild doesn't listen all over again.
  Stream<List<DeviceSession>>? _sessions;

  @override
  void initState() {
    super.initState();
    _listen();
  }

  @override
  void didUpdateWidget(_DevicesSection old) {
    super.didUpdateWidget(old);
    if (old.user?.uid != widget.user?.uid) _listen();
  }

  void _listen() {
    final uid = widget.user?.uid;
    _sessions = uid == null
        ? null
        : DeviceSessionService.instance.watchActiveSessions(uid);
  }

  Future<void> _revoke(BuildContext context, DeviceSession s) async {
    final ok = await _confirm(
      context,
      title: 'Sign out ${s.deviceName}?',
      message: 'CruDoc on that device signs out straight away.',
      confirmLabel: 'Sign out',
    );
    if (!ok) return;
    try {
      await DeviceSessionService.instance.revokeSession(
        s.doctorId,
        s.sessionId,
      );
      if (context.mounted) _toast(context, '${s.deviceName} signed out.');
    } catch (e) {
      if (context.mounted) _toast(context, 'Could not sign it out: $e');
    }
  }

  Future<void> _revokeOthers(BuildContext context, String doctorId) async {
    final ok = await _confirm(
      context,
      title: 'Sign out every other device?',
      message: 'Only this computer stays signed in.',
      confirmLabel: 'Sign out others',
    );
    if (!ok) return;
    try {
      await DeviceSessionService.instance.revokeAllOtherSessions(doctorId);
      if (context.mounted) _toast(context, 'Other devices signed out.');
    } catch (e) {
      if (context.mounted) _toast(context, 'Could not sign them out: $e');
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    final uid = widget.user?.uid;
    if (uid == null) {
      return const SizedBox.shrink();
    }
    return StreamBuilder<List<DeviceSession>>(
      key: ValueKey(uid),
      stream: _sessions,
      builder: (context, snapshot) {
        final sessions =
            (snapshot.data ?? const <DeviceSession>[])
                .where((s) => s.isActive)
                .toList()
              ..sort((a, b) {
                if (a.isCurrentDevice != b.isCurrentDevice) {
                  return a.isCurrentDevice ? -1 : 1;
                }
                return b.lastActiveAt.compareTo(a.lastActiveAt);
              });
        final others = sessions.where((s) => !s.isCurrentDevice).length;

        final note =
            snapshot.connectionState == ConnectionState.waiting &&
                !snapshot.hasData
            ? 'Loading…'
            : snapshot.hasError
            ? 'Could not load devices.'
            : null;
        final card = SettingsGroup(
          title: 'Signed-in devices',
          children: [
            if (note != null)
              SettingsRow(title: note, titleColor: c.label2)
            else
              for (final s in sessions)
                _DeviceRow(session: s, onRevoke: () => _revoke(context, s)),
            if (others > 0)
              SettingsRow(
                icon: CruIcons.logout,
                title: 'Sign out every other device',
                chevron: true,
                onTap: () => _revokeOthers(context, uid),
              ),
          ],
        );

        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            card,
            const SizedBox(height: CruSpace.cardGap),
            const NearbySharingSettingsCard(),
          ],
        );
      },
    );
  }
}

class _DeviceRow extends StatelessWidget {
  const _DeviceRow({required this.session, required this.onRevoke});

  final DeviceSession session;
  final VoidCallback onRevoke;

  static String _ago(DateTime t) {
    final d = DateTime.now().difference(t);
    if (d.inMinutes < 2) return 'active now';
    if (d.inHours < 1) return 'active ${d.inMinutes} min ago';
    if (d.inDays < 1) return 'active ${d.inHours} h ago';
    return 'last active ${DateFormat('d MMM').format(t)}';
  }

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    final s = session;
    final phone =
        s.platform.toLowerCase().contains('android') ||
        s.platform.toLowerCase().contains('ios');
    return SettingsRow(
      icon: CruIconData.glyph(
        phone
            ? PhosphorIconsRegular.deviceMobile
            : PhosphorIconsRegular.desktop,
      ),
      tone: s.isCurrentDevice ? TileTone.story : TileTone.tests,
      title: s.deviceName,
      detail: [
        s.platform,
        if (s.appVersion != null && s.appVersion!.isNotEmpty)
          'v${s.appVersion}',
        _ago(s.lastActiveAt),
      ].join(' · '),
      trailing: s.isCurrentDevice
          ? CruPill(
              text: cruIsPhone(context) ? 'This phone' : 'This computer',
              background: c.accentTint,
              foreground: c.accentText,
            )
          : CruCapsuleButton(label: 'Sign out', onPressed: onRevoke),
    );
  }
}

// =============================================================================
// APPEARANCE
// =============================================================================

/// Android phones whose home screen takes widgets from an app.
final _canPinWidgetsProvider = FutureProvider<bool>(
  (ref) => HomeWidgetChannel.canPin(),
);

class _AppearanceSection extends ConsumerWidget {
  const _AppearanceSection();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final mode = ref.watch(appearanceModeProvider);
    final textSize = ref.watch(textSizePreferenceProvider);
    return SettingsGroup(
      children: [
        SettingsChoice<AppearanceMode>(
          title: 'Look',
          icon: context.cru.isEvening ? CruIcons.moon : CruIcons.sun,
          tone: TileTone.opinion,
          values: AppearanceMode.values,
          labelOf: (m) => m.label,
          selected: mode,
          onChanged: ref.read(appearanceModeProvider.notifier).select,
        ),
        SettingsChoice<TextSizePreference>(
          title: 'Text size',
          icon: const CruIconData.glyph(PhosphorIconsRegular.textAa),
          tone: TileTone.tests,
          values: TextSizePreference.values,
          labelOf: (size) => size.label,
          selected: textSize,
          onChanged: ref.read(textSizePreferenceProvider.notifier).select,
        ),
        if (ref.watch(_canPinWidgetsProvider).value ?? false)
          SettingsRow(
            title: 'Home screen widgets',
            icon: const CruIconData.glyph(PhosphorIconsRegular.squaresFour),
            chevron: true,
            onTap: () => showMobileActionSheet(
              context,
              title: 'Add to your home screen',
              actions: [
                for (final kind in HomeWidgetKind.values)
                  MobileSheetAction(
                    label: kind.label,
                    detail: kind.detail,
                    icon: switch (kind) {
                      HomeWidgetKind.today => CruIcons.calendar,
                      HomeWidgetKind.next => CruIcons.user,
                      HomeWidgetKind.actions => CruIcons.dashboard,
                      HomeWidgetKind.money => CruIcons.rupee,
                    },
                    onTap: () => HomeWidgetChannel.pin(kind),
                  ),
              ],
            ),
          ),
      ],
    );
  }
}

// =============================================================================
// DENTAL
// =============================================================================

/// Dental-only settings. F3, P and PD add their own cards to this _Stack.
/// Opens a dental set-up page: in the desktop shell (with a link back to
/// Settings), or pushed on the phone.
void _openDentalPage(BuildContext context, WidgetRef ref, int tab) {
  final navigate = ref.read(shellNavigatorProvider);
  if (navigate != null && navigate(tab)) return;
  openMobileDestination(context, tab, backLabel: 'Dental');
}

class _DentalSection extends ConsumerWidget {
  const _DentalSection();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final dentalFeatures = ref.watch(dentalFeaturesProvider);
    final numbering =
        ref.watch(toothNumberingProvider).value ?? ToothNumbering.fdi;
    final chartView =
        ref.watch(toothChartViewProvider).value ?? ToothChartView.rows;
    final odontoStyle =
        ref.watch(odontogramStyleProvider).value ?? OdontogramStyle.flat2d;
    final large = ref.watch(largeModeProvider).value ?? false;
    final tabs = {
      for (final t in sidebarTabs(
        dental: dentalFeatures,
        access: ref.watch(clinicAccessProvider).value,
      ))
        t.tab,
    };
    return _Stack([
      DentalFeaturesPicker(
        title: 'Your dental work',
        selected: dentalFeatures,
        onChanged: (features) => saveDentalFeatures(features),
      ),
      if (devicesSupported)
        SettingsGroup(
          children: [
            SettingsRow(
              icon: const CruIconData.glyph(PhosphorIconsRegular.plugs),
              title: 'Scanners and sensors',
              detail: devicesDetail(
                ref.watch(
                  deviceFoldersProvider.select((s) => s.folders.length),
                ),
              ),
              chevron: true,
              onTap: () => showDevicesDialog(context),
            ),
          ],
        ),
      // Set up once, so they live here rather than in the sidebar.
      if (tabs.contains(DesktopTab.procedures) ||
          tabs.contains(DesktopTab.oralMedForms))
        SettingsGroup(
          children: [
            if (tabs.contains(DesktopTab.procedures))
              SettingsRow(
                icon: CruIcons.rupee,
                title: 'Procedures & fees',
                chevron: true,
                onTap: () =>
                    _openDentalPage(context, ref, DesktopTab.procedures),
              ),
            if (tabs.contains(DesktopTab.oralMedForms))
              SettingsRow(
                icon: CruIcons.fileText,
                title: 'Form templates',
                chevron: true,
                onTap: () =>
                    _openDentalPage(context, ref, DesktopTab.oralMedForms),
              ),
          ],
        ),
      SettingsGroup(
        title: 'Tooth chart',
        children: [
          SettingsChoice<ToothNumbering>(
            title: 'Numbering',
            values: ToothNumbering.values,
            labelOf: (n) => n.label,
            selected: numbering,
            onChanged: (n) => setToothNumbering(ref, n),
          ),
          SettingsChoice<ToothChartView>(
            title: 'Layout',
            values: ToothChartView.values,
            labelOf: (v) => v.label,
            selected: chartView,
            onChanged: (v) => setToothChartView(ref, v),
          ),
          if (kOdontogram3dEnabled)
            SettingsChoice<OdontogramStyle>(
              title: 'Teeth',
              values: OdontogramStyle.values,
              labelOf: (v) => v.label,
              selected: odontoStyle,
              onChanged: (v) => setOdontogramStyle(ref, v),
            ),
          SettingsRow(
            title: 'Larger text and icons (chairside)',
            on: large,
            onTap: () => setLargeMode(ref, !large),
          ),
        ],
      ),
    ]);
  }
}

// =============================================================================
// ABOUT
// =============================================================================

class _AboutSection extends ConsumerStatefulWidget {
  const _AboutSection();

  @override
  ConsumerState<_AboutSection> createState() => _AboutSectionState();
}

class _AboutSectionState extends ConsumerState<_AboutSection> {
  String? _version;
  String? _device;
  bool _checking = false;
  String? _status;
  AppRelease? _release;

  @override
  void initState() {
    super.initState();
    _loadInfo();
  }

  Future<void> _loadInfo() async {
    final version = await DeviceInfoHelper.getAppVersion();
    final device = await DeviceInfoHelper.getDeviceDisplayName();
    if (!mounted) return;
    setState(() {
      _version = version;
      _device = device;
    });
  }

  Future<void> _check() async {
    setState(() {
      _checking = true;
      _status = null;
      _release = null;
    });
    try {
      await ref
          .read(updateControllerProvider.notifier)
          .checkForUpdate(force: true);
      final result = ref.read(updateControllerProvider).checkResult;
      if (!mounted) return;
      setState(() {
        _release = result is UpdateAvailable ? result.release : null;
        _status = switch (result) {
          UpToDate() => 'You have the latest version.',
          UpdateAvailable(:final release) =>
            'Version ${release.version} is available.',
          CheckFailed(:final reason) => 'Could not check: $reason',
          _ => 'Checked.',
        };
      });
    } catch (e) {
      if (mounted) setState(() => _status = 'Could not check: $e');
    } finally {
      if (mounted) setState(() => _checking = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return _Stack([
      SettingsGroup(
        children: [
          if (_version != null)
            SettingsRow(
              icon: CruIcons.help,
              title: 'Version $_version',
              detail: _device,
            ),
          SettingsRow(
            icon: CruIcons.download,
            tone: TileTone.papers,
            title: 'Updates',
            detail: _status,
            trailing: _release != null
                ? CruButton(
                    label: 'Update to ${_release!.version}',
                    onPressed: () =>
                        showUpdateProgressSheet(context, _release!),
                  )
                : CruButton(
                    label: _checking ? 'Checking…' : 'Check now',
                    semanticLabel: 'Check for updates',
                    kind: CruButtonKind.inset,
                    onPressed: _checking ? null : _check,
                  ),
          ),
        ],
      ),
      SettingsGroup(
        title: 'Tours',
        children: [
          SettingsRow(
            icon: const CruIconData.glyph(PhosphorIconsRegular.compass),
            title: 'Walk around the app',
            chevron: true,
            // Opens the Dashboard and starts from the first card.
            onTap: () => ref
                .read(tutorialControllerProvider.notifier)
                .requestReplay(TutorialPlatform.desktop),
          ),
          SettingsRow(
            icon: CruIcons.mic,
            title: 'Learn to use voice',
            chevron: true,
            onTap: () => ref
                .read(tutorialControllerProvider.notifier)
                .requestReplay(
                  TutorialPlatform.desktop,
                  tour: TutorialTour.voice,
                ),
          ),
        ],
      ),
    ]);
  }
}
