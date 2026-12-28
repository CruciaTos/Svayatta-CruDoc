/// What both shells do with the ABHA flow: the patient header's pill and
/// linking a verified ABHA to a patient.
library;

import 'package:flutter/material.dart' hide Dialog, showDialog;
import 'package:intl/intl.dart';

import 'package:doctor_management_app/core/clinic/clinic_permission.dart';
import 'package:doctor_management_app/core/clinic/clinic_session.dart';
import 'package:doctor_management_app/core/ui/cru_route.dart';
import 'package:doctor_management_app/core/ui/pop_from_below.dart';
import 'package:doctor_management_app/features/abdm/data/abdm_api.dart';
import 'package:doctor_management_app/features/abdm/presentation/abha_flow_dialog.dart';
import 'package:doctor_management_app/features/abdm/presentation/abha_linked_dialog.dart';
import 'package:doctor_management_app/features/patients/data/models/patient.dart';
import 'package:doctor_management_app/features/patients/data/repo/patient_repository.dart';
import 'package:doctor_management_app/features/patients/presentation/patient_details_view.dart';
import 'package:doctor_management_app/features/patients/presentation/widgets/patient_dialogs.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

/// ABDM's gender codes as the patient form's choices.
String? abdmGender(String raw) => switch (raw.trim().toUpperCase()) {
  'M' || 'MALE' => 'Male',
  'F' || 'FEMALE' => 'Female',
  'O' || 'OTHER' || 'T' => 'Other',
  _ => null,
};

/// Links a verified ABHA to a saved patient. Never throws: returns what went
/// wrong, or null.
Future<String?> linkAbhaToPatient(
  PatientRepository repository,
  String id,
  AbhaResult abha,
) async {
  try {
    final r = await AbdmApi.instance.link(flowId: abha.flowId, patientId: id);
    if (!r.linked) return 'This ABHA is already linked to another patient.';
    await repository.updatePatient(id, {
      'abhaNumber': abha.profile.abhaNumber,
      'abhaAddress': abha.profile.abhaAddress,
      'abhaVerifiedAt': DateTime.now(),
    });
    return null;
  } on AbdmException catch (e) {
    return e.message;
  } catch (_) {
    return "Couldn't link the ABHA.";
  }
}

/// What a patient's ABHA offers now: adding one, verifying one typed by hand,
/// or showing the verified one's card. Null when the person may not add one.
({String label, CruIconData icon, VoidCallback onTap})? patientAbhaAction(
  BuildContext context,
  Patient p,
) {
  const icon = CruIconData.glyph(PhosphorIconsRegular.identificationCard);
  final none = p.abhaNumber.trim().isEmpty && p.abhaAddress.trim().isEmpty;
  if (!none && p.abhaVerifiedAt != null) {
    return (
      label: 'ABHA card',
      icon: icon,
      onTap: () => _viewSavedAbha(context, p),
    );
  }
  final canEdit =
      ClinicSession.instance.access?.can(ClinicPermission.patientsEdit) ?? true;
  if (!canEdit) return null;
  return (
    label: none ? 'Add ABHA' : 'Verify ABHA',
    icon: icon,
    onTap: () => _addAbha(context, p),
  );
}

/// The ABHA pill on a patient's header: the saved ABHA (a check once verified;
/// a tap verifies or shows the card), or "Add ABHA". Null when there is
/// nothing to show and the person may not add one.
Widget? patientAbhaPill(BuildContext context, Patient p) {
  final action = patientAbhaAction(context, p);
  final number = p.abhaNumber.trim();
  final address = p.abhaAddress.trim();
  if (number.isEmpty && address.isEmpty) {
    if (action == null) return null;
    return CruPressable(
      onTap: action.onTap,
      semanticLabel: 'Add ABHA',
      builder: (context, hovered) => const CruInfoPill(
        text: 'Add ABHA',
        icon: CruIcons.plus,
        tone: CruInfoPillTone.outlined,
      ),
    );
  }
  return CruPressable(
    onTap: action?.onTap,
    builder: (context, hovered) => CruInfoPill(
      text: 'ABHA ${number.isNotEmpty ? number : address}',
      icon: p.abhaVerifiedAt != null ? CruIcons.check : null,
      tone: CruInfoPillTone.outlined,
      tabular: true,
    ),
  );
}

Future<void> _viewSavedAbha(BuildContext context, Patient p) async {
  final verify = await showDialog<bool>(
    context: context,
    builder: (dCtx) => PatientDialog(
      title:
          'ABHA ${p.abhaNumber.trim().isNotEmpty ? p.abhaNumber.trim() : p.abhaAddress.trim()}',
      body: Text(
        'Verify ABHA to view or download the card.',
        style: CruType.text.tint(dCtx.cru.label2),
      ),
      cancelLabel: 'Close',
      confirmLabel: 'View card',
      onConfirm: () => Navigator.of(dCtx).pop(true),
    ),
  );
  if (verify != true || !context.mounted) return;
  await showAbhaFlowDialog(context, patient: p);
}

Future<void> _addAbha(BuildContext context, Patient p) async {
  final res = await showAbhaFlowDialog(context, patient: p);
  if (res == null || !context.mounted) return;

  if (res.existingPatientId != null && res.existingPatientId != p.id) {
    final openExisting = await showAbhaLinkedDialog(
      context,
      profile: res.profile,
      patientId: res.existingPatientId!,
    );
    if (openExisting == true && context.mounted) {
      Navigator.of(context).push(
        CruPageRoute(
          builder: (_) =>
              PatientDetailsScreen(patientId: res.existingPatientId!),
        ),
      );
    }
    return;
  }

  final abhaName = res.profile.name.trim();
  final abhaDob = res.profile.dateOfBirth;
  final nameDiffers =
      abhaName.isNotEmpty &&
      abhaName.toLowerCase() != p.fullName.trim().toLowerCase();
  final cruDob = p.knownDateOfBirth;
  final dobDiffers =
      abhaDob != null &&
      cruDob != null &&
      (abhaDob.year != cruDob.year ||
          abhaDob.month != cruDob.month ||
          abhaDob.day != cruDob.day);

  var overwriteDemographics = false;
  if (nameDiffers || dobDiffers) {
    final fmt = DateFormat('d MMM yyyy');
    final choice = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (dCtx) => PatientDialog(
        title: 'ABHA details differ from CruDoc',
        cancelLabel: 'Keep CruDoc details',
        confirmLabel: 'Update from ABHA',
        onConfirm: () => Navigator.of(dCtx).pop(true),
        body: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text('ABHA', style: CruType.subhead.tint(dCtx.cru.label2)),
                  const SizedBox(height: CruSpace.s4),
                  Text(abhaName, style: CruType.text),
                  Text(
                    abhaDob != null ? fmt.format(abhaDob) : '—',
                    style: CruType.caption.tint(dCtx.cru.label2),
                  ),
                ],
              ),
            ),
            const SizedBox(width: CruSpace.s16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text('CruDoc', style: CruType.subhead.tint(dCtx.cru.label2)),
                  const SizedBox(height: CruSpace.s4),
                  Text(p.fullName.trim(), style: CruType.text),
                  Text(
                    cruDob == null ? 'Not known' : fmt.format(cruDob),
                    style: CruType.caption.tint(dCtx.cru.label2),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
    if (choice == null || !context.mounted) return;
    overwriteDemographics = choice;
  }

  try {
    final linkRes = await AbdmApi.instance.link(
      flowId: res.flowId,
      patientId: p.id,
    );
    if (!linkRes.linked) {
      if (context.mounted) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          const SnackBar(
            content: Text('This ABHA is already linked to another patient.'),
          ),
        );
      }
      return;
    }

    final updates = <String, dynamic>{
      'abhaNumber': res.profile.abhaNumber,
      'abhaAddress': res.profile.abhaAddress,
      'abhaVerifiedAt': DateTime.now(),
    };
    // A date the record lacks is filled in without asking.
    if (cruDob == null && abhaDob != null) updates['dateOfBirth'] = abhaDob;
    if (overwriteDemographics) {
      if (nameDiffers) {
        final parts = abhaName.split(RegExp(r'\s+'));
        updates['firstName'] = parts.first;
        updates['lastName'] = parts.length > 1
            ? parts.sublist(1).join(' ')
            : '';
      }
      if (dobDiffers) {
        updates['dateOfBirth'] = abhaDob;
      }
    }
    await PatientRepository().updatePatient(p.id, updates);
  } on AbdmException catch (e) {
    if (context.mounted) {
      ScaffoldMessenger.maybeOf(
        context,
      )?.showSnackBar(SnackBar(content: Text(e.message)));
    }
  } catch (_) {
    if (context.mounted) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        const SnackBar(content: Text("Couldn't save the ABHA link.")),
      );
    }
  }
}
