import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart' hide showDialog;
import 'package:doctor_management_app/core/ui/pop_from_below.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:doctor_management_app/core/layout/device_layout.dart';
import 'package:doctor_management_app/features/dental/presentation/desktop/dental_icons.dart';
import 'package:doctor_management_app/features/dental/presentation/desktop/dental_ui.dart';
import 'package:doctor_management_app/features/dental/records/clinical_forms.dart';
import 'package:doctor_management_app/features/dental/records/consent_dialog.dart';
import 'package:doctor_management_app/features/dental/records/dental_records_repo.dart';
import 'package:doctor_management_app/features/dental/records/endo_dialog.dart';
import 'package:doctor_management_app/features/dental/records/srp_dialog.dart';
import 'package:doctor_management_app/features/dental/referrals/referral_dialogs.dart';
import 'package:doctor_management_app/features/dental/referrals/referral_models.dart';
import 'package:doctor_management_app/features/dental/specialties/anaesthesia/drug_log.dart';
import 'package:doctor_management_app/features/dental/specialties/anaesthesia/preop_dialog.dart';
import 'package:doctor_management_app/features/dental/specialties/forms/form_fill.dart';
import 'package:doctor_management_app/features/dental/specialties/ortho/ortho_photos.dart';
import 'package:doctor_management_app/features/dental/specialties/pedo/eruption_chart.dart';
import 'package:doctor_management_app/features/dental/specialties/prostho/lab_case_dialog.dart';
import 'package:doctor_management_app/features/dental/specialties/prostho/lab_case_models.dart';
import 'package:doctor_management_app/features/patients/data/models/patient.dart';
import 'package:doctor_management_app/features/patients/presentation/widgets/details/details_common.dart';
import 'package:doctor_management_app/features/scan/presentation/scan_flow.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

/// Charting's workspaces, in the order the switch shows them.
enum ChartingTab {
  teeth('Chart'),
  plan('Plan'),
  perio('Perio'),
  rootCanals('Endo'),
  surgery('Surgery'),
  kids('Kids & ortho'),
  records('Records'),
  wrapUp('Wrap-up');

  const ChartingTab(this.label);
  final String label;
}

/// How a record's status reads: quiet, amber (open, waiting, overdue) or
/// green (done).
enum RecordTone { plain, warn, done }

/// One clinical record type: its button on the shelf and its card in a
/// workspace. One definition, so both open the same thing and show the
/// same status.
class ChartRecord {
  const ChartRecord({
    required this.id,
    required this.label,
    required this.icon,
    required this.onOpen,
    required this.detail,
    this.status,
    this.tone = RecordTone.plain,
    this.action = false,
    this.title,
    this.dockLabel,
    this.recent,
  });

  /// The short name under the icon in the Chart tab's exam dock.
  final String? dockLabel;

  /// The newest item in one line ("Crown 46 · At lab  +1"), for the
  /// Follow-ups glance on Wrap-up.
  final String? recent;

  /// The full name on its workspace card, when the shelf's [label] is a
  /// short form.
  final String? title;

  /// Something to do (write a prescription), not a record: no status.
  final bool action;

  final String id;
  final String label;
  final CruIconData icon;
  final VoidCallback onOpen;

  /// What it is, for its workspace card.
  final String detail;

  /// Null when nothing is recorded yet.
  final String? status;
  final RecordTone tone;
}

/// The shelf's clusters, in order: exam, treat, after, paperwork.
typedef RecordCluster = ({String label, List<ChartRecord> records});

/// Every record type for [p], with live status. Perio opens through
/// [go]; the rest open their record.
List<RecordCluster> chartRecords(
  BuildContext context,
  WidgetRef ref,
  Patient p, {
  required ValueChanged<ChartingTab> go,
  VoidCallback? onPerio,
}) {
  final byKind =
      ref.watch(patientRecordsByKindProvider(p.id)).value ??
      const <String, List<DentalRecord>>{};
  List<DentalRecord> of(String kind) => byKind[kind] ?? const [];
  String plural(int n, String word) => '$n $word${n == 1 ? '' : 's'}';
  final child = p.age < 16;

  final perio = of(RecKind.perio);
  final srp = srpTileLine(of(RecKind.srp));
  final endo = of(RecKind.endo);
  final endoOpen = endo.where((r) => r.str('status') != 'obturated').length;

  final pain = of(RecKind.pain);
  final tmd = of(RecKind.tmd);
  final painStatus = pain.isNotEmpty
      ? 'Pain ${(pain.first.number('score') ?? 0).toStringAsFixed(0)}'
            '${pain.first.str('scale') == 'VAS' ? ' mm' : '/10'}'
      : tmd.isNotEmpty
      ? 'TMD ${tmd.first.integer('score')}/7'
      : null;

  final photoSets = of(RecKind.photoSet);
  final eruptionRecord = of(RecKind.eruption).firstOrNull;
  final eruption = eruptionCardLine(eruptionRecord, p);
  final frankl = of(RecKind.frankl);

  final checklists = of(RecKind.checklist);
  final openChecklists = checklists
      .where((r) => r.data['complete'] != true)
      .length;
  final sedation = of(RecKind.sedationCase);
  final sedationStatus = sedation.firstOrNull?.str('status') ?? '';
  final consents = of(RecKind.consent);

  final labCases = of(RecKind.labCase);
  final activeLab = labCases.where((r) => r.str('stage') != 'fitted').length;
  final referrals = of(RecKind.referral);
  final openReferrals = referrals
      .where(
        (r) => r.str('status') != 'completed' && r.str('status') != 'declined',
      )
      .length;
  final forms = of(RecKind.formResponse);

  // The newest item of a follow-up record, plus "+n" for the rest.
  String? recentLine(
    List<DentalRecord> all,
    String Function(DentalRecord) one,
  ) {
    if (all.isEmpty) return null;
    final sorted = [...all]
      ..sort((a, b) => b.recordedAt.compareTo(a.recordedAt));
    final line = one(sorted.first);
    return all.length > 1 ? '$line  +${all.length - 1}' : line;
  }

  final labRecent = recentLine(labCases, (r) {
    final lc = LabCase.fromRecord(r);
    return '${lc.type} · ${lc.stage.label}';
  });
  final referralRecent = recentLine(referrals, (r) {
    final reason = DentalReferral.fromRecord(r).reason;
    return reason.isNotEmpty ? reason : DentalFormat.shortDate(r.recordedAt);
  });

  void dialog(Widget child) =>
      showDialog<void>(context: context, builder: (_) => child);

  return [
    (
      label: 'Exam',
      records: [
        ChartRecord(
          id: 'perio',
          dockLabel: 'Perio',
          label: 'Perio',
          icon: RecIcons.perio,
          detail: 'Pockets, bleeding, plaque, stage and grade.',
          status: perio.isEmpty
              ? null
              : DentalFormat.shortDate(perio.first.recordedAt),
          onOpen: onPerio ?? () => go(ChartingTab.perio),
        ),
        ChartRecord(
          id: 'endo',
          dockLabel: 'Endo',
          label: 'Endo',
          icon: RecIcons.endo,
          detail: 'Root canals: diagnosis, canals, filling.',
          status: endo.isEmpty
              ? null
              : endoOpen > 0
              ? '$endoOpen open'
              : '${endo.length} done',
          tone: endoOpen > 0 ? RecordTone.warn : RecordTone.plain,
          onOpen: () => showEndoDialog(context, p),
        ),
        ChartRecord(
          id: 'pain',
          dockLabel: 'Pain/TMD',
          label: 'Pain & TMD',
          title: 'Pain and TMD',
          icon: RecIcons.pain,
          detail: 'Pain score over time and the jaw joint screener.',
          status: painStatus,
          onOpen: () => showPainDialog(context, p),
        ),
        ChartRecord(
          id: 'ortho',
          dockLabel: 'Ortho',
          label: 'Photos',
          title: 'Ortho photos',
          icon: RecIcons.camera,
          detail: 'Progress photo series, before and after.',
          status: photoSets.isEmpty ? null : plural(photoSets.length, 'series'),
          onOpen: () => dialog(OrthoPhotosDialog(patient: p)),
        ),
        if (child)
          ChartRecord(
            id: 'eruption',
            dockLabel: 'Eruption',
            label: 'Eruption',
            icon: DentalIcons.tooth,
            detail: 'Which teeth are through, late or retained.',
            status: eruptionTeethOf(eruptionRecord).isEmpty
                ? null
                : eruption.warn
                ? 'Flagged'
                : 'Charted',
            tone: eruption.warn ? RecordTone.warn : RecordTone.plain,
            onOpen: () =>
                showEruptionDialog(context, p, existing: eruptionRecord),
          ),
      ],
    ),
    (
      label: 'Treat',
      records: [
        ChartRecord(
          id: 'srp',
          label: 'Root planing',
          icon: RecIcons.srp,
          detail: 'Deep cleaning by quadrant, then the re-evaluation.',
          status: srp.text,
          tone: srp.warn ? RecordTone.warn : RecordTone.plain,
          onOpen: () => showSrpDialog(context, p),
        ),
        ChartRecord(
          id: 'checklist',
          label: 'Checklist',
          title: 'Surgical checklist',
          icon: RecIcons.checklist,
          detail: 'Surgical safety checklist, one per surgery.',
          status: checklists.isEmpty
              ? null
              : openChecklists > 0
              ? '$openChecklists open'
              : '${checklists.length} done',
          tone: openChecklists > 0 ? RecordTone.warn : RecordTone.done,
          onOpen: () => showChecklistDialog(context, p),
        ),
        ChartRecord(
          id: 'sedation',
          label: 'Sedation',
          title: 'Sedation and pre-op',
          icon: CruIcons.moon,
          detail: 'Pre-op check, fitness and the sedation plan.',
          status: sedation.isEmpty
              ? null
              : sedationStatus.isEmpty
              ? plural(sedation.length, 'case')
              : '${sedationStatus[0].toUpperCase()}${sedationStatus.substring(1)}',
          onOpen: () => dialog(
            PreopDialog(
              patient: p,
              initialCase: sedation.isNotEmpty
                  ? SedationCase.fromRecord(sedation.first)
                  : null,
            ),
          ),
        ),
        ChartRecord(
          id: 'la',
          label: 'LA dose',
          title: 'Anaesthetic dose',
          icon: CruIcons.flask,
          detail: 'Log the drugs given and check the safe limit by weight.',
          action: true,
          onOpen: () => dialog(DrugLogDialog(patient: p)),
        ),
        ChartRecord(
          id: 'consent',
          label: 'Consents',
          icon: RecIcons.consent,
          detail: 'Signed consent forms for procedures.',
          status: consents.isEmpty ? null : '${consents.length} signed',
          tone: consents.isEmpty ? RecordTone.plain : RecordTone.done,
          onOpen: () => showConsentListDialog(context, p),
        ),
        if (child)
          ChartRecord(
            id: 'behaviour',
            label: 'Behaviour',
            icon: RecIcons.frankl,
            detail: 'How the child copes, on the Frankl scale.',
            status: frankl.isEmpty
                ? null
                : 'Frankl ${frankl.first.integer('rating')}',
            onOpen: () => showFranklDialog(context, p),
          ),
      ],
    ),
    (
      label: 'After',
      records: [
        ChartRecord(
          id: 'lab',
          recent: labRecent,
          label: 'Lab cases',
          icon: CruIcons.box,
          detail: 'Crowns and dentures at the lab, by stage.',
          status: labCases.isEmpty
              ? null
              : activeLab > 0
              ? '$activeLab active'
              : 'All fitted',
          tone: activeLab > 0 ? RecordTone.warn : RecordTone.done,
          onOpen: () => dialog(PatientLabCasesDialog(patient: p)),
        ),
        ChartRecord(
          id: 'referral',
          recent: referralRecent,
          label: 'Referrals',
          icon: CruIcons.arrowUpRight,
          detail: 'Referrals sent to other doctors.',
          status: referrals.isEmpty
              ? null
              : openReferrals > 0
              ? '$openReferrals open'
              : 'None open',
          tone: openReferrals > 0 ? RecordTone.warn : RecordTone.plain,
          onOpen: () => dialog(PatientReferralsDialog(patient: p)),
        ),
      ],
    ),
    (
      label: 'Paper',
      records: [
        ChartRecord(
          id: 'forms',
          label: 'Forms',
          icon: RecIcons.form,
          detail: 'Questionnaires and intake forms you set up.',
          status: forms.isEmpty ? null : '${forms.length} filled',
          onOpen: () => dialog(PatientFormsDialog(patient: p)),
        ),
        ChartRecord(
          id: 'scan',
          label: 'Scan',
          title: 'Scan a document',
          icon: CruIcons.scan,
          detail: 'Scan a paper into notes, records or files.',
          action: true,
          onOpen: () => startScanFlow(
            context,
            patient: p,
            clinical: true,
            inventory: false,
            revenue: false,
          ),
        ),
      ],
    ),
  ];
}

/// The record with [id], if the patient has it.
ChartRecord? findRecord(List<RecordCluster> clusters, String id) {
  for (final c in clusters) {
    for (final r in c.records) {
      if (r.id == id) return r;
    }
  }
  return null;
}

Color _toneColor(CruColors c, RecordTone tone) => switch (tone) {
  RecordTone.plain => c.label2,
  RecordTone.warn => c.amberText,
  RecordTone.done => c.greenText,
};

/// The quick shelf under Charting's header: every record type as a
/// one-tap button with its status, in clusters (exam, treat, after,
/// paperwork). Always the same buttons in the same place; slides
/// sideways when the window is narrow.
class RecordShelf extends StatelessWidget {
  const RecordShelf({super.key, required this.clusters});

  final List<RecordCluster> clusters;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    final count = clusters.fold<int>(0, (n, c) => n + c.records.length);
    final dividers = clusters.length - 1;
    return Container(
      decoration: ShapeDecoration(
        color: c.surface,
        shape: cruShape(CruRadius.control + CruSpace.s4),
      ),
      padding: const EdgeInsets.symmetric(
        horizontal: CruSpace.s6,
        vertical: CruSpace.s6,
      ),
      child: LayoutBuilder(
        builder: (context, box) {
          // Wider buttons fill a wide window; below 72 px they scroll.
          final room = box.maxWidth - dividers * (1 + CruSpace.s6 * 2);
          final each = count == 0
              ? _ShelfButton.minWidth
              : (room / count).clamp(_ShelfButton.minWidth, 104.0);
          return SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (var i = 0; i < clusters.length; i++) ...[
                  if (i > 0)
                    Container(
                      width: 1,
                      height: 52,
                      margin: const EdgeInsets.symmetric(
                        horizontal: CruSpace.s6,
                        vertical: CruSpace.s4,
                      ),
                      color: c.separator,
                    ),
                  for (final r in clusters[i].records)
                    _ShelfButton(record: r, width: each),
                ],
              ],
            ),
          );
        },
      ),
    );
  }
}

/// Every record type as an icon button in a card, for Charting's right
/// panel: the shelf's buttons in a three-across grid, under the cluster
/// names.
class RecordPanel extends StatelessWidget {
  const RecordPanel({super.key, required this.clusters, this.perioKey});

  final List<RecordCluster> clusters;

  /// On the Perio button, so Charting can grow the perio chart from it.
  final GlobalKey? perioKey;

  static const _names = {
    'Exam': 'Exam',
    'Treat': 'Treatment',
    'After': 'After the visit',
    'Paper': 'Paperwork',
  };

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    // Tight enough to fit Charting's right column whole.
    return CruCard(
      semanticLabel: 'Clinical records',
      padding: const EdgeInsets.fromLTRB(12, 16, 12, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Padding(
            padding: EdgeInsets.symmetric(horizontal: CruSpace.s8),
            child: DetailsCardHeader(title: 'Clinical records'),
          ),
          for (var i = 0; i < clusters.length; i++) ...[
            Padding(
              padding: EdgeInsets.fromLTRB(
                CruSpace.s8,
                i == 0 ? CruSpace.s4 : CruSpace.s8,
                CruSpace.s8,
                CruSpace.s4,
              ),
              child: Text(
                _names[clusters[i].label] ?? clusters[i].label,
                style: CruType.groupLabel.tint(c.label3),
              ),
            ),
            LayoutBuilder(
              builder: (context, box) {
                const cols = 3;
                final each = box.maxWidth / cols;
                final all = clusters[i].records;
                return Column(
                  children: [
                    for (var at = 0; at < all.length; at += cols)
                      Builder(
                        builder: (context) {
                          final row = all.sublist(
                            at,
                            (at + cols).clamp(0, all.length),
                          );
                          // A status line only in rows that have one.
                          final status = row.any((r) => r.status != null);
                          return Row(
                            children: [
                              for (final r in row)
                                SizedBox(
                                  key: r.id == 'perio' ? perioKey : null,
                                  width: each,
                                  child: RecordPanelTile(
                                    record: r,
                                    statusLine: status,
                                  ),
                                ),
                            ],
                          );
                        },
                      ),
                  ],
                );
              },
            ),
          ],
        ],
      ),
    );
  }
}

/// One button in the Clinical records card (also drawn inside Perio's growing box).
///
/// One record in the panel: icon tile, name, and its status in tone.
/// With [statusLine] the status line is kept (blank when there is none)
/// so the row lines up; rows without any status leave it out.
class RecordPanelTile extends StatelessWidget {
  const RecordPanelTile({
    super.key,
    required this.record,
    this.statusLine = true,
  });

  final ChartRecord record;
  final bool statusLine;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    final active = record.status != null;
    return Tooltip(
      message: record.detail,
      waitDuration: const Duration(milliseconds: 600),
      child: CruPressable(
        onTap: record.onOpen,
        scaleOnPress: false,
        semanticLabel:
            '${record.label}. ${record.status ?? 'Nothing recorded yet'}',
        builder: (context, hovered) => AnimatedContainer(
          duration: CruMotion.of(context, CruMotion.fast),
          curve: CruMotion.curve,
          padding: const EdgeInsets.all(CruSpace.s4),
          decoration: ShapeDecoration(
            color: hovered ? c.hoverFill : c.hoverFill.withValues(alpha: 0),
            shape: cruShape(CruRadius.control),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 32,
                height: 32,
                alignment: Alignment.center,
                decoration: ShapeDecoration(
                  color: c.inset,
                  shape: cruShape(CruRadius.iconTile),
                ),
                child: CruIcon(
                  record.icon,
                  size: 18,
                  strokeWidth: 1.8,
                  color: active ? c.label : c.label2,
                ),
              ),
              const SizedBox(height: CruSpace.s4),
              Text(
                record.label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: CruType.caption.w500.tint(c.label),
              ),
              if (statusLine || record.status != null)
                Text(
                  record.status ?? ' ',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: CruType.micro.tabular.tint(_toneColor(c, record.tone)),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ShelfButton extends StatelessWidget {
  const _ShelfButton({required this.record, required this.width});

  static const double minWidth = 72;

  final ChartRecord record;
  final double width;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    final active = record.status != null;
    return Tooltip(
      message: record.detail,
      waitDuration: const Duration(milliseconds: 600),
      child: CruPressable(
        onTap: record.onOpen,
        scaleOnPress: false,
        semanticLabel:
            '${record.label}. ${record.status ?? 'Nothing recorded yet'}',
        builder: (context, hovered) => AnimatedContainer(
          duration: CruMotion.of(context, CruMotion.fast),
          curve: CruMotion.curve,
          width: width,
          padding: const EdgeInsets.symmetric(vertical: CruSpace.s4),
          decoration: ShapeDecoration(
            color: hovered ? c.hoverFill : c.hoverFill.withValues(alpha: 0),
            shape: cruShape(CruRadius.control),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 30,
                height: 30,
                alignment: Alignment.center,
                decoration: ShapeDecoration(
                  color: active ? c.inset : null,
                  shape: cruShape(
                    CruRadius.iconTile,
                    side: active
                        ? BorderSide.none
                        : BorderSide(color: c.separator),
                  ),
                ),
                child: CruIcon(
                  record.icon,
                  size: 16,
                  strokeWidth: 1.8,
                  color: active ? c.label : c.label3,
                ),
              ),
              const SizedBox(height: CruSpace.s2),
              Text(
                record.label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: (active ? CruType.micro.w600 : CruType.micro).tint(
                  active ? c.label : c.label2,
                ),
              ),
              Text(
                record.status ?? ' ',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: CruType.micro.tabular.tint(_toneColor(c, record.tone)),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Records as cards in a workspace: icon, name, status, what it is, and
/// Open. Two or three across when there is room.
class RecordGrid extends StatelessWidget {
  const RecordGrid({super.key, required this.records});

  final List<ChartRecord> records;

  @override
  Widget build(BuildContext context) {
    // Phones: one card per group with compact rows, so a whole group fits
    // on screen. Wider screens keep the card grid.
    if (!usesDesktopLayout(context)) {
      return CruCard(
        semanticLabel: 'Records',
        padding: const EdgeInsets.symmetric(vertical: CruSpace.s4),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (var i = 0; i < records.length; i++) ...[
              if (i > 0)
                const Padding(
                  padding: EdgeInsets.only(
                    left: CruSpace.s16 + CruSize.iconTile + CruSpace.s12,
                  ),
                  child: CruSeparator(),
                ),
              _RecordRow(record: records[i]),
            ],
          ],
        ),
      );
    }
    return LayoutBuilder(
      builder: (context, box) {
        final columns = (box.maxWidth / 300).floor().clamp(1, 3);
        final width =
            (box.maxWidth - CruSpace.cardGap * (columns - 1)) / columns;
        return Wrap(
          spacing: CruSpace.cardGap,
          runSpacing: CruSpace.cardGap,
          children: [
            for (final r in records)
              SizedBox(
                width: width,
                child: _RecordCard(record: r),
              ),
          ],
        );
      },
    );
  }
}

/// Phone row inside a group card: icon tile, name, status, chevron.
class _RecordRow extends StatelessWidget {
  const _RecordRow({required this.record});

  final ChartRecord record;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    final r = record;
    return CruPressable(
      onTap: r.onOpen,
      scaleOnPress: false,
      semanticLabel: '${r.label}. ${r.status ?? 'Nothing recorded yet'}',
      builder: (context, hovered) => Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: CruSpace.s16,
          vertical: CruSpace.s12,
        ),
        child: Row(
          children: [
            Container(
              width: CruSize.iconTile,
              height: CruSize.iconTile,
              alignment: Alignment.center,
              decoration: ShapeDecoration(
                color: c.inset,
                shape: cruShape(CruRadius.iconTile),
              ),
              child: CruIcon(r.icon, size: 18, strokeWidth: 1.8, color: c.label),
            ),
            const SizedBox(width: CruSpace.s12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    r.title ?? r.label,
                    style: CruType.callout.w600.tint(
                      hovered ? c.accentText : c.label,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  if (!r.action)
                    Text(
                      r.status ?? 'Nothing recorded yet',
                      style: CruType.subhead.tabular.tint(
                        r.status == null ? c.label3 : _toneColor(c, r.tone),
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    )
                  else
                    Text(
                      r.detail,
                      style: CruType.subhead.tint(c.label3),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                ],
              ),
            ),
            CruIcon(CruIcons.chevronRight, size: 16, color: c.label3),
          ],
        ),
      ),
    );
  }
}

class _RecordCard extends StatelessWidget {
  const _RecordCard({required this.record});

  final ChartRecord record;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    final r = record;
    return CruPressable(
      onTap: r.onOpen,
      scaleOnPress: false,
      semanticLabel: '${r.label}. ${r.status ?? 'Nothing recorded yet'}',
      builder: (context, hovered) => CruCard(
        semanticLabel: r.label,
        padding: const EdgeInsets.fromLTRB(20, 18, 20, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Container(
                  width: CruSize.iconTile,
                  height: CruSize.iconTile,
                  alignment: Alignment.center,
                  decoration: ShapeDecoration(
                    color: c.inset,
                    shape: cruShape(CruRadius.iconTile),
                  ),
                  child: CruIcon(
                    r.icon,
                    size: 18,
                    strokeWidth: 1.8,
                    color: c.label,
                  ),
                ),
                const SizedBox(width: CruSpace.s12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        r.title ?? r.label,
                        style: CruType.callout.w600.tint(c.label),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      if (!r.action)
                        Text(
                          r.status ?? 'Nothing recorded yet',
                          style: CruType.subhead.tabular.tint(
                            r.status == null ? c.label3 : _toneColor(c, r.tone),
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                    ],
                  ),
                ),
                CruIcon(CruIcons.chevronRight, size: 16, color: c.label3),
              ],
            ),
            const SizedBox(height: CruSpace.s10),
            Text(
              r.detail,
              style: CruType.subhead.tint(c.label2),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
          ],
        ),
      ),
    );
  }
}

/// One round-icon cell for phone and tablet: a circle, name, status in
/// tone, and an amber dot when the record is waiting. With [dock] the cell
/// is its own card, the short [ChartRecord.dockLabel] is the name and an
/// empty record reads "New".
class RecordIconCell extends StatelessWidget {
  const RecordIconCell({
    super.key,
    required this.record,
    this.dock = false,
    this.boxed = false,
  });

  final ChartRecord record;

  /// Exam dock: short [ChartRecord.dockLabel] and "New" when empty. Implies
  /// [boxed].
  final bool dock;

  /// Draw the cell as its own card with a ringed circle, without the dock's
  /// labelling.
  final bool boxed;

  bool get _asCard => dock || boxed;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    final r = record;
    final name = dock ? (r.dockLabel ?? r.label) : r.label;
    final lit = r.status != null || r.action;
    final status = r.action
        ? null
        : r.status ?? (dock ? 'New' : null);
    final statusInk = r.status == null ? c.label3 : _toneColor(c, r.tone);

    Widget circle(double size, double iconSize, bool hovered) => SizedBox(
      width: size,
      height: size,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Positioned.fill(
            child: DecoratedBox(
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: hovered ? c.hoverFill : c.inset,
                // On a card the inset fill alone is almost the surface
                // colour, so in the dock a ring is what makes it read as a
                // circle. `hairline` is transparent in both themes; the
                // card's own border colour is the one that shows.
                border: _asCard ? Border.all(color: c.cardBorder) : null,
              ),
              child: Center(
                child: CruIcon(
                  r.icon,
                  size: iconSize,
                  strokeWidth: 1.8,
                  color: lit ? c.label : c.label3,
                ),
              ),
            ),
          ),
          if (r.tone == RecordTone.warn && r.status != null)
            Positioned(
              top: 0,
              right: 0,
              child: Container(
                width: 8,
                height: 8,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: c.amberText,
                  border: Border.all(color: c.surface, width: 1.5),
                ),
              ),
            ),
        ],
      ),
    );

    List<Widget> labels() => [
      const SizedBox(height: CruSpace.s4),
      // A long name ("Pain/TMD") in a five-exam child row would otherwise
      // lose its tail; shrinking it a little reads better than "Pain/T...".
      FittedBox(
        fit: BoxFit.scaleDown,
        child: Text(
          name,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          textAlign: TextAlign.center,
          style: CruType.caption.w500.tint(c.label),
        ),
      ),
      Text(
        status ?? ' ',
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        textAlign: TextAlign.center,
        style: CruType.micro.tabular.tint(statusInk),
      ),
    ];

    return Tooltip(
      message: r.detail,
      waitDuration: const Duration(milliseconds: 600),
      child: CruPressable(
        onTap: r.onOpen,
        scaleOnPress: false,
        semanticLabel: '$name. ${r.status ?? 'Nothing recorded yet'}',
        builder: (context, hovered) {
          if (!_asCard) {
            return ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 48),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: CruSpace.s2),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [circle(44, 20, hovered), ...labels()],
                ),
              ),
            );
          }
          // Each record is its own card. The circle takes the width the
          // card gives it and stops at 56, so a child's five exams still
          // fit across a phone.
          return CruCard(
            radius: CruRadius.control,
            padding: const EdgeInsets.symmetric(
              vertical: CruSpace.s8,
              horizontal: CruSpace.s4,
            ),
            child: LayoutBuilder(
              builder: (context, box) {
                final d = box.maxWidth.isFinite
                    ? box.maxWidth.clamp(28.0, 56.0)
                    : 56.0;
                return Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    circle(d, (d * 0.42).clamp(16.0, 24.0), hovered),
                    ...labels(),
                  ],
                );
              },
            ),
          );
        },
      ),
    );
  }
}

/// Records as round icons, each in its own card: four across on a phone,
/// more when there is room, wrapping onto the next row. It never scrolls
/// sideways. Always the order given.
class RecordIconGrid extends StatelessWidget {
  const RecordIconGrid({super.key, required this.records, this.perioKey});

  final List<ChartRecord> records;

  /// On the Perio cell, so Charting can grow the perio chart from it.
  final GlobalKey? perioKey;

  @override
  Widget build(BuildContext context) {
    if (records.isEmpty) return const SizedBox.shrink();
    return Semantics(
      explicitChildNodes: true,
      label: 'Records',
      child: LayoutBuilder(
        builder: (context, box) {
          final phone = MediaQuery.sizeOf(context).width < 600;
          final cols = phone ? 4 : (box.maxWidth / 96).floor().clamp(4, 6);
          return Column(
            children: [
              for (var at = 0; at < records.length; at += cols) ...[
                if (at > 0) const SizedBox(height: CruSpace.s4),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // A short last row keeps the column widths of a full
                    // one, so the cards stay in line down the grid.
                    for (var i = at; i < at + cols; i++) ...[
                      if (i > at) const SizedBox(width: CruSpace.s4),
                      Expanded(
                        child: i < records.length
                            ? KeyedSubtree(
                                key: records[i].id == 'perio' ? perioKey : null,
                                child: RecordIconCell(
                                  record: records[i],
                                  boxed: true,
                                ),
                              )
                            : const SizedBox.shrink(),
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

/// Phone chart-screen tool tiles: one horizontally swipeable row of large
/// portrait tiles (108 x 157, radius 20, 88 px icon circle near the top,
/// label centred below, 6 px gap, aligned to the 16 px page inset).
class RecordTileStrip extends StatelessWidget {
  const RecordTileStrip({
    super.key,
    required this.records,
    this.horizontalInset = CruSpace.s16,
    this.perioKey,
  });

  final List<ChartRecord> records;
  final double horizontalInset;
  final GlobalKey? perioKey;

  static const double tileWidth = 108;
  static const double tileHeight = 157;
  static const double tileRadius = 20;
  static const double circleSize = 88;
  static const double tileGap = 6;

  @override
  Widget build(BuildContext context) {
    if (records.isEmpty) return const SizedBox.shrink();
    return Semantics(
      explicitChildNodes: true,
      label: 'Tools',
      child: SizedBox(
        height: tileHeight,
        child: ScrollConfiguration(
          behavior: ScrollConfiguration.of(context).copyWith(
            dragDevices: const {
              PointerDeviceKind.touch,
              PointerDeviceKind.stylus,
              PointerDeviceKind.invertedStylus,
              PointerDeviceKind.trackpad,
              PointerDeviceKind.mouse,
            },
          ),
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            physics: const AlwaysScrollableScrollPhysics(),
            padding: EdgeInsets.symmetric(horizontal: horizontalInset),
            itemCount: records.length,
            separatorBuilder: (_, _) => const SizedBox(width: tileGap),
            itemBuilder: (context, i) {
              final r = records[i];
              return KeyedSubtree(
                key: r.id == 'perio' ? perioKey : null,
                child: _PinnedToolTile(record: r),
              );
            },
          ),
        ),
      ),
    );
  }
}

class _PinnedToolTile extends StatelessWidget {
  const _PinnedToolTile({required this.record});

  final ChartRecord record;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    final r = record;
    final lit = r.status != null || r.action;
    final status = r.action ? null : r.status;
    final statusInk = r.status == null ? c.label3 : _toneColor(c, r.tone);

    return Tooltip(
      message: r.detail,
      waitDuration: const Duration(milliseconds: 600),
      child: CruPressable(
        onTap: r.onOpen,
        scaleOnPress: false,
        semanticLabel: '${r.label}. ${r.status ?? 'Nothing recorded yet'}',
        builder: (context, hovered) => SizedBox(
          width: RecordTileStrip.tileWidth,
          height: RecordTileStrip.tileHeight,
          child: CruCard(
            radius: RecordTileStrip.tileRadius,
            // CruCard adds 1 px border inside padding, so 9 + 1 = 10 px inset.
            padding: const EdgeInsets.fromLTRB(9, 9, 9, 7),
            child: Column(
              children: [
                SizedBox(
                  width: RecordTileStrip.circleSize,
                  height: RecordTileStrip.circleSize,
                  child: Stack(
                    clipBehavior: Clip.none,
                    children: [
                      Positioned.fill(
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: hovered ? c.hoverFill : c.inset,
                            border: Border.all(color: c.cardBorder),
                          ),
                          child: Center(
                            child: CruIcon(
                              r.icon,
                              size: 32,
                              strokeWidth: 1.8,
                              color: lit ? c.label : c.label3,
                            ),
                          ),
                        ),
                      ),
                      if (r.tone == RecordTone.warn && r.status != null)
                        Positioned(
                          top: 2,
                          right: 2,
                          child: Container(
                            width: 10,
                            height: 10,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: c.amberText,
                              border: Border.all(color: c.surface, width: 1.5),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
                const SizedBox(height: 6),
                Expanded(
                  child: Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          r.label,
                          maxLines: status == null ? 2 : 1,
                          overflow: TextOverflow.ellipsis,
                          textAlign: TextAlign.center,
                          style: CruType.caption.w500.tint(c.label),
                        ),
                        if (status != null)
                          Text(
                            status,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            textAlign: TextAlign.center,
                            style: CruType.micro.tabular.tint(statusInk),
                          ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// What was recorded for this patient lately: the newest records across
/// every kind, newest first, under the Records grid. Nothing recorded yet
/// means no card at all rather than an empty one.
class RecentRecords extends ConsumerWidget {
  const RecentRecords({super.key, required this.patient, this.max = 5});

  final Patient patient;

  /// How many lines to show.
  final int max;

  /// The kinds a doctor records against a patient and how each one reads.
  /// Clinic-wide and bookkeeping kinds are left out on purpose, so a kind
  /// this list does not know never reaches the screen under a made-up name.
  static const _known = <String, (String, CruIconData)>{
    RecKind.perio: ('Perio exam', RecIcons.perio),
    RecKind.srp: ('Root planing', RecIcons.srp),
    RecKind.endo: ('Endo', RecIcons.endo),
    RecKind.consent: ('Consent', RecIcons.consent),
    RecKind.checklist: ('Checklist', RecIcons.checklist),
    RecKind.sedationCase: ('Sedation', CruIcons.moon),
    RecKind.pain: ('Pain score', RecIcons.pain),
    RecKind.tmd: ('TMD screen', RecIcons.pain),
    RecKind.frankl: ('Behaviour', RecIcons.frankl),
    RecKind.eruption: ('Eruption', DentalIcons.tooth),
    RecKind.photoSet: ('Ortho photos', RecIcons.camera),
    RecKind.labCase: ('Lab case', CruIcons.box),
    RecKind.referral: ('Referral', CruIcons.arrowUpRight),
    RecKind.formResponse: ('Form', RecIcons.form),
    RecKind.recall: ('Recall', RecIcons.recall),
    RecKind.omHistory: ('Medical history', RecIcons.history),
  };

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.cru;
    final byKind =
        ref.watch(patientRecordsByKindProvider(patient.id)).value ??
        const <String, List<DentalRecord>>{};
    final items = <DentalRecord>[
      for (final e in byKind.entries)
        if (_known.containsKey(e.key)) ...e.value,
    ]..sort((a, b) => b.recordedAt.compareTo(a.recordedAt));
    if (items.isEmpty) return const SizedBox.shrink();

    final now = DateTime.now();
    final shown = items.take(max).toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(
            CruSpace.s4,
            CruSpace.s8,
            CruSpace.s4,
            CruSpace.s8,
          ),
          child: Text('Recent', style: CruType.callout.w600.tint(c.label2)),
        ),
        CruCard(
          semanticLabel: 'Recent records',
          radius: CruRadius.control,
          padding: const EdgeInsets.all(CruSpace.s12),
          child: Column(
            children: [
              for (var i = 0; i < shown.length; i++) ...[
                if (i > 0) const SizedBox(height: CruSpace.s8),
                Builder(
                  builder: (context) {
                    final r = shown[i];
                    final (name, icon) = _known[r.kind]!;
                    return Row(
                      children: [
                        CruIconTile(icon: icon, tone: CruTileTone.neutral),
                        const SizedBox(width: CruSpace.s12),
                        Expanded(
                          child: Text(
                            name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: CruType.callout.tint(c.label),
                          ),
                        ),
                        const SizedBox(width: CruSpace.s8),
                        Text(
                          DentalFormat.day(r.recordedAt, now),
                          style: CruType.note.tabular.tint(c.label2),
                        ),
                      ],
                    );
                  },
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

/// An action card for Wrap-up (prescription, bill, certificate…): icon,
/// name and one line.
class ActionTile {
  const ActionTile(this.label, this.icon, this.detail, this.onTap);
  final String label;
  final CruIconData icon;
  final String detail;
  final VoidCallback onTap;

  ChartRecord asRecord() => ChartRecord(
    id: label,
    label: label,
    icon: icon,
    detail: detail,
    onOpen: onTap,
    action: true,
  );
}
