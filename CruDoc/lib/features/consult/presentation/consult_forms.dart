import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:doctor_management_app/core/ui/adaptive_pickers.dart';
import 'package:doctor_management_app/features/dental/presentation/desktop/dental_ui.dart';
import 'package:doctor_management_app/features/dental/records/dental_records_repo.dart';
import 'package:doctor_management_app/features/files/data/file_models.dart';
import 'package:doctor_management_app/features/files/presentation/widgets/file_thumb.dart';
import 'package:doctor_management_app/features/patients/data/models/patient.dart';
import 'package:doctor_management_app/features/patients/data/providers/patient_providers.dart';
import 'package:doctor_management_app/features/patients/domain/patient_completeness.dart';
import 'package:doctor_management_app/features/therapy/presentation/widgets/physio_form.dart';
import 'package:doctor_management_app/features/therapy/presentation/widgets/place_picker.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

/// Only what the patient's record still lacks: phone, gender, date of birth.
class MissingDetailsForm extends ConsumerStatefulWidget {
  const MissingDetailsForm({
    super.key,
    required this.patient,
    required this.ask,
    required this.onSaved,
  });

  final Patient patient;

  /// What was missing when the asking began, as [missingDetails] names it.
  /// Coming back to the page shows it again, filled in.
  final List<String> ask;

  /// The patient as saved, ahead of the lists that follow.
  final ValueChanged<Patient> onSaved;

  @override
  ConsumerState<MissingDetailsForm> createState() => _MissingDetailsFormState();
}

class _MissingDetailsFormState extends ConsumerState<MissingDetailsForm> {
  late final _lacks = missingDetails(widget.patient);
  late final _phone = TextEditingController(text: widget.patient.phone.trim());
  late String? _gender = _lacks.contains('gender')
      ? null
      : widget.patient.gender;
  late DateTime? _born = _lacks.contains('date of birth')
      ? null
      : widget.patient.dateOfBirth;
  bool _saving = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    PhysioTalkScope.maybeOf(context)?.keep = _write;
  }

  @override
  void dispose() {
    _phone.dispose();
    super.dispose();
  }

  static String? _check(String? v) {
    final digits = (v ?? '').replaceAll(RegExp(r'\D'), '');
    return digits.isEmpty || digits.length >= 10
        ? null
        : 'Enter a 10-digit mobile number.';
  }

  Future<void> _write() async {
    final phone = _phone.text.trim();
    final newPhone =
        phone.isNotEmpty &&
        phone != widget.patient.phone.trim() &&
        _check(phone) == null;
    final gender = _gender == widget.patient.gender ? null : _gender;
    final born =
        !_lacks.contains('date of birth') && _born == widget.patient.dateOfBirth
        ? null
        : _born;
    if (!newPhone && gender == null && born == null) return;
    final saved = widget.onSaved;
    final after = widget.patient.copyWith(
      phone: newPhone ? phone : null,
      gender: gender,
      dateOfBirth: born,
      // The importer's word that the date was missing is no longer true.
      notes: born == null
          ? null
          : widget.patient.notes.replaceAll(dobMissingNote, '').trim(),
    );
    await ref.read(patientRepositoryProvider).updatePatient(after.id, {
      if (newPhone) 'phone': after.phone,
      if (gender != null) 'gender': after.gender,
      if (born != null) 'dateOfBirth': after.dateOfBirth,
      if (after.notes != widget.patient.notes) 'notes': after.notes,
    });
    saved(after);
  }

  Future<void> _save() async {
    if (_check(_phone.text) != null) {
      return recToast(context, 'Enter a 10-digit mobile number.');
    }
    setState(() => _saving = true);
    try {
      await _write();
      if (mounted) physioFormDone(context);
    } catch (_) {
      if (!mounted) return;
      setState(() => _saving = false);
      recToast(context, 'Could not save. Try again.');
    }
  }

  Future<void> _pickBorn() async {
    final now = DateTime.now();
    final d = await pickDate(
      context,
      initialDate: _born ?? DateTime(now.year - 30),
      firstDate: DateTime(1900),
      lastDate: now,
    );
    if (d != null && mounted) setState(() => _born = d);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    const gap = SizedBox(height: CruSpace.s32);
    final fields = [
      if (widget.ask.contains('phone'))
        CruTextField(
          label: 'Mobile',
          labelStyle: CruType.headline.tint(c.label),
          controller: _phone,
          hint: '98765 43210',
          tabular: true,
          keyboardType: TextInputType.phone,
          inputFormatters: [
            FilteringTextInputFormatter.allow(RegExp(r'[0-9+ ]')),
            LengthLimitingTextInputFormatter(16),
          ],
          validator: _check,
          onChanged: (_) => setState(() {}),
        ),
      if (widget.ask.contains('gender'))
        ChipQuestion<String>(
          label: 'Gender',
          options: const {'Male': 'Male', 'Female': 'Female', 'Other': 'Other'},
          selected: {?_gender},
          onTap: (g) => setState(() => _gender = _gender == g ? null : g),
        ),
      if (widget.ask.contains('date of birth'))
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Date of birth', style: CruType.headline.tint(c.label)),
            const SizedBox(height: CruSpace.s12),
            PhysioChip(
              label: _born == null ? 'Choose' : DentalFormat.date(_born!),
              selected: _born != null,
              onTap: _pickBorn,
            ),
          ],
        ),
    ];
    final typed = _phone.text.trim() != widget.patient.phone.trim();
    return PhysioSteps(
      saving: _saving,
      onSave: _save,
      steps: [
        PhysioStep(
          title: 'A few details first',
          next: typed || _gender != null || _born != null ? 'Next' : 'Skip',
          children: [
            for (final (i, f) in fields.indexed) ...[if (i > 0) gap, f],
          ],
        ),
      ],
    );
  }
}

/// Reports, X-rays and old prescriptions the patient brought.
class PapersForm extends StatelessWidget {
  const PapersForm({
    super.key,
    required this.files,
    required this.onAdd,
    required this.onOpen,
  });

  /// Added in this session.
  final List<PatientFile> files;
  final VoidCallback onAdd;
  final ValueChanged<PatientFile> onOpen;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    return PhysioSteps(
      saving: false,
      onSave: () => physioFormDone(context),
      steps: [
        PhysioStep(
          title: 'Any reports with them?',
          line: 'X-rays, scans, old prescriptions',
          next: files.isEmpty ? 'None with them' : 'Next',
          children: [
            ...physioRows([
              for (final f in files)
                CruPressable(
                  onTap: () => onOpen(f),
                  semanticLabel: f.name,
                  builder: (context, _) => Padding(
                    padding: const EdgeInsets.symmetric(vertical: CruSpace.s10),
                    child: Row(
                      children: [
                        FileThumb(file: f),
                        const SizedBox(width: CruSpace.s12),
                        Expanded(
                          child: Text(
                            f.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: CruType.row.tint(c.label),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
            ]),
            if (files.isNotEmpty) const SizedBox(height: CruSpace.s16),
            Align(
              alignment: Alignment.centerLeft,
              child: PhysioChip(
                label: files.isEmpty ? 'Scan or add' : 'Add another',
                selected: false,
                onTap: onAdd,
              ),
            ),
          ],
        ),
      ],
    );
  }
}
