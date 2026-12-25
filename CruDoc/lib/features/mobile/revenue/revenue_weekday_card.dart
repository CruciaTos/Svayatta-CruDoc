import 'package:flutter/material.dart';

import 'package:doctor_management_app/features/dashboard/domain/dashboard_format.dart';
import 'package:doctor_management_app/features/mobile/mobile_kit.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

const _days = [
  'Monday',
  'Tuesday',
  'Wednesday',
  'Thursday',
  'Friday',
  'Saturday',
  'Sunday',
];

/// Which weekdays bring money in: seven columns, the best one lit. Tapping
/// another shows its amount.
class RevenueWeekdayCard extends StatefulWidget {
  const RevenueWeekdayCard({super.key, required this.totals});

  /// Monday first.
  final List<double> totals;

  @override
  State<RevenueWeekdayCard> createState() => _RevenueWeekdayCardState();
}

class _RevenueWeekdayCardState extends State<RevenueWeekdayCard> {
  int? _picked;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    final totals = widget.totals;
    final high = totals.fold(0.0, (m, v) => v > m ? v : m);
    final best = totals.indexOf(high);
    final shown = _picked ?? best;
    return MobileCard(
      padding: const EdgeInsets.all(CruSpace.s16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            shown == best ? 'Best day of the week' : 'Day of the week',
            style: MobileType.groupLabel.tint(c.label),
          ),
          const SizedBox(height: CruSpace.s2),
          Text(
            '${_days[shown]}s, ${DashFormat.rupees(totals[shown])} in all',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: MobileType.subhead.tabular.tint(c.label2),
          ),
          const SizedBox(height: CruSpace.s16),
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              for (final (i, v) in totals.indexed) ...[
                if (i > 0) const SizedBox(width: CruSpace.s8),
                Expanded(
                  child: _column(c, i, high <= 0 ? 0 : v / high, shown),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }

  Widget _column(CruColors c, int i, double share, int shown) {
    final on = i == shown;
    return Semantics(
      selected: on,
      child: CruPressable(
        onTap: () {
          MobileHaptics.select();
          setState(() => _picked = i);
        },
        semanticLabel: '${_days[i]}s, ${DashFormat.rupees(widget.totals[i])}',
        scaleOnPress: false,
        builder: (context, _) => Column(
          children: [
            Container(
              height: 88,
              alignment: Alignment.bottomCenter,
              decoration: ShapeDecoration(
                color: c.inset,
                shape: cruShape(CruRadius.iconTile),
              ),
              child: AnimatedContainer(
                duration: CruMotion.of(context),
                curve: CruMotion.curve,
                width: double.infinity,
                // A day with money always shows; one without never does.
                height: share <= 0 ? 0 : 10 + 78 * share,
                decoration: ShapeDecoration(
                  color: on ? c.barActive : c.barMuted,
                  shape: cruShape(CruRadius.iconTile),
                ),
              ),
            ),
            const SizedBox(height: CruSpace.s8),
            Text(
              _days[i].substring(0, 1),
              style: on
                  ? MobileType.micro.w600.tint(c.label)
                  : MobileType.micro.tint(c.label3),
            ),
          ],
        ),
      ),
    );
  }
}
