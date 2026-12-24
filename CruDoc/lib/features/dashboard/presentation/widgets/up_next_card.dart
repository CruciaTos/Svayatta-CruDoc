import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:doctor_management_app/core/providers/specialty_provider.dart';
import 'package:doctor_management_app/features/dashboard/domain/dashboard_format.dart';
import 'package:doctor_management_app/features/dashboard/domain/dashboard_models.dart';
import 'package:doctor_management_app/features/dashboard/presentation/dashboard_actions.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

/// The dark olive surface a physiotherapist's home visit gets in place of
/// the ink-blue Up next card (desktop and phone).
abstract final class HomeVisitInk {
  static const gradient = [Color(0xFF3F4A22), Color(0xFF5B6B2E)];
  static const border = Color(0xFFA3B86C);

  /// Soft olive for labels and the icon on the gradient.
  static const accent = Color(0xFFD4E0A8);
}

/// The earliest waiting patient on the ink surface.
///
/// A physiotherapist's home visit gets the olive [HomeVisitInk] surface
/// with the address, instead of the ink-blue one.
///
/// The "Alerts and vitals" block from the design is not shown: patients
/// have no allergy field and no pre-consultation vitals are recorded
/// (GAPs, see IMPLEMENTATION_REPORT.md).
class UpNextCard extends ConsumerWidget {
  const UpNextCard({super.key, required this.data, required this.navigate});

  final UpNextData data;
  final ValueChanged<int> navigate;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final home = data.isHomeVisit && ref.watch(isPhysiotherapyProvider);
    final soft = home ? HomeVisitInk.accent : const Color(0xFFBFDBFE);
    // Someone else is still being served and sessions don't run in parallel:
    // Start can't work, so the way out is shown right here.
    final blocked =
        data.servingName != null && !ref.watch(isPhysiotherapyProvider);
    return CruInkCard(
      semanticLabel: home ? 'Up next, home visit' : 'Up next',
      colors: home ? HomeVisitInk.gradient : null,
      borderColor: home ? HomeVisitInk.border : null,
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
      child: Builder(
        builder: (context) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      CruIcon(
                        home ? CruIcons.home : CruIcons.sparkle,
                        size: 13,
                        color: home ? soft : const Color(0xFF93C5FD),
                      ),
                      const SizedBox(width: 6),
                      Text(
                        home ? 'UP NEXT · HOME VISIT' : 'UP NEXT',
                        style: TextStyle(
                          fontFamily: CruType.family,
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 1.0,
                          color: soft,
                        ),
                      ),
                    ],
                  ),
                  const Spacer(),
                  CruPill(
                    text: 'Waiting ${DashFormat.minutes(data.waitMinutes)}',
                    icon: CruIcons.clock,
                    background: const Color(0xFFFEF3C7),
                    foreground: const Color(0xFF92400E),
                    borderColor: const Color(0xFFF59E0B),
                    borderWidth: 1.2,
                  ),
                  const SizedBox(width: CruSpace.s6),
                  _MoreMenu(data: data, navigate: navigate),
                ],
              ),
              const SizedBox(height: CruSpace.s12),
              Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  CruPressable(
                    onTap: data.patient == null
                        ? null
                        : () => DashboardActions.openPatient(
                            context,
                            data.patient!,
                          ),
                    tooltip: data.patient != null
                        ? 'Open patient history'
                        : null,
                    scaleOnPress: false,
                    builder: (context, hovered) => Container(
                      padding: const EdgeInsets.all(2),
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: Colors.white.withValues(
                            alpha: hovered ? 0.8 : 0.4,
                          ),
                          width: 1,
                        ),
                      ),
                      child: CruMonogram(
                        name: data.name,
                        size: 40,
                        background: Colors.white.withValues(
                          alpha: hovered ? 0.35 : 0.20,
                        ),
                        foreground: Colors.white,
                        showRing: false,
                      ),
                    ),
                  ),
                  const SizedBox(width: CruSpace.s12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        CruPressable(
                          onTap: data.patient == null
                              ? null
                              : () => DashboardActions.openPatient(
                                  context,
                                  data.patient!,
                                ),
                          tooltip: data.patient != null
                              ? 'Open patient history'
                              : null,
                          scaleOnPress: false,
                          builder: (context, hovered) => Text(
                            data.name,
                            style: CruType.headline.w700.copyWith(
                              color: hovered && data.patient != null
                                  ? const Color(0xFFBFDBFE)
                                  : Colors.white,
                              decoration: hovered && data.patient != null
                                  ? TextDecoration.underline
                                  : TextDecoration.none,
                              decorationColor: const Color(0xFFBFDBFE),
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        const SizedBox(height: CruSpace.s2),
                        Text(
                          data.details,
                          style: CruType.caption.tabular.tint(soft),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                    ),
                  ),
                  if (data.tokenNumber != null) ...[
                    const SizedBox(width: CruSpace.s8),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 4,
                      ),
                      decoration: ShapeDecoration(
                        color: Colors.white.withValues(alpha: 0.16),
                        shape: cruShape(
                          CruRadius.control,
                          side: BorderSide(
                            color: Colors.white.withValues(alpha: 0.28),
                          ),
                        ),
                      ),
                      child: Text(
                        '# ${data.tokenNumber}',
                        style: const TextStyle(
                          fontFamily: CruType.family,
                          fontSize: 22,
                          fontWeight: FontWeight.w900,
                          letterSpacing: -0.5,
                          height: 1.0,
                          color: Colors.white,
                          fontFeatures: CruType.tabular,
                        ),
                      ),
                    ),
                  ],
                ],
              ),
              if (home && data.homeAddress != null) ...[
                const SizedBox(height: CruSpace.s10),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 6,
                  ),
                  decoration: ShapeDecoration(
                    color: Colors.white.withValues(alpha: 0.10),
                    shape: cruShape(8),
                  ),
                  child: Row(
                    children: [
                      CruIcon(CruIcons.home, size: 14, color: soft),
                      const SizedBox(width: CruSpace.s8),
                      Expanded(
                        child: Text(
                          data.homeAddress!,
                          style: CruType.callout.tint(Colors.white),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
              const SizedBox(height: CruSpace.s12),
              SizedBox(
                width: double.infinity,
                child: CruButton(
                  label: home ? 'Start session' : 'Start consultation',
                  icon: CruIcons.play,
                  // Greyed while someone is being served: the Finish / Not
                  // started actions below are the way forward.
                  onPressed: blocked
                      ? null
                      : () => DashboardActions.startConsultation(
                          context,
                          ref,
                          data,
                          navigate: navigate,
                        ),
                ),
              ),
              if (blocked) ...[
                const SizedBox(height: CruSpace.s8),
                Text(
                  'With ${data.servingName} now',
                  style: CruType.caption.tabular.tint(soft),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                const SizedBox(height: CruSpace.s8),
                Row(
                  children: [
                    Expanded(
                      child: _BlockedAction(
                        label: 'Open',
                        onTap: () => navigate(DesktopTab.queue),
                      ),
                    ),
                    const SizedBox(width: CruSpace.s8),
                    Expanded(
                      child: _BlockedAction(
                        label: 'Finish',
                        onTap: () =>
                            DashboardActions.finishServing(context, ref, data),
                      ),
                    ),
                    if (data.servingCalledOnly) ...[
                      const SizedBox(width: CruSpace.s8),
                      Expanded(
                        child: _BlockedAction(
                          label: 'Not started',
                          onTap: () => DashboardActions.releaseServing(
                            context,
                            ref,
                            data,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ],
            ],
          );
        },
      ),
    );
  }
}

/// A small see-through action on the ink card (the card's one filled button
/// stays Start).
class _BlockedAction extends StatelessWidget {
  const _BlockedAction({required this.label, required this.onTap});

  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return CruPressable(
      onTap: onTap,
      semanticLabel: label,
      scaleOnPress: false,
      builder: (context, hovered) => Container(
        height: CruSize.control,
        alignment: Alignment.center,
        decoration: ShapeDecoration(
          color: Colors.white.withValues(alpha: hovered ? 0.24 : 0.16),
          shape: cruShape(CruRadius.control),
        ),
        child: Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: CruType.text.tint(Colors.white),
        ),
      ),
    );
  }
}

class _MoreMenu extends ConsumerWidget {
  const _MoreMenu({required this.data, required this.navigate});

  final UpNextData data;
  final ValueChanged<int> navigate;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return CruIconButton(
      icon: CruIcons.more,
      size: 26,
      iconSize: 18,
      semanticLabel: 'More actions for ${data.name}',
      tooltip: 'More actions',
      onPressed: () async {
        final box = context.findRenderObject()! as RenderBox;
        final overlay =
            Overlay.of(context).context.findRenderObject()! as RenderBox;
        final origin = box.localToGlobal(Offset.zero, ancestor: overlay);
        final choice = await showMenu<String>(
          context: context,
          position: RelativeRect.fromLTRB(
            origin.dx,
            origin.dy + box.size.height,
            overlay.size.width - origin.dx - box.size.width,
            0,
          ),
          items: const [
            PopupMenuItem(value: 'skip', child: Text('Not here yet · skip')),
            PopupMenuItem(value: 'cancel', child: Text('Cancel token')),
            PopupMenuItem(value: 'queue', child: Text('Open queue')),
          ],
        );
        if (!context.mounted) return;
        switch (choice) {
          case 'skip':
            await DashboardActions.skip(context, ref, data);
          case 'cancel':
            await DashboardActions.cancel(context, ref, data);
          case 'queue':
            navigate(DesktopTab.queue);
        }
      },
    );
  }
}

/// Shown instead of an empty ink card when nobody is waiting.
class NoOneWaitingCard extends StatelessWidget {
  const NoOneWaitingCard({
    super.key,
    required this.nextBooking,
    this.late = 0,
  });

  final DateTime? nextBooking;

  /// Booked patients whose time has passed and who are not checked in.
  final int late;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    return CruCard(
      semanticLabel: 'Up next',
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  'No one waiting',
                  style: CruType.subhead.w600.tint(c.label),
                ),
                const SizedBox(height: CruSpace.s2),
                CruTimeText(
                  [
                    if (late > 0) '$late late, not checked in',
                    if (nextBooking != null)
                      'Next booking at ${DashFormat.time(nextBooking!)}'
                    else if (late == 0)
                      'No more bookings today',
                  ].join(' · '),
                  style: CruType.caption.tabular.tint(c.label2),
                  timeColor: c.accentText,
                ),
              ],
            ),
          ),
          CruButton(
            label: 'New visit',
            kind: CruButtonKind.inset,
            icon: CruIcons.plus,
            onPressed: () => DashboardActions.newVisit(context),
          ),
        ],
      ),
    );
  }
}
