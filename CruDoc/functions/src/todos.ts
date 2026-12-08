import {onDocumentWritten} from "firebase-functions/v2/firestore";
import {notify} from "./notify/guard";

/**
 * Tells a person when a colleague gives them a task (a new to-do assigned
 * to them, or one reassigned to them), so a closed phone still hears it.
 * The app shows the same news itself while it is open, and schedules the
 * task's reminder on the device (features/todos).
 */
export const onTodoAssigned = onDocumentWritten(
  {
    document: "clinics/{clinicId}/todos/{todoId}",
    region: "asia-south1",
  },
  async (event) => {
    const before = event.data?.before.data();
    const after = event.data?.after.data();
    if (!after || after.done === true) return;
    const to = after.assignedTo;
    if (typeof to !== "string" || !to || to === after.createdBy) return;
    if (before && before.assignedTo === to) return;

    const from = typeof after.createdByName === "string" &&
      after.createdByName.trim() ? after.createdByName.trim() : "A colleague";
    const title = typeof after.title === "string" ? after.title : "A task";
    await notify({
      uid: to,
      // The assignee is in the key: reassigning a task to someone else is
      // news for them, even though the task itself is not new.
      key: `todo_assigned_${event.params.todoId}_${to}`,
      type: "todo",
      title: `New task from ${from}`,
      body: title,
      data: {
        type: "todo",
        clinicId: event.params.clinicId,
        id: event.params.todoId,
      },
      channelId: "tasks",
      queueIfHeld: true,
    });
  },
);
