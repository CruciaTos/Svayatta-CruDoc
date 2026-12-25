import * as admin from "firebase-admin";
import {getDb} from "./db";

/** Clinic visits and home visits. One visit keeps its id in both. */
export const VISIT_COLLECTIONS = ["appointments", "visitations"];

export function visitWrittenMs(data: admin.firestore.DocumentData): number {
  const at = data.updatedAt;
  return at?.toMillis?.() ?? (typeof at === "number" ? at : 0);
}

/**
 * A visit as it is now. Changing its type starts a document in the other
 * collection and leaves the old one behind, so the newest is the visit;
 * [preferred] settles a tie.
 */
export async function readVisit(
  visitId: string,
  preferred: string,
): Promise<admin.firestore.DocumentData | undefined> {
  const names = [
    preferred, ...VISIT_COLLECTIONS.filter((c) => c !== preferred),
  ];
  const snaps = await Promise.all(names.map(
    (name) => getDb().collection(name).doc(visitId).get(),
  ));
  let newest: admin.firestore.DocumentData | undefined;
  for (const snap of snaps) {
    const data = snap.exists ? snap.data() : undefined;
    if (data && (!newest || visitWrittenMs(data) > visitWrittenMs(newest))) {
      newest = data;
    }
  }
  return newest;
}
