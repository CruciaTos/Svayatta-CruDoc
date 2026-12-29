import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import 'package:doctor_management_app/core/clinic/clinic_permission.dart';
import 'package:doctor_management_app/core/clinic/clinic_session.dart';
import 'package:doctor_management_app/core/ui/adaptive_alerts.dart';
import 'package:doctor_management_app/features/appointments/data/providers/visit_providers.dart';
import 'package:doctor_management_app/features/appointments/presentation/schedule_visit_sheet.dart';
import 'package:doctor_management_app/features/dashboard/domain/dashboard_format.dart';
import 'package:doctor_management_app/features/dashboard/presentation/dashboard_actions.dart';
import 'package:doctor_management_app/features/dental/domain/tooth_numbering.dart';
import 'package:doctor_management_app/features/dental/domain/untreated.dart';
import 'package:doctor_management_app/features/dental/presentation/desktop/dental_icons.dart';
import 'package:doctor_management_app/features/dental/presentation/desktop/dental_ui.dart';
import 'package:doctor_management_app/features/dental/presentation/providers/untreated_providers.dart';
import 'package:doctor_management_app/features/patients/data/models/patient.dart';
import 'package:doctor_management_app/features/patients/data/providers/patient_providers.dart';
import 'package:doctor_management_app/features/patients/presentation/patient_actions.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

/// "Not done yet" on Treatment plans: everyone with treatment that was
/// agreed, suggested or only found, and never done. One row per patient.
class UntreatedList extends ConsumerWidget {
  const UntreatedList({super.key, required this.query});

  final String query;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final all = ref.watch(untreatedProvider);
    final byId =
        ref.watch(patientsByIdProvider).value ?? const <String, Patient>{};
    if (all == null) return const Center(child: CircularProgressIndicator());
    final q = query.trim().toLowerCase();
    final shown = [
      for (final u in all)
        if (byId[u.patientId] case final p?)
          if (q.isEmpty ||
              p.fullName.toLowerCase().contains(q) ||
              u.items.any((i) => i.label.toLowerCase().contains(q)))
            (patient: p, todo: u),
    ];
    if (shown.isEmpty) {
      return Center(
        child: SingleChildScrollView(
          child: DentalEmptyState(
            icon: DentalIcons.plan,
            title: q.isEmpty ? 'Nothing waiting' : 'No one here',
            // It can only know what was recorded.
            body: q.isEmpty
                ? 'Treatment that was agreed, suggested or found on the '
                      'tooth chart or an X-ray, and not done, is listed here.'
                : 'Try another search.',
          ),
        ),
      );
    }
    final recent = [
      for (final s in shown)
        if (s.todo.recent case final r?) (patient: s.patient, todo: r),
    ];
    final older = [
      for (final s in shown)
        if (s.todo.recent == null) s,
    ];
    return ListView(
      children: [
        for (final (i, s) in recent.indexed) ...[
          if (i > 0) const CruSeparator(indent: 12 + 40 + 12),
          _UntreatedRow(patient: s.patient, todo: s.todo),
        ],
        if (older.isNotEmpty) ...[
          DentalGroupLabel(
            'Older than a year',
            trailing: DashFormat.plural(older.length, 'patient'),
          ),
          for (final (i, s) in older.indexed) ...[
            if (i > 0) const CruSeparator(indent: 12 + 40 + 12),
            _UntreatedRow(patient: s.patient, todo: s.todo),
          ],
        ],
      ],
    );
  }
}

class _UntreatedRow extends ConsumerWidget {
  const _UntreatedRow({required this.patient, required this.todo});

  final Patient patient;
  final UntreatedPatient todo;

  Future<void> _message(BuildContext context, WidgetRef ref) =>
      PatientActions.whatsApp(
        context,
        patient,
        message: untreatedMessage(
          name: patient.fullName,
          doctor: ref.read(lastDoctorNameProvider(patient.id)),
        ),
      );

  Future<void> _book(BuildContext context, WidgetRef ref) =>
      showScheduleVisitSheet(
        context,
        patient: patient,
        visitRepository: ref.read(visitRepositoryProvider),
      );

  void _close(
    BuildContext context,
    WidgetRef ref,
    UntreatedOutcome outcome, {
    int? months,
  }) {
    final now = DateTime.now();
    closeUntreated(
      context,
      ref,
      patientId: patient.id,
      name: patient.fullName,
      items: todo.items,
      outcome: outcome,
      until: months == null
          ? null
          : DateTime(now.year, now.month + months, now.day),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.cru;
    final phone = cruIsPhone(context);
    final numbering =
        ref.watch(toothNumberingProvider).value ?? ToothNumbering.fdi;
    final canBook = ref.watch(clinicCanProvider(ClinicPermission.schedule));
    final canClose = ref.watch(clinicCanProvider(ClinicPermission.clinicalEdit));
    final money = ref.watch(clinicCanProvider(ClinicPermission.revenue));
    final price = todo.items.fold(0.0, (t, i) => t + i.price);
    final next = todo.nextVisit;
    final first = todo.items.first;
    final state = next != null
        ? 'Coming ${DateFormat('EEE d MMM').format(next)}: raise it then'
        : '${first.group.label}, since ${DateFormat('d MMM yyyy').format(first.since)}';

    void more() => showCruActions(
      context,
      title: patient.fullName,
      actions: [
        if (phone && next == null) ...[
          CruAction(label: 'WhatsApp', onTap: () => _message(context, ref)),
          if (canBook)
            CruAction(label: 'Book a visit', onTap: () => _book(context, ref)),
        ],
        if (canClose) ...[
          CruAction(
            label: 'Watching: ask again in 3 months',
            onTap: () =>
                _close(context, ref, UntreatedOutcome.watching, months: 3),
          ),
          CruAction(
            label: 'Watching: ask again in 6 months',
            onTap: () =>
                _close(context, ref, UntreatedOutcome.watching, months: 6),
          ),
          CruAction(
            label: UntreatedOutcome.elsewhere.label,
            onTap: () => _close(context, ref, UntreatedOutcome.elsewhere),
          ),
          CruAction(
            label: UntreatedOutcome.notInterested.label,
            onTap: () => _close(context, ref, UntreatedOutcome.notInterested),
          ),
        ],
      ],
    );
    final hasMore = canClose || (phone && next == null);

    return DentalListRow(
      semanticLabel:
          '${patient.fullName}. ${todo.line(numbering)}. $state',
      minHeight: 64,
      onTap: () => DashboardActions.openPatient(context, patient),
      child: Row(
        children: [
          CruMonogram(name: patient.fullName, size: 40),
          const SizedBox(width: CruSpace.s12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  patient.fullName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: CruType.callout.w600.tint(c.label),
                ),
                Text(
                  todo.line(numbering),
                  maxLines: phone ? 2 : 1,
                  overflow: TextOverflow.ellipsis,
                  style: CruType.subhead.tabular.tint(c.label),
                ),
                Text(
                  state,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: CruType.caption.tabular.tint(
                    next != null ? c.accentText : c.label2,
                  ),
                ),
              ],
            ),
          ),
          if (!phone && money && price > 0) ...[
            const SizedBox(width: CruSpace.s16),
            Text(
              DashFormat.rupees(price),
              style: CruType.row.tabular.tint(c.label),
            ),
          ],
          if (!phone && next == null) ...[
            const SizedBox(width: CruSpace.s16),
            CruCapsuleButton(
              label: 'WhatsApp',
              onPressed: () => _message(context, ref),
            ),
            if (canBook) ...[
              const SizedBox(width: CruSpace.s8),
              CruCapsuleButton(
                label: 'Book',
                onPressed: () => _book(context, ref),
              ),
            ],
          ],
          if (hasMore) ...[
            const SizedBox(width: CruSpace.s8),
            CruCapsuleButton(
              label: 'More',
              semanticLabel: 'Options for ${patient.fullName}',
              onPressed: more,
            ),
          ],
        ],
      ),
    );
  }
}

/// One line on the patient's page: they are here, so it can be raised now.
/// Nothing at all when nothing is waiting.
class UntreatedBanner extends ConsumerWidget {
  const UntreatedBanner({super.key, required this.patient, this.onOpen});

  final Patient patient;
  final VoidCallback? onOpen;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final todo = ref.watch(patientUntreatedProvider(patient.id));
    if (todo == null) return const SizedBox.shrink();
    final c = context.cru;
    final numbering =
        ref.watch(toothNumberingProvider).value ?? ToothNumbering.fdi;
    final text = untreatedStillOpen(todo, numbering);
    return Padding(
      padding: const EdgeInsets.only(bottom: CruSpace.cardGap),
      child: CruPressable(
        onTap: onOpen,
        scaleOnPress: false,
        semanticLabel: 'Still to do. $text',
        builder: (context, hovered) => CruCard(
          padding: const EdgeInsets.symmetric(
            horizontal: CruSpace.s16,
            vertical: CruSpace.s12,
          ),
          child: Row(
            children: [
              const CruIconTile(icon: DentalIcons.tooth),
              const SizedBox(width: CruSpace.s12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Still to do',
                      style: CruType.callout.w600.tint(c.amberText),
                    ),
                    Text(
                      text,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: CruType.subhead.tabular.tint(c.label2),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// "Decay, tooth 36, found in August 2026, and 2 more".
String untreatedStillOpen(UntreatedPatient todo, ToothNumbering numbering) {
  final first = todo.items.first;
  final verb = switch (first.group) {
    UntreatedGroup.agreed => 'agreed',
    UntreatedGroup.suggested => 'suggested',
    UntreatedGroup.noPlan => 'found',
  };
  final more = todo.items.length - 1;
  return '${first.text(numbering)}, $verb in '
      '${DateFormat('MMMM yyyy').format(first.since)}'
      '${more == 0 ? '' : ', and $more more'}';
}
