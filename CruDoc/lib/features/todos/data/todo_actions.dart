import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';

import 'package:doctor_management_app/features/todos/data/todo.dart';

/// What a button on a to-do reminder does.
///
/// Deliberately free of Riverpod, ClinicSession and anything else that
/// lives in the running app: a notification button is answered in a
/// background isolate where none of that exists. Everything it needs
/// (which clinic, which to-do) rides along in the notification payload,
/// and the only dependency is Firestore, which the isolate initialises
/// for itself.
///
/// Both actions are written to be safe to repeat. A notification can be
/// tapped twice, replayed from a queue, or handled by two isolates at
/// once, and the result has to be the same as doing it once.
enum TodoAction {
  /// Tick it off, exactly as the Tasks screen would.
  done('todo_done'),

  /// Move it to the same time tomorrow.
  tomorrow('todo_tomorrow');

  const TodoAction(this.id);

  /// The identifier Android hands back when the button is pressed.
  final String id;

  static TodoAction? byId(String? id) {
    for (final a in TodoAction.values) {
      if (a.id == id) return a;
    }
    return null;
  }
}

/// A to-do reminder's buttons, as the notification carries them.
const todoActionLabels = <TodoAction, String>{
  TodoAction.done: 'Done',
  TodoAction.tomorrow: 'Tomorrow',
};

DocumentReference<Map<String, dynamic>> _todoRef(
  String clinicId,
  String todoId,
) => FirebaseFirestore.instance
    .collection('clinics')
    .doc(clinicId)
    .collection('todos')
    .doc(todoId);

/// Applies [action] to one to-do. Returns false when nothing was done:
/// the to-do is gone, already finished, or the write was refused.
///
/// A transaction, because the same notification can be answered more than
/// once and a repeating to-do's next due time must be worked out from the
/// row as it actually stands, not as the notification remembered it.
Future<bool> applyTodoAction({
  required String clinicId,
  required String todoId,
  required TodoAction action,
  DateTime? now,
}) async {
  final at = now ?? DateTime.now();
  try {
    return await FirebaseFirestore.instance.runTransaction((tx) async {
      final ref = _todoRef(clinicId, todoId);
      final snap = await tx.get(ref);
      if (!snap.exists) return false;

      final todo = Todo.fromMap(snap.id, snap.data() ?? const {});
      // Already ticked off: a second press changes nothing.
      if (todo.done) return false;

      switch (action) {
        case TodoAction.done:
          if (todo.repeat != TodoRepeat.none && todo.dueAt != null) {
            // Repeating ones move on rather than closing, the same way
            // TodoRepository.complete does it.
            var next = todo.repeat.next(todo.dueAt!);
            while (!next.isAfter(at)) {
              next = todo.repeat.next(next);
            }
            tx.update(ref, {
              'dueAt': Timestamp.fromDate(next),
              'lastDoneAt': Timestamp.fromDate(at),
              'updatedAt': FieldValue.serverTimestamp(),
            });
          } else {
            tx.update(ref, {
              'done': true,
              'doneAt': Timestamp.fromDate(at),
              'updatedAt': FieldValue.serverTimestamp(),
            });
          }
        case TodoAction.tomorrow:
          final due = todo.dueAt;
          if (due == null) return false;
          // Tomorrow at the time it was already due, worked out from the
          // stored date rather than by adding a day to "now" — so two
          // presses land on the same moment instead of pushing it twice.
          final moved = DateTime(
            due.year,
            due.month,
            due.day,
            due.hour,
            due.minute,
          ).add(const Duration(days: 1));
          if (!moved.isAfter(due)) return false;
          tx.update(ref, {
            'dueAt': Timestamp.fromDate(moved),
            'updatedAt': FieldValue.serverTimestamp(),
          });
      }
      return true;
    });
  } catch (e) {
    // Never throws: a refused or offline write must not crash the
    // isolate that is only there to answer a button press.
    debugPrint('[TodoAction] ${action.id} on $todoId failed: $e');
    return false;
  }
}
