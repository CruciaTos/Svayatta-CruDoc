import 'package:doctor_management_app/features/advisor/domain/advisor_models.dart';
import 'package:doctor_management_app/features/advisor/domain/advisor_notice_actions.dart';
import 'package:flutter_test/flutter_test.dart';

const _all = (schedule: true, settings: true, editPatients: true);
const _none = (schedule: false, settings: false, editPatients: false);

Advice _advice(AdviceKind kind, List<AdviceRow> rows) => Advice(
  id: 'x',
  kind: kind,
  urgency: AdviceUrgency.now,
  title: 't',
  reason: 'r',
  rows: rows,
);

void main() {
  const move = AdviceRow(title: 'A', action: AdviceDo.move, visitId: 'v');

  test('several rows are reviewed, never applied from the notification', () {
    final actions = noticeActionsFor(
      _advice(AdviceKind.congestion, const [move, move]),
      _all,
    );
    expect([for (final a in actions) a.id], ['review', 'dismiss']);
  });

  test('one row offers its own buttons, then Dismiss', () {
    final advice = _advice(AdviceKind.noShowRisk, const [
      AdviceRow(title: 'A', action: AdviceDo.message, visitId: 'v'),
    ]);
    expect(
      [for (final a in noticeActionsFor(advice, _all)) a.label],
      ['WhatsApp', 'Reschedule', 'Dismiss'],
    );
    expect(
      [for (final a in noticeActionsFor(advice, _none)) a.label],
      ['WhatsApp', 'Dismiss'],
    );
  });
}
