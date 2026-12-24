import 'package:flutter/material.dart';

import 'package:doctor_management_app/features/dashboard/domain/dashboard_format.dart';

import 'package:doctor_management_app/features/appointments/domain/appointments_models.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

/// "Waiting · 8 min", "In consultation", "Booked", "Late", "Seen", "Missed".
class ApptStatusPill extends StatelessWidget {
  const ApptStatusPill({super.key, required this.item});

  final ApptItem item;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    final (
      String text,
      Color bg,
      Color fg,
      CruIconData? icon,
    ) = switch (item.status) {
      ApptStatus.waiting => (
        item.waitMinutes == null
            ? 'Waiting'
            : 'Waiting · ${DashFormat.minutes(item.waitMinutes!)}',
        c.amberTint,
        c.amberText,
        CruIcons.clock,
      ),
      ApptStatus.inConsultation => (
        'In consultation',
        c.accentTint,
        c.accentText,
        null,
      ),
      ApptStatus.booked => (
        item.late ? 'Late' : 'Booked',
        c.inset,
        item.late ? c.label : c.label2,
        null,
      ),
      ApptStatus.done => ('Seen', c.greenTint, c.greenText, CruIcons.check),
      ApptStatus.missed => ('Missed', c.inset, c.label3, null),
    };
    return CruPill(text: text, background: bg, foreground: fg, icon: icon);
  }
}
