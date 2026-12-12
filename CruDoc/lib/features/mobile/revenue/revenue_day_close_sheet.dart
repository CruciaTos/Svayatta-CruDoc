import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import 'package:doctor_management_app/core/clinic/clinic_session.dart';
import 'package:doctor_management_app/core/services/auth_providers.dart';
import 'package:doctor_management_app/core/utils/doctor_profile_helper.dart';
import 'package:doctor_management_app/features/dashboard/data/providers/dashboard_providers.dart';
import 'package:doctor_management_app/features/dashboard/data/providers/doctor_identity_provider.dart';
import 'package:doctor_management_app/features/dashboard/domain/dashboard_format.dart';
import 'package:doctor_management_app/features/messaging/data/services/whatsapp_template_service.dart';
import 'package:doctor_management_app/features/mobile/mobile_kit.dart';
import 'package:doctor_management_app/features/mobile/revenue/revenue_sheet_kit.dart';
import 'package:doctor_management_app/features/revenue/data/providers/revenue_providers.dart';
import 'package:doctor_management_app/features/revenue/data/providers/revenue_view_providers.dart';
import 'package:doctor_management_app/features/revenue/data/revenue_day_close.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

/// Today's totals against the cash counted, with a note to the owner.
Future<void> showDayCloseSheet(BuildContext context) => showRevenueSheet(
  context,
  title: 'Close the day',
  builder: (_) => const _DayCloseBody(),
);

class _DayCloseBody extends ConsumerStatefulWidget {
  const _DayCloseBody();

  @override
  ConsumerState<_DayCloseBody> createState() => _DayCloseBodyState();
}

class _DayCloseBodyState extends ConsumerState<_DayCloseBody> {
  final _counted = TextEditingController();

  @override
  void dispose() {
    _counted.dispose();
    super.dispose();
  }

  double? get _value {
    final t = _counted.text.replaceAll(',', '').trim();
    return t.isEmpty ? null : double.tryParse(t);
  }

  /// The clinic owner's number: the clinic phone on the profile, only when
  /// this is the owner's own account (staff would read their own).
  String? _ownerPhone() {
    final access = ref.read(clinicAccessProvider).value;
    if (access != null && !access.isOwner) return null;
    final cfg = DoctorLetterheadConfig.fromProfileData(
      ref.read(doctorProfileProvider).value,
      ref.read(authStateProvider).value,
    );
    final p = cfg.clinicPhone.trim();
    return p.isEmpty ? null : p;
  }

  Future<void> _send(DayClose close, double counted) async {
    final message = dayCloseMessage(
      clinic: ref.read(doctorIdentityProvider).clinicName,
      now: ref.read(dashboardNowProvider),
      close: close,
      counted: counted,
    );
    final uri = WhatsAppTemplateService.buildDirectWhatsAppUrl(
      rawPhone: _ownerPhone(),
      message: message,
    );
    var ok = false;
    if (uri != null) {
      try {
        ok = await launchUrl(uri, mode: LaunchMode.externalApplication);
      } catch (_) {
        ok = false;
      }
    }
    // No owner number, or WhatsApp is not there: the share sheet.
    if (!ok) await SharePlus.instance.share(ShareParams(text: message));
  }

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    final now = ref.watch(dashboardNowProvider);
    final entries = ref.watch(recentRevenueEntriesProvider).value ?? const [];
    final pending = ref.watch(pendingPaymentsProvider).value ?? const [];
    final close = buildDayClose(entries: entries, pending: pending, now: now);
    final counted = _value;
    final diff = counted == null ? null : close.difference(counted);
    final matches = diff != null && diff.abs() < 0.5;
    final diffColor = diff == null
        ? c.label
        : matches
        ? mobileTone(c, MobileTone.green).$2
        : mobileTone(c, MobileTone.amber).$2;

    Widget line(
      String label,
      String value, {
      Color? color,
      bool bold = false,
    }) => Padding(
      padding: const EdgeInsets.symmetric(vertical: CruSpace.s6),
      child: Row(
        children: [
          Expanded(child: Text(label, style: MobileType.text.tint(c.label2))),
          Text(
            value,
            style: (bold ? MobileType.callout : MobileType.text).tabular.tint(
              color ?? c.label,
            ),
          ),
        ],
      ),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        line('Collected', DashFormat.rupees(close.collected)),
        line('Expenses', DashFormat.rupees(close.expenses)),
        line('Net', DashFormat.rupees(close.net)),
        line('Dues added today', DashFormat.rupees(close.duesAdded)),
        const CruSeparator(),
        line(
          'Expected in hand',
          DashFormat.rupees(close.expectedInHand),
          bold: true,
        ),
        const SizedBox(height: CruSpace.s12),
        MobileField(
          label: 'Counted cash',
          child: TextField(
            controller: _counted,
            onChanged: (_) => setState(() {}),
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            inputFormatters: [
              FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]')),
            ],
            style: MobileType.callout.tabular.tint(c.label),
            cursorColor: MobileBlue.neon,
            decoration: InputDecoration(
              isCollapsed: true,
              filled: false,
              contentPadding: EdgeInsets.zero,
              border: InputBorder.none,
              prefixText: '₹ ',
              prefixStyle: MobileType.callout.tabular.tint(c.label3),
            ),
          ),
        ),
        if (diff != null)
          line(
            matches
                ? 'Difference'
                : diff < 0
                ? 'Short by'
                : 'Over by',
            matches ? 'Matches' : DashFormat.rupees(diff.abs()),
            color: diffColor,
            bold: true,
          ),
        const SizedBox(height: CruSpace.s16),
        MobilePrimaryButton(
          label: 'Send to owner on WhatsApp',
          icon: CruIcons.whatsapp,
          onPressed: counted == null ? null : () => _send(close, counted),
        ),
      ],
    );
  }
}
