/// The finished report: the wording filled in, the dentist's edits applied and
/// the money added up. The screen and the PDF both draw this, so what the
/// dentist checks is what the patient gets.
library;

import 'package:doctor_management_app/core/pdf/render/pdf_text.dart';
import 'package:doctor_management_app/features/dental/data/models/tooth_chart_entry_model.dart';
import 'package:doctor_management_app/features/dental/domain/dental_chart.dart';
import 'package:doctor_management_app/features/dental/domain/patient_report.dart';
import 'package:doctor_management_app/features/dental/domain/patient_report_words.dart';
import 'package:doctor_management_app/features/dental/domain/tooth_numbering.dart';

/// The three parts of a block the dentist can reword.
typedef ReportText = ({String found, String suggest, String wait});

/// One treatment's cost line. [amount] is null when it was counted already.
typedef ReportCost = ({String name, String? amount});

class ReportCard {
  const ReportCard({
    required this.id,
    required this.title,
    required this.text,
    required this.costs,
    this.tooth,
    this.condition,
    this.treatment,
  });

  final String id;
  final String title;
  final ReportText text;
  final List<ReportCost> costs;

  /// Whose picture to show; null for work on no one tooth.
  final String? tooth;
  final ToothCondition? condition;
  final ToothTreatment? treatment;
}

class ReportPage {
  const ReportPage({
    required this.words,
    required this.cards,
    this.total,
    this.unpriced = false,
    this.note = '',
  });

  final ReportWords words;
  final List<ReportCard> cards;

  /// "₹20,000"; null when no price is shown.
  final String? total;

  /// Some of the work shown has no price, so [total] leaves it out.
  final bool unpriced;
  final String note;
}

/// The wording of [item] before anyone changes it.
ReportText reportText(ReportItem item, ReportWords words) {
  final c = item.condition == null ? null : words.conditions[item.condition];
  final said = <String>{};
  final suggest = [
    for (final w in item.work)
      if (words.treatments[w.type] ?? w.name case final s when said.add(s))
        s.endsWith('.') || s.endsWith('।') ? s : '$s.',
  ].join(' ');
  return (
    found: c == null ? '' : (item.teeth.length == 1 ? c.one : c.many),
    suggest: suggest.isEmpty ? words.askDentist : suggest,
    wait: c?.wait ?? '',
  );
}

ReportPage layoutReport(
  List<ReportItem> items, {
  required ReportLanguage language,
  ToothNumbering numbering = ToothNumbering.fdi,
  Set<String> hidden = const {},
  Map<String, ReportText> edits = const {},
  bool costs = true,
  String note = '',
}) {
  final words = language.words;
  final counted = <String>{};
  var paise = 0;
  var unpriced = false;
  final cards = <ReportCard>[];
  for (final item in items) {
    if (hidden.contains(item.id)) continue;
    final lines = <ReportCost>[];
    for (final w in item.work) {
      if (w.price <= 0) {
        unpriced = true;
        continue;
      }
      // One bridge can answer several findings; it is paid for once.
      final first = counted.add(w.id);
      if (first) paise += toPaise(w.price);
      lines.add((
        name: w.name,
        amount: first ? formatPaise(toPaise(w.price)) : null,
      ));
    }
    cards.add(
      ReportCard(
        id: item.id,
        title: words.title(item.teeth, numbering),
        text: edits[item.id] ?? reportText(item, words),
        costs: costs ? lines : const [],
        tooth: item.teeth.where(DentalChart.isValid).firstOrNull,
        condition: item.condition,
        treatment: item.condition != null
            ? null
            : DentalChart.treatment(item.work.firstOrNull?.type),
      ),
    );
  }
  return ReportPage(
    words: words,
    cards: cards,
    total: costs && paise > 0 ? formatPaise(paise) : null,
    unpriced: costs && paise > 0 && unpriced,
    note: note.trim(),
  );
}
