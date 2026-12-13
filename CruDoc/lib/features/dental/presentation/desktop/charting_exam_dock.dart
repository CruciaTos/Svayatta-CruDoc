import 'package:flutter/material.dart';

import 'package:doctor_management_app/features/dental/presentation/desktop/charting_records.dart';

/// The exams on Charting's Chart tab: Perio, Endo, Pain/TMD, Ortho (and
/// Eruption for a child), as the same tiles as the other tools. Fixed order,
/// one tap to each exam.
class ExamDock extends StatelessWidget {
  const ExamDock({super.key, required this.records, this.perioKey});

  final List<ChartRecord> records;

  /// On the Perio cell, so Charting can grow the perio chart from it.
  final GlobalKey? perioKey;

  @override
  Widget build(BuildContext context) {
    if (records.isEmpty) return const SizedBox.shrink();
    return Semantics(
      explicitChildNodes: true,
      label: 'Exams',
      child: ToolTileGrid(records: records, perioKey: perioKey, dock: true),
    );
  }
}
