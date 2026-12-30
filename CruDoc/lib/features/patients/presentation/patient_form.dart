import 'package:doctor_management_app/core/ui/cru_route.dart';
import 'package:doctor_management_app/features/abdm/domain/abha_input.dart';
import 'package:doctor_management_app/features/abdm/presentation/abha_actions.dart';
import 'package:doctor_management_app/features/abdm/presentation/abha_flow_dialog.dart';
import 'package:doctor_management_app/features/abdm/presentation/abha_linked_dialog.dart';
import 'package:doctor_management_app/features/mobile/mobile_backdrop.dart';
import 'package:doctor_management_app/features/mobile/mobile_kit.dart';
import 'package:doctor_management_app/features/patients/presentation/patient_details_view.dart';
import 'package:doctor_management_app/core/layout/device_layout.dart';
import 'package:doctor_management_app/core/ui/adaptive_pickers.dart';
import 'package:doctor_management_app/core/utils/app_notice.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:doctor_management_app/core/clinic/clinic_session.dart';
import 'package:doctor_management_app/features/patients/data/models/patient.dart';
import 'package:doctor_management_app/features/patients/data/repo/digilocker_repository.dart';
import 'package:doctor_management_app/features/patients/data/repo/patient_repository.dart';
import 'package:doctor_management_app/features/patients/domain/patient_completeness.dart';
import 'package:doctor_management_app/features/patients/presentation/desktop_add_edit_patient_dialog.dart';
import 'package:doctor_management_app/features/patients/presentation/widgets/digilocker_fill.dart';
import 'package:doctor_management_app/features/patients/presentation/widgets/patient_address_field.dart';
import 'package:doctor_management_app/features/patients/presentation/widgets/patient_id_fields.dart';
import 'package:doctor_management_app/features/patients/presentation/widgets/patient_voice_fill_bar.dart';
import 'package:doctor_management_app/features/patients/services/patient_voice_fill_service.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';
import 'package:doctor_management_app/features/voice/domain/voice_field_mentions.dart';
import 'package:doctor_management_app/features/voice/presentation/ai_blur_reveal.dart';
import 'package:doctor_management_app/features/voice/presentation/voice_dialog_hook.dart';
import 'package:doctor_management_app/shared/widgets/keyboard_inset.dart';
export 'package:doctor_management_app/features/patients/presentation/desktop_add_edit_patient_dialog.dart';

// ==============================================================================
// 1. PATIENT FORM RESULT & FORM WIDGET
// ==============================================================================

/// Data collected by [PatientForm], handed back to the caller on submit.
///
/// Keeping this as a plain value holder (rather than constructing a
/// Patient directly inside the form) lets the same form be reused for
/// both "add" and future "edit" flows without depending on Patient's
/// full shape (id, createdAt, updatedAt, isArchived, etc).
class PatientFormResult {
  final String firstName;
  final String lastName;
  final String phone;
  final String email;
  final String gender;

  /// Null when neither a date nor an age was given.
  final DateTime? dateOfBirth;
  final List<String> diagnosis;
  final double packageBalance;

  /// The changed ABHA and Aadhaar fields (see [PatientIdInput.changes]).
  final Map<String, dynamic> ids;

  /// The optional home address, only when it differs from the patient being
  /// edited (see [PatientAddressInput.changes]): `address`, `addressLat`,
  /// `addressLng`.
  final Map<String, dynamic> addressChanges;

  /// A verified ABHA, to be linked once the patient is saved.
  final AbhaResult? abha;

  const PatientFormResult({
    required this.firstName,
    required this.lastName,
    required this.phone,
    this.email = '',
    required this.gender,
    required this.dateOfBirth,
    required this.diagnosis,
    required this.packageBalance,
    this.ids = const {},
    this.addressChanges = const {},
    this.abha,
  });
}

/// Reusable patient details form.
///
/// Renders the input fields and validates them, but does not know
/// anything about Firestore or navigation — the parent page owns the
/// submit button and decides what happens with the collected data via
/// [onSubmit], triggered by calling [PatientFormState.submit].
class PatientForm extends StatefulWidget {
  const PatientForm({
    super.key,
    required this.formKey,
    required this.onSubmit,
    this.initialName,
    this.initialFirstName,
    this.initialLastName,
    this.initialPhone,
    this.initialEmail,
    this.initialGender,
    this.initialDateOfBirth,
    this.initialDiagnoses,
    this.initialPackageBalance,
    this.enableVoiceFill = false,
    this.voiceFillService,
    this.showDiagnosis = true,
    this.editing = false,
    this.patient,
    this.onOpenExisting,
  });

  /// The verified ABHA already belongs to this patient and they asked to see
  /// them.
  final ValueChanged<String>? onOpenExisting;

  /// The patient being edited, for the ABHA and Aadhaar fields.
  final Patient? patient;

  final GlobalKey<FormState> formKey;

  /// Editing an existing patient (tells live voice which form this is).
  final bool editing;

  /// False hides the diagnosis fields and hands back [initialDiagnoses]
  /// untouched, for someone editing a patient without clinical access.
  final bool showDiagnosis;

  /// Shows the "Fill by voice" mic strip above the fields.
  final bool enableVoiceFill;

  /// Injected in tests.
  final PatientVoiceFillService? voiceFillService;

  /// Called with the validated form data whenever the caller invokes
  /// [PatientFormState.submit] (typically from a "Save" button) and
  /// validation passes.
  final ValueChanged<PatientFormResult> onSubmit;

  final String? initialName;
  final String? initialFirstName;
  final String? initialLastName;
  final String? initialPhone;
  final String? initialEmail;
  final String? initialGender;
  final DateTime? initialDateOfBirth;

  /// Pre-fills the diagnosis fields (e.g. for a future edit flow).
  /// Capped at [Patient.maxDiagnoses] entries.
  final List<String>? initialDiagnoses;
  final double? initialPackageBalance;

  @override
  State<PatientForm> createState() => PatientFormState();
}

class PatientFormState extends State<PatientForm>
    with VoiceDialogHook<PatientForm> {
  static const _genderOptions = ['Male', 'Female', 'Other'];
  static const _maxDiagnoses = Patient.maxDiagnoses;

  late final TextEditingController _nameController;
  late final TextEditingController _phoneController;
  late final TextEditingController _emailController;
  late List<TextEditingController> _diagnosisControllers;
  late final PatientIdInput _ids = PatientIdInput(widget.patient);
  late final PatientAddressInput _address = PatientAddressInput(widget.patient);

  /// Null until chosen: never assumed.
  String? _gender;
  bool _submitted = false;
  DateTime? _dateOfBirth;

  /// True when [_dateOfBirth] was worked out from a typed age.
  bool _dobFromAge = false;

  /// The picked, stored or looked-up date, kept while an age is typed over it.
  DateTime? _exactDob;
  final _ageController = TextEditingController();

  /// A verified ABHA and the fields it filled, which stay as it gave them.
  AbhaResult? _abha;
  bool _lockName = false;
  bool _lockGender = false;
  bool _lockDob = false;

  // Bumped when voice fills a field: the value comes in out of a blur,
  // like on the PC form.
  int _revealName = 0;
  int _revealPhone = 0;
  int _revealEmail = 0;
  int _revealDob = 0;

  // True while a field was mentioned in speech but has no value yet: it
  // waits in fog until the value arrives (as on the PC form).
  bool _pendingName = false;
  bool _pendingPhone = false;
  bool _pendingEmail = false;
  bool _pendingDob = false;

  @override
  void initState() {
    super.initState();
    final initialName =
        widget.initialName ??
        [widget.initialFirstName, widget.initialLastName]
            .where((s) => s != null && s.trim().isNotEmpty)
            .map((s) => s!.trim())
            .join(' ');
    _nameController = TextEditingController(text: initialName);
    _phoneController = TextEditingController(text: widget.initialPhone ?? '');
    _emailController = TextEditingController(text: widget.initialEmail ?? '');

    final initialDiagnoses = widget.initialDiagnoses;
    _diagnosisControllers =
        (initialDiagnoses == null || initialDiagnoses.isEmpty)
        ? [TextEditingController()]
        : initialDiagnoses
              .take(_maxDiagnoses)
              .map((diagnosis) => TextEditingController(text: diagnosis))
              .toList();

    final gender = widget.initialGender?.trim() ?? '';
    if (gender.isNotEmpty && gender.toLowerCase() != 'unknown') {
      _gender = _genderOptions.firstWhere(
        (g) => g.toLowerCase() == gender.toLowerCase(),
        orElse: () => gender,
      );
    }
    _setDob(widget.initialDateOfBirth);
  }

  /// Sets a picked or looked-up date and shows its age.
  void _setDob(DateTime? dob) {
    _dateOfBirth = dob;
    _dobFromAge = false;
    _ageController.text = dob == null ? '' : '${_ageOn(dob)}';
  }

  static int _ageOn(DateTime dob) {
    final now = DateTime.now();
    var years = now.year - dob.year;
    if (now.month < dob.month ||
        (now.month == dob.month && now.day < dob.day)) {
      years--;
    }
    return years < 0 ? 0 : years;
  }

  void _onAgeChanged(String value) {
    final years = int.tryParse(value.trim());
    setState(() {
      if (!_dobFromAge) _exactDob = _dateOfBirth;
      final exact = _exactDob;
      // Cleared, or the same age typed again: the exact date stands.
      _dobFromAge =
          years != null && (exact == null || _ageOn(exact) != years);
      _dateOfBirth = _dobFromAge ? dobForAge(years!, DateTime.now()) : exact;
    });
  }

  @override
  void dispose() {
    _nameController.dispose();
    _phoneController.dispose();
    _emailController.dispose();
    _ageController.dispose();
    _ids.dispose();
    _address.dispose();
    for (final controller in _diagnosisControllers) {
      controller.dispose();
    }
    super.dispose();
  }

  void _addDiagnosisField() {
    if (_diagnosisControllers.length >= _maxDiagnoses) return;
    setState(() => _diagnosisControllers.add(TextEditingController()));
  }

  void _removeDiagnosisField(int index) {
    setState(() {
      final removed = _diagnosisControllers.removeAt(index);
      removed.dispose();
      if (_diagnosisControllers.isEmpty) {
        _diagnosisControllers.add(TextEditingController());
      }
    });
  }

  /// Puts what the voice bar heard into the form (same path as live voice).
  void applyVoiceFill(PatientVoiceFill fill) {
    onVoiceFill(
      VoiceFill(
        isFinal: true,
        firstName: fill.firstName.isEmpty ? null : fill.firstName,
        lastName: fill.lastName.isEmpty ? null : fill.lastName,
        phone: fill.phone.isEmpty ? null : fill.phone,
        email: fill.email.isEmpty ? null : fill.email,
        gender: fill.gender,
        dateOfBirth: fill.dateOfBirth,
        age: fill.ageYears,
        conditions: fill.conditions,
      ),
    );
  }

  /// Live voice. Only fields that were heard are changed; heard conditions
  /// are added to the ones already typed. A field mentioned but not yet
  /// heard dissolves into fog; its value then comes in out of a blur.
  @override
  void onVoiceFill(VoiceFill f) {
    final raw = (f.rawText ?? '').toLowerCase();
    setState(() {
      if (f.firstName == null &&
          f.lastName == null &&
          VoiceFieldMentions.name(raw) &&
          _nameController.text.isEmpty) {
        _pendingName = true;
      }
      if (f.dateOfBirth == null &&
          f.age == null &&
          (VoiceFieldMentions.dob(raw) || VoiceFieldMentions.age(raw)) &&
          _dateOfBirth == null) {
        _pendingDob = true;
      }
      if (f.phone == null &&
          VoiceFieldMentions.phone(raw) &&
          _phoneController.text.isEmpty) {
        _pendingPhone = true;
      }
      if (f.email == null &&
          VoiceFieldMentions.email(raw) &&
          _emailController.text.isEmpty) {
        _pendingEmail = true;
      }

      // The name waits until the doctor has moved past it, so half-heard
      // syllables don't flicker in.
      final movedPastName =
          f.isFinal ||
          f.settled ||
          f.gender != null ||
          f.dateOfBirth != null ||
          f.age != null ||
          f.phone != null ||
          f.email != null ||
          f.conditions.isNotEmpty ||
          f.notes != null ||
          VoiceFieldMentions.movedPastName(raw);
      if (movedPastName && !_lockName) {
        final spokenName = [f.firstName, f.lastName]
            .where((s) => s != null && s.trim().isNotEmpty)
            .map((s) => s!.trim())
            .join(' ');
        if (spokenName.isNotEmpty && _nameController.text != spokenName) {
          _nameController.text = spokenName;
          _pendingName = false;
          _revealName++;
        }
      }
      final phone = f.phone;
      if (phone != null && phone.isNotEmpty && _phoneController.text != phone) {
        _phoneController.text = phone;
        _pendingPhone = false;
        _revealPhone++;
      }
      final email = f.email;
      if (email != null && email.isNotEmpty && _emailController.text != email) {
        _emailController.text = email;
        _pendingEmail = false;
        _revealEmail++;
      }
      // Gender toggles directly, with no blur.
      if (!_lockGender &&
          f.gender != null &&
          _genderOptions.contains(f.gender)) {
        _gender = f.gender;
      }
      final heardDob = f.dateOfBirth;
      final heardAge = f.age;
      if (!_lockDob && heardDob != null && heardDob != _dateOfBirth) {
        _setDob(heardDob);
        _pendingDob = false;
        _revealDob++;
      } else if (!_lockDob &&
          heardDob == null &&
          heardAge != null &&
          _ageController.text != '$heardAge') {
        _ageController.text = '$heardAge';
        _dateOfBirth = dobForAge(heardAge, DateTime.now());
        _dobFromAge = true;
        _pendingDob = false;
        _revealDob++;
      }
      if (f.conditions.isNotEmpty) {
        final existing = _diagnosisControllers
            .map((c) => c.text.trim())
            .where((t) => t.isNotEmpty);
        final seen = <String>{};
        final merged = [
          ...existing,
          ...f.conditions,
        ].where((d) => seen.add(d.toLowerCase())).take(_maxDiagnoses).toList();
        for (final c in _diagnosisControllers) {
          c.dispose();
        }
        _diagnosisControllers = [
          for (final d in merged) TextEditingController(text: d),
        ];
      }
      // The utterance is over: nothing is waiting any more.
      if (f.isFinal) {
        _pendingName = false;
        _pendingPhone = false;
        _pendingEmail = false;
        _pendingDob = false;
      }
    });
  }

  /// Fills empty fields from DigiLocker; asks before replacing typed ones.
  Future<void> _applyDigiLocker(DigiLockerProfile profile) async {
    String plain(String s) =>
        s.trim().toLowerCase().split(RegExp(r'\s+')).join(' ');
    final name = plain(_nameController.text);
    final phone = _phoneController.text.replaceAll(RegExp(r'\D'), '');
    final dob = profile.dateOfBirth;
    final fill = await pickDigiLockerFields(context, {
      if (!_lockName && profile.name.isNotEmpty && name != plain(profile.name))
        DigiLockerField.name: name.isNotEmpty,
      if (!_lockDob && dob != null && dob != _dateOfBirth)
        DigiLockerField.dateOfBirth:
            _dateOfBirth != null &&
            !(_dobFromAge && _ageOn(dob) == _ageOn(_dateOfBirth!)),
      if (!_lockGender && profile.gender != null && profile.gender != _gender)
        DigiLockerField.gender: _gender != null,
      if (profile.phone.isNotEmpty && !phone.endsWith(profile.phone))
        DigiLockerField.phone: phone.isNotEmpty,
    });
    if (!mounted) return;
    setState(() {
      if (fill.contains(DigiLockerField.name)) {
        _nameController.text = profile.name;
      }
      if (fill.contains(DigiLockerField.dateOfBirth)) _setDob(dob);
      if (fill.contains(DigiLockerField.gender)) _gender = profile.gender;
      if (fill.contains(DigiLockerField.phone)) {
        _phoneController.text = profile.phone;
      }
    });
  }

  Future<void> _fillFromAbha() async {
    final res = await showAbhaFlowDialog(context);
    if (res == null || !mounted) return;

    final existingId = res.existingPatientId;
    if (existingId != null && existingId.isNotEmpty) {
      final openExisting = await showAbhaLinkedDialog(
        context,
        profile: res.profile,
        patientId: existingId,
      );
      if (openExisting == true && mounted) {
        widget.onOpenExisting?.call(existingId);
      }
      return;
    }

    final profile = res.profile;
    setState(() {
      _abha = res;
      _ids.abhaNumber.text = profile.abhaNumber;
      _ids.abhaAddress.text = profile.abhaAddress;
      _lockName = profile.name.isNotEmpty;
      if (_lockName) _nameController.text = profile.name;
      final gender = abdmGender(profile.gender);
      _lockGender = gender != null;
      if (gender != null) _gender = gender;
      _lockDob = profile.dateOfBirth != null;
      if (_lockDob) _setDob(profile.dateOfBirth);
      final mobile = res.unmaskedMobile ?? profile.mobile;
      if (!mobile.contains('*') && isValidMobile(mobile)) {
        _phoneController.text = digitsOnly(mobile);
      }
    });
  }

  @override
  void onVoiceConfirm() => submit();

  @override
  List<String> voiceMissing() => [
    if (_nameController.text.trim().isEmpty) 'name',
    if (_phoneController.text.trim().length < 7) 'mobile',
    if (_gender == null) 'sex',
  ];

  @override
  String get voiceKind => widget.editing ? 'editPatient' : 'addPatient';

  /// Validates the form and, if valid, invokes [PatientForm.onSubmit]
  /// with the collected data. Returns true if validation passed.
  bool submit() {
    setState(() => _submitted = true);
    final isValid = widget.formKey.currentState?.validate() ?? false;
    final gender = _gender;
    if (!isValid || gender == null) return false;

    final nameParts = _nameController.text.trim().split(RegExp(r'\s+'));
    final firstName = nameParts.first;
    final lastName = nameParts.length > 1 ? nameParts.sublist(1).join(' ') : '';

    final diagnoses = _diagnosisControllers
        .map((controller) => controller.text.trim())
        .where((text) => text.isNotEmpty)
        .take(_maxDiagnoses)
        .toList();

    widget.onSubmit(
      PatientFormResult(
        firstName: firstName,
        lastName: lastName,
        phone: _phoneController.text.trim(),
        email: _emailController.text.trim(),
        gender: gender,
        dateOfBirth: _dateOfBirth,
        diagnosis: widget.showDiagnosis
            ? diagnoses
            : List.of(widget.initialDiagnoses ?? const <String>[]),
        packageBalance: widget.initialPackageBalance ?? 0.0,
        ids: _ids.changes(),
        addressChanges: _address.changes(),
        abha: _abha,
      ),
    );
    return true;
  }

  Future<void> _pickDateOfBirth() async {
    final now = DateTime.now();
    final picked = await pickDate(
      context,
      initialDate: _dateOfBirth ?? DateTime(now.year - 30),
      firstDate: DateTime(1900),
      lastDate: now,
    );
    if (picked != null) {
      setState(() => _setDob(picked));
    }
  }

  @override
  Widget build(BuildContext context) {
    return Form(
      key: widget.formKey,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (widget.enableVoiceFill) ...[
            PatientVoiceFillBar(
              onFill: applyVoiceFill,
              service: widget.voiceFillService,
            ),
            const SizedBox(height: 18),
          ],
          if (!widget.editing) ...[
            Padding(
              padding: const EdgeInsets.only(bottom: CruSpace.s16),
              child: CruButton(
                label: _abha == null
                    ? 'Fill from ABHA'
                    : 'ABHA: ${_abha!.profile.abhaNumber}',
                kind: CruButtonKind.secondary,
                expand: true,
                onPressed: _fillFromAbha,
              ),
            ),
            DigiLockerFillButton(
              onProfile: _applyDigiLocker,
              expand: true,
              padding: const EdgeInsets.only(bottom: CruSpace.s16),
            ),
          ],
          _FormField(
            label: 'Name',
            enabled: !_lockName,
            controller: _nameController,
            revealKey: _revealName,
            pending: _pendingName,
            validator: (value) =>
                (value == null || value.trim().isEmpty) ? 'Required' : null,
          ),
          const SizedBox(height: 16),
          _FormField(
            label: 'Phone Number',
            controller: _phoneController,
            revealKey: _revealPhone,
            pending: _pendingPhone,
            keyboardType: TextInputType.phone,
            tabular: true,
            validator: (value) {
              final trimmed = value?.trim() ?? '';
              if (trimmed.isEmpty) return 'Required';
              if (trimmed.length < 7) return 'Enter a valid phone number';
              return null;
            },
          ),
          const SizedBox(height: 16),
          CruFieldFrame(
            label: 'Gender',
            error: _submitted && _gender == null ? 'Choose one.' : null,
            child: _GenderSelector(
              options: _genderOptions,
              selected: _gender,
              onChanged: (value) {
                if (_lockGender) return;
                setState(() => _gender = value);
              },
            ),
          ),
          const SizedBox(height: 16),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                flex: 5,
                child: CruFieldFrame(
                  label: 'Date of birth (optional)',
                  child: _DateOfBirthField(
                    date: _dobFromAge ? null : _dateOfBirth,
                    placeholder: _dobFromAge ? 'Using age' : 'Pick a date',
                    onTap: () {
                      if (!_lockDob) _pickDateOfBirth();
                    },
                    revealKey: _revealDob,
                    pending: _pendingDob,
                  ),
                ),
              ),
              const SizedBox(width: CruSpace.s8),
              Expanded(
                flex: 2,
                child: CruTextField(
                  label: 'Age',
                  controller: _ageController,
                  enabled: !_lockDob,
                  hint: 'Years',
                  tabular: true,
                  keyboardType: TextInputType.number,
                  inputFormatters: [
                    FilteringTextInputFormatter.digitsOnly,
                    LengthLimitingTextInputFormatter(3),
                  ],
                  validator: (v) {
                    final n = int.tryParse(v?.trim() ?? '');
                    return n != null && n > 120 ? 'Up to 120' : null;
                  },
                  onChanged: _onAgeChanged,
                ),
              ),
            ],
          ),
          const SizedBox(height: CruSpace.s16),
          CruMoreFields(
            label: widget.showDiagnosis
                ? 'Email, address, diagnosis, ABHA, Aadhaar'
                : 'Email, address, ABHA, Aadhaar',
            open:
                _ids.isNotEmpty ||
                _address.isNotEmpty ||
                _emailController.text.isNotEmpty ||
                _pendingEmail ||
                (widget.showDiagnosis &&
                    _diagnosisControllers.any((c) => c.text.isNotEmpty)),
            children: [
              _FormField(
                label: 'Email (optional)',
                controller: _emailController,
                revealKey: _revealEmail,
                pending: _pendingEmail,
                keyboardType: TextInputType.emailAddress,
                validator: (value) {
                  final trimmed = value?.trim() ?? '';
                  if (trimmed.isEmpty) return null; // optional field
                  final emailRegex = RegExp(r'^[\w.-]+@[\w.-]+\.[a-zA-Z]{2,}$');
                  if (!emailRegex.hasMatch(trimmed)) {
                    return 'Enter a valid email address';
                  }
                  return null;
                },
              ),
              PatientAddressField(input: _address),
              if (widget.showDiagnosis)
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        const _SectionLabel(text: 'Diagnosis (optional)'),
                        // The count only matters once no more can be added.
                        if (_diagnosisControllers.length >= _maxDiagnoses)
                          Text(
                            '${_diagnosisControllers.length}/$_maxDiagnoses',
                            style: CruType.caption.tabular.tint(
                              context.cru.label3,
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: CruSpace.s8),
                    for (var i = 0; i < _diagnosisControllers.length; i++)
                      _DiagnosisFieldRow(
                        index: i,
                        controller: _diagnosisControllers[i],
                        canRemove: _diagnosisControllers.length > 1,
                        onRemove: () => _removeDiagnosisField(i),
                      ),
                    if (_diagnosisControllers.length < _maxDiagnoses) ...[
                      const SizedBox(height: CruSpace.s4),
                      _AddDiagnosisButton(onTap: _addDiagnosisField),
                    ],
                  ],
                ),
              PatientIdFields(input: _ids, abhaLocked: _abha != null),
            ],
          ),
        ],
      ),
    );
  }
}

// ---------- SHARED FIELD LABEL ----------
class _SectionLabel extends StatelessWidget {
  final String text;
  const _SectionLabel({required this.text});

  @override
  Widget build(BuildContext context) {
    return Text(text, style: CruType.subhead.w500.tint(context.cru.label2));
  }
}

// ---------- TEXT FORM FIELD ----------
/// A labelled 44 px inset field (accent focus ring, amber error).
class _FormField extends StatelessWidget {
  final String label;
  final TextEditingController controller;
  final TextInputType? keyboardType;
  final String? Function(String?)? validator;
  final bool tabular;
  final Object? revealKey;
  final bool pending;
  final bool enabled;

  const _FormField({
    required this.label,
    required this.controller,
    this.keyboardType,
    this.validator,
    this.tabular = false,
    this.revealKey,
    this.pending = false,
    this.enabled = true,
  });

  @override
  Widget build(BuildContext context) {
    return CruTextField(
      enabled: enabled,
      aiRevealKey: revealKey,
      aiPending: pending,
      label: label,
      controller: controller,
      keyboardType: keyboardType,
      validator: validator,
      tabular: tabular,
    );
  }
}

// ---------- DIAGNOSIS FIELD ROW ----------
class _DiagnosisFieldRow extends StatelessWidget {
  final int index;
  final TextEditingController controller;
  final bool canRemove;
  final VoidCallback onRemove;

  const _DiagnosisFieldRow({
    required this.index,
    required this.controller,
    required this.canRemove,
    required this.onRemove,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: CruSpace.s10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Expanded(
            child: TextFormField(
              controller: controller,
              style: CruType.input.tint(context.cru.label),
              // Dense: 44 px like the labelled fields.
              decoration: InputDecoration(
                hintText: 'Diagnosis ${index + 1}',
                isDense: true,
              ),
            ),
          ),
          if (canRemove) ...[
            const SizedBox(width: CruSpace.s8),
            CruIconButton(
              icon: CruIcons.close,
              onPressed: onRemove,
              semanticLabel: 'Remove diagnosis ${index + 1}',
              iconSize: 16,
            ),
          ],
        ],
      ),
    );
  }
}

// ---------- ADD DIAGNOSIS BUTTON ----------
class _AddDiagnosisButton extends StatelessWidget {
  final VoidCallback onTap;
  const _AddDiagnosisButton({required this.onTap});

  @override
  Widget build(BuildContext context) {
    return CruButton(
      label: 'Add another diagnosis',
      icon: CruIcons.plus,
      kind: CruButtonKind.secondary,
      expand: true,
      onPressed: onTap,
    );
  }
}

// ---------- GENDER SELECTOR ----------
/// Full-width segmented choice: inset track, raised selected segment.
class _GenderSelector extends StatelessWidget {
  final List<String> options;
  final String? selected;
  final ValueChanged<String> onChanged;

  const _GenderSelector({
    required this.options,
    required this.selected,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    return Container(
      padding: const EdgeInsets.all(3),
      decoration: ShapeDecoration(
        color: c.inset,
        shape: cruShape(CruRadius.segmentOuter),
      ),
      child: Row(
        children: options.map((option) {
          final isSelected = option == selected;
          return Expanded(
            child: Semantics(
              button: true,
              selected: isSelected,
              child: GestureDetector(
                onTap: () => onChanged(option),
                child: AnimatedContainer(
                  duration: CruMotion.of(context, CruMotion.fast),
                  curve: CruMotion.curve,
                  height: CruSize.segmentItem + CruSpace.s8,
                  alignment: Alignment.center,
                  decoration: ShapeDecoration(
                    color: isSelected
                        ? c.segmentSelected
                        : c.segmentSelected.withValues(alpha: 0),
                    shape: cruShape(CruRadius.segmentInner),
                    shadows: isSelected ? c.segmentShadow : const [],
                  ),
                  child: Text(
                    option,
                    style: CruType.subhead.w600.tint(
                      isSelected ? c.label : c.label2,
                    ),
                  ),
                ),
              ),
            ),
          );
        }).toList(),
      ),
    );
  }
}

// ---------- DATE OF BIRTH FIELD ----------
class _DateOfBirthField extends StatelessWidget {
  final DateTime? date;
  final String placeholder;
  final VoidCallback onTap;
  final Object? revealKey;
  final bool pending;

  const _DateOfBirthField({
    required this.date,
    required this.placeholder,
    required this.onTap,
    this.revealKey,
    this.pending = false,
  });

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    final label = date == null
        ? placeholder
        : '${date!.day.toString().padLeft(2, '0')}/'
              '${date!.month.toString().padLeft(2, '0')}/'
              '${date!.year}';

    return CruPressable(
      onTap: onTap,
      semanticLabel: 'Date of birth, $label',
      scaleOnPress: false,
      builder: (context, hovered) => Container(
        height: CruSize.actionButton,
        padding: const EdgeInsets.symmetric(horizontal: CruSpace.s14),
        decoration: ShapeDecoration(
          color: hovered ? cruHoverShade(c.inset, c) : c.inset,
          shape: cruShape(CruRadius.control),
        ),
        child: Row(
          children: [
            CruIcon(
              CruIcons.calendar,
              size: 17,
              strokeWidth: 2,
              color: c.label3,
            ),
            const SizedBox(width: CruSpace.s10),
            Expanded(
              child: AiBlurReveal(
                revealKey: revealKey,
                isPending: pending,
                child: Text(
                  label,
                  style: CruType.input.tabular.tint(
                    date == null ? c.label3 : c.label,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ),
            CruIcon(CruIcons.chevronDown, size: 16, color: c.label3),
          ],
        ),
      ),
    );
  }
}

// ==============================================================================
// 2. TOP-LEVEL SHEET FUNCTIONS
// ==============================================================================

/// Shows the bottom sheet for adding a new patient (or desktop dialog if screen is wide).
Future<bool?> showAddPatientSheet(
  BuildContext context, {
  PatientRepository? repository,
  ValueChanged<String>? onCreated,
}) {
  if (usesDesktopLayout(context)) {
    return showDesktopAddEditPatientDialog(
      context,
      repository: repository,
      onCreated: onCreated,
    );
  }
  return showCruSheet<bool>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Colors.transparent,
    shape: const RoundedSuperellipseBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(CruRadius.card)),
    ),
    builder: (_) =>
        AddPatientSheet(repository: repository, onCreated: onCreated),
  );
}

/// Shows the bottom sheet for editing an existing patient (or desktop dialog if screen is wide).
Future<bool?> showEditPatientSheet(
  BuildContext context, {
  required Patient patient,
  PatientRepository? repository,
}) {
  if (usesDesktopLayout(context)) {
    return showDesktopAddEditPatientDialog(
      context,
      patient: patient,
      repository: repository,
    );
  }
  return showCruSheet<bool>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Colors.transparent,
    shape: const RoundedSuperellipseBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(CruRadius.card)),
    ),
    builder: (_) => EditPatientSheet(patient: patient, repository: repository),
  );
}

// ==============================================================================
// 3. ADD PATIENT SHEET
// ==============================================================================

class AddPatientSheet extends StatefulWidget {
  const AddPatientSheet({
    super.key,
    PatientRepository? repository,
    this.onCreated,
  }) : _repository = repository;

  final ValueChanged<String>? onCreated;

  final PatientRepository? _repository;

  @override
  State<AddPatientSheet> createState() => _AddPatientSheetState();
}

class _AddPatientSheetState extends State<AddPatientSheet> {
  final _formKey = GlobalKey<FormState>();
  final _formStateKey = GlobalKey<PatientFormState>();

  late final PatientRepository _repository =
      widget._repository ?? PatientRepository();

  bool _isSaving = false;

  Future<void> _handleSubmit(PatientFormResult result) async {
    setState(() => _isSaving = true);

    final now = DateTime.now();
    final abha = result.abha;
    final patient = Patient(
      id: '',
      firstName: result.firstName,
      lastName: result.lastName,
      phone: result.phone,
      email: result.email,
      gender: result.gender,
      dateOfBirth: result.dateOfBirth ?? now,
      diagnosis: result.diagnosis,
      notes: '',
      // A verified ABHA is saved by the link below, not as typed text.
      abhaNumber: abha == null ? result.ids['abhaNumber'] as String? ?? '' : '',
      abhaAddress: abha == null
          ? result.ids['abhaAddress'] as String? ?? ''
          : '',
      aadhaarLast4: result.ids['aadhaarLast4'] as String? ?? '',
      aadhaarConsentAt: result.ids['aadhaarConsentAt'] as DateTime?,
      address: result.addressChanges['address'] as String? ?? '',
      addressLat: result.addressChanges['addressLat'] as double?,
      addressLng: result.addressChanges['addressLng'] as double?,
      packageBalance: result.packageBalance,
      isArchived: false,
      createdAt: now,
      updatedAt: now,
    );

    try {
      final id = await _repository.createPatient(patient);
      final problem = abha == null
          ? null
          : await linkAbhaToPatient(_repository, id, abha);

      if (!mounted) return;

      ScaffoldMessenger.of(context).showIsland(
        SnackBar(
          content: Text(
            problem == null
                ? 'Patient added successfully'
                : 'Patient saved. $problem',
          ),
        ),
      );
      widget.onCreated?.call(id);
      Navigator.of(context).pop(true);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showIsland(SnackBar(content: Text('Failed to save patient: $e')));
    } finally {
      if (mounted) setState(() => _isSaving = false);
    }
  }

  void _onSavePressed() {
    _formStateKey.currentState?.submit();
  }

  void _openExisting(String patientId) {
    final navigator = Navigator.of(context);
    final onCreated = widget.onCreated;
    if (onCreated != null) {
      onCreated(patientId);
      navigator.pop(true);
      return;
    }
    navigator.pop();
    pushMobile(
      navigator.context,
      MobileBackdropPage(child: PatientDetailsScreen(patientId: patientId)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    return ClipRRect(
      borderRadius: const BorderRadius.vertical(
        top: Radius.circular(CruRadius.card),
      ),
      child: Container(
        decoration: BoxDecoration(
          color: c.surface,
          borderRadius: const BorderRadius.vertical(
            top: Radius.circular(CruRadius.card),
          ),
        ),
        child: SafeArea(
          child: KeyboardInset(
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: MediaQuery.sizeOf(context).height * 0.9,
              ),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(24, 16, 24, 24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    // Drag handle
                    Container(
                      width: 44,
                      height: 5,
                      decoration: ShapeDecoration(
                        color: c.track,
                        shape: cruShape(CruRadius.full),
                      ),
                    ),
                    const SizedBox(height: CruSpace.s16),
                    _SheetHeader(
                      icon: CruIcons.userPlus,
                      title: 'Add new patient',
                      onClose: () => Navigator.of(context).pop(),
                    ),
                    const SizedBox(height: CruSpace.s8),
                    const CruSeparator(),
                    const SizedBox(height: CruSpace.s8),
                    Flexible(
                      child: SingleChildScrollView(
                        physics: const ClampingScrollPhysics(),
                        child: PatientForm(
                          key: _formStateKey,
                          formKey: _formKey,
                          onSubmit: _handleSubmit,
                          onOpenExisting: _openExisting,
                        ),
                      ),
                    ),
                    const SizedBox(height: 20),
                    CruButton(
                      label: _isSaving ? 'Saving…' : 'Save patient',
                      large: true,
                      expand: true,
                      onPressed: _isSaving ? null : _onSavePressed,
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
}

/// Sheet title row: a quiet icon tile, the title and Close.
class _SheetHeader extends StatelessWidget {
  const _SheetHeader({
    required this.icon,
    required this.title,
    required this.onClose,
  });

  final CruIconData icon;
  final String title;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    return Row(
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
        Expanded(child: Text(title, style: CruType.title2.tint(c.label))),
        CruIconButton(
          icon: CruIcons.close,
          semanticLabel: 'Close',
          size: CruSize.control,
          iconSize: 18,
          onPressed: onClose,
        ),
      ],
    );
  }
}

// ==============================================================================
// 5. EDIT PATIENT SHEET
// ==============================================================================

class EditPatientSheet extends StatefulWidget {
  const EditPatientSheet({
    super.key,
    required this.patient,
    PatientRepository? repository,
  }) : _repository = repository;

  final Patient patient;
  final PatientRepository? _repository;

  @override
  State<EditPatientSheet> createState() => _EditPatientSheetState();
}

class _EditPatientSheetState extends State<EditPatientSheet> {
  final _formKey = GlobalKey<FormState>();
  final _formStateKey = GlobalKey<PatientFormState>();

  late final PatientRepository _repository =
      widget._repository ?? PatientRepository();

  bool _isSaving = false;

  Future<void> _handleSubmit(PatientFormResult result) async {
    setState(() => _isSaving = true);

    try {
      await _repository.updatePatient(widget.patient.id, {
        'firstName': result.firstName,
        'lastName': result.lastName,
        'phone': result.phone,
        'email': result.email,
        'gender': result.gender,
        // The registration day stands for "not known".
        'dateOfBirth': result.dateOfBirth ?? widget.patient.createdAt,
        'diagnosis': result.diagnosis,
        'packageBalance': result.packageBalance,
        ...result.ids,
        ...result.addressChanges,
      });

      if (!mounted) return;

      ScaffoldMessenger.of(context).showIsland(
        const SnackBar(content: Text('Patient updated successfully')),
      );
      Navigator.of(context).pop(true);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showIsland(SnackBar(content: Text('Failed to update patient: $e')));
    } finally {
      if (mounted) setState(() => _isSaving = false);
    }
  }

  void _onSavePressed() {
    _formStateKey.currentState?.submit();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    return ClipRRect(
      borderRadius: const BorderRadius.vertical(
        top: Radius.circular(CruRadius.card),
      ),
      child: Container(
        decoration: BoxDecoration(
          color: c.surface,
          borderRadius: const BorderRadius.vertical(
            top: Radius.circular(CruRadius.card),
          ),
        ),
        child: SafeArea(
          child: KeyboardInset(
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: MediaQuery.sizeOf(context).height * 0.9,
              ),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _SheetHeader(
                      icon: CruIcons.pen,
                      title: 'Edit patient',
                      onClose: () => Navigator.of(context).pop(),
                    ),
                    const SizedBox(height: CruSpace.s8),
                    const CruSeparator(),
                    const SizedBox(height: CruSpace.s8),
                    Flexible(
                      child: SingleChildScrollView(
                        physics: const ClampingScrollPhysics(),
                        child: PatientForm(
                          key: _formStateKey,
                          formKey: _formKey,
                          editing: true,
                          patient: widget.patient,
                          initialFirstName: widget.patient.firstName,
                          initialLastName: widget.patient.lastName,
                          initialPhone: widget.patient.phone,
                          initialEmail: widget.patient.email,
                          initialGender: widget.patient.gender,
                          initialDateOfBirth: widget.patient.knownDateOfBirth,
                          initialDiagnoses: widget.patient.diagnosis,
                          showDiagnosis:
                              ClinicSession.instance.holdsClinicalFields,
                          initialPackageBalance: widget.patient.packageBalance,
                          onSubmit: _handleSubmit,
                        ),
                      ),
                    ),
                    const SizedBox(height: 20),
                    CruButton(
                      label: _isSaving ? 'Saving…' : 'Update patient',
                      large: true,
                      expand: true,
                      onPressed: _isSaving ? null : _onSavePressed,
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
}
