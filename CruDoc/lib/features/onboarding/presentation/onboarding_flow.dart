import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:doctor_management_app/core/clinic/clinic_session.dart';
import 'package:doctor_management_app/core/clinic/clinic_team_api.dart';
import 'package:doctor_management_app/core/models/doctor_specialty.dart';
import 'package:doctor_management_app/core/providers/specialty_provider.dart';
import 'package:doctor_management_app/core/services/callable_client.dart';
import 'package:doctor_management_app/core/utils/doctor_feature_guard.dart';
import 'package:doctor_management_app/features/campaigns/data/providers/campaign_providers.dart';
import 'package:doctor_management_app/features/campaigns/presentation/connect_whatsapp_sheet.dart';
import 'package:doctor_management_app/features/dental/dental_features.dart';
import 'package:doctor_management_app/features/onboarding/data/loyalty_card.dart';
import 'package:doctor_management_app/features/onboarding/presentation/loyalty_card_view.dart';
import 'package:doctor_management_app/features/team/presentation/join_clinic_screen.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

/// Length of the free trial that starts when onboarding finishes.
const int kTrialDays = 30;

/// Content column width (phones fill it; PCs and tablets centre it).
const double _kMaxWidth = 480;

const Duration _kMotion = Duration(milliseconds: 220);

/// How the person works. Saved to the profile by name, except [invited]
/// (joining a clinic skips the rest of onboarding).
enum WorkMode {
  solo('On my own', CruIcons.user),
  clinicDoctor('I run a clinic and see patients', CruIcons.patients),
  clinicManager('I manage a clinic', CruIcons.settings),
  invited('A clinic invited me', CruIcons.userPlus);

  const WorkMode(this.label, this.icon);
  final String label;
  final CruIconData icon;

  bool get isClinic => this == clinicDoctor || this == clinicManager;
}

/// Paid modules switched on for the trial, so nothing is asked up front.
Set<String> trialModules(WorkMode mode, DoctorSpecialty spec) => {
  ...DoctorFeatureGuard.baseModules,
  'queue',
  'revenue',
  'omnichannel_messaging',
  'ai_assistant',
  if (mode.isClinic) 'multi_device_access',
  if (spec.type == DoctorSpecialtyType.physiotherapy) 'home_visits',
};

enum _Step { name, work, specialty, whatsapp, welcome }

/// First run after sign-up, about the person only: name (when sign-up gave
/// none), how they work, specialty, an optional WhatsApp connection, then
/// their card with its first stamp. Everything else (features, clinic
/// details, dental options) defaults and is changed later in Settings.
class OnboardingFlow extends ConsumerStatefulWidget {
  const OnboardingFlow({
    super.key,
    required this.onDone,
    this.initialName,
    this.previewStep,
  });

  final VoidCallback onDone;
  final String? initialName;

  /// Render harness only: opens on this step (0-based) as a solo dentist,
  /// without saving anything.
  @visibleForTesting
  final int? previewStep;

  @override
  ConsumerState<OnboardingFlow> createState() => _OnboardingFlowState();
}

class _OnboardingFlowState extends ConsumerState<OnboardingFlow> {
  late final TextEditingController _name;
  late final List<_Step> _steps;
  int _index = 0;

  WorkMode? _mode;
  DoctorSpecialtyType? _specialty;
  bool _saving = false;
  bool _saved = false;
  String? _error;
  LoyaltyCard? _card;

  @override
  void initState() {
    super.initState();
    final given = (widget.initialName ?? '').trim();
    _name = TextEditingController(text: given);
    _steps = [
      if (given.isEmpty) _Step.name,
      _Step.work,
      _Step.specialty,
      _Step.whatsapp,
      _Step.welcome,
    ];
    if (widget.previewStep case final step?) {
      _index = step;
      if (step > _steps.indexOf(_Step.work)) _mode = WorkMode.solo;
      if (step > _steps.indexOf(_Step.specialty)) {
        _specialty = DoctorSpecialtyType.dentist;
      }
      _saved = step >= _steps.indexOf(_Step.whatsapp);
    }
  }

  /// Null when signed out (or in the render harness, with no Firebase).
  User? get _user {
    try {
      return FirebaseAuth.instance.currentUser;
    } catch (_) {
      return null;
    }
  }

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  _Step get _step => _steps[_index];
  DoctorSpecialty? get _spec =>
      _specialty == null ? null : DoctorSpecialty.ofType(_specialty!);

  void _go(int index) => setState(() {
    _index = index;
    _error = null;
  });

  void _next() => _go(_index + 1);

  /// Back stops at the first step, and once the account is set up.
  bool get _canGoBack => _index > 0 && !_saved && !_saving;

  String? _nameError(String? v) =>
      (v ?? '').trim().isEmpty ? 'Enter your name.' : null;

  void _submitName() {
    if (_nameError(_name.text) == null) _next();
  }

  void _pickMode(WorkMode mode) {
    setState(() => _mode = mode);
    if (mode == WorkMode.invited) return;
    _next();
  }

  Future<void> _pickSpecialty(DoctorSpecialtyType type) async {
    if (_saving) return;
    setState(() => _specialty = type);
    await _save();
    if (_saved && mounted) _next();
  }

  Future<void> _save() async {
    final user = _user;
    final mode = _mode;
    final spec = _spec;
    if (user == null || mode == null || spec == null) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final name = _name.text.trim();
      final modules = trialModules(mode, spec).toList();
      await saveDoctorSpecialty(spec, user: user);
      // The server grants the trial and its modules, so the client can't
      // give itself more. CallableClient: no cloud_functions on Windows.
      await CallableClient().call('startDoctorTrial', {'modules': modules});
      await FirebaseFirestore.instance.collection('users').doc(user.uid).set({
        'displayName': name,
        'name': name,
        'role': 'doctor',
        'isDeleted': false,
        'practiceType': mode.isClinic ? 'clinic' : 'solo',
        if (spec.type == DoctorSpecialtyType.dentist)
          'dentalFeatures': [for (final f in DentalFeature.defaults) f.key],
        // What the Super Admin reads to see how each doctor started.
        'onboarding': {
          'practiceType': mode.isClinic ? 'clinic' : 'solo',
          'featureChoice': 'suggested',
          'chosenModules': modules,
          if (mode.isClinic) 'ownerIsDoctor': mode == WorkMode.clinicDoctor,
          'completedAt': FieldValue.serverTimestamp(),
        },
        'updatedAt': FieldValue.serverTimestamp(),
      }, SetOptions(merge: true));
      if (user.displayName != name) await user.updateDisplayName(name);
      if (mode.isClinic) await _setUpClinic(user, name, spec, mode);
      final card = await LoyaltyService.stampThisMonth();
      if (!mounted) return;
      setState(() {
        _card = card;
        _saved = true;
      });
    } catch (e) {
      debugPrint('Onboarding save failed: $e');
      if (mounted) {
        setState(
          () => _error = "Couldn't save. Check the connection and tap again.",
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  /// Set up now so the owner can add people straight away. If it fails,
  /// Settings → Team sets it up later from the saved choice.
  Future<void> _setUpClinic(
    User user,
    String name,
    DoctorSpecialty spec,
    WorkMode mode,
  ) async {
    try {
      final ownerIsDoctor = mode == WorkMode.clinicDoctor;
      await ClinicTeamApi.instance.ensureClinic(
        clinicName: name,
        ownerName: name,
        specialty: spec.label,
        ownerIsDoctor: ownerIsDoctor,
      );
      // A manager's restriction travels in the sign-in token: refresh it.
      if (!ownerIsDoctor) await user.getIdToken(true);
      await ClinicSession.instance.reload();
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    if (_mode == WorkMode.invited) {
      return LiveJoinClinicScreen(
        onJoined: widget.onDone,
        onBack: () => setState(() => _mode = null),
      );
    }
    final c = context.cru;
    final welcome = _step == _Step.welcome;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _canGoBack) _go(_index - 1);
      },
      child: Scaffold(
        backgroundColor: c.canvas,
        body: SafeArea(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: _kMaxWidth),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(
                  CruSpace.s16,
                  CruSpace.s16,
                  CruSpace.s16,
                  CruSpace.s16,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (!welcome) _topBar(),
                    Expanded(
                      child: AnimatedSwitcher(
                        duration: _kMotion,
                        switchInCurve: Curves.easeOutCubic,
                        switchOutCurve: Curves.easeOutCubic,
                        layoutBuilder: (current, previous) => Stack(
                          alignment: Alignment.topCenter,
                          children: [...previous, ?current],
                        ),
                        child: KeyedSubtree(
                          key: ValueKey(_step),
                          child: switch (_step) {
                            _Step.name => _nameStep(),
                            _Step.work => _workStep(),
                            _Step.specialty => _specialtyStep(),
                            _Step.whatsapp => _whatsAppStep(),
                            _Step.welcome => _welcomeStep(),
                          },
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// Back (where allowed) and progress: the account was step one.
  Widget _topBar() {
    final c = context.cru;
    return Padding(
      padding: const EdgeInsets.only(bottom: CruSpace.s24),
      child: SizedBox(
        height: CruSize.iconTile,
        child: Row(
          children: [
            AnimatedOpacity(
              duration: _kMotion,
              curve: Curves.easeOutCubic,
              opacity: _canGoBack ? 1 : 0,
              child: CruPressable(
                onTap: _canGoBack ? () => _go(_index - 1) : null,
                semanticLabel: 'Back',
                builder: (_, _) => Padding(
                  padding: const EdgeInsets.only(right: CruSpace.s12),
                  child: CruIcon(CruIcons.chevronLeft, color: c.label2),
                ),
              ),
            ),
            Expanded(
              child: OnboardingProgress(step: _index + 1, total: _steps.length),
            ),
          ],
        ),
      ),
    );
  }

  Widget _heading(String title) {
    final c = context.cru;
    return Padding(
      padding: const EdgeInsets.only(bottom: CruSpace.s24),
      child: Semantics(
        header: true,
        child: Text(title, style: CruType.largeTitle.tint(c.label)),
      ),
    );
  }

  Widget _nameStep() => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      _heading('What should patients call you?'),
      CruTextField(
        label: 'Your name',
        controller: _name,
        hint: 'Dr. Priya Sharma',
        autofocus: true,
        textCapitalization: TextCapitalization.words,
        autofillHints: const [AutofillHints.name],
        textInputAction: TextInputAction.done,
        validator: _nameError,
        onChanged: (_) => setState(() {}),
        onSubmitted: (_) => _submitName(),
      ),
      const Spacer(),
      CruButton(
        label: 'Continue',
        large: true,
        expand: true,
        onPressed: _nameError(_name.text) == null ? _submitName : null,
      ),
    ],
  );

  Widget _workStep() => SingleChildScrollView(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _heading('How do you work?'),
        for (final m in WorkMode.values) ...[
          _OptionTile(
            icon: m.icon,
            title: m.label,
            selected: _mode == m,
            onTap: () => _pickMode(m),
          ),
          const SizedBox(height: CruSpace.s12),
        ],
      ],
    ),
  );

  Widget _specialtyStep() {
    final c = context.cru;
    return SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _heading(
            _mode == WorkMode.clinicManager
                ? 'What does your clinic practise?'
                : 'What do you practise?',
          ),
          GridView.count(
            crossAxisCount: 2,
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            mainAxisSpacing: CruSpace.s12,
            crossAxisSpacing: CruSpace.s12,
            childAspectRatio: 1.35,
            children: [
              for (final s in DoctorSpecialty.all)
                _SpecialtyTile(
                  spec: s,
                  selected: _specialty == s.type,
                  busy: _saving && _specialty == s.type,
                  onTap: () => _pickSpecialty(s.type),
                ),
            ],
          ),
          if (_error != null) ...[
            const SizedBox(height: CruSpace.s16),
            Text(_error!, style: CruType.text.tint(c.label)),
          ],
        ],
      ),
    );
  }

  Widget _whatsAppStep() {
    final c = context.cru;
    final connected =
        ref.watch(whatsAppConnectionProvider).value?.connected ?? false;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _heading('Send reminders from your own WhatsApp'),
        CruCard(
          padding: const EdgeInsets.symmetric(vertical: CruSpace.s8),
          child: Column(
            children: const [
              _ValueRow(
                icon: CruIcons.whatsapp,
                text: 'Keep using WhatsApp on your phone',
              ),
              CruSeparator(indent: CruSpace.s16),
              _ValueRow(
                icon: CruIcons.calendar,
                text: 'Visit reminders go out by themselves',
              ),
              CruSeparator(indent: CruSpace.s16),
              _ValueRow(
                icon: CruIcons.rupee,
                text: 'Bills reach patients on WhatsApp',
              ),
            ],
          ),
        ),
        if (connected) ...[
          const SizedBox(height: CruSpace.s16),
          Row(
            children: [
              CruIcon(CruIcons.check, size: 18, color: c.green),
              const SizedBox(width: CruSpace.s8),
              Text('WhatsApp connected', style: CruType.row.tint(c.label)),
            ],
          ),
        ],
        const Spacer(),
        CruButton(
          label: connected ? 'Continue' : 'Connect WhatsApp',
          icon: connected ? null : CruIcons.whatsapp,
          large: true,
          expand: true,
          onPressed: connected ? _next : _connectWhatsApp,
        ),
        if (!connected) ...[
          const SizedBox(height: CruSpace.s12),
          Center(
            child: CruLink(label: 'Skip for now', onPressed: _next),
          ),
        ],
      ],
    );
  }

  Future<void> _connectWhatsApp() async {
    await ConnectWhatsAppSheet.show(context);
    if (!mounted) return;
    if (ref.read(whatsAppConnectionProvider).value?.connected ?? false) {
      _next();
    }
  }

  Widget _welcomeStep() {
    final name = _name.text.trim();
    final spec = _spec;
    final connected =
        ref.watch(whatsAppConnectionProvider).value?.connected ?? false;
    final user = _user;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const SizedBox(height: CruSpace.s24),
                _heading(name.isEmpty ? 'Welcome' : 'Welcome, $name'),
                LoyaltyCardView(
                  card:
                      _card ??
                      LoyaltyCard(
                        stamps: 1,
                        stampedMonths: [loyaltyMonthKey(DateTime.now())],
                        joinedAt: DateTime.now(),
                      ),
                  holderName: name.isEmpty ? null : name,
                  holderId: user?.uid,
                  photoUrl: user?.photoURL,
                  animateLast: true,
                ),
                const SizedBox(height: CruSpace.s24),
                _ReadyTicks(
                  lines: [
                    if (spec != null) '${spec.label} tools ready',
                    if (connected) 'WhatsApp connected',
                    '$kTrialDays days free',
                    'First stamp earned',
                  ],
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: CruSpace.s16),
        CruButton(
          label: 'Open CruDoc',
          large: true,
          expand: true,
          onPressed: widget.onDone,
        ),
      ],
    );
  }
}

/// Segmented progress: one segment per step, filled up to [step].
/// Sign-up shows it too (step 0 of the default four).
class OnboardingProgress extends StatelessWidget {
  const OnboardingProgress({super.key, required this.step, this.total = 4});

  final int step;
  final int total;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    return Semantics(
      label: 'Step ${step + 1} of $total',
      child: Row(
        children: [
          for (var i = 0; i < total; i++) ...[
            if (i > 0) const SizedBox(width: CruSpace.s4),
            Expanded(
              child: AnimatedContainer(
                duration: _kMotion,
                curve: Curves.easeOutCubic,
                height: CruSpace.s4,
                decoration: ShapeDecoration(
                  color: i <= step ? c.accent : c.separator,
                  shape: const StadiumBorder(),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// Green ticks that fill in one after another: the finishing reward.
class _ReadyTicks extends StatefulWidget {
  const _ReadyTicks({required this.lines});

  final List<String> lines;

  @override
  State<_ReadyTicks> createState() => _ReadyTicksState();
}

class _ReadyTicksState extends State<_ReadyTicks>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: Duration(milliseconds: 220 * (widget.lines.length + 1)),
  )..forward();

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    final n = widget.lines.length;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (var i = 0; i < n; i++)
          FadeTransition(
            opacity: CurvedAnimation(
              parent: _c,
              curve: Interval(
                i / (n + 1),
                (i + 1) / (n + 1),
                curve: Curves.easeOutCubic,
              ),
            ),
            child: Padding(
              padding: const EdgeInsets.only(bottom: CruSpace.s12),
              child: Row(
                children: [
                  Container(
                    width: CruSpace.s22,
                    height: CruSpace.s22,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: c.green,
                    ),
                    child: CruIcon(
                      CruIcons.check,
                      size: 14,
                      color: c.onAccent,
                      strokeWidth: 2.4,
                    ),
                  ),
                  const SizedBox(width: CruSpace.s12),
                  Text(widget.lines[i], style: CruType.row.tint(c.label)),
                ],
              ),
            ),
          ),
      ],
    );
  }
}

class _ValueRow extends StatelessWidget {
  const _ValueRow({required this.icon, required this.text});

  final CruIconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: CruSpace.s16,
        vertical: CruSpace.s12,
      ),
      child: Row(
        children: [
          Container(
            width: CruSize.iconTile,
            height: CruSize.iconTile,
            alignment: Alignment.center,
            decoration: ShapeDecoration(
              color: c.inset,
              shape: cruShape(CruRadius.iconTile),
            ),
            child: CruIcon(icon, size: 18, color: c.label2),
          ),
          const SizedBox(width: CruSpace.s12),
          Expanded(child: Text(text, style: CruType.row.tint(c.label))),
        ],
      ),
    );
  }
}

/// A one-tap choice row: icon tile and title.
class _OptionTile extends StatelessWidget {
  const _OptionTile({
    required this.icon,
    required this.title,
    required this.selected,
    required this.onTap,
  });

  final CruIconData icon;
  final String title;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    return CruPressable(
      onTap: onTap,
      semanticLabel: title,
      builder: (context, hovered) => AnimatedContainer(
        duration: _kMotion,
        curve: Curves.easeOutCubic,
        padding: const EdgeInsets.all(CruSpace.s16),
        decoration: ShapeDecoration(
          color: hovered && !selected ? c.hoverFill : c.surface,
          shape: cruShape(
            CruRadius.control,
            side: BorderSide(
              color: selected ? c.label : c.cardBorder,
              width: selected ? 1.5 : 1,
            ),
          ),
        ),
        child: Row(
          children: [
            Container(
              width: CruSize.iconTile,
              height: CruSize.iconTile,
              alignment: Alignment.center,
              decoration: ShapeDecoration(
                color: selected ? c.label : c.inset,
                shape: cruShape(CruRadius.iconTile),
              ),
              child: CruIcon(
                icon,
                size: 18,
                color: selected ? c.surface : c.label2,
              ),
            ),
            const SizedBox(width: CruSpace.s12),
            Expanded(child: Text(title, style: CruType.row.w600.tint(c.label))),
            CruIcon(CruIcons.chevronRight, size: 18, color: c.label3),
          ],
        ),
      ),
    );
  }
}

class _SpecialtyTile extends StatelessWidget {
  const _SpecialtyTile({
    required this.spec,
    required this.selected,
    required this.busy,
    required this.onTap,
  });

  final DoctorSpecialty spec;
  final bool selected;
  final bool busy;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    return CruPressable(
      onTap: onTap,
      semanticLabel: spec.label,
      builder: (context, hovered) => AnimatedContainer(
        duration: _kMotion,
        curve: Curves.easeOutCubic,
        padding: const EdgeInsets.all(CruSpace.s12),
        decoration: ShapeDecoration(
          color: hovered && !selected ? c.hoverFill : c.surface,
          shape: cruShape(
            CruRadius.control,
            side: BorderSide(
              color: selected ? c.label : c.cardBorder,
              width: selected ? 1.5 : 1,
            ),
          ),
        ),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            SizedBox(
              height: CruSpace.s32,
              child: Center(
                child: busy
                    ? SizedBox.square(
                        dimension: CruSpace.s20,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: c.accent,
                        ),
                      )
                    : Icon(
                        spec.icon,
                        size: CruSpace.s32,
                        color: selected ? c.label : c.label2,
                      ),
              ),
            ),
            const SizedBox(height: CruSpace.s8),
            Text(
              spec.label,
              textAlign: TextAlign.center,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: CruType.row
                  .copyWith(
                    fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                  )
                  .tint(selected ? c.label : c.label2),
            ),
          ],
        ),
      ),
    );
  }
}
