import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:doctor_management_app/core/ui/cru_route.dart';
import 'package:doctor_management_app/features/mobile/mobile_kit.dart';
import 'package:doctor_management_app/features/revenue/domain/revenue_tags.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

/// The mode this user last recorded money with; Cash until they pick one.
abstract final class PaymentModeMemory {
  static String get _key {
    var uid = '';
    try {
      uid = FirebaseAuth.instance.currentUser?.uid ?? '';
    } catch (_) {}
    return 'last_payment_mode_$uid';
  }

  /// Last read or saved, so a sheet doesn't wait on the disk again.
  static final _last = <String, PaymentMode>{};

  static Future<PaymentMode> load() async {
    final key = _key;
    final kept = _last[key];
    if (kept != null) return kept;
    try {
      final prefs = await SharedPreferences.getInstance();
      return _last[key] ??=
          PaymentMode.fromValue(prefs.getString(key)) ?? PaymentMode.cash;
    } catch (_) {
      return PaymentMode.cash;
    }
  }

  /// Never fails: the money is already recorded by the time this runs.
  static Future<void> save(PaymentMode mode) async {
    final key = _key;
    _last[key] = mode;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(key, mode.value);
    } catch (_) {}
  }
}

/// "Paid by" (money in) or "Paid from" (money out) as a row of chips.
class PaymentModePicker extends StatelessWidget {
  const PaymentModePicker({
    super.key,
    required this.selected,
    required this.onChanged,
    this.moneyOut = false,
  });

  final PaymentMode selected;
  final ValueChanged<PaymentMode> onChanged;
  final bool moneyOut;

  /// [mode] as offered: money out never comes from insurance.
  static PaymentMode fit(PaymentMode mode, {required bool moneyOut}) =>
      moneyOut && mode == PaymentMode.insurance ? PaymentMode.cash : mode;

  @override
  Widget build(BuildContext context) {
    final shown = fit(selected, moneyOut: moneyOut);
    return CruFieldFrame(
      label: moneyOut ? 'Paid from' : 'Paid by',
      child: Wrap(
        spacing: CruSpace.s8,
        runSpacing: CruSpace.s8,
        children: [
          for (final mode in PaymentMode.values)
            if (fit(mode, moneyOut: moneyOut) == mode)
              IntrinsicWidth(
                child: SelectCapsule(
                  label: mode.label,
                  selected: shown == mode,
                  onTap: () => onChanged(mode),
                ),
              ),
        ],
      ),
    );
  }
}

/// For a one-tap record on the phone: tapping a mode records with it. Null
/// when dismissed.
Future<PaymentMode?> showPaymentModeSheet(
  BuildContext context, {
  required String title,
  required String subtitle,
  required PaymentMode selected,
  bool moneyOut = false,
}) {
  return showCruSheet<PaymentMode>(
    context: mobileRoot(context),
    useRootNavigator: true,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Colors.transparent,
    barrierColor: Colors.black.withValues(alpha: 0.32),
    builder: (context) {
      final c = context.cru;
      return SafeArea(
        top: false,
        child: Container(
          margin: const EdgeInsets.all(CruSpace.s8),
          padding: const EdgeInsets.all(CruSpace.s20),
          decoration: ShapeDecoration(color: c.surface, shape: cruShape(28)),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(title, style: CruType.title2.tint(c.label)),
              const SizedBox(height: CruSpace.s4),
              Text(subtitle, style: CruType.text.tabular.tint(c.label2)),
              const SizedBox(height: CruSpace.s16),
              PaymentModePicker(
                selected: selected,
                moneyOut: moneyOut,
                onChanged: (mode) => Navigator.of(context).pop(mode),
              ),
            ],
          ),
        ),
      );
    },
  );
}

/// A preset: inset capsule, filled with the label colour when chosen.
class SelectCapsule extends StatelessWidget {
  const SelectCapsule({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    return Semantics(
      selected: selected,
      child: CruPressable(
        onTap: onTap,
        semanticLabel: label,
        builder: (context, hovered) => AnimatedContainer(
          duration: CruMotion.of(context, CruMotion.fast),
          curve: CruMotion.curve,
          height: CruSize.chip,
          padding: const EdgeInsets.symmetric(horizontal: CruSpace.s12),
          alignment: Alignment.center,
          decoration: ShapeDecoration(
            color: selected
                ? c.label
                : hovered
                ? cruHoverShade(c.inset, c)
                : c.inset,
            shape: const StadiumBorder(),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (selected) ...[
                CruIcon(
                  CruIcons.check,
                  size: 14,
                  strokeWidth: 2.2,
                  color: c.surface,
                ),
                const SizedBox(width: CruSpace.s6),
              ],
              Text(
                label,
                maxLines: 1,
                style: (selected ? CruType.subhead.w600 : CruType.subhead.w500)
                    .tint(selected ? c.surface : c.label2),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
