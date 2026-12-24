import 'package:doctor_management_app/core/utils/app_notice.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import 'package:doctor_management_app/features/radiology/data/radiology_models.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

/// Radiology stroke icons in the Calm Clinical style (24-unit viewBox).
abstract final class RadIcons {
  /// Worklist: rows with a box each.
  static const worklist = CruIconData.glyph(PhosphorIconsRegular.listChecks);

  /// Report: a page with lines.
  static const report = CruIconData.glyph(PhosphorIconsRegular.fileText);

  /// Referrer: a person with an arrow.
  static const referrer = CruIconData.glyph(PhosphorIconsRegular.userSwitch);

  /// CBCT / 3D: a cube.
  static const cube = CruIconData.glyph(PhosphorIconsRegular.cube);

  /// 2D X-ray: a film with the arches.
  static const xray = CruIconData.glyph(PhosphorIconsRegular.bone);

  /// Import: into a tray.
  static const import = CruIconData.glyph(PhosphorIconsRegular.trayArrowDown);

  static const folder = CruIconData.glyph(PhosphorIconsRegular.folder);

  /// PACS / DICOM server.
  static const server = CruIconData.glyph(PhosphorIconsRegular.hardDrives);

  static const cloud = CruIconData.glyph(PhosphorIconsRegular.cloud);

  static const print = CruIconData.glyph(PhosphorIconsRegular.printer);

  static const mail = CruIconData.glyph(PhosphorIconsRegular.envelope);

  /// Radiation (dose log).
  static const dose = CruIconData.glyph(PhosphorIconsRegular.radioactive);

  /// Audit log: history.
  static const history = CruIconData.glyph(
    PhosphorIconsRegular.clockCounterClockwise,
  );

  static const template = CruIconData.glyph(PhosphorIconsRegular.layout);

  /// Phrase library: text that expands.
  static const phrase = CruIconData.glyph(PhosphorIconsRegular.quotes);

  static const eye = CruIconData.glyph(PhosphorIconsRegular.eye);

  /// Open next unread.
  static const next = CruIconData.glyph(PhosphorIconsRegular.caretDoubleRight);

  static const trash = CruIconData.glyph(PhosphorIconsRegular.trash);

  /// Not connected: a broken link.
  static const unlink = CruIconData.glyph(PhosphorIconsRegular.linkBreak);

  static const flag = CruIconData.glyph(PhosphorIconsRegular.flag);
  static const signature = CruIconData.glyph(PhosphorIconsRegular.signature);
  static const share = CruIconData.glyph(PhosphorIconsRegular.export);
}

/// Dates, due times and sizes on the radiology screens.
abstract final class RadFormat {
  static String date(DateTime d) => DateFormat('d MMM yyyy').format(d);
  static String shortDate(DateTime d) => DateFormat('d MMM').format(d);
  static String time(DateTime d) => DateFormat('h:mm a').format(d);
  static String dateTime(DateTime d) =>
      DateFormat('d MMM yyyy, h:mm a').format(d);

  /// "5 min ago", "3h ago", "Yesterday", "12 Sep".
  static String ago(DateTime d, DateTime now) {
    final diff = now.difference(d);
    if (diff.inMinutes < 1) return 'Just now';
    if (diff.inMinutes < 60) return '${diff.inMinutes} min ago';
    if (diff.inHours < 24) return '${diff.inHours}h ago';
    if (diff.inDays == 1) return 'Yesterday';
    if (diff.inDays < 7) return '${diff.inDays} days ago';
    return shortDate(d);
  }

  static String _span(Duration d) {
    final h = d.inHours;
    if (h >= 48) return '${(h / 24).round()} days';
    if (h >= 1) return '${h}h';
    return '${d.inMinutes.clamp(1, 59)} min';
  }

  /// Due text and whether it's late or close: "Due in 5h",
  /// "Overdue 2h", "Signed".
  static ({String text, bool late, bool soon}) due(RadStudy s, DateTime now) {
    if (!s.status.isOpen) {
      return (text: s.status.label, late: false, soon: false);
    }
    final due = s.dueAt;
    if (due == null) return (text: 'No due time', late: false, soon: false);
    if (now.isAfter(due)) {
      return (
        text: 'Overdue ${_span(now.difference(due))}',
        late: true,
        soon: false,
      );
    }
    final left = due.difference(now);
    return (text: 'Due in ${_span(left)}', late: false, soon: left.inHours < 4);
  }

  /// "34 y · Female".
  static String patientLine(RadStudy s, DateTime now) {
    final parts = <String>[];
    final dob = s.patientDob;
    if (dob != null) {
      var y = now.year - dob.year;
      if (now.month < dob.month ||
          (now.month == dob.month && now.day < dob.day)) {
        y--;
      }
      parts.add('$y y');
    }
    if (s.patientSex.isNotEmpty) parts.add(s.patientSex);
    return parts.join(' · ');
  }

  static String bytes(int b) {
    if (b < 1024) return '$b B';
    if (b < 1024 * 1024) return '${(b / 1024).toStringAsFixed(0)} KB';
    if (b < 1024 * 1024 * 1024) {
      return '${(b / 1024 / 1024).toStringAsFixed(1)} MB';
    }
    return '${(b / 1024 / 1024 / 1024).toStringAsFixed(2)} GB';
  }

  static String rupees(double v) => NumberFormat.currency(
    locale: 'en_IN',
    symbol: '₹',
    decimalDigits: 0,
  ).format(v);

  /// "1 image", "320 images".
  static String images(int n) => n == 1 ? '1 image' : '$n images';
}

/// New (teal), Reading (amber: waiting on you), Draft/Preliminary (grey),
/// Final and Sent (green: done).
Widget radStatusPill(CruColors c, RadStudyStatus s) => switch (s) {
  RadStudyStatus.newStudy => CruPill(
    text: 'New',
    background: c.tealTint,
    foreground: c.tealText,
  ),
  RadStudyStatus.reading => CruPill(
    text: 'Reading',
    background: c.amberTint,
    foreground: c.amberText,
  ),
  RadStudyStatus.draft => CruPill(
    text: 'Draft',
    background: c.inset,
    foreground: c.label2,
  ),
  RadStudyStatus.preliminary => CruPill(
    text: 'Preliminary',
    background: c.inset,
    foreground: c.label,
  ),
  RadStudyStatus.finalised => CruPill(
    text: 'Final',
    background: c.greenTint,
    foreground: c.greenText,
  ),
  RadStudyStatus.delivered => CruPill(
    text: 'Sent',
    background: c.greenTint,
    foreground: c.greenText,
  ),
};

/// Routine shows nothing; Urgent amber; STAT red (a patient-safety
/// matter: the referrer needs it now).
Widget? radPriorityPill(CruColors c, RadPriority p) => switch (p) {
  RadPriority.routine => null,
  RadPriority.urgent => CruPill(
    text: 'Urgent',
    background: c.amberTint,
    foreground: c.amberText,
  ),
  RadPriority.stat => CruPill(
    text: 'STAT',
    background: c.redTint,
    foreground: c.redText,
  ),
};

Widget radReportStatusPill(CruColors c, RadReportStatus s) => switch (s) {
  RadReportStatus.draft => CruPill(
    text: 'Draft',
    background: c.inset,
    foreground: c.label2,
  ),
  RadReportStatus.preliminary => CruPill(
    text: 'Preliminary',
    background: c.amberTint,
    foreground: c.amberText,
  ),
  RadReportStatus.finalised => CruPill(
    text: 'Final',
    background: c.greenTint,
    foreground: c.greenText,
  ),
};

/// The study type as a small badge: "CBCT", "OPG".
class RadModalityBadge extends StatelessWidget {
  const RadModalityBadge(this.modality, {super.key, this.width = 58});

  final RadModality modality;
  final double width;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    final volume = modality.isVolume;
    return Container(
      width: width,
      height: CruSize.pill,
      alignment: Alignment.center,
      decoration: ShapeDecoration(
        color: volume ? c.tealTint : c.inset,
        shape: const StadiumBorder(),
      ),
      child: Text(
        modality.short,
        maxLines: 1,
        style: CruType.caption.w600.tint(volume ? c.tealText : c.label2),
      ),
    );
  }
}

/// Says plainly that a feature is built but not connected yet (PACS,
/// cloud links, AI), and what connecting it will do.
class RadNotConnected extends StatelessWidget {
  const RadNotConnected({
    super.key,
    required this.title,
    required this.body,
    this.icon = RadIcons.unlink,
    this.compact = false,
  });

  final String title;
  final String body;
  final CruIconData icon;

  /// One line with the title only (for toolbars and panels).
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    if (compact) {
      return Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          CruIcon(icon, size: 14, strokeWidth: 2, color: c.label3),
          const SizedBox(width: CruSpace.s6),
          Flexible(
            child: Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: CruType.caption.w500.tint(c.label2),
            ),
          ),
        ],
      );
    }
    return Container(
      padding: const EdgeInsets.all(CruSpace.s14),
      decoration: ShapeDecoration(
        color: c.inset,
        shape: cruShape(CruRadius.control),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ToneTile(icon: icon, tone: TileTone.tests, size: 32),
          const SizedBox(width: CruSpace.s10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: CruType.subhead.w600.tint(c.label)),
                const SizedBox(height: CruSpace.s2),
                Text(body, style: CruType.caption.tint(c.label2)),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// A short message at the bottom of the window.
void radToast(BuildContext context, String message) {
  final messenger = ScaffoldMessenger.maybeOf(context);
  messenger
    ?..hideCurrentSnackBar()
    ..showIsland(
      SnackBar(
        content: Text(message),
        behavior: SnackBarBehavior.floating,
        width: 420,
        duration: const Duration(seconds: 3),
      ),
    );
}
