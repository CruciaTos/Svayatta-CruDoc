import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:doctor_management_app/features/abdm/domain/abha_input.dart';
import 'package:doctor_management_app/features/patients/data/models/patient.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

/// What the health ID fields of a patient form hold: ABHA typed by hand (not
/// verified) and the last 4 Aadhaar digits with consent. Nothing but the
/// person at the keyboard fills the Aadhaar digits.
class PatientIdInput {
  PatientIdInput([Patient? patient])
    : _old = patient,
      abhaNumber = TextEditingController(text: patient?.abhaNumber ?? ''),
      abhaAddress = TextEditingController(text: patient?.abhaAddress ?? ''),
      aadhaar = TextEditingController(text: patient?.aadhaarLast4 ?? ''),
      consent = patient?.aadhaarConsentAt != null;

  final Patient? _old;
  final TextEditingController abhaNumber;
  final TextEditingController abhaAddress;
  final TextEditingController aadhaar;
  bool consent;

  bool get isNotEmpty =>
      abhaNumber.text.isNotEmpty ||
      abhaAddress.text.isNotEmpty ||
      aadhaar.text.isNotEmpty;

  /// Only what differs from the patient being edited, so an untouched field
  /// never overwrites a value or drops an ABHA verification.
  Map<String, dynamic> changes() {
    final out = <String, dynamic>{};
    var number = abhaNumber.text.trim();
    if (number.isNotEmpty) number = formatAbhaNumber(number);
    final address = abhaAddress.text.trim();
    final oldNumber = _old?.abhaNumber ?? '';
    final oldAddress = _old?.abhaAddress ?? '';
    final numberChanged =
        number.replaceAll('-', '') !=
        oldNumber.replaceAll(RegExp(r'[\s-]'), '');
    if (numberChanged || address != oldAddress) {
      out['abhaNumber'] = number;
      out['abhaAddress'] = address;
      out['abhaVerifiedAt'] = null;
    }
    final last4 = aadhaar.text;
    if (last4 != (_old?.aadhaarLast4 ?? '') ||
        (last4.isNotEmpty && _old?.aadhaarConsentAt == null)) {
      out['aadhaarLast4'] = last4;
      out['aadhaarConsentAt'] = last4.isEmpty ? null : DateTime.now();
    }
    return out;
  }

  void dispose() {
    abhaNumber.dispose();
    abhaAddress.dispose();
    aadhaar.dispose();
  }
}

/// ABHA number, ABHA address and Aadhaar last 4, for both patient forms.
class PatientIdFields extends StatefulWidget {
  const PatientIdFields({
    super.key,
    required this.input,
    this.abhaLocked = false,
    this.onChanged,
  });

  final PatientIdInput input;

  /// The ABHA came from verification and is not typed over.
  final bool abhaLocked;
  final VoidCallback? onChanged;

  @override
  State<PatientIdFields> createState() => _PatientIdFieldsState();
}

class _PatientIdFieldsState extends State<PatientIdFields> {
  static final _address = RegExp(r'^[A-Za-z0-9._]+@[A-Za-z]+$');

  /// Refuses a fifth digit outright: cutting a pasted full number down would
  /// still keep part of it.
  static final _upTo4Digits = TextInputFormatter.withFunction(
    (oldValue, newValue) =>
        RegExp(r'^\d{0,4}$').hasMatch(newValue.text) ? newValue : oldValue,
  );

  PatientIdInput get _input => widget.input;

  String? _validateNumber(String? v) {
    final t = (v ?? '').trim();
    if (t.isEmpty || widget.abhaLocked || t == _input._old?.abhaNumber) {
      return null;
    }
    return RegExp(r'^\d{14}$').hasMatch(t.replaceAll(RegExp(r'[\s-]'), ''))
        ? null
        : 'Enter the 14-digit ABHA number.';
  }

  String? _validateAddress(String? v) {
    final t = (v ?? '').trim();
    if (t.isEmpty || widget.abhaLocked || t == _input._old?.abhaAddress) {
      return null;
    }
    return _address.hasMatch(t) ? null : 'Enter it like name@abdm.';
  }

  void _toggle(FormFieldState<bool> field, bool value) {
    setState(() => _input.consent = value);
    field.didChange(value);
    widget.onChanged?.call();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        CruTextField(
          label: 'ABHA number',
          optional: true,
          controller: _input.abhaNumber,
          enabled: !widget.abhaLocked,
          tabular: true,
          keyboardType: TextInputType.number,
          inputFormatters: [
            FilteringTextInputFormatter.allow(RegExp(r'[0-9 -]')),
            LengthLimitingTextInputFormatter(17),
          ],
          validator: _validateNumber,
          onChanged: (_) => widget.onChanged?.call(),
        ),
        const SizedBox(height: CruSpace.s16),
        CruTextField(
          label: 'ABHA address',
          optional: true,
          controller: _input.abhaAddress,
          enabled: !widget.abhaLocked,
          hint: 'name@abdm',
          keyboardType: TextInputType.emailAddress,
          autocorrect: false,
          validator: _validateAddress,
          onChanged: (_) => widget.onChanged?.call(),
        ),
        const SizedBox(height: CruSpace.s16),
        CruTextField(
          label: 'Aadhaar last 4 digits',
          optional: true,
          controller: _input.aadhaar,
          tabular: true,
          keyboardType: TextInputType.number,
          inputFormatters: [_upTo4Digits],
          enableSuggestions: false,
          autocorrect: false,
          validator: (v) => (v ?? '').isEmpty || v!.length == 4
              ? null
              : 'Enter all 4 digits.',
          onChanged: (v) {
            setState(() {
              if (v.isEmpty) _input.consent = false;
            });
            widget.onChanged?.call();
          },
        ),
        if (_input.aadhaar.text.isNotEmpty)
          FormField<bool>(
            validator: (_) => _input.aadhaar.text.isNotEmpty && !_input.consent
                ? 'Tick this to save the digits.'
                : null,
            builder: (field) => Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const SizedBox(height: CruSpace.s8),
                Row(
                  children: [
                    Checkbox(
                      value: _input.consent,
                      onChanged: (v) => _toggle(field, v ?? false),
                    ),
                    Expanded(
                      child: GestureDetector(
                        onTap: () => _toggle(field, !_input.consent),
                        child: Text(
                          'Patient agreed to store this',
                          style: CruType.text.tint(c.label),
                        ),
                      ),
                    ),
                  ],
                ),
                if (field.errorText != null) CruFieldError(field.errorText!),
              ],
            ),
          ),
      ],
    );
  }
}
