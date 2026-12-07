import {onDocumentCreated} from "firebase-functions/v2/firestore";
import {DRY_RUN, notify} from "./guard";

/**
 * A notification to yourself, for seeing the gate work on a real device.
 *
 * Writing a document to users/{uid}/notify_tests sends one notification to
 * that same person and writes back what the gate decided ("sent", "closed",
 * "capped", "duplicate", "muted", "dry_run"), so a test can check the
 * refusals and not only the happy path. Security rules give no client write
 * access to that path, so in practice only the admin SDK can start one.
 *
 * Fields on the document, all optional:
 *   title, body     what to show; defaults are fine for a smoke test.
 *   ignoreHours     true to skip the clinic-hours check, since a test
 *                   rarely happens between nine and six on a working day.
 *   countsTowardCap false to leave the day's four buzzes alone.
 *
 * Nothing reaches a phone unless the deployment sets NOTIFY_DRY_RUN=false,
 * which only the dev project does.
 */
export const notifyTest = onDocumentCreated(
  {
    document: "users/{uid}/notify_tests/{testId}",
    region: "asia-south1",
  },
  async (event) => {
    const snap = event.data;
    if (!snap) return;
    const data = snap.data() ?? {};

    const text = (value: unknown, fallback: string): string =>
      typeof value === "string" && value.trim() ?
        value.trim().slice(0, 200) :
        fallback;

    const result = await notify({
      uid: event.params.uid,
      // The document id, so a second test is never mistaken for a repeat
      // of the first.
      key: `test_${event.params.testId}`,
      type: "test",
      title: text(data.title, "CruDoc test"),
      body: text(data.body, "If you can read this, notifications work."),
      channelId: "tasks",
      ignoreHours: data.ignoreHours === true,
      countsTowardCap: data.countsTowardCap !== false,
    });

    await snap.ref.set(
      {...result, dryRun: DRY_RUN},
      {merge: true},
    );
  },
);
