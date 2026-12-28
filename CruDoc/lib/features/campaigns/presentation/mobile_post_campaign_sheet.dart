import 'package:doctor_management_app/core/ui/cru_route.dart';
import 'package:doctor_management_app/core/utils/app_notice.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:doctor_management_app/core/services/callable_client.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:uuid/uuid.dart';
import 'package:doctor_management_app/core/utils/doctor_profile_helper.dart';
import 'package:doctor_management_app/features/messaging/data/providers/gmail_auth_providers.dart';
import 'package:doctor_management_app/features/messaging/data/services/gmail_auth_service.dart';
import 'package:doctor_management_app/features/messaging/data/services/whatsapp_template_service.dart';
import 'package:doctor_management_app/features/patients/data/models/patient.dart';
import 'package:doctor_management_app/features/patients/data/repo/patient_repository.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';
import 'package:doctor_management_app/features/campaigns/data/models/campaign_model.dart';
import 'package:doctor_management_app/features/campaigns/data/models/campaign_enums.dart';
import 'package:doctor_management_app/features/campaigns/data/providers/campaign_providers.dart';
import 'package:doctor_management_app/features/campaigns/data/services/campaign_audience_helper.dart';
import 'package:doctor_management_app/features/campaigns/data/services/campaign_dispatch_service.dart';
import 'package:doctor_management_app/features/campaigns/data/services/campaign_tokens.dart';
import 'package:doctor_management_app/features/campaigns/presentation/campaign_message_field.dart';
import 'package:doctor_management_app/features/campaigns/data/services/whatsapp_campaign_service.dart';
import 'package:doctor_management_app/shared/widgets/keyboard_inset.dart';

/// Touch-friendly Campaign composer bottom sheet modal.
/// Fully respects CruColors day/evening (light/dark) theme.
class MobilePostCampaignSheet extends ConsumerStatefulWidget {
  const MobilePostCampaignSheet({
    super.key,
    this.initialCategory,
    this.onCampaignPublished,
  });

  final CampaignCategory? initialCategory;
  final VoidCallback? onCampaignPublished;

  static Future<bool?> show(
    BuildContext context, {
    CampaignCategory? initialCategory,
    VoidCallback? onCampaignPublished,
  }) {
    // One instance: without a safe area the route rebuilds on every keyboard
    // frame, and a fresh widget each time would rebuild the whole form.
    final sheet = MobilePostCampaignSheet(
      initialCategory: initialCategory,
      onCampaignPublished: onCampaignPublished,
    );
    return showCruSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => sheet,
    );
  }

  @override
  ConsumerState<MobilePostCampaignSheet> createState() =>
      _MobilePostCampaignSheetState();
}

class _MobilePostCampaignSheetState
    extends ConsumerState<MobilePostCampaignSheet> {
  static const _uuid = Uuid();
  final PatientRepository _patientRepository = PatientRepository();
  CampaignDispatchService get _dispatchService =>
      ref.read(campaignDispatchServiceProvider);
  WhatsAppCampaignService get _whatsAppService =>
      ref.read(whatsAppCampaignServiceProvider);
  // Shared Gmail auth singleton — the same instance Profile connects, so a
  // connected account is visible here and used by the dispatch above.
  GmailAuthService get _gmailAuthService => ref.read(gmailAuthServiceProvider);

  int _currentStep = 0; // 0: Compose, 1: Audience, 2: Preview, 3: Dispatching

  // Step 1: Content
  final _composeForm = GlobalKey<FormState>();
  final _titleController = TextEditingController();
  final _messageController = CampaignMessageController();
  final _mediaUrlController = TextEditingController();
  late CampaignCategory _selectedCategory;

  // Step 2: Audience & Channels
  AudienceType _selectedAudienceType = AudienceType.all;
  final _conditionFilterController = TextEditingController();
  final String _selectedGender = 'all';
  final int _selectedAgeMin = 0;
  final int _selectedAgeMax = 120;
  final Set<String> _selectedPatientIds = {};
  String _patientPickerQuery = '';

  bool _enableEmail = true;
  bool _enableWhatsApp = kWhatsAppCampaignsEnabled;

  /// Step 3 shows one channel at a time when both are on.
  bool _previewEmail = true;

  // Patient Cache
  List<Patient> _allPatients = [];
  bool _isLoadingPatients = true;

  // Doctor / Clinic / Gmail Info
  String _doctorName = 'Dr. Specialist';
  String _clinicName = 'CruDoc Healthcare';
  String _clinicPhone = '';
  String? _connectedGmail;

  // Step 4: Dispatch State
  bool _isDispatching = false;
  int _dispatchProcessed = 0;
  int _dispatchTotal = 0;
  CampaignModel? _dispatchedCampaign;
  String? _dispatchError;
  String? _whatsAppNote;

  /// Semantic colour tokens for the current theme (day = light, evening = dark).
  CruColors get _c {
    final ext = Theme.of(context).extension<CruColors>();
    if (ext != null) return ext;
    return Theme.of(context).brightness == Brightness.dark
        ? CruColors.evening
        : CruColors.day;
  }

  @override
  void initState() {
    super.initState();
    _selectedCategory =
        widget.initialCategory ?? CampaignCategory.generalAnnouncement;
    _loadInitialData();
  }

  @override
  void dispose() {
    _titleController.dispose();
    _messageController.dispose();
    _mediaUrlController.dispose();
    _conditionFilterController.dispose();
    super.dispose();
  }

  Future<void> _loadInitialData() async {
    final user = FirebaseAuth.instance.currentUser;
    if (user != null) {
      try {
        final profile = await FirebaseFirestore.instance
            .collection('users')
            .doc(user.uid)
            .get();
        final data = profile.data();
        final docName = DoctorProfileHelper.formatDoctorName(user, data);
        final clName = DoctorProfileHelper.formatClinicName(user, data);
        final clPhone =
            (data?['clinicPhone'] ??
                    data?['phone'] ??
                    data?['contactNumber'] ??
                    '')
                .toString()
                .trim();
        await _gmailAuthService.restoreSession();
        final gmail = _gmailAuthService.connectedEmail;
        if (mounted) {
          setState(() {
            _doctorName = docName.isNotEmpty ? docName : 'Dr. Specialist';
            _clinicName = clName.isNotEmpty ? clName : 'CruDoc Healthcare';
            _clinicPhone = clPhone;
            _connectedGmail = gmail;
          });
        }
      } catch (_) {}
    }

    try {
      final patients = await _patientRepository.watchPatients().first;
      if (mounted) {
        setState(() {
          _allPatients = patients;
          _isLoadingPatients = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _isLoadingPatients = false);
    }
  }

  List<Patient> get _filteredAudience {
    return CampaignAudienceHelper.filterPatients(
      allPatients: _allPatients,
      audienceType: _selectedAudienceType,
      filters: {
        'condition': _conditionFilterController.text.trim(),
        'gender': _selectedGender,
        'minAge': _selectedAgeMin,
        'maxAge': _selectedAgeMax,
      },
      selectedPatientIds: _selectedPatientIds.toList(),
    );
  }

  /// What is saved and sent: `[Patient name]` written as `{{patient_name}}`.
  String get _storedMessage =>
      campaignMessageForStorage(_messageController.text.trim());

  @override
  Widget build(BuildContext context) {
    final c = _c;

    return KeyboardInset(
      child: Container(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * 0.90,
        ),
        decoration: BoxDecoration(
          color: c.surface,
          borderRadius: const BorderRadius.vertical(
            top: Radius.circular(CruRadius.card),
          ),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            // Drag Handle
            Center(
              child: Container(
                width: CruSpace.s32 + CruSpace.s8,
                height: CruSpace.s4,
                margin: const EdgeInsets.only(
                  top: CruSpace.s12,
                  bottom: CruSpace.s8,
                ),
                decoration: BoxDecoration(
                  color: c.separator,
                  borderRadius: BorderRadius.circular(CruRadius.full),
                ),
              ),
            ),

            // Header
            _buildSheetHeader(c),
            const CruSeparator(),

            // Body Step
            Flexible(
              child: _isLoadingPatients
                  ? Padding(
                      padding: const EdgeInsets.all(CruSpace.s32),
                      child: Center(
                        child: CircularProgressIndicator(color: c.accent),
                      ),
                    )
                  : _buildStepBody(c),
            ),

            // Footer Actions
            _buildFooter(c),
          ],
        ),
      ),
    );
  }

  static const List<String> _stepTitles = [
    'Compose message',
    'Who gets it',
    'Preview',
    'Sending',
  ];

  Widget _buildSheetHeader(CruColors c) {
    final step = _currentStep.clamp(0, _stepTitles.length - 1);
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        CruSpace.s20,
        CruSpace.s4,
        CruSpace.s16,
        CruSpace.s12,
      ),
      child: Column(
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(CruSpace.s8),
                decoration: BoxDecoration(
                  color: c.accentTint,
                  borderRadius: BorderRadius.circular(CruRadius.iconTile),
                ),
                child: Icon(
                  PhosphorIconsRegular.megaphone,
                  color: c.accent,
                  size: 20,
                ),
              ),
              const SizedBox(width: CruSpace.s10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      _stepTitles[step],
                      style: CruType.body.w600.tint(c.label),
                    ),
                    const SizedBox(height: CruSpace.s2),
                    Text(
                      'Step ${step + 1} of ${_stepTitles.length}',
                      style: CruType.caption.tint(c.label2),
                    ),
                  ],
                ),
              ),
              CruIconButton(
                icon: CruIcons.close,
                semanticLabel: 'Close',
                tooltip: 'Close',
                size: CruSize.control,
                onPressed: () => Navigator.pop(context),
              ),
            ],
          ),
          const SizedBox(height: CruSpace.s12),
          CruProgressBar(
            value: (step + 1) / _stepTitles.length,
            semanticLabel: 'Step ${step + 1} of ${_stepTitles.length}',
          ),
        ],
      ),
    );
  }

  Widget _buildStepBody(CruColors c) {
    switch (_currentStep) {
      case 0:
        return _buildStep1Compose(c);
      case 1:
        return _buildStep2Audience(c);
      case 2:
        return _buildStep3Preview(c);
      case 3:
        return _buildStep4Dispatch(c);
      default:
        return const SizedBox.shrink();
    }
  }

  // ===========================================================================
  // STEP 1: COMPOSE
  // ===========================================================================
  Widget _buildStep1Compose(CruColors c) {
    return Form(
      key: _composeForm,
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(
          CruSpace.s20,
          CruSpace.s16,
          CruSpace.s20,
          CruSpace.s20,
        ),
        physics: const BouncingScrollPhysics(),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('What is it about', style: CruType.subhead.w600.tint(c.label)),
            const SizedBox(height: CruSpace.s8),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              physics: const BouncingScrollPhysics(),
              child: Row(
                children: [
                  for (final category in CampaignCategory.values) ...[
                    if (category != CampaignCategory.values.first)
                      const SizedBox(width: CruSpace.s8),
                    _buildCategoryChip(c, category),
                  ],
                ],
              ),
            ),
            const SizedBox(height: CruSpace.s18),

            CruTextField(
              label: 'Title',
              controller: _titleController,
              hint: 'e.g. Free diabetes screening camp',
              textInputAction: TextInputAction.done,
              validator: (v) =>
                  (v ?? '').trim().isEmpty ? 'Enter a campaign title.' : null,
            ),
            const SizedBox(height: CruSpace.s18),

            CampaignMessageField(
              controller: _messageController,
              onInsert: () => setState(() {}),
            ),
            const SizedBox(height: CruSpace.s18),

            CruTextField(
              label: 'Banner image link',
              optional: true,
              controller: _mediaUrlController,
              hint: 'https://example.com/camp.jpg',
              keyboardType: TextInputType.url,
              textInputAction: TextInputAction.done,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildCategoryChip(CruColors c, CampaignCategory category) {
    final isSelected = _selectedCategory == category;
    return CruPressable(
      onTap: () => setState(() => _selectedCategory = category),
      builder: (context, _) => AnimatedContainer(
        duration: CruMotion.of(context, CruMotion.fast),
        curve: CruMotion.curve,
        padding: const EdgeInsets.symmetric(
          horizontal: CruSpace.s12,
          vertical: CruSpace.s6,
        ),
        decoration: BoxDecoration(
          color: isSelected ? c.accentTint : c.inset,
          borderRadius: BorderRadius.circular(CruRadius.full),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              category.icon,
              size: 14,
              color: isSelected ? c.accentText : c.label2,
            ),
            const SizedBox(width: CruSpace.s6),
            Text(
              category.label,
              style: CruType.caption.w600.tint(
                isSelected ? c.accentText : c.label,
              ),
            ),
          ],
        ),
      ),
    );
  }

  // ===========================================================================
  // STEP 2: AUDIENCE & CHANNELS
  // ===========================================================================
  Widget _buildStep2Audience(CruColors c) {
    final count = _filteredAudience.length;
    final emailEligible = _filteredAudience
        .where((p) => CampaignAudienceHelper.isValidEmail(p.email))
        .length;
    final waEligible = _filteredAudience
        .where((p) => WhatsAppTemplateService.isValidWhatsAppPhone(p.phone))
        .length;

    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(
        CruSpace.s20,
        CruSpace.s16,
        CruSpace.s20,
        CruSpace.s20,
      ),
      physics: const BouncingScrollPhysics(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ...AudienceType.values.map((type) {
            final isSelected = _selectedAudienceType == type;
            return Padding(
              padding: const EdgeInsets.only(bottom: CruSpace.s8),
              child: CruPressable(
                onTap: () => setState(() => _selectedAudienceType = type),
                scaleOnPress: false,
                builder: (context, _) => Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: CruSpace.s14,
                    vertical: CruSpace.s12,
                  ),
                  decoration: BoxDecoration(
                    color: isSelected ? c.accentTint : c.inset,
                    borderRadius: BorderRadius.circular(CruRadius.control),
                  ),
                  child: Row(
                    children: [
                      Icon(
                        isSelected
                            ? PhosphorIconsFill.radioButton
                            : PhosphorIconsRegular.circle,
                        size: 18,
                        color: isSelected ? c.accent : c.label2,
                      ),
                      const SizedBox(width: CruSpace.s10),
                      Text(
                        type.label,
                        style: CruType.subhead.w600.tint(
                          isSelected ? c.accentText : c.label,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            );
          }),

          if (_selectedAudienceType == AudienceType.byDiagnosis) ...[
            const SizedBox(height: CruSpace.s4),
            CruTextField(
              label: 'Condition',
              controller: _conditionFilterController,
              hint: 'e.g. Diabetes',
              onChanged: (_) => setState(() {}),
            ),
          ],

          if (_selectedAudienceType == AudienceType.customSelection) ...[
            const SizedBox(height: CruSpace.s4),
            _buildPatientPicker(c),
          ],

          const SizedBox(height: CruSpace.s16),

          // What this audience adds up to.
          Container(
            padding: const EdgeInsets.all(CruSpace.s14),
            decoration: BoxDecoration(
              color: c.inset,
              borderRadius: BorderRadius.circular(CruRadius.control),
            ),
            child: Row(
              children: [
                CruIcon(CruIcons.patients, color: c.label2),
                const SizedBox(width: CruSpace.s12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        count == 1 ? '1 patient' : '$count patients',
                        style: CruType.callout.w600.tint(c.label),
                      ),
                      const SizedBox(height: CruSpace.s2),
                      Text(
                        '$emailEligible have an email address'
                        '${kWhatsAppCampaignsEnabled ? ', $waEligible a WhatsApp number' : ''}',
                        style: CruType.caption.tint(c.label2),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),

          const SizedBox(height: CruSpace.s18),

          Text('How it is sent', style: CruType.subhead.w600.tint(c.label)),
          const SizedBox(height: CruSpace.s6),
          CruSwitchRow(
            title: 'Email',
            subtitle: _connectedGmail != null
                ? 'From $_connectedGmail'
                : 'Connect Gmail in Profile to send email.',
            value: _enableEmail,
            onChanged: (v) {
              if (v == false && !_enableWhatsApp) return;
              setState(() => _enableEmail = v);
            },
          ),
          // Hidden until WhatsApp campaigns are available.
          if (kWhatsAppCampaignsEnabled)
            CruSwitchRow(
              title: 'WhatsApp',
              value: _enableWhatsApp,
              onChanged: (v) {
                if (v == false && !_enableEmail) return;
                setState(() => _enableWhatsApp = v);
              },
            ),
        ],
      ),
    );
  }

  /// Searchable checkbox list for the "Specific Patients" audience.
  Widget _buildPatientPicker(CruColors c) {
    if (_isLoadingPatients) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 16),
        child: Center(
          child: SizedBox(
            width: 20,
            height: 20,
            child: CircularProgressIndicator(strokeWidth: 2, color: c.accent),
          ),
        ),
      );
    }

    final active = _allPatients.where((p) => !p.isArchived).toList();
    final q = _patientPickerQuery.trim().toLowerCase();
    final results = q.isEmpty
        ? active
        : active
              .where(
                (p) =>
                    p.fullName.toLowerCase().contains(q) ||
                    p.email.toLowerCase().contains(q) ||
                    p.phone.toLowerCase().contains(q),
              )
              .toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        TextField(
          onChanged: (v) => setState(() => _patientPickerQuery = v),
          style: CruType.body.tint(c.label),
          decoration: InputDecoration(
            hintText: 'Search patients',
            hintStyle: CruType.body.tint(c.label2),
            prefixIcon: CruIcon(
              CruIcons.search,
              size: CruSize.searchIconPhone,
              strokeWidth: 2,
              color: c.label2,
            ),
            filled: true,
            fillColor: c.inset,
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(CruRadius.control),
              borderSide: BorderSide.none,
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(CruRadius.control),
              borderSide: BorderSide(color: c.accent, width: 1.5),
            ),
            // 16 + 24 (the body line) + 16 = the phone search bar's 56.
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 16,
              vertical: 16,
            ),
          ),
        ),
        const SizedBox(height: 8),
        if (active.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 12),
            child: Text(
              'No patients found.',
              style: CruType.subhead.tint(c.label2),
            ),
          )
        else if (results.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 12),
            child: Text(
              'No patients match your search.',
              style: CruType.subhead.tint(c.label2),
            ),
          )
        else
          Container(
            constraints: const BoxConstraints(maxHeight: 260),
            decoration: BoxDecoration(
              color: c.inset,
              borderRadius: BorderRadius.circular(CruRadius.control),
            ),
            child: ListView.builder(
              shrinkWrap: true,
              padding: EdgeInsets.zero,
              itemCount: results.length,
              itemBuilder: (_, i) => _buildPatientPickRow(c, results[i]),
            ),
          ),
      ],
    );
  }

  Widget _buildPatientPickRow(CruColors c, Patient p) {
    final selected = _selectedPatientIds.contains(p.id);
    final contact = p.email.isNotEmpty
        ? p.email
        : (p.phone.isNotEmpty ? p.phone : 'No email on file');
    return InkWell(
      onTap: () => setState(() {
        if (selected) {
          _selectedPatientIds.remove(p.id);
        } else {
          _selectedPatientIds.add(p.id);
        }
      }),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        child: Row(
          children: [
            Icon(
              selected
                  ? PhosphorIconsFill.checkSquare
                  : PhosphorIconsRegular.square,
              size: 20,
              color: selected ? c.accent : c.label2,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    p.fullName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: CruType.subhead.w600.tint(c.label),
                  ),
                  Text(
                    contact,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: CruType.micro.tint(
                      p.email.isEmpty ? c.amber : c.label2,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  // ===========================================================================
  // STEP 3: PREVIEW
  // ===========================================================================
  Widget _buildStep3Preview(CruColors c) {
    // The preview is personalised against a real recipient. With no audience
    // there is nothing to preview — say so rather than invent a patient.
    if (_filteredAudience.isEmpty) {
      return Padding(
        padding: const EdgeInsets.all(CruSpace.s32),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(PhosphorIconsRegular.usersThree, size: 40, color: c.label3),
            const SizedBox(height: CruSpace.s12),
            Text(
              'Nobody to send to yet',
              style: CruType.callout.w600.tint(c.label),
            ),
            const SizedBox(height: CruSpace.s6),
            Text(
              'Go back and pick an audience with at least one patient.',
              textAlign: TextAlign.center,
              style: CruType.caption.tint(c.label2),
            ),
          ],
        ),
      );
    }

    final sample = _filteredAudience.first;
    final stored = _storedMessage;
    final title = _titleController.text.trim();

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(
            CruSpace.s20,
            CruSpace.s12,
            CruSpace.s20,
            CruSpace.s8,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'This is what ${sample.fullName} will get.',
                style: CruType.caption.tint(c.label2),
              ),
              if (_enableEmail && _enableWhatsApp) ...[
                const SizedBox(height: CruSpace.s10),
                CruSegmentedControl<bool>(
                  expand: true,
                  semanticLabel: 'Preview channel',
                  segments: const [
                    CruSegment(true, 'Email'),
                    CruSegment(false, 'WhatsApp'),
                  ],
                  selected: _previewEmail,
                  onChanged: (v) => setState(() => _previewEmail = v),
                ),
              ],
            ],
          ),
        ),
        Flexible(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(
              CruSpace.s16,
              CruSpace.s8,
              CruSpace.s16,
              CruSpace.s20,
            ),
            physics: const BouncingScrollPhysics(),
            child: (_enableEmail && (_previewEmail || !_enableWhatsApp))
                ? _buildEmailPreview(c, sample, stored, title)
                : _buildWhatsAppPreview(c, sample, stored, title),
          ),
        ),
      ],
    );
  }

  Widget _buildEmailPreview(
    CruColors c,
    Patient sample,
    String stored,
    String title,
  ) {
    final body = CampaignAudienceHelper.interpolateVariables(
      stored,
      patient: sample,
      clinicName: _clinicName,
      doctorName: _doctorName,
    );
    return Container(
      padding: const EdgeInsets.all(CruSpace.s18),
      decoration: BoxDecoration(
        color: c.surface,
        borderRadius: BorderRadius.circular(CruRadius.strip),
        border: Border.all(color: c.separator),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(CruSpace.s6),
                decoration: BoxDecoration(
                  color: c.accentTint,
                  borderRadius: BorderRadius.circular(CruRadius.iconTile),
                ),
                child: Icon(
                  PhosphorIconsRegular.hospital,
                  size: 16,
                  color: c.accent,
                ),
              ),
              const SizedBox(width: CruSpace.s8),
              Text(_clinicName, style: CruType.callout.w600.tint(c.label)),
            ],
          ),
          const SizedBox(height: CruSpace.s12),
          if (title.isNotEmpty) ...[
            Text(title, style: CruType.body.w600.tint(c.label)),
            const SizedBox(height: CruSpace.s8),
          ],
          Text(
            body,
            style: CruType.subhead.tint(c.label).copyWith(height: 1.5),
          ),
          const SizedBox(height: CruSpace.s16),
          CruSeparator(),
          const SizedBox(height: CruSpace.s10),
          Text(
            'Warm regards,\n$_doctorName \u2022 $_clinicName',
            style: CruType.caption.w600.tint(c.label2),
          ),
        ],
      ),
    );
  }

  Widget _buildWhatsAppPreview(
    CruColors c,
    Patient sample,
    String stored,
    String title,
  ) {
    final text = CampaignAudienceHelper.buildFormattedWhatsAppText(
      stored,
      title: title,
      patient: sample,
      category: _selectedCategory,
      clinicName: _clinicName,
      doctorName: _doctorName,
    );
    // WhatsApp's own colours, so the bubble reads as WhatsApp.
    final waBg = c.isEvening
        ? const Color(0xFF0D1418)
        : const Color(0xFFE5DDD5);
    final waBubble = c.isEvening
        ? const Color(0xFF025144)
        : const Color(0xFFDCF8C6);
    final waText = c.isEvening
        ? const Color(0xFFE9EDEF)
        : const Color(0xFF111B21);
    final waTime = c.isEvening
        ? const Color(0xFF8696A0)
        : const Color(0xFF667781);

    return Container(
      padding: const EdgeInsets.all(CruSpace.s16),
      decoration: BoxDecoration(
        color: waBg,
        borderRadius: BorderRadius.circular(CruRadius.strip),
      ),
      child: Container(
        padding: const EdgeInsets.all(CruSpace.s14),
        decoration: BoxDecoration(
          color: waBubble,
          borderRadius: BorderRadius.circular(CruRadius.control),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              text,
              style: CruType.subhead.tint(waText).copyWith(height: 1.45),
            ),
            const SizedBox(height: CruSpace.s4),
            Align(
              alignment: Alignment.bottomRight,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text('Just now', style: CruType.micro.tint(waTime)),
                  const SizedBox(width: CruSpace.s4),
                  const Icon(
                    PhosphorIconsRegular.checks,
                    size: 14,
                    color: Color(0xFF53BDEB),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  // ===========================================================================
  // STEP 4: DISPATCH
  // ===========================================================================
  Widget _buildStep4Dispatch(CruColors c) {
    if (_isDispatching) {
      final percent = _dispatchTotal > 0
          ? (_dispatchProcessed / _dispatchTotal)
          : 0.0;
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(CruSpace.s32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text('Sending…', style: CruType.headline.w600.tint(c.label)),
              const SizedBox(height: CruSpace.s6),
              Text(
                '$_dispatchProcessed of $_dispatchTotal patients',
                style: CruType.subhead.tint(c.label2),
              ),
              const SizedBox(height: CruSpace.s18),
              CruProgressBar(value: percent, semanticLabel: 'Sending'),
            ],
          ),
        ),
      );
    }

    if (_dispatchError != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(CruSpace.s24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                PhosphorIconsRegular.warningCircle,
                color: c.redText,
                size: 40,
              ),
              const SizedBox(height: CruSpace.s14),
              Text(
                _dispatchError!,
                style: CruType.subhead.tint(c.redText),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: CruSpace.s20),
              CruButton(
                label: 'Back to the preview',
                large: true,
                onPressed: () => setState(() => _currentStep = 2),
              ),
            ],
          ),
        ),
      );
    }

    final sent = _dispatchedCampaign?.totalRecipients ?? _dispatchTotal;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(CruSpace.s32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              padding: const EdgeInsets.all(CruSpace.s16),
              decoration: BoxDecoration(
                color: c.greenTint,
                shape: BoxShape.circle,
              ),
              child: CruIcon(CruIcons.check, color: c.greenText, size: 40),
            ),
            const SizedBox(height: CruSpace.s16),
            Text('Campaign sent', style: CruType.headline.w600.tint(c.label)),
            const SizedBox(height: CruSpace.s6),
            Text(
              sent == 1 ? 'To 1 patient.' : 'To $sent patients.',
              style: CruType.subhead.tint(c.label2),
              textAlign: TextAlign.center,
            ),
            if (_whatsAppNote != null) ...[
              const SizedBox(height: CruSpace.s6),
              Text(
                _whatsAppNote!,
                textAlign: TextAlign.center,
                style: CruType.caption.tint(c.label2),
              ),
            ],
            const SizedBox(height: CruSpace.s24),
            CruButton(
              label: 'Done',
              large: true,
              onPressed: () {
                widget.onCampaignPublished?.call();
                Navigator.pop(context, true);
              },
            ),
          ],
        ),
      ),
    );
  }

  // ===========================================================================
  // FOOTER ACTIONS
  // ===========================================================================
  Widget _buildFooter(CruColors c) {
    if (_currentStep == 3) return const SizedBox.shrink();

    return Padding(
      padding: const EdgeInsets.fromLTRB(
        CruSpace.s20,
        CruSpace.s10,
        CruSpace.s20,
        CruSpace.s16,
      ),
      child: Row(
        children: [
          if (_currentStep > 0)
            CruButton(
              label: 'Back',
              kind: CruButtonKind.inset,
              large: true,
              onPressed: () => setState(() => _currentStep--),
            ),
          const Spacer(),
          if (_currentStep < 2)
            CruButton(
              label: 'Next',
              large: true,
              onPressed: () {
                // Title and message are both needed; the fields say so. The
                // form isn't built while patients load, so that blocks too.
                if (_currentStep == 0 &&
                    !(_composeForm.currentState?.validate() ?? false)) {
                  return;
                }
                setState(() => _currentStep++);
              },
            )
          else
            CruButton(
              label: 'Send campaign',
              icon: const CruIconData.glyph(
                PhosphorIconsRegular.paperPlaneRight,
              ),
              large: true,
              onPressed: _handlePublish,
            ),
        ],
      ),
    );
  }

  Future<void> _handlePublish() async {
    final audience = _filteredAudience;
    if (audience.isEmpty) {
      ScaffoldMessenger.of(context).showIsland(
        const SnackBar(
          content: Text(
            'Nobody is selected. Pick an audience first.',
          ),
        ),
      );
      return;
    }

    final doctorId = FirebaseAuth.instance.currentUser?.uid ?? 'anonymous';
    final campaignId = _uuid.v4();

    final CampaignChannel channel;
    if (_enableEmail && _enableWhatsApp) {
      channel = CampaignChannel.both;
    } else if (_enableEmail) {
      channel = CampaignChannel.email;
    } else {
      channel = CampaignChannel.whatsapp;
    }

    final campaign = CampaignModel(
      id: campaignId,
      doctorId: doctorId,
      title: _titleController.text.trim(),
      message: _storedMessage,
      category: _selectedCategory,
      channels: channel,
      audienceType: _selectedAudienceType,
      totalRecipients: audience.length,
      mediaUrl: _mediaUrlController.text.trim().isNotEmpty
          ? _mediaUrlController.text.trim()
          : null,
      createdAt: DateTime.now(),
      updatedAt: DateTime.now(),
    );

    setState(() {
      _currentStep = 3;
      _isDispatching = true;
      _dispatchTotal = audience.length;
      _dispatchProcessed = 0;
      _dispatchError = null;
    });

    try {
      // Email is sent here; WhatsApp is handed to the server-side outbox.
      final finished = await _dispatchService.dispatchCampaign(
        campaign: campaign,
        targetPatients: audience,
        doctorName: _doctorName,
        clinicName: _clinicName,
        handleWhatsAppInternally: false,
        onProgress: (processed, total) {
          if (mounted) {
            setState(() {
              _dispatchProcessed = processed;
              _dispatchTotal = total;
            });
          }
        },
      );

      if (_enableWhatsApp) {
        await _enqueueWhatsApp(campaignId, audience);
      }

      if (mounted) {
        setState(() {
          _isDispatching = false;
          _dispatchedCampaign = finished;
        });
      }
    } catch (e) {
      debugPrint('campaign dispatch failed: $e');
      if (mounted) {
        setState(() {
          _isDispatching = false;
          _dispatchError = "Couldn't send the campaign. Try again.";
        });
      }
    }
  }

  /// Queues the WhatsApp half of a campaign for server-side sending.
  ///
  /// A WhatsApp failure does not fail the whole publish: email may already have
  /// gone out, so it is surfaced as a non-fatal note instead.
  Future<void> _enqueueWhatsApp(
    String campaignId,
    List<Patient> audience,
  ) async {
    try {
      final result = await _whatsAppService.enqueueCampaign(
        campaignId: campaignId,
        message: _storedMessage,
        clinicName: _clinicName,
        clinicPhone: _clinicPhone,
        recipients: [
          for (final p in audience) WhatsAppCampaignRecipient.fromPatient(p),
        ],
      );
      if (mounted) {
        setState(() {
          _whatsAppNote =
              'WhatsApp queued for ${result.queued} patient'
              '${result.queued == 1 ? '' : 's'}.';
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _whatsAppNote =
              'Email sent. WhatsApp could not be queued: '
              '${e is CallableException ? e.message : e}';
        });
      }
    }
  }
}
