import 'package:flutter/material.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:doctor_management_app/features/dashboard/presentation/dashboard_actions.dart';
import 'package:doctor_management_app/features/patients/presentation/widgets/details/details_common.dart';

/// "‹ Patients" (15/500 accentText, 40 px tall); "‹ Schedule" etc. when
/// details were opened from another screen.
class DetailsBackLink extends ConsumerWidget {
  const DetailsBackLink({super.key, required this.onBack, this.label});
  final VoidCallback onBack;

  /// In place of where details were opened from ("Overview" inside a
  /// sub-screen).
  final String? label;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final back = ref.watch(patientDetailsReturnTabProvider);
    final label = this.label;
    if (label != null) {
      return SizedBox(
        height: CruSize.control,
        child: Align(
          alignment: Alignment.centerLeft,
          child: CruLink(
            label: label,
            onPressed: onBack,
            style: CruType.input.w500,
            leading: const CruIcon(
              CruIcons.chevronLeft,
              size: 20,
              strokeWidth: 2,
            ),
          ),
        ),
      );
    }
    return SizedBox(
      height: CruSize.control,
      child: Align(
        alignment: Alignment.centerLeft,
        child: CruLink(
          label: back == null ? 'Patients' : DesktopTab.label(back),
          onPressed: onBack,
          style: CruType.input.w500,
          leading: const CruIcon(
            CruIcons.chevronLeft,
            size: 20,
            strokeWidth: 2,
          ),
        ),
      ),
    );
  }
}

/// One item in the ••• menu.
typedef DetailsMenuItem = ({
  String label,
  CruIconData icon,
  VoidCallback onPressed,
});

/// The ••• menu on Patient details: what can be made (bill, prescription,
/// report, certificate), then the patient (edit, delete). Only what the person's role
/// allows is passed in; with nothing to show the button is left out.
class DetailsMoreMenu extends StatelessWidget {
  const DetailsMoreMenu({
    super.key,
    required this.patientName,
    required this.create,
    required this.manage,
    this.floating = false,
  });

  final String patientName;
  final List<DetailsMenuItem> create;
  final List<DetailsMenuItem> manage;

  /// The phone's round button over the photo.
  final bool floating;

  static const double _itemWidth = 240;

  @override
  Widget build(BuildContext context) {
    if (create.isEmpty && manage.isEmpty) return const SizedBox.shrink();
    final c = context.cru;
    final itemStyle = ButtonStyle(
      textStyle: WidgetStatePropertyAll(CruType.input.w500),
      foregroundColor: WidgetStatePropertyAll(c.label),
      overlayColor: WidgetStatePropertyAll(c.hoverFill),
      minimumSize: const WidgetStatePropertyAll(
        Size(_itemWidth, CruSize.actionButton),
      ),
      padding: const WidgetStatePropertyAll(
        EdgeInsets.symmetric(horizontal: CruSpace.s12),
      ),
      shape: WidgetStatePropertyAll(
        RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(CruRadius.control),
        ),
      ),
    );
    List<Widget> items(List<DetailsMenuItem> list) => [
      for (final i in list)
        MenuItemButton(
          style: itemStyle,
          onPressed: i.onPressed,
          leadingIcon: Padding(
            padding: const EdgeInsets.only(right: CruSpace.s4),
            child: CruIcon(i.icon, size: 20, color: c.label2),
          ),
          child: Text(i.label),
        ),
    ];
    return MenuAnchor(
      // Tapping away only closes it, never what is underneath.
      consumeOutsideTap: true,
      // The phone's ends in line with its button, off the screen's edge.
      alignmentOffset: Offset(
        floating ? CruSize.actionButton - _itemWidth - 2 * CruSpace.s6 : 0,
        CruSpace.s6,
      ),
      style: MenuStyle(
        backgroundColor: WidgetStatePropertyAll(c.surface),
        surfaceTintColor: WidgetStatePropertyAll(
          c.surface.withValues(alpha: 0),
        ),
        elevation: const WidgetStatePropertyAll(12),
        shadowColor: WidgetStatePropertyAll(
          CruBrand.ink900.withValues(alpha: c.isEvening ? 0.6 : 0.28),
        ),
        padding: const WidgetStatePropertyAll(EdgeInsets.all(CruSpace.s6)),
        shape: WidgetStatePropertyAll(
          RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(CruRadius.card - CruSpace.s6),
            side: BorderSide(color: c.hairline),
          ),
        ),
      ),
      menuChildren: [
        ...items(create),
        if (create.isNotEmpty && manage.isNotEmpty)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: CruSpace.s4),
            child: CruSeparator(),
          ),
        ...items(manage),
      ],
      builder: (context, controller, _) {
        void toggle() =>
            controller.isOpen ? controller.close() : controller.open();
        return floating
            ? FloatingRound(
                icon: CruIcons.more,
                iconSize: 28,
                label: 'More actions for $patientName',
                onTap: toggle,
              )
            : CruSquareButton(
                icon: CruIcons.more,
                secondary: true,
                semanticLabel: 'More actions for $patientName',
                tooltip: 'More',
                onPressed: toggle,
              );
      },
    );
  }
}
