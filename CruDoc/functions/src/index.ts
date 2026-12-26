import {setGlobalOptions} from "firebase-functions/v2";
import * as admin from "firebase-admin";

if (!admin.apps.length) {
  admin.initializeApp();
}

setGlobalOptions({
  region: "asia-south1",
  maxInstances: 10,
});

export * from "./super-admin";
export * from "./appointments";
export * from "./whatsapp-endpoints";
export * from "./whatsapp-outbox";
export * from "./reminders/endpoints";
export * from "./ai";
export * from "./imaging";
export {scanExtract} from "./scan-extract";
export {voiceTranscribe} from "./voice-transcribe";
export * from "./clinic";
export {
  fanOutPatientAssignment,
  stampDentalRecordAssignment,
  stampRadiologyDocAssignment,
  stampHomeopathyCaseSheetAssignment,
  stampHomeopathySessionNoteAssignment,
  stampToothChartEntryAssignment,
  stampProcedureLogEntryAssignment,
  stampTreatmentPlanLineItemAssignment,
} from "./clinical-assignment";
export * from "./subscription";
export {planPayments, youpiWebhook} from "./plan-payments";
export {referralNetwork} from "./referrals";
export {voiceApi} from "./voice";
export {onPatientWrittenIndexPhone} from "./crypto/patientIndex";
export * from "./blobs";
export * from "./file_offers";
export * from "./todos";
export {onSupportTicketResolved} from "./support_tickets";
export {notifyTest} from "./notify/test";
export {sweepPlanExpiryNotices} from "./notify/plan_expiry";
export {sendMorningSummaryNotices} from "./notify/summary";
export {retryQueuedNotices} from "./notify/queue";
export {sweepFailedReminderNotices} from "./notify/failed_reminders";
export {abdm} from "./abdm";
export {abdmCallback, onAbdmShare} from "./abdm/share";
export {curoData} from "./curo/data";
export {
  scheduleFollowUp,
  sendFollowUpSlotRequests,
} from "./followups/endpoints";
export {
  razorpayConnect,
  razorpayDisconnect,
  razorpayCreateRequest,
  razorpayCheckRequest,
  razorpayCancelRequest,
} from "./razorpay/endpoints";
export {razorpayWebhook} from "./razorpay/webhook";
export {digilockerStart, digilockerCancel} from "./digilocker/endpoints";
export {digilockerCallback} from "./digilocker/callback";
export {shareCareSession, carePage, careReport, careReports} from "./care/endpoints";
export * from "./account-delete";
export {verifyApplePurchase, appStoreNotifications} from "./apple-iap";
