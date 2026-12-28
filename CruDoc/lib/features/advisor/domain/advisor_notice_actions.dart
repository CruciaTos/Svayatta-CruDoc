/// What a suggestion's phone notification says and which buttons it has. Pure.
library;

import 'dart:convert';

import 'package:doctor_management_app/features/advisor/domain/advisor_hours_reply.dart';
import 'package:doctor_management_app/features/advisor/domain/advisor_models.dart';
import 'package:doctor_management_app/features/advisor/domain/advisor_solutions.dart';
import 'package:doctor_management_app/features/advisor/domain/working_hours.dart';

/// Opens the suggestion with all its rows.
const String kAdviceReviewAction = 'review';

/// The same notification again in an hour.
const String kAdviceLaterAction = 'later';

/// Says no to the suggestion.
const String kAdviceDismissAction = 'dismiss';

/// The guessed clinic hours are right.
const String kAdviceHoursOkAction = 'hoursOk';

/// Clinic hours typed into the notification.
const String kAdviceHoursReplyAction = 'hoursReply';

/// Puts back what the last button changed.
const String kAdviceUndoAction = 'undo';

/// Buttons handled without opening the app. `setLength` is the [AdviceDo] of
/// the same name, saved straight from the notification.
const Set<String> kAdviceBackgroundActions = {
  kAdviceLaterAction,
  kAdviceDismissAction,
  kAdviceHoursOkAction,
  kAdviceHoursReplyAction,
  kAdviceUndoAction,
  'setLength',
};

/// One button: [id] is one of the constants above or an [AdviceDo] name.
/// With a [hint] it opens a text box instead.
typedef NoticeAction = ({String id, String label, String? hint});

/// What the viewer may change; a button they can't use is left out.
typedef AdviceMay = ({bool schedule, bool settings, bool editPatients});

typedef AdviceNotice = ({
  String title,
  String body,
  Map<String, String> data,
  List<NoticeAction> actions,
});

NoticeAction _button(String id, String label, [String? hint]) =>
    (id: id, label: label, hint: hint);

/// At most three buttons, which is all Android shows: the task itself, the
/// screen for doing it by hand, and Later. Several rows are only ever opened,
/// so nothing is applied to a list the doctor hasn't seen.
List<NoticeAction> noticeActionsFor(Advice advice, AdviceMay may) {
  final open = _button(kAdviceReviewAction, 'Open');
  final later = _button(kAdviceLaterAction, 'Later');
  final dismiss = _button(kAdviceDismissAction, 'Dismiss');
  if (advice.rows.length != 1) return [open, later, dismiss];
  final row = advice.rows.single;
  if (advice.kind == AdviceKind.confirmHours && may.settings) {
    return [
      _button(kAdviceHoursOkAction, 'Correct'),
      _button(kAdviceHoursReplyAction, 'Change', 'e.g. 7am to 8pm weekdays'),
      _button(AdviceDo.openHours.name, 'Open'),
    ];
  }
  for (final solution in solutionsFor(advice.kind, row)) {
    final (label, opens) = switch (solution) {
      // A freed slot's "move" asks the patient first, on WhatsApp.
      AdviceDo.move => (
        advice.kind == AdviceKind.freedSlot ? 'Send WhatsApp' : null,
        false,
      ),
      AdviceDo.message => ('Send WhatsApp', false),
      AdviceDo.book => (may.schedule ? 'Book' : null, false),
      AdviceDo.openPatient => ('Open patient', true),
      AdviceDo.openDay => ('Open day', true),
      AdviceDo.openQueue => ('Open queue', true),
      AdviceDo.openHours => ('Set hours', true),
      AdviceDo.openTab => ('Open', true),
      AdviceDo.collect => ('Collect', true),
      // Only offered inside the sheet, where it has its Undo.
      AdviceDo.noCharge => (null, false),
      AdviceDo.setLength => (
        may.settings ? 'Use ${row.minutes ?? ''} min' : null,
        false,
      ),
      AdviceDo.markDone => (may.schedule ? 'Mark as done' : null, false),
      AdviceDo.reschedule => (may.schedule ? 'Reschedule' : null, false),
      AdviceDo.editPatient => (may.editPatients ? 'Add number' : null, false),
      AdviceDo.requeue => (may.schedule ? 'Call again' : null, false),
      AdviceDo.finishTask => ('Mark as done', false),
      // Needs the AI module; offered inside the sheet.
      AdviceDo.askCuro => (null, false),
    };
    if (label == null) continue;
    final first = _button(solution.name, label);
    return opens ? [first, later, dismiss] : [first, open, later];
  }
  return [open, later, dismiss];
}

/// The notification for [advice]. For unconfirmed hours the body shows the
/// guess, so "Correct" is an informed tap.
AdviceNotice adviceNotice(Advice advice, AdviceMay may, WorkingHours? hours) {
  final body = advice.kind == AdviceKind.confirmHours && hours != null
      ? 'Guessed: ${describeHours(hours.clinic)}'
      : advice.reason;
  final actions = noticeActionsFor(advice, may);
  final row = advice.rows.length == 1 ? advice.rows.single : null;
  return (
    title: advice.title,
    body: body,
    actions: actions,
    data: {
      'type': 'advisor',
      'adviceId': advice.id,
      'kind': advice.kind.name,
      // Kept so Later can show it again.
      'title': advice.title,
      'body': body,
      'actions': encodeNoticeActions(actions),
      'treatment': ?row?.treatment,
      if (row?.minutes != null) 'minutes': '${row!.minutes}',
    },
  );
}

String encodeNoticeActions(List<NoticeAction> actions) => jsonEncode([
  for (final a in actions) [a.id, a.label, a.hint],
]);

List<NoticeAction> decodeNoticeActions(Object? raw) {
  if (raw is! String) return const [];
  try {
    return [
      for (final a in jsonDecode(raw) as List)
        _button(a[0] as String, a[1] as String, a[2] as String?),
    ];
  } catch (_) {
    return const [];
  }
}
