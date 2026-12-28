import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:doctor_management_app/features/dashboard/data/providers/morning_huddle_provider.dart';
import 'package:doctor_management_app/features/dashboard/presentation/morning_huddle_view.dart';
import 'package:doctor_management_app/features/dental/records/dental_records_repo.dart';
import 'package:doctor_management_app/features/mobile/mobile_kit.dart';
import 'package:doctor_management_app/features/mobile/mobile_more.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

/// Home's way into the morning huddle. The home screen shows it only while
/// someone is still to be seen.
class MobileHuddleRow extends ConsumerWidget {
  const MobileHuddleRow({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final huddle = ref.watch(morningHuddleProvider);
    if (huddle == null) return const SizedBox.shrink();
    return MobileRowGroup(
      children: [
        MobileRow(
          leading: const MobileIconTile(icon: RecIcons.checklist),
          title: 'Morning huddle',
          subtitle: huddleSummary(huddle),
          chevron: true,
          onTap: () => pushMobile(
            context,
            const MobileHostPage(backLabel: 'Home', child: MobileHuddlePage()),
          ),
        ),
      ],
    );
  }
}

class MobileHuddlePage extends ConsumerWidget {
  const MobileHuddlePage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final huddle = ref.watch(morningHuddleProvider);
    return ListView(
      padding: EdgeInsets.fromLTRB(
        MobileMetrics.gutter,
        0,
        MobileMetrics.gutter,
        MediaQuery.paddingOf(context).bottom + CruSpace.s24,
      ),
      children: [
        Semantics(
          header: true,
          child: Text(
            'Morning huddle',
            style: CruType.title2.tint(mobileInk(context)),
          ),
        ),
        if (huddle != null) ...[
          const SizedBox(height: CruSpace.s2),
          Text(
            huddleSummary(huddle),
            style: CruType.subhead.tabular.tint(mobileInk(context)),
          ),
        ],
        const SizedBox(height: CruSpace.s16),
        const MobileCard(
          padding: EdgeInsets.all(CruSpace.s4),
          child: MorningHuddleList(onOpen: openMobilePatient),
        ),
      ],
    );
  }
}
