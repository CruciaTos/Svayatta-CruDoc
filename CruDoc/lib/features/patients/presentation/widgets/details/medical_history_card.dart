import 'package:flutter/material.dart';
import 'package:doctor_management_app/core/layout/device_layout.dart';
import 'package:doctor_management_app/features/homeopathy/data/models/homeopathy_case_sheet.dart';
import 'package:doctor_management_app/features/patients/domain/patients_builder.dart';
import 'package:doctor_management_app/features/patients/domain/patients_models.dart';
import 'package:doctor_management_app/features/patients/presentation/widgets/details/details_common.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

/// Medical history, the one place for it: Condition and Notes from the
/// patient record; Allergies as the header shows them; Medications and
/// Past illnesses from the homeopathy case sheet when there is one; for
/// dentists, a Dental history row that opens the oral medicine history.
/// Tobacco and Last X-ray have no data (GAP) and are not shown.
class MedicalHistoryCard extends StatefulWidget {
  const MedicalHistoryCard({
    super.key,
    required this.summary,
    required this.caseSheet,
    required this.allergies,
    required this.onEdit,
    this.dental,
    this.onEditCondition,
    this.onEditAllergies,
    this.onEditMedications,
    this.onEditPastIllnesses,
    this.onEditNotes,
    this.height,
    this.bottomInset = 0,
    this.noteUpdated,
  });

  /// When the patient note was last saved.
  final DateTime? noteUpdated;

  /// Phone: the card is this tall and shows as much text as fits.
  final double? height;

  /// Room the floating bar takes at the sheet's bottom.
  final double bottomInset;

  final PatientSummary summary;
  final HomeopathyCaseSheet? caseSheet;

  /// Null when nothing is recorded (the row is hidden).
  final KnownAllergies? allergies;
  final VoidCallback onEdit;

  /// Dentists: the oral medicine history in a line, and the way into it.
  final ({String line, VoidCallback onOpen})? dental;

  /// Direct-edit callbacks for tapping individual rows (used on phone).
  final VoidCallback? onEditCondition;
  final VoidCallback? onEditAllergies;
  final VoidCallback? onEditMedications;
  final VoidCallback? onEditPastIllnesses;
  final VoidCallback? onEditNotes;

  @override
  State<MedicalHistoryCard> createState() => _MedicalHistoryCardState();
}

class _MedicalHistoryCardState extends State<MedicalHistoryCard> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    final summary = widget.summary;
    final caseSheet = widget.caseSheet;
    final history = caseSheet?.medicalHistory;
    final a = widget.allergies;
    final d = widget.dental;
    final rows = <_Row>[
      if (summary.condition != null)
        _Row(
          'Condition',
          summary.condition!,
          emphasis: true,
          onTap: widget.onEditCondition,
        ),
      if (a != null)
        _Row(
          'Allergies',
          a.none ? 'None known' : a.text,
          onTap: widget.onEditAllergies,
        ),
      if (history != null && history.pastMedications.trim().isNotEmpty)
        _Row(
          'Medications',
          history.pastMedications.trim(),
          onTap: widget.onEditMedications,
        ),
      if (history != null && history.pastIllnesses.trim().isNotEmpty)
        _Row(
          'Past illnesses',
          history.pastIllnesses.trim(),
          onTap: widget.onEditPastIllnesses,
        ),
      if (d != null && widget.height == null)
        _Row('Dental history', d.line, onTap: d.onOpen),
      // Visit notes live on their visits; this is the note on the record.
      if (summary.patient.notes.trim().isNotEmpty)
        _Row('Notes', summary.patient.notes.trim(), onTap: widget.onEditNotes),
      // Last when filling: its long text must not push the others out.
      if (d != null && widget.height != null)
        _Row('Patient note', d.line, onTap: d.onOpen, block: true),
    ];
    final updated =
        widget.noteUpdated ?? caseSheet?.updatedAt ?? summary.patient.updatedAt;

    final phone = !usesDesktopLayout(context);
    final hasOverflow = phone && widget.height == null && rows.length > 3;
    final shown = hasOverflow && !_expanded ? rows.take(3).toList() : rows;
    final emptyTap = phone ? (d?.onOpen ?? widget.onEditNotes) : null;

    final content = Padding(
      padding: const EdgeInsets.fromLTRB(24, 20, 24, 18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          DetailsCardHeader(
            title: widget.height != null ? 'Patient note' : 'Medical history',
            trailing: phone
                ? Text(
                    'Updated ${PatientFormat.weekdayDate(updated)}',
                    style: CruType.caption.tabular.tint(c.label3),
                  )
                : CruLink(label: 'Edit', onPressed: widget.onEdit),
          ),
          const SizedBox(height: CruSpace.s6),
          if (rows.isEmpty)
            CruPressable(
              onTap: emptyTap,
              scaleOnPress: false,
              semanticLabel: emptyTap != null
                  ? 'Nothing recorded yet. Add medical history.'
                  : null,
              builder: (context, hovered) => Padding(
                padding: const EdgeInsets.symmetric(vertical: CruSpace.s10),
                child: Text(
                  'Nothing recorded yet',
                  style: CruType.text.tint(
                    hovered && emptyTap != null ? c.accentText : c.label2,
                  ),
                ),
              ),
            )
          else ...[
            for (var i = 0; i < shown.length; i++)
              _HistoryRow(
                row: shown[i],
                separator: i < shown.length - 1 || (hasOverflow && !_expanded),
              ),
            if (hasOverflow && !_expanded) ...[
              const SizedBox(height: CruSpace.s8),
              Align(
                alignment: Alignment.centerLeft,
                child: CruLink(
                  label: 'Show all',
                  onPressed: () => setState(() => _expanded = true),
                ),
              ),
            ],
          ],
          if (!phone) ...[
            const SizedBox(height: CruSpace.s6),
            Text(
              'Updated ${PatientFormat.weekdayDate(updated)}',
              style: CruType.caption.tabular.tint(c.label3),
            ),
          ],
        ],
      ),
    );
    final height = widget.height;
    if (height == null) {
      return CruCard(
        semanticLabel: 'Medical history',
        padding: EdgeInsets.zero,
        child: content,
      );
    }
    // Phone: a sheet that runs to the sides and the bottom of the screen.
    // Longer text is cut above the floating bar and fades out; tapping the
    // row opens all of it.
    return Semantics(
      container: true,
      label: 'Patient note',
      child: Container(
        height: height,
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          color: c.surface,
          borderRadius: const BorderRadius.vertical(
            top: Radius.circular(CruRadius.card),
          ),
        ),
        padding: EdgeInsets.only(bottom: widget.bottomInset),
        child: Stack(
          children: [
            Positioned.fill(
              child: SingleChildScrollView(
                physics: const NeverScrollableScrollPhysics(),
                child: content,
              ),
            ),
            Positioned(
              left: CruSpace.s24,
              right: CruSpace.s24,
              bottom: 0,
              height: CruSpace.s32,
              child: IgnorePointer(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [c.surface.withValues(alpha: 0), c.surface],
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Row {
  const _Row(
    this.label,
    this.value, {
    this.emphasis = false,
    this.onTap,
    this.block = false,
  });

  /// The value sits under the label, full width.
  final bool block;
  final String label;
  final String value;
  final bool emphasis;

  /// Opens the record the row sums up (a chevron shows it).
  final VoidCallback? onTap;
}

class _HistoryRow extends StatelessWidget {
  const _HistoryRow({required this.row, required this.separator});

  final _Row row;
  final bool separator;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    final tap = row.onTap;
    Widget body(bool hovered) => Container(
      padding: const EdgeInsets.symmetric(vertical: CruSpace.s10),
      decoration: separator
          ? BoxDecoration(
              border: Border(bottom: BorderSide(color: c.separator)),
            )
          : null,
      child: row.block
          ? Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Text(
                    row.value,
                    style: CruType.text.tabular.tint(
                      hovered ? c.accentText : c.label,
                    ),
                  ),
                ),
                if (tap != null) ...[
                  const SizedBox(width: CruSpace.s8),
                  CruIcon(CruIcons.chevronRight, size: 16, color: c.label3),
                ],
              ],
            )
          : Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  width: CruSize.historyKeyColumn,
                  child: Text(row.label, style: CruType.text.tint(c.label2)),
                ),
                const SizedBox(width: CruSpace.s12),
                Expanded(
                  child: Text(
                    row.value,
                    style: (row.emphasis ? CruType.text.w500 : CruType.text)
                        .tabular
                        .tint(hovered ? c.accentText : c.label),
                  ),
                ),
                if (tap != null) ...[
                  const SizedBox(width: CruSpace.s8),
                  CruIcon(CruIcons.chevronRight, size: 16, color: c.label3),
                ],
              ],
            ),
    );
    if (tap == null) return body(false);
    return CruPressable(
      onTap: tap,
      scaleOnPress: false,
      semanticLabel: '${row.label}: ${row.value}',
      builder: (context, hovered) => body(hovered),
    );
  }
}
