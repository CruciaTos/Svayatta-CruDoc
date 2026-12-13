import 'package:doctor_management_app/features/advisor/domain/advisor_hours_reply.dart';
import 'package:doctor_management_app/features/advisor/domain/advisor_models.dart';
import 'package:doctor_management_app/features/advisor/domain/advisor_notice_actions.dart';
import 'package:doctor_management_app/features/advisor/domain/working_hours.dart';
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

List<String> _labels(Advice a, AdviceMay may) => [
  for (final b in noticeActionsFor(a, may)) b.label,
];

/// Six days, 9 to 5; Sunday closed.
final WeekHours _week = {
  for (var d = 1; d <= 6; d++) d: const [HoursSpan(540, 1020)],
};

String? _reply(String text) {
  final week = parseHoursReply(text, _week);
  return week == null ? null : describeHours(week);
}

void main() {
  const move = AdviceRow(title: 'A', action: AdviceDo.move, visitId: 'v');

  test('several rows are opened, never applied from the notification', () {
    expect(_labels(_advice(AdviceKind.congestion, const [move, move]), _all), [
      'Open',
      'Later',
      'Dismiss',
    ]);
  });

  test('one row offers its task, then the screen', () {
    final advice = _advice(AdviceKind.noShowRisk, const [
      AdviceRow(title: 'A', action: AdviceDo.message, visitId: 'v'),
    ]);
    expect(_labels(advice, _all), ['Send WhatsApp', 'Open', 'Later']);
  });

  test('hours can be confirmed or typed only by who may change them', () {
    final advice = _advice(AdviceKind.confirmHours, const [
      AdviceRow(title: 'Check hours', action: AdviceDo.openHours),
    ]);
    expect(_labels(advice, _all), ['Correct', 'Change', 'Open']);
    expect(_labels(advice, _none), ['Set hours', 'Later', 'Dismiss']);
    final actions = noticeActionsFor(advice, _all);
    expect(decodeNoticeActions(encodeNoticeActions(actions)), actions);
  });

  test('typed hours are read', () {
    expect(
      _reply('use 7am to 8pm for week days'),
      'Mon–Fri 7am–8pm; Sat 9am–5pm; Sun closed',
    );
    expect(_reply('9 to 1 and 5 to 9'), 'Mon–Sat 9am–1pm, 5pm–9pm; Sun closed');
    expect(
      _reply('mon to sat 10-7, sunday 10 to 1'),
      'Mon–Sat 10am–7pm; Sun 10am–1pm',
    );
    expect(_reply('saturday closed'), 'Mon–Fri 9am–5pm; Sat–Sun closed');
    expect(
      _reply('weekdays 8.30am-6pm, saturday off'),
      'Mon–Fri 8:30am–6pm; Sat–Sun closed',
    );
    expect(_reply('what are the clinic hours?'), isNull);
    expect(_reply('10 to 99'), isNull);
  });
}
