/// The buttons under a suggestion's phone notification. Pure.
library;

import 'package:doctor_management_app/features/advisor/domain/advisor_models.dart';
import 'package:doctor_management_app/features/advisor/domain/advisor_solutions.dart';

/// Opens the suggestion with all its rows.
const String kAdviceReviewAction = 'review';

/// Says no to the suggestion without opening the app.
const String kAdviceDismissAction = 'dismiss';

/// One button. [id] is [kAdviceReviewAction], [kAdviceDismissAction] or an
/// [AdviceDo] name.
typedef NoticeAction = ({String id, String label});

/// What the viewer may change; a button they can't use is left out.
typedef AdviceMay = ({bool schedule, bool settings, bool editPatients});

/// At most three buttons, which is all Android shows. A suggestion about one
/// row offers that row's own buttons; with several rows it offers Review, so
/// nothing is applied to a list the doctor hasn't seen.
List<NoticeAction> noticeActionsFor(Advice advice, AdviceMay may) {
  final out = <NoticeAction>[];
  if (advice.rows.length == 1) {
    final row = advice.rows.single;
    for (final solution in solutionsFor(advice.kind, row)) {
      final label = switch (solution) {
        // A freed slot's "move" asks the patient first, on WhatsApp.
        AdviceDo.move =>
          advice.kind == AdviceKind.freedSlot ? 'WhatsApp' : null,
        AdviceDo.message => 'WhatsApp',
        AdviceDo.book => may.schedule ? 'Book' : null,
        AdviceDo.openPatient => 'Open patient',
        AdviceDo.openDay => 'Open day',
        AdviceDo.openQueue => 'Open queue',
        AdviceDo.openHours => 'Set hours',
        AdviceDo.openTab => 'Open',
        AdviceDo.setLength =>
          may.settings ? 'Use ${row.minutes ?? ''} min' : null,
        AdviceDo.markDone => may.schedule ? 'Mark as done' : null,
        AdviceDo.reschedule => may.schedule ? 'Reschedule' : null,
        AdviceDo.editPatient => may.editPatients ? 'Add number' : null,
        AdviceDo.requeue => may.schedule ? 'Call again' : null,
        AdviceDo.finishTask => 'Mark as done',
        // Needs the AI module; offered inside the sheet.
        AdviceDo.askCuro => null,
      };
      if (label != null) out.add((id: solution.name, label: label));
    }
  }
  if (out.isEmpty) out.add((id: kAdviceReviewAction, label: 'Review'));
  return [...out.take(2), (id: kAdviceDismissAction, label: 'Dismiss')];
}
