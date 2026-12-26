import 'package:flutter/material.dart' hide Dialog, showDialog;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:doctor_management_app/core/ui/pop_from_below.dart';
import 'package:doctor_management_app/features/dashboard/data/providers/doctor_identity_provider.dart';
import 'package:doctor_management_app/features/dental/domain/procedure_safety.dart';
import 'package:doctor_management_app/features/dental/presentation/desktop/dental_ui.dart';
import 'package:doctor_management_app/features/dental/records/dental_records_repo.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

/// Whether a dentist has signed the rules. While not, no warning shows
/// anywhere. Replaced in tests.
final dentalRulesSignedProvider = Provider<bool>(
  (_) => kDentalRulesApproval != null,
);

/// What the medical history says that matters before a procedure.
final safetyHistoryProvider = Provider.family<SafetyHistory?, String>((
  ref,
  patientId,
) {
  final records = ref.watch(
    patientRecordsProvider((patientId: patientId, kind: RecKind.omHistory)),
  );
  // Not read yet: "not asked" would be wrong for a moment.
  if (!records.hasValue && !records.hasError) return null;
  return SafetyHistory.of(records.value?.firstOrNull?.data);
});

/// What to settle first for each of [visits], by visit id: the "Fill in before
/// the sitting" suggestion. Empty while the rules are not [signed].
Map<String, String> procedureChecksFor(
  Iterable<({String id, String patientId, String? treatment})> visits,
  List<DentalRecord> histories, {
  required bool signed,
}) {
  if (!signed) return const {};
  final newest = <String, DentalRecord>{};
  for (final r in histories) {
    final n = newest[r.patientId];
    if (n == null || r.recordedAt.isAfter(n.recordedAt)) {
      newest[r.patientId] = r;
    }
  }
  final out = <String, String>{};
  for (final v in visits) {
    final planned = proceduresIn(v.treatment ?? '');
    // No history at all has its own line.
    final history = newest[v.patientId];
    if (planned.isEmpty || history == null) continue;
    final concerns = procedureCheck(
      SafetyHistory.of(history.data),
      planned,
    ).concerns;
    if (concerns.isNotEmpty) out[v.id] = concerns.first.found;
  }
  return out;
}

/// "Extraction, crown (estimated ₹4500)" as the procedures it names.
List<PlannedProcedure> proceduresIn(String text) => [
  for (final p in text.replaceAll(RegExp(r'\(estimated[^)]*\)'), '').split(','))
    if (p.trim().isNotEmpty) PlannedProcedure(p.trim()),
];

/// One line saying what to settle before [procedures], or before giving
/// [medicines]. Tapping it shows the rest and takes "Reviewed". Takes no room
/// when the rules are not signed or there is nothing to say.
class SafetyLine extends ConsumerWidget {
  const SafetyLine.procedure({
    super.key,
    required this.patientId,
    required this.procedures,
    this.padding = EdgeInsets.zero,
  }) : medicines = null;

  const SafetyLine.prescription({
    super.key,
    required this.patientId,
    required List<String> this.medicines,
    this.padding = EdgeInsets.zero,
  }) : procedures = const [];

  final String patientId;
  final List<PlannedProcedure> procedures;
  final List<String>? medicines;
  final EdgeInsets padding;

  String get _about => medicines == null
      ? [for (final p in procedures) p.name].join(', ')
      : 'Prescription';

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!ref.watch(dentalRulesSignedProvider)) return const SizedBox.shrink();
    final given = medicines;
    if (given != null ? given.isEmpty : procedures.isEmpty) {
      return const SizedBox.shrink();
    }
    final history = ref.watch(safetyHistoryProvider(patientId));
    if (history == null) return const SizedBox.shrink();
    final check = given == null
        ? procedureCheck(history, procedures)
        : prescriptionCheck(history, given);
    if (check.isEmpty) return const SizedBox.shrink();

    final c = context.cru;
    final lines = check.lines;
    final review = _reviewOf(ref, lines);
    final red = check.concerns.isNotEmpty;
    final color = review != null
        ? c.label2
        : red
        ? c.redText
        : c.amberText;
    final more = lines.length - 1;
    return Padding(
      padding: padding,
      child: CruPressable(
        semanticLabel: '${lines.first}. Open',
        onTap: () => showDialog<void>(
          context: context,
          builder: (_) => _ReviewDialog(
            patientId: patientId,
            about: _about,
            check: check,
            review: review,
          ),
        ),
        builder: (_, _) => Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: CruIcon(
                review != null ? CruIcons.check : CruIcons.warning,
                size: 16,
                color: color,
              ),
            ),
            const SizedBox(width: CruSpace.s8),
            Expanded(
              child: Text(
                [
                  if (review != null)
                    'Reviewed${review.str('byName').isEmpty ? '' : ' by ${review.str('byName')}'}.',
                  lines.first,
                  if (more > 0) 'And $more more.',
                ].join(' '),
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                style: CruType.subhead.w500.tint(color),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// Today's review of exactly these lines: a new medicine asks again.
  DentalRecord? _reviewOf(WidgetRef ref, List<String> lines) {
    final now = DateTime.now();
    final all = ref
        .watch(
          patientRecordsProvider((
            patientId: patientId,
            kind: RecKind.safetyReview,
          )),
        )
        .value;
    for (final r in all ?? const <DentalRecord>[]) {
      final at = r.recordedAt;
      final today =
          at.year == now.year && at.month == now.month && at.day == now.day;
      final shown = r.data['shown'];
      if (today &&
          r.str('about') == _about &&
          shown is List &&
          shown.join('\n') == lines.join('\n')) {
        return r;
      }
    }
    return null;
  }
}

class _ReviewDialog extends ConsumerStatefulWidget {
  const _ReviewDialog({
    required this.patientId,
    required this.about,
    required this.check,
    required this.review,
  });

  final String patientId;
  final String about;
  final SafetyCheck check;
  final DentalRecord? review;

  @override
  ConsumerState<_ReviewDialog> createState() => _ReviewDialogState();
}

class _ReviewDialogState extends ConsumerState<_ReviewDialog> {
  late final _note = TextEditingController(
    text: widget.review?.str('note') ?? '',
  );
  bool _saving = false;
  String? _notice;

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  /// Kept with what was shown and which rules showed it.
  Future<void> _reviewed() async {
    setState(() {
      _saving = true;
      _notice = null;
    });
    final data = {
      'about': widget.about,
      'rules': [for (final c in widget.check.concerns) c.rule],
      'shown': widget.check.lines,
      'note': _note.text.trim(),
      'byName': ref.read(doctorIdentityProvider).fullName ?? '',
      'code': kDentalRulesApproval?.code ?? '',
    };
    try {
      await saveDentalRecord(
        ref,
        widget.review?.copyWith(data: data) ??
            DentalRecord.create(widget.patientId, RecKind.safetyReview, data),
      );
      if (mounted) Navigator.of(context).pop();
    } catch (_) {
      if (mounted) {
        setState(() {
          _saving = false;
          _notice = 'Could not save. Try again.';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    final check = widget.check;
    Widget line(String title, String text, Color color) => Padding(
      padding: const EdgeInsets.only(bottom: CruSpace.s12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(title, style: CruType.callout.w600.tint(color)),
          if (text.isNotEmpty) Text(text, style: CruType.subhead.tint(c.label)),
        ],
      ),
    );
    return CruFormDialog(
      title: 'Before you start',
      subtitle: widget.about,
      submitLabel: 'Reviewed',
      cancelLabel: 'Close',
      busy: _saving,
      notice: _notice,
      footerHint: widget.review == null
          ? null
          : 'Reviewed ${DentalFormat.date(widget.review!.recordedAt)}',
      onSubmit: _reviewed,
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final x in check.concerns)
            line(
              x.found,
              x.says,
              x.level == CheckLevel.before ? c.redText : c.amberText,
            ),
          for (final t in [...check.notAsked, ...check.unread])
            line(t, '', c.amberText),
          CruTextField(
            label: 'Note',
            optional: true,
            controller: _note,
            maxLines: 2,
            hint: 'INR 2.4 this morning',
            textCapitalization: TextCapitalization.sentences,
          ),
        ],
      ),
    );
  }
}
