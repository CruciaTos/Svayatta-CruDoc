import 'package:flutter/material.dart' hide showDialog;
import 'package:doctor_management_app/core/ui/pop_from_below.dart';
import 'package:intl/intl.dart';

import 'package:doctor_management_app/core/clinic/clinic_permission.dart';
import 'package:doctor_management_app/core/clinic/clinic_session.dart';
import 'package:doctor_management_app/features/abdm/data/abdm_api.dart';
import 'package:doctor_management_app/features/abdm/presentation/abha_flow_dialog.dart';
import 'package:doctor_management_app/features/abdm/presentation/abha_linked_dialog.dart';
import 'package:doctor_management_app/features/patients/data/models/patient.dart';
import 'package:doctor_management_app/features/patients/data/repo/patient_repository.dart';
import 'package:doctor_management_app/features/patients/presentation/patient_details_view.dart';
import 'package:doctor_management_app/features/patients/presentation/widgets/missing_details_dot.dart';
import 'package:doctor_management_app/features/patients/domain/patients_builder.dart';
import 'package:doctor_management_app/features/patients/domain/patients_models.dart';
import 'package:doctor_management_app/features/patients/domain/quick_patient.dart';
import 'package:doctor_management_app/features/patients/presentation/patient_form.dart';
import 'package:doctor_management_app/features/patients/presentation/widgets/details/details_common.dart';
import 'package:doctor_management_app/features/patients/presentation/widgets/details/details_top_bar.dart';
import 'package:doctor_management_app/features/patients/presentation/widgets/patient_dialogs.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

/// The pinned top of Patient details. First line: the way back, the •••
/// menu and New visit. Then the patient: monogram, name, "age · sex ·
/// phone · Patient since", the allergy pill. It stays
/// put while Overview and its sub-screens open and close below it.
class PatientDetailsHeader extends StatelessWidget {
  const PatientDetailsHeader({
    super.key,
    required this.summary,
    required this.allergies,
    required this.onBack,
    required this.menu,
    required this.onNewVisit,
    this.backLabel,
    this.tabs,
    this.actions,
  });

  final PatientSummary summary;

  /// Null when nothing is recorded (the pill is hidden).
  final KnownAllergies? allergies;
  final VoidCallback onBack;

  /// The ••• menu.
  final Widget menu;

  /// Null hides New visit (not part of the person's role).
  final VoidCallback? onNewVisit;

  /// The back link's label while a sub-screen is open ("Overview").
  final String? backLabel;

  /// The switch between Overview and Clinical; null when there is only
  /// Overview.
  final Widget? tabs;

  /// Buttons before the ••• menu (Charting and Recall for dentists).
  /// [compact] is true when the line is short of room: icon buttons then.
  final List<Widget> Function(bool compact)? actions;

  /// Below this width the first line's buttons are icon buttons.
  static const double compactBelow = 720;

  /// Below this width the header is the phone one.
  static const double phoneBelow = 600;
  static const double _phoneMonogram = 44;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    final p = summary.patient;
    final hasPhone = p.phone.trim().isNotEmpty;
    final a = allergies;
    final Widget? allergyPill = a == null
        ? null
        : a.none
        ? const CruInfoPill(
            text: 'No known allergies',
            icon: CruIcons.check,
            tone: CruInfoPillTone.outlined,
          )
        : CruInfoPill(
            text: 'Allergic to ${a.text}',
            icon: CruIcons.warning,
            tone: CruInfoPillTone.allergy,
          );

    return LayoutBuilder(
      builder: (context, box) {
        final phone = box.maxWidth < phoneBelow;
        final meta = [
          phone ? PatientFormat.ageSex(p) : PatientFormat.ageSexLong(p),
          if (hasPhone) PatientFormat.phone(p.phone),
          // A clinic that moved from other software looks patients up by the
          // file number they have always used, so it is shown where there is
          // room for it.
          if (!phone && p.oldId.trim().isNotEmpty) 'ID ${p.oldId.trim()}',
          if (!phone) 'Patient since ${PatientFormat.longDate(p.createdAt)}',
        ].join(' · ');

        final compact = box.maxWidth < compactBelow;
        final topLine = Row(
          children: [
            // Shrinks rather than overflow when a long back label meets
            // the buttons on a narrow phone.
            Expanded(
              child: Align(
                alignment: Alignment.centerLeft,
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: DetailsBackLink(onBack: onBack, label: backLabel),
                ),
              ),
            ),
            if (!phone) ...[
              for (final a in actions?.call(compact) ?? const <Widget>[]) ...[
                a,
                const SizedBox(width: CruSpace.s10),
              ],
            ],
            menu,
            if (onNewVisit != null && !phone) ...[
              const SizedBox(width: CruSpace.s10),
              CruButton(
                label: 'New visit',
                icon: CruIcons.plus,
                onPressed: onNewVisit,
              ),
            ],
          ],
        );
        final name = Semantics(
          header: true,
          child: Text(
            p.fullName,
            style: (phone ? CruType.title2 : CruType.title).tint(c.label),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        );
        final nameRow = Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Flexible(child: name),
            MissingDetailsDot(patient: p),
            if (patientDetailsPending(p)) ...[
              const SizedBox(width: CruSpace.s8),
              DetailsPendingPill(
                onTap: () => showEditPatientSheet(context, patient: p),
              ),
            ],
          ],
        );
        final metaText = Text(
          meta,
          style: CruType.text.tabular.tint(c.label2),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        );
        final canEditAbha =
            ClinicSession.instance.access?.can(ClinicPermission.patientsEdit) ??
            true;
        final number = p.abhaNumber.trim();
        final address = p.abhaAddress.trim();
        final hasAbha = number.isNotEmpty || address.isNotEmpty;
        final verified = p.abhaVerifiedAt != null;
        final Widget? abhaWidget = hasAbha
            ? CruPressable(
                // Typed by hand: the tap verifies it.
                onTap: verified
                    ? () => _onSavedAbhaTap(context, p)
                    : canEditAbha
                    ? () => _onAddAbhaTap(context, p)
                    : null,
                builder: (context, hovered) => CruInfoPill(
                  text: 'ABHA ${number.isNotEmpty ? number : address}',
                  icon: verified ? CruIcons.check : null,
                  tone: CruInfoPillTone.outlined,
                  tabular: true,
                ),
              )
            : canEditAbha
            ? CruPressable(
                onTap: () => _onAddAbhaTap(context, p),
                builder: (context, hovered) => const CruInfoPill(
                  text: 'Add ABHA',
                  icon: CruIcons.plus,
                  tone: CruInfoPillTone.outlined,
                ),
              )
            : null;
        final idPills = <Widget>[
          if (number.isNotEmpty && address.isNotEmpty)
            CruInfoPill(text: address, tone: CruInfoPillTone.outlined),
          if (p.aadhaarLast4.isNotEmpty)
            CruInfoPill(
              text: 'Aadhaar ····${p.aadhaarLast4}',
              tone: CruInfoPillTone.outlined,
              tabular: true,
            ),
        ];
        if (phone) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              topLine,
              const SizedBox(height: CruSpace.s8),
              Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  CruMonogram(name: p.fullName, size: _phoneMonogram),
                  const SizedBox(width: CruSpace.s12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Row(children: [Expanded(child: nameRow)]),
                        const SizedBox(height: CruSpace.s2),
                        metaText,
                      ],
                    ),
                  ),
                ],
              ),
              if (allergyPill != null ||
                  abhaWidget != null ||
                  idPills.isNotEmpty) ...[
                const SizedBox(height: CruSpace.s10),
                Wrap(
                  spacing: CruSpace.s8,
                  runSpacing: CruSpace.s8,
                  children: [
                    ?allergyPill,
                    ?abhaWidget,
                    ...idPills,
                  ],
                ),
              ],
              if (tabs != null) ...[
                const SizedBox(height: CruSpace.s12),
                Align(
                  alignment: Alignment.centerLeft,
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: tabs,
                  ),
                ),
              ],
            ],
          );
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            topLine,
            const SizedBox(height: CruSpace.s12),
            Row(
              children: [
                CruMonogram(name: p.fullName, size: CruSize.monogramPreview),
                const SizedBox(width: CruSpace.s16),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      nameRow,
                      const SizedBox(height: CruSpace.s2),
                      metaText,
                      if (allergyPill != null ||
                  abhaWidget != null ||
                  idPills.isNotEmpty) ...[
                        const SizedBox(height: CruSpace.s8),
                        Wrap(
                          spacing: CruSpace.s8,
                          runSpacing: CruSpace.s8,
                          children: [
                            ?allergyPill,
                            ?abhaWidget,
                            ...idPills,
                          ],
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
            if (tabs != null) ...[
              const SizedBox(height: CruSpace.s16),
              Align(alignment: Alignment.centerLeft, child: tabs),
            ],
          ],
        );
      },
    );
  }

  Future<void> _onSavedAbhaTap(BuildContext context, Patient p) async {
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

  Future<void> _onAddAbhaTap(BuildContext context, Patient p) async {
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
          MaterialPageRoute(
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
    final dobDiffers =
        abhaDob != null &&
        (abhaDob.year != p.dateOfBirth.year ||
            abhaDob.month != p.dateOfBirth.month ||
            abhaDob.day != p.dateOfBirth.day);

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
                      fmt.format(p.dateOfBirth),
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
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          SnackBar(content: Text(e.message)),
        );
      }
    } catch (_) {
      if (context.mounted) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          const SnackBar(content: Text("Couldn't save the ABHA link.")),
        );
      }
    }
  }
}

/// The amber "Details pending" capsule: the patient's record is missing
/// something. Tap opens the edit sheet ([onTap]). Shared by the desktop
/// header and the phone's poster.
class DetailsPendingPill extends StatelessWidget {
  const DetailsPendingPill({super.key, required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    return CruPressable(
      onTap: onTap,
      semanticLabel: 'Details pending. Edit patient.',
      builder: (context, hovered) => Container(
        height: CruSize.infoPill,
        padding: const EdgeInsets.symmetric(horizontal: CruSpace.s10),
        decoration: ShapeDecoration(
          color: hovered ? cruHoverShade(c.amberTint, c) : c.amberTint,
          shape: const StadiumBorder(),
        ),
        child: Center(
          child: Text(
            'Details pending',
            style: CruType.caption.w600.tint(c.amberText),
          ),
        ),
      ),
    );
  }
}
