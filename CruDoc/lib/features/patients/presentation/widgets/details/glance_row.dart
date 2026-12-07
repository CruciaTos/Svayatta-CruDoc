import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:doctor_management_app/features/appointments/data/model/visits_model.dart';
import 'package:doctor_management_app/features/dashboard/domain/dashboard_format.dart';
import 'package:doctor_management_app/features/dental/records/dental_records_repo.dart';
import 'package:doctor_management_app/features/dental/records/recalls.dart';
import 'package:doctor_management_app/features/mobile/mobile_kit.dart';
import 'package:doctor_management_app/features/patients/domain/patients_builder.dart';
import 'package:doctor_management_app/features/patients/domain/patients_models.dart';
import 'package:doctor_management_app/features/patients/presentation/widgets/details/visits_card.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

/// Phone Patient details' glance lines: three quiet aligned lines (Last,
/// Next, Due) straight on the page background with no box or dividers.
class PatientGlanceCard extends ConsumerWidget {
  const PatientGlanceCard({
    super.key,
    required this.summary,
    required this.now,
    required this.due,
    required this.dueCount,
    required this.isDentist,
    required this.onOpenVisit,
    required this.onNewVisit,
    required this.onRecordPayment,
    required this.showDue,
    required this.showClinical,
  });

  final PatientSummary summary;
  final DateTime now;

  /// What the patient owes (same total as the Payments card).
  final double due;

  /// How many things make up [due].
  final int dueCount;
  final bool isDentist;
  final ValueChanged<Visit> onOpenVisit;

  /// Null when the person can't book: Next is then plain text.
  final VoidCallback? onNewVisit;

  /// Null when the person can't take payments.
  final VoidCallback? onRecordPayment;

  /// Billing roles only; without it only Last and Next show.
  final bool showDue;

  /// Names the last/next visit's treatment (clinical roles only).
  final bool showClinical;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.cru;
    final last = summary.lastVisit;
    final next = summary.upcoming(now).firstOrNull;
    final recall = isDentist
        ? patientRecallInfo(
            ref
                .watch(
                  patientRecordsProvider((
                    patientId: summary.id,
                    kind: RecKind.recall,
                  )),
                )
                .value,
            now: now,
          )
        : null;

    final Widget lastLine = last == null
        ? _GlanceLine(
            label: 'Last',
            value: 'No visits yet',
            valueColor: c.label2,
            semantic: 'Last visit: none yet',
          )
        : _GlanceLine(
            label: 'Last',
            value: showClinical
                ? '${DashFormat.shortDate(last.scheduledStart)} · ${visitTitle(last)}'
                : DashFormat.shortDate(last.scheduledStart),
            semantic:
                'Last visit ${DashFormat.shortDate(last.scheduledStart)}'
                '${showClinical ? ', ${visitTitle(last)}' : ''}. Open it.',
            onTap: () => onOpenVisit(last),
          );

    final Widget nextLine;
    if (next != null) {
      final day = PatientFormat.day(next.scheduledStart, now);
      final time = DashFormat.time(next.scheduledStart);
      nextLine = _GlanceLine(
        label: 'Next',
        value: showClinical
            ? '$day · $time · ${visitTitle(next)}'
            : '$day · $time',
        valueColor: c.accentText,
        semantic:
            'Next visit ${PatientFormat.dayTimeInline(next.scheduledStart, now)}.'
            ' Open it.',
        onTap: () => onOpenVisit(next),
      );
    } else if (recall != null && recall.due != null) {
      nextLine = _GlanceLine(
        label: 'Next',
        value:
            '${recall.overdue ? 'Recall overdue' : 'Recall'} · ${DashFormat.shortDate(recall.due!)}',
        valueColor: recall.overdue ? c.amberText : c.label,
        semantic: '${recall.label}. Change it.',
        onTap: () => showSetRecallDialog(
          context,
          patient: summary.patient,
          existing: recall.existing,
        ),
      );
    } else if (onNewVisit != null) {
      nextLine = _GlanceLine(
        label: 'Next',
        value: 'Book a visit',
        valueColor: c.accentText,
        leading: CruIcon(
          CruIcons.plus,
          size: 13,
          strokeWidth: 2.2,
          color: c.accentText,
        ),
        semantic: 'No visit booked. Book a visit.',
        onTap: onNewVisit,
      );
    } else {
      nextLine = _GlanceLine(
        label: 'Next',
        value: 'No visit booked',
        valueColor: c.label2,
        semantic: 'No visit booked',
      );
    }

    final Widget dueLine = due > 0
        ? _GlanceLine(
            label: 'Due',
            value:
                '${PatientFormat.rupees(due)} · ${DashFormat.plural(dueCount, 'item')}',
            valueColor: c.amberText,
            semantic: '${PatientFormat.rupees(due)} due. Record a payment.',
            onTap: onRecordPayment,
          )
        : _GlanceLine(
            label: 'Due',
            value: 'Paid up',
            leading: CruIcon(
              CruIcons.check,
              size: 13,
              strokeWidth: 2.4,
              color: c.greenText,
            ),
            semantic: 'Paid up. Nothing due.',
          );

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: CruSpace.s4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          lastLine,
          nextLine,
          if (showDue) dueLine,
        ],
      ),
    );
  }
}

class _GlanceLine extends StatelessWidget {
  const _GlanceLine({
    required this.label,
    required this.value,
    required this.semantic,
    this.valueColor,
    this.leading,
    this.onTap,
  });

  final String label;
  final String value;
  final String semantic;
  final Color? valueColor;
  final Widget? leading;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    final valueStyle = MobileType.subhead.w500.tabular.tint(
      valueColor ?? c.label,
    );
    return CruPressable(
      onTap: onTap,
      scaleOnPress: false,
      semanticLabel: semantic,
      builder: (context, hovered) => Padding(
        padding: const EdgeInsets.symmetric(vertical: CruSpace.s6),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              width: 48,
              child: Text(label, style: MobileType.subhead.tint(c.label3)),
            ),
            const SizedBox(width: CruSpace.s12),
            Expanded(
              child: Align(
                alignment: Alignment.centerRight,
                child: Wrap(
                  alignment: WrapAlignment.end,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: CruSpace.s4,
                  children: [
                    if (leading != null) leading!,
                    Text(
                      value,
                      textAlign: TextAlign.end,
                      style: hovered && onTap != null
                          ? valueStyle.tint(c.accentText)
                          : valueStyle,
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
