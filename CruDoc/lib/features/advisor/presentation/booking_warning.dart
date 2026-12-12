import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import 'package:doctor_management_app/core/clinic/clinic_models.dart';
import 'package:doctor_management_app/core/clinic/clinic_session.dart';
import 'package:doctor_management_app/features/advisor/data/advisor_providers.dart';
import 'package:doctor_management_app/features/advisor/domain/advisor_engine.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

/// Says what booking this time would do to the day. Advice only: it never
/// blocks saving, and shows nothing when the time is fine.
class BookingWarning extends ConsumerWidget {
  const BookingWarning({
    super.key,
    required this.doctorUid,
    required this.start,
    required this.minutes,
    required this.onUseStart,
    this.excludeVisitId,
  });

  /// Null when no doctor was picked: the visit goes to whoever saves it.
  final String? doctorUid;
  final DateTime start;
  final int minutes;
  final String? excludeVisitId;
  final ValueChanged<DateTime> onUseStart;

  /// The doctor the repository would file the visit under.
  static String _doctor(String? picked) {
    if (picked != null) return advisorDoctorUid(picked);
    if (ClinicSession.instance.access?.kind != MemberKind.doctor) return '';
    return advisorDoctorUid(FirebaseAuth.instance.currentUser?.uid ?? '');
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final snapshot = ref.watch(advisorSnapshotProvider);
    if (snapshot == null) return const SizedBox.shrink();
    final check = checkBooking(
      snapshot,
      doctorUid: _doctor(doctorUid),
      start: start,
      minutes: minutes,
      excludeVisitId: excludeVisitId,
    );
    if (check == null) return const SizedBox.shrink();

    final c = context.cru;
    final n = check.waiting;
    final lines = [
      if (check.doctorAway)
        'The doctor is away then.'
      else if (check.outsideHours)
        'Outside clinic hours.',
      if (n > 0)
        'This will keep $n ${n == 1 ? 'patient' : 'patients'} waiting, '
            'up to ${check.worstWait} min.',
    ];
    final better = check.betterStart;

    return Padding(
      padding: const EdgeInsets.only(top: CruSpace.s12),
      child: Container(
        padding: const EdgeInsets.symmetric(
          horizontal: CruSpace.s12,
          vertical: CruSpace.s8,
        ),
        decoration: ShapeDecoration(
          color: c.amberTint,
          shape: cruShape(CruRadius.control),
        ),
        child: Row(
          children: [
            CruIcon(CruIcons.warning, size: 16, color: c.amberText),
            const SizedBox(width: CruSpace.s8),
            Expanded(
              child: Text(
                lines.join('\n'),
                style: CruType.subhead.w500.tabular.tint(c.amberText),
              ),
            ),
            if (better != null && better != start) ...[
              const SizedBox(width: CruSpace.s8),
              CruCapsuleButton(
                label:
                    'Use ${DateFormat(DateUtils.isSameDay(better, start) ? 'h:mm a' : 'EEE d MMM, h:mm a').format(better)}',
                onPressed: () => onUseStart(better),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
