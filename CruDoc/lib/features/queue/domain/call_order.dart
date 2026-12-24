import 'package:doctor_management_app/features/appointments/data/model/visits_model.dart';
import 'package:doctor_management_app/features/queue/data/model/queue_entry_model.dart';

/// Whether [e] is here and can be called.
///
/// Every booking gets a token by itself, so a booked patient is here only
/// once someone checked them in ([QueueEntry.arrivedAt]), however late it
/// is. A walk-in is always here, and so is anyone called or seen (a device
/// on an older version records no arrival).
bool hasArrived(QueueEntry e) =>
    !e.isPrebooked ||
    e.arrivedAt != null ||
    e.isActiveServing ||
    e.status == QueueStatus.completed;

/// Whether [token] is still in line on a day its visit has moved away from.
/// It says nothing about the visit any more, which needs a token on its new
/// day ([visitStart]). One being seen or finished is history and stays.
bool isLeftBehind(QueueEntry token, DateTime visitStart) =>
    token.isPrebooked &&
    token.queueDate != queueDateKeyFor(visitStart) &&
    (token.status == QueueStatus.waiting ||
        token.status == QueueStatus.called ||
        token.status == QueueStatus.skipped);

/// The token status a visit alone implies, for a visit with no token yet
/// (and what a freshly created token for it starts as).
QueueStatus tokenStatusForVisit(VisitStatus visit) => switch (visit) {
  VisitStatus.completed => QueueStatus.completed,
  VisitStatus.cancelled => QueueStatus.cancelled,
  // Not seen: out of the line, not waiting, and never callable.
  VisitStatus.missed => QueueStatus.skipped,
  VisitStatus.scheduled => QueueStatus.waiting,
};

/// The one status a patient has when both a [token] and its [visit] speak:
/// the token is the truth, except that a visit already finished, or missed,
/// overrules a token still waiting or only called (the write paths keep them
/// together; this covers the moment another device's change has reached one
/// and not yet the other). Someone in consultation stays in consultation
/// unless their visit was completed. A cancelled visit never overrules a
/// token.
QueueStatus effectiveTokenStatus(QueueEntry token, VisitStatus? visit) {
  final t = token.status;
  switch (visit) {
    case null:
    case VisitStatus.scheduled:
      return t;
    case VisitStatus.completed:
      return t == QueueStatus.cancelled ? t : QueueStatus.completed;
    case VisitStatus.cancelled:
      // A live token outlives its cancelled visit: the patient may be in
      // the building. The write paths cancel the token with the visit, so
      // this only shows while another device's change is on its way.
      return t;
    case VisitStatus.missed:
      return t == QueueStatus.waiting || t == QueueStatus.called
          ? QueueStatus.skipped
          : t;
  }
}

/// The one definition of "who is next": the waiting tokens that have
/// arrived, in the order they are called.
///
/// Urgent first; then the lower token number; tokens without a number yet
/// (0) come after numbered ones, earliest check-in first; a final tiebreak
/// on the entry id keeps the order stable. The Up next card, the Queue
/// screen, the Schedule's selection, the assistant and
/// `QueueRepository.callNext` all take their order from here, so what is
/// shown is exactly what gets called.
///
/// [visitStatuses] (visit id to status) lets a token whose visit has been
/// finished, cancelled or missed drop out (see [effectiveTokenStatus]).
///
/// The first element is the next token to call.
List<QueueEntry> callOrder(
  Iterable<QueueEntry> waiting, {
  Map<String, VisitStatus> visitStatuses = const {},
}) {
  final arrived = [
    for (final e in waiting)
      if (e.status == QueueStatus.waiting &&
          !e.isDeleted &&
          hasArrived(e) &&
          effectiveTokenStatus(e, visitStatuses[e.linkedVisitId]) ==
              QueueStatus.waiting)
        e,
  ];
  arrived.sort(compareCallOrder);
  return arrived;
}

/// The token that is next, or null: [callOrder]'s first.
QueueEntry? nextUpEntry(
  Iterable<QueueEntry> entries, {
  Map<String, VisitStatus> visitStatuses = const {},
}) => callOrder(entries, visitStatuses: visitStatuses).firstOrNull;

/// The call-order comparison, for lists that also hold entries that are not
/// callable yet (the Queue screen keeps not-yet-arrived bookings listed).
int compareCallOrder(QueueEntry a, QueueEntry b) {
  final rank = _rank(a).compareTo(_rank(b));
  if (rank != 0) return rank;
  final aNumbered = a.tokenNumber > 0;
  final bNumbered = b.tokenNumber > 0;
  if (aNumbered != bNumbered) return aNumbered ? -1 : 1;
  if (aNumbered) {
    final t = a.tokenNumber.compareTo(b.tokenNumber);
    if (t != 0) return t;
  }
  final time = a.checkedInAt.compareTo(b.checkedInAt);
  if (time != 0) return time;
  return a.id.compareTo(b.id);
}

int _rank(QueueEntry e) => e.priority == QueuePriority.urgent ? 0 : 1;

/// Today's queue laid out in one order for a list (the assistant's, for
/// one): who is waiting and here, in exactly [callOrder]; then who is being
/// served; then bookings not here yet ([expected] true), by time; then the
/// finished, skipped and cancelled. With [waitingOnly] just the first and
/// third groups: everyone still to be seen.
List<({QueueEntry entry, bool expected})> queueListing(
  Iterable<QueueEntry> entries, {
  Map<String, VisitStatus> visitStatuses = const {},
  bool waitingOnly = false,
}) {
  final live = [
    for (final e in entries)
      if (!e.isDeleted) e,
  ];
  final ready = callOrder(live, visitStatuses: visitStatuses);
  final readyIds = {for (final e in ready) e.id};
  bool open(QueueEntry e) =>
      e.status == QueueStatus.waiting &&
      effectiveTokenStatus(e, visitStatuses[e.linkedVisitId]) ==
          QueueStatus.waiting;
  final expected = [
    for (final e in live)
      if (open(e) && !readyIds.contains(e.id)) e,
  ]..sort((a, b) => a.checkedInAt.compareTo(b.checkedInAt));
  if (waitingOnly) {
    return [
      for (final e in ready) (entry: e, expected: false),
      for (final e in expected) (entry: e, expected: true),
    ];
  }
  final serving = [
    for (final e in live)
      if (e.isActiveServing) e,
  ]..sort(compareCallOrder);
  final rest = [
    for (final e in live)
      if (!open(e) && !e.isActiveServing) e,
  ]..sort(compareCallOrder);
  return [
    for (final e in ready) (entry: e, expected: false),
    for (final e in serving) (entry: e, expected: false),
    for (final e in expected) (entry: e, expected: true),
    for (final e in rest) (entry: e, expected: false),
  ];
}
