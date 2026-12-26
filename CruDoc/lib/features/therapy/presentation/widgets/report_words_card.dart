import 'package:flutter/material.dart';

import 'package:doctor_management_app/features/therapy/domain/report_words.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

/// The sentences of a report that name something serious, to be read before
/// treating. Takes no room when there are none.
class ReportWordsCard extends StatelessWidget {
  const ReportWordsCard({super.key, required this.report});

  final String report;

  @override
  Widget build(BuildContext context) {
    final found = reportWords(report);
    if (found.isEmpty) return const SizedBox.shrink();
    final c = context.cru;
    final sentences = {for (final f in found) f.sentence};
    return Padding(
      padding: const EdgeInsets.only(bottom: CruSpace.s12),
      child: CruCard(
        semanticLabel: 'Read before treating',
        padding: const EdgeInsets.all(CruSpace.s16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Read before treating',
              style: CruType.callout.w600.tint(c.amberText),
            ),
            for (final s in sentences) ...[
              const SizedBox(height: CruSpace.s8),
              Text.rich(
                _marked(s, {
                  for (final f in found)
                    if (f.sentence == s) f.word,
                }, c),
                style: CruType.body.tint(c.label),
              ),
            ],
          ],
        ),
      ),
    );
  }

  static TextSpan _marked(String s, Set<String> words, CruColors c) {
    final spans = <TextSpan>[];
    var at = 0;
    for (final m in RegExp(words.map(RegExp.escape).join('|')).allMatches(s)) {
      spans
        ..add(TextSpan(text: s.substring(at, m.start)))
        ..add(
          TextSpan(
            text: m[0],
            style: const TextStyle(fontWeight: FontWeight.w600)
                .copyWith(color: c.amberText),
          ),
        );
      at = m.end;
    }
    return TextSpan(
      children: [
        ...spans,
        TextSpan(text: s.substring(at)),
      ],
    );
  }
}
