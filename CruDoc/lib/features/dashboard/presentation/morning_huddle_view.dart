import 'package:flutter/material.dart' hide Dialog, showDialog;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import 'package:doctor_management_app/core/ui/pop_from_below.dart';
import 'package:doctor_management_app/features/dashboard/data/providers/morning_huddle_provider.dart';
import 'package:doctor_management_app/features/dashboard/domain/dashboard_format.dart';
import 'package:doctor_management_app/features/dashboard/domain/morning_huddle.dart';
import 'package:doctor_management_app/features/dashboard/presentation/dashboard_actions.dart';
import 'package:doctor_management_app/features/dashboard/presentation/widgets/side_cards.dart';
import 'package:doctor_management_app/features/dental/domain/tooth_numbering.dart';
import 'package:doctor_management_app/features/dental/presentation/desktop/dental_icons.dart';
import 'package:doctor_management_app/features/dental/presentation/desktop/dental_ui.dart';
import 'package:doctor_management_app/features/dental/presentation/desktop/untreated_list.dart'
    show untreatedStillOpen;
import 'package:doctor_management_app/features/dental/records/dental_records_repo.dart';
import 'package:doctor_management_app/features/patients/data/models/patient.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

/// "5 of 12 patients have something pending".
String huddleSummary(MorningHuddle huddle) {
  final all = huddle.patients.length;
  final n = huddle.pending.length;
  if (n == 0) {
    // Not said when part of it could not be read.
    return huddle.notLoaded.isEmpty
        ? 'Nothing pending for ${DashFormat.plural(all, 'patient')}'
        : '${DashFormat.plural(all, 'patient')} still to see';
  }
  return '$n of ${DashFormat.plural(all, 'patient')} '
      '${n == 1 ? 'has' : 'have'} something pending';
}

/// "Check-up and cleaning, due since 12 Aug".
String huddleRecallText(List<HuddleRecall> recalls, DateTime now) {
  final first = recalls.first;
  final d = first.due;
  final today = DateTime(now.year, now.month, now.day);
  final when = !d.isBefore(today)
      ? 'due today'
      : 'due since ${DateFormat(d.year == now.year ? 'd MMM' : 'd MMM yyyy').format(d)}';
  final reason = first.reason.trim();
  final more = recalls.length - 1;
  return '${reason.isEmpty ? 'Recall' : reason}, $when'
      '${more == 0 ? '' : ', and $more more'}';
}

/// Everything pending for [p], one line each. [today] is any time on the day.
List<(CruIconData, String)> huddleLines(
  HuddlePatient p,
  ToothNumbering numbering,
  DateTime today,
) => [
  if (p.untreated case final todo?)
    (DentalIcons.tooth, untreatedStillOpen(todo, numbering)),
  if (p.due > 0) (CruIcons.rupee, '${DashFormat.rupees(p.due)} unpaid'),
  if (p.recalls.isNotEmpty)
    (RecIcons.recall, huddleRecallText(p.recalls, today)),
];

/// The same in a few words, for the card: "Crown, tooth 16 · ₹4,500 unpaid".
String huddleShort(HuddlePatient p, ToothNumbering numbering) => [
  ?p.untreated?.line(numbering),
  if (p.due > 0) '${DashFormat.rupees(p.due)} unpaid',
  if (p.recalls.isNotEmpty) 'Recall due',
].join(' · ');

/// The huddle over the desktop.
Future<void> showMorningHuddle(BuildContext context) => showDialog<void>(
  context: context,
  builder: (_) => Consumer(
    builder: (context, ref, _) {
      final huddle = ref.watch(morningHuddleProvider);
      return DentalPanelDialog(
        title: 'Morning huddle',
        subtitle: huddle == null ? null : huddleSummary(huddle),
        width: CruSize.formDialog,
        body: const MorningHuddleList(),
      );
    },
  ),
);

/// Today's patients in the order they are coming, each with what is still
/// pending for them.
class MorningHuddleList extends ConsumerWidget {
  const MorningHuddleList({super.key, this.onOpen});

  /// Opens a patient; the dashboard's own way when null.
  final void Function(BuildContext context, Patient patient)? onOpen;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.cru;
    final huddle = ref.watch(morningHuddleProvider);
    if (huddle == null) {
      return const Padding(
        padding: EdgeInsets.all(CruSpace.s32),
        child: Center(child: CircularProgressIndicator()),
      );
    }
    if (huddle.patients.isEmpty) {
      return Padding(
        padding: const EdgeInsets.all(CruSpace.s24),
        child: Text(
          'No one left to see today.',
          textAlign: TextAlign.center,
          style: CruType.subhead.tint(c.label2),
        ),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (huddle.notLoaded.isNotEmpty)
          Padding(
            padding: const EdgeInsets.all(CruSpace.s12),
            child: Text(
              "Couldn't load ${huddle.notLoaded.join(' and ')}, "
              'so something may be missing here.',
              style: CruType.subhead.tint(c.amberText),
            ),
          ),
        for (final (i, p) in huddle.patients.indexed) ...[
          if (i > 0) const CruSeparator(indent: 12 + 40 + 12),
          _HuddleRow(
            entry: p,
            complete: huddle.notLoaded.isEmpty,
            onOpen: onOpen ?? DashboardActions.openPatient,
          ),
        ],
      ],
    );
  }
}

class _HuddleRow extends ConsumerWidget {
  const _HuddleRow({
    required this.entry,
    required this.complete,
    required this.onOpen,
  });

  final HuddlePatient entry;
  final bool complete;
  final void Function(BuildContext context, Patient patient) onOpen;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.cru;
    final numbering =
        ref.watch(toothNumberingProvider).value ?? ToothNumbering.fdi;
    final visit = entry.visit;
    final patient = visit.patient;
    final lines = huddleLines(entry, numbering, visit.time);
    final about = [DashFormat.time(visit.time), ?visit.reason].join(' · ');
    final quiet = patient == null
        ? 'No patient record linked'
        : complete
        ? 'Nothing pending'
        : null;

    return DentalListRow(
      semanticLabel: [
        visit.name,
        about,
        if (lines.isEmpty) ?quiet else for (final l in lines) l.$2,
      ].join('. '),
      minHeight: 64,
      onTap: patient == null ? null : () => onOpen(context, patient),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          CruMonogram(name: visit.name, size: 40),
          const SizedBox(width: CruSpace.s12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  visit.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: CruType.callout.w600.tint(c.label),
                ),
                CruTimeText(
                  about,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: CruType.subhead.tabular.tint(c.label2),
                  timeColor: c.accentText,
                ),
                if (lines.isEmpty && quiet != null)
                  Text(quiet, style: CruType.subhead.tint(c.label3)),
                for (final (icon, text) in lines)
                  Padding(
                    padding: const EdgeInsets.only(top: CruSpace.s4),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Padding(
                          padding: const EdgeInsets.only(top: CruSpace.s2),
                          child: CruIcon(icon, size: 16, color: c.amberText),
                        ),
                        const SizedBox(width: CruSpace.s8),
                        Expanded(
                          child: Text(
                            text,
                            style: CruType.subhead.tabular.tint(c.label),
                          ),
                        ),
                      ],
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

/// The dashboard's way in: how many of today's patients have something
/// pending, and the first of them. Nothing once everyone has been seen.
class MorningHuddleCard extends ConsumerWidget {
  const MorningHuddleCard({super.key});

  static const _shown = 3;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final huddle = ref.watch(morningHuddleProvider);
    if (huddle == null || huddle.patients.isEmpty) {
      return const SizedBox.shrink();
    }
    final c = context.cru;
    final numbering =
        ref.watch(toothNumberingProvider).value ?? ToothNumbering.fdi;
    return CruCard(
      semanticLabel: 'Morning huddle',
      padding: const EdgeInsets.fromLTRB(12, 20, 12, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Semantics(
                  header: true,
                  child: Text(
                    'Morning huddle',
                    style: CruType.headline.tint(c.label),
                  ),
                ),
                const SizedBox(height: CruSpace.s2),
                Text(
                  huddleSummary(huddle),
                  style: CruType.subhead.tabular.tint(c.label2),
                ),
              ],
            ),
          ),
          ...withSeparators([
            for (final p in huddle.pending.take(_shown))
              ActionRow(
                icon: p.untreated != null
                    ? DentalIcons.tooth
                    : p.due > 0
                    ? CruIcons.rupee
                    : RecIcons.recall,
                title: p.visit.name,
                subtitle: huddleShort(p, numbering),
                actionLabel: 'Open',
                onAction: () =>
                    DashboardActions.openPatient(context, p.visit.patient!),
              ),
          ]),
          const SizedBox(height: CruSpace.s12),
          CruButton(
            label: "See today's list",
            kind: CruButtonKind.tinted,
            expand: true,
            onPressed: () => showMorningHuddle(context),
          ),
        ],
      ),
    );
  }
}
