// Run with the Firestore emulator up, from CruDoc/:
//   firebase emulators:exec --project demo-crudoc --only firestore "npm test --prefix tests/firestore-rules"
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { after, afterEach, before, beforeEach, describe, it } from 'node:test';
import { fileURLToPath } from 'node:url';

import {
  assertFails,
  assertSucceeds,
  initializeTestEnvironment,
} from '@firebase/rules-unit-testing';
import {
  collection,
  collectionGroup,
  deleteDoc,
  doc,
  getDoc,
  getDocs,
  query,
  serverTimestamp,
  setDoc,
  updateDoc,
  where,
  writeBatch,
} from 'firebase/firestore';

const RULES = fileURLToPath(new URL('../../firestore.rules', import.meta.url));

const A = 'doctor-a';
const B = 'doctor-b';
const ADMIN = 'admin-1';
const ADMIN_EMAIL = 'admin@svayatta.test';
// A live 2FA session on an allowlisted email, as isSuperAdmin() requires.
const ADMIN_CLAIMS = {
  role: 'superAdmin',
  isTwoFAVerified: true,
  email: ADMIN_EMAIL,
  mfaExp: Math.floor(Date.now() / 1000) + 8 * 60 * 60,
};

// Every top-level collection the app keys by doctorId.
const DOCTOR_OWNED = [
  'patients',
  'appointments',
  'visitations',
  'walk_in_queue',
  'invoices',
  'revenue_entries',
  'pending_payments',
  'medicines',
  'stock_transactions',
  'dental_records',
  'radiology_docs',
  'homeopathy_case_sheets',
  'consultation_notes',
  'dental_procedure_catalog',
  'tooth_chart_entries',
  'procedure_log_entries',
  'sterilization_log_entries',
  'treatment_plan_line_items',
];

let env;

before(async () => {
  env = await initializeTestEnvironment({
    projectId: 'demo-crudoc-firestore-rules',
    firestore: { rules: readFileSync(RULES, 'utf8') },
  });
});

after(async () => {
  await env.cleanup();
});

afterEach(async () => {
  await env.clearFirestore();
});

const as = (uid, claims) => env.authenticatedContext(uid, claims).firestore();
const doctor = (uid) => as(uid, { role: 'doctor', email: `${uid}@clinic.test`, email_verified: true });
const admin = () => as(ADMIN, ADMIN_CLAIMS);
const anonymous = () => env.unauthenticatedContext().firestore();

beforeEach(async () => {
  await seed(`superAdminAllowlist/${ADMIN_EMAIL}`, {});
});

/** Puts a document in place without going through the rules. */
async function seed(path, data) {
  await env.withSecurityRulesDisabled(async (ctx) => {
    await setDoc(doc(ctx.firestore(), path), data);
  });
}

describe('doctor-owned clinical collections', () => {
  for (const name of DOCTOR_OWNED) {
    describe(name, () => {
      const path = `${name}/r1`;

      it('lets the owning doctor create, read, update and delete', async () => {
        const db = doctor(A);
        await assertSucceeds(setDoc(doc(db, path), { doctorId: A, v: 1 }));
        await assertSucceeds(getDoc(doc(db, path)));
        await assertSucceeds(updateDoc(doc(db, path), { v: 2 }));
        await assertSucceeds(
          getDocs(query(collection(db, name), where('doctorId', '==', A))),
        );
        await assertSucceeds(deleteDoc(doc(db, path)));
      });

      it('keeps another doctor out', async () => {
        await seed(path, { doctorId: A });
        const db = doctor(B);
        await assertFails(getDoc(doc(db, path)));
        await assertFails(updateDoc(doc(db, path), { v: 2 }));
        await assertFails(setDoc(doc(db, path), { doctorId: B }));
        await assertFails(deleteDoc(doc(db, path)));
        await assertFails(
          getDocs(query(collection(db, name), where('doctorId', '==', A))),
        );
      });

      it('keeps Super Admin out of patient data', async () => {
        await seed(path, { doctorId: A });
        await assertFails(getDoc(doc(admin(), path)));
      });

      it('keeps signed-out users out', async () => {
        await seed(path, { doctorId: A });
        await assertFails(getDoc(doc(anonymous(), path)));
        await assertFails(setDoc(doc(anonymous(), `${name}/r2`), { doctorId: A }));
      });
    });
  }

  it('refuses a list query without a doctorId filter', async () => {
    await seed('invoices/i1', { doctorId: A });
    await assertFails(getDocs(collection(doctor(A), 'invoices')));
  });

  it('refuses a record created in another doctor’s name', async () => {
    await assertFails(setDoc(doc(doctor(B), 'patients/p1'), { doctorId: A }));
  });

  it('refuses a record created without a doctorId', async () => {
    await assertFails(setDoc(doc(doctor(A), 'patients/p1'), { name: 'x' }));
  });

  it('refuses handing a record to another doctor', async () => {
    await seed('patients/p1', { doctorId: A });
    await assertFails(updateDoc(doc(doctor(A), 'patients/p1'), { doctorId: B }));
  });

  it('allows reading or deleting a record that does not exist yet', async () => {
    // The sync service deletes from both visit collections in one batch.
    const db = doctor(A);
    await assertSucceeds(getDoc(doc(db, 'visitations/missing')));
    const batch = writeBatch(db);
    batch.delete(doc(db, 'appointments/missing'));
    batch.delete(doc(db, 'visitations/missing'));
    await assertSucceeds(batch.commit());
  });
});

describe('access_logs', () => {
  const entry = (overrides = {}) => ({
    doctorId: A,
    actorUid: A,
    action: 'patient.view',
    patientId: 'p1',
    target: null,
    platform: 'windows',
    at: serverTimestamp(),
    ...overrides,
  });

  it('lets a doctor add to and read their own log', async () => {
    const db = doctor(A);
    await assertSucceeds(setDoc(doc(db, 'access_logs/l1'), entry()));
    await assertSucceeds(
      setDoc(doc(db, 'access_logs/l2'), entry({ action: 'file.download', target: 'doctors/a/x.pdf' })),
    );
    await assertSucceeds(getDoc(doc(db, 'access_logs/l1')));
    await assertSucceeds(
      getDocs(query(collection(db, 'access_logs'), where('doctorId', '==', A))),
    );
  });

  it('never lets an entry be changed or deleted', async () => {
    await seed('access_logs/l1', { doctorId: A, actorUid: A, action: 'patient.view' });
    await assertFails(updateDoc(doc(doctor(A), 'access_logs/l1'), { patientId: 'p2' }));
    await assertFails(deleteDoc(doc(doctor(A), 'access_logs/l1')));
    await assertFails(deleteDoc(doc(admin(), 'access_logs/l1')));
  });

  it("keeps another doctor out of a doctor's log", async () => {
    await seed('access_logs/l1', { doctorId: A, actorUid: A, action: 'patient.view' });
    await assertFails(getDoc(doc(doctor(B), 'access_logs/l1')));
    await assertFails(setDoc(doc(doctor(B), 'access_logs/l2'), entry()));
  });

  it('refuses back-dated, unknown or padded entries', async () => {
    const db = doctor(A);
    await assertFails(setDoc(doc(db, 'access_logs/l1'), entry({ at: new Date(2020, 0, 1) })));
    await assertFails(setDoc(doc(db, 'access_logs/l2'), entry({ action: 'patient.edit' })));
    await assertFails(setDoc(doc(db, 'access_logs/l3'), entry({ note: 'x' })));
    await assertFails(setDoc(doc(db, 'access_logs/l4'), entry({ actorUid: B })));
  });
});

describe('plan payments and receipts', () => {
  const order = { doctorId: A, modules: ['revenue'], amountPaise: 99900, status: 'pending' };

  it('lets a doctor watch their own checkout, and nobody else', async () => {
    await seed('plan_payments/o1', order);
    await assertSucceeds(getDoc(doc(doctor(A), 'plan_payments/o1')));
    await assertSucceeds(
      getDocs(query(collection(doctor(A), 'plan_payments'), where('doctorId', '==', A))),
    );
    await assertSucceeds(getDoc(doc(admin(), 'plan_payments/o1')));
    await assertFails(getDoc(doc(doctor(B), 'plan_payments/o1')));
    await assertFails(getDocs(collection(doctor(B), 'plan_payments')));
    await assertFails(getDoc(doc(anonymous(), 'plan_payments/o1')));
  });

  it('never lets a client mark a checkout paid or start one itself', async () => {
    await seed('plan_payments/o1', order);
    await assertFails(updateDoc(doc(doctor(A), 'plan_payments/o1'), { status: 'paid' }));
    await assertFails(setDoc(doc(doctor(A), 'plan_payments/o2'), { ...order, status: 'paid' }));
    await assertFails(deleteDoc(doc(doctor(A), 'plan_payments/o1')));
  });

  it('keeps the UTR ledger closed', async () => {
    await seed('plan_payment_utrs/412345678901', { orderId: 'o1', doctorId: A });
    await assertFails(getDoc(doc(doctor(A), 'plan_payment_utrs/412345678901')));
    await assertFails(setDoc(doc(doctor(A), 'plan_payment_utrs/999999999999'), { orderId: 'o2' }));
  });

  it('refuses a receipt written by the app', async () => {
    await assertFails(setDoc(doc(doctor(A), 'payment_transactions/t1'), {
      doctorId: A, amount: 0, status: 'success',
    }));
    await seed('payment_transactions/t2', { doctorId: A, amount: 999, status: 'success' });
    await assertSucceeds(getDoc(doc(doctor(A), 'payment_transactions/t2')));
    await assertFails(getDoc(doc(doctor(B), 'payment_transactions/t2')));
  });
});

describe('doctor_keys', () => {
  const key = { wrappedKey: 'iv.cipher' };

  it('lets a doctor create and read their own key once', async () => {
    await assertSucceeds(setDoc(doc(doctor(A), `doctor_keys/${A}`), key));
    await assertSucceeds(getDoc(doc(doctor(A), `doctor_keys/${A}`)));
    await assertFails(setDoc(doc(doctor(A), `doctor_keys/${A}`), { wrappedKey: 'other' }));
    await assertFails(deleteDoc(doc(doctor(A), `doctor_keys/${A}`)));
  });

  it("keeps another doctor and Super Admin away from a doctor's key", async () => {
    await seed(`doctor_keys/${A}`, key);
    await assertFails(getDoc(doc(doctor(B), `doctor_keys/${A}`)));
    await assertFails(getDoc(doc(admin(), `doctor_keys/${A}`)));
  });

  it('does not let a doctor plant a key for someone else', async () => {
    await assertFails(setDoc(doc(doctor(B), `doctor_keys/${A}`), key));
  });

  it('refuses extra fields', async () => {
    await assertFails(
      setDoc(doc(doctor(A), `doctor_keys/${A}`), { ...key, note: 'x' }),
    );
  });
});

describe('users', () => {
  it('lets a doctor read and update their own profile', async () => {
    await seed(`users/${A}`, { email: `${A}@clinic.test`, role: 'doctor' });
    await assertSucceeds(getDoc(doc(doctor(A), `users/${A}`)));
    await assertSucceeds(updateDoc(doc(doctor(A), `users/${A}`), { clinicName: 'X' }));
  });

  it("keeps a doctor out of another doctor's profile", async () => {
    await seed(`users/${A}`, { email: `${A}@clinic.test` });
    await assertFails(getDoc(doc(doctor(B), `users/${A}`)));
    await assertFails(updateDoc(doc(doctor(B), `users/${A}`), { clinicName: 'X' }));
  });

  it('lets the login screen find a profile by the signed-in email only', async () => {
    await seed('users/precreated', { email: `${A}@clinic.test` });
    await assertSucceeds(
      getDocs(query(collection(doctor(A), 'users'), where('email', '==', `${A}@clinic.test`))),
    );
    await assertFails(
      getDocs(query(collection(doctor(B), 'users'), where('email', '==', `${A}@clinic.test`))),
    );
  });

  it('lets a new user create their own profile as a doctor', async () => {
    await assertSucceeds(setDoc(doc(doctor(A), `users/${A}`), { email: 'a@x', uid: A }));
    await assertSucceeds(setDoc(doc(doctor(B), `users/${B}`), { role: 'doctor' }));
  });

  it('never lets a user make themselves Super Admin', async () => {
    await assertFails(setDoc(doc(doctor(A), `users/${A}`), { role: 'superAdmin' }));
    await seed(`users/${B}`, { role: 'doctor' });
    await assertFails(updateDoc(doc(doctor(B), `users/${B}`), { role: 'superAdmin' }));
  });

  it("refuses new records of a feature the plan doesn't include", async () => {
    await seed(`users/${A}`, { role: 'doctor', enabledModules: ['dashboard', 'patients', 'queue'] });
    await assertFails(setDoc(doc(doctor(A), 'appointments/ap1'), { doctorId: A }));
    await assertFails(setDoc(doc(doctor(A), 'invoices/in1'), { doctorId: A }));
    await assertFails(setDoc(doc(doctor(A), 'medicines/m1'), { doctorId: A }));
    await assertFails(setDoc(doc(doctor(A), 'visitations/v1'), { doctorId: A }));
    await assertSucceeds(setDoc(doc(doctor(A), 'walk_in_queue/q1'), { doctorId: A }));
    await assertSucceeds(setDoc(doc(doctor(A), 'patients/p1'), { doctorId: A }));
    // Made before the feature was switched off: still editable.
    await seed('appointments/old', { doctorId: A, status: 'booked' });
    await assertSucceeds(updateDoc(doc(doctor(A), 'appointments/old'), { status: 'done' }));
  });

  it('keeps only the base modules once a plan has expired', async () => {
    await seed(`users/${A}`, {
      role: 'doctor', status: 'expired',
      enabledModules: ['dashboard', 'patients', 'appointments', 'revenue', 'queue'],
    });
    await assertSucceeds(setDoc(doc(doctor(A), 'appointments/ap2'), { doctorId: A }));
    await assertFails(setDoc(doc(doctor(A), 'invoices/in2'), { doctorId: A }));
    await assertFails(setDoc(doc(doctor(A), 'walk_in_queue/q2'), { doctorId: A }));
  });

  it("gives a Super Admin login no clinic of its own", async () => {
    const adminAsOwner = env.authenticatedContext(ADMIN, ADMIN_CLAIMS).firestore();
    await seed(`patients/p-admin`, { doctorId: ADMIN, name: 'x' });
    await assertFails(getDoc(doc(adminAsOwner, 'patients/p-admin')));
    await assertFails(setDoc(doc(adminAsOwner, 'patients/p-new'), { doctorId: ADMIN }));
    await seed(`clinics/${ADMIN}`, { name: 'Admin clinic' });
    await assertFails(updateDoc(doc(adminAsOwner, `clinics/${ADMIN}`), { name: 'y' }));
  });

  it("never lets a deleted or suspended doctor switch their account back on", async () => {
    await seed(`users/${A}`, { role: 'doctor', isDeleted: true, status: 'expired' });
    await assertFails(updateDoc(doc(doctor(A), `users/${A}`), { isDeleted: false }));
    await assertFails(updateDoc(doc(doctor(A), `users/${A}`), { deletedAt: null }));
    await seed(`users/${B}`, { role: 'doctor', status: 'suspended', suspensionReason: 'x' });
    await assertFails(updateDoc(doc(doctor(B), `users/${B}`), { suspensionReason: null }));
    // Other profile fields still save.
    await assertSucceeds(updateDoc(doc(doctor(B), `users/${B}`), { clinicName: 'X' }));
  });

  it('lets a new profile start not-deleted, never pre-marked', async () => {
    await assertSucceeds(setDoc(doc(doctor(A), `users/${A}`), { role: 'doctor', isDeleted: false }));
    await assertFails(setDoc(doc(doctor(B), `users/${B}`), { role: 'doctor', isDeleted: true }));
    await assertFails(setDoc(doc(doctor(B), `users/${B}`), { role: 'doctor', suspendedBy: 'me' }));
  });

  it("lets a doctor use their own subcollections but not another's", async () => {
    await assertSucceeds(
      setDoc(doc(doctor(A), `users/${A}/active_sessions/s1`), { status: 'active' }),
    );
    await assertSucceeds(
      setDoc(doc(doctor(A), `users/${A}/campaigns/c1/recipients/r1`), { x: 1 }),
    );
    await assertSucceeds(setDoc(doc(doctor(A), `users/${A}/medical_records/n1`), { x: 1 }));
    await assertFails(getDoc(doc(doctor(B), `users/${A}/medical_records/n1`)));
    await assertFails(setDoc(doc(doctor(B), `users/${A}/active_sessions/s2`), { x: 1 }));
  });

  it('lets Super Admin manage profiles and revoke sessions, not read notes', async () => {
    await seed(`users/${A}`, { role: 'doctor' });
    await seed(`users/${A}/active_sessions/s1`, { status: 'active' });
    await seed(`users/${A}/medical_records/n1`, { x: 1 });
    await assertSucceeds(getDocs(collection(admin(), 'users')));
    await assertSucceeds(updateDoc(doc(admin(), `users/${A}`), { status: 'Disabled' }));
    await assertSucceeds(getDocs(collection(admin(), `users/${A}/active_sessions`)));
    await assertSucceeds(deleteDoc(doc(admin(), `users/${A}/active_sessions/s1`)));
    await assertFails(getDoc(doc(admin(), `users/${A}/medical_records/n1`)));
  });

  it('does not treat a role claim without 2FA as Super Admin', async () => {
    await seed(`users/${A}`, { role: 'doctor' });
    const halfAdmin = as('x', { role: 'superAdmin' });
    await assertFails(getDoc(doc(halfAdmin, `users/${A}`)));
  });

  it('refuses Super Admin with a lapsed 2FA session or off the allowlist', async () => {
    await seed(`users/${A}`, { role: 'doctor' });
    const lapsed = as(ADMIN, { ...ADMIN_CLAIMS, mfaExp: Math.floor(Date.now() / 1000) - 60 });
    await assertFails(getDoc(doc(lapsed, `users/${A}`)));
    const unlisted = as('y', { ...ADMIN_CLAIMS, email: 'other@svayatta.test' });
    await assertFails(getDoc(doc(unlisted, `users/${A}`)));
  });

  it('lets a person read their clinic invites, but only the server writes them', async () => {
    await seed(`users/${A}/clinic_invites/i1`, { clinicId: B, status: 'pending' });
    await assertSucceeds(getDoc(doc(doctor(A), `users/${A}/clinic_invites/i1`)));
    await assertSucceeds(getDocs(collection(doctor(A), `users/${A}/clinic_invites`)));
    // Not faked into one's own inbox, not changed, not read by others.
    await assertFails(setDoc(doc(doctor(A), `users/${A}/clinic_invites/i2`), { clinicId: B }));
    await assertFails(updateDoc(doc(doctor(A), `users/${A}/clinic_invites/i1`), { status: 'x' }));
    await assertFails(deleteDoc(doc(doctor(A), `users/${A}/clinic_invites/i1`)));
    await assertFails(getDoc(doc(doctor(B), `users/${A}/clinic_invites/i1`)));
  });

  it('lets a person choose whether clinics can find them', async () => {
    await seed(`users/${A}`, { role: 'doctor' });
    await assertSucceeds(updateDoc(doc(doctor(A), `users/${A}`), { discoverable: false }));
    await assertFails(updateDoc(doc(doctor(B), `users/${A}`), { discoverable: true }));
  });

  it("lets a person record their own API usage and Super Admin read everyone's", async () => {
    const day = '2026-10-23';
    const usage = { date: day, clinicId: A, gemini: { calls: 2, inputTokens: 900 } };
    await assertSucceeds(setDoc(doc(doctor(A), `users/${A}/api_usage/${day}`), usage));
    await assertSucceeds(
      updateDoc(doc(doctor(A), `users/${A}/api_usage/${day}`), { 'gemini.calls': 3 }),
    );
    // Nobody else writes or reads it.
    await assertFails(setDoc(doc(doctor(B), `users/${A}/api_usage/${day}`), usage));
    await assertFails(getDoc(doc(doctor(B), `users/${A}/api_usage/${day}`)));
    // Super Admin reads one person's days and every person's at once.
    await seed(`users/${B}/api_usage/${day}`, { date: day, clinicId: B });
    await assertSucceeds(getDocs(collection(admin(), `users/${A}/api_usage`)));
    await assertSucceeds(
      getDocs(query(collectionGroup(admin(), 'api_usage'), where('date', '>=', '2026-10-01'))),
    );
    await assertFails(getDocs(collectionGroup(doctor(A), 'api_usage')));
    // Super Admin reads, never writes, the counters.
    await assertFails(setDoc(doc(admin(), `users/${A}/api_usage/${day}`), usage));
  });

  it('keeps the contact-check rate counter away from everyone', async () => {
    await seed(`rate_limits/${A}`, { matchContacts: { count: 1 } });
    await assertFails(getDoc(doc(doctor(A), `rate_limits/${A}`)));
    await assertFails(setDoc(doc(doctor(A), `rate_limits/${A}`), { matchContacts: { count: 0 } }));
  });
});

describe('subscriptions, feature flags and doctor settings', () => {
  for (const name of ['subscriptions', 'feature_flags', 'doctor_settings']) {
    it(`${name}: doctor reads own, Super Admin writes`, async () => {
      await seed(`${name}/${A}`, { plan: 'starter' });
      await assertSucceeds(getDoc(doc(doctor(A), `${name}/${A}`)));
      await assertFails(getDoc(doc(doctor(B), `${name}/${A}`)));
      await assertFails(setDoc(doc(doctor(A), `${name}/${A}`), { plan: 'pro' }));
      await assertSucceeds(setDoc(doc(admin(), `${name}/${A}`), { plan: 'pro' }));
    });
  }
});

describe('payments and upgrade requests', () => {
  it('upgrade_requests: doctor creates and reads own only', async () => {
    const name = 'upgrade_requests';
    await assertSucceeds(setDoc(doc(doctor(A), `${name}/t1`), { doctorId: A }));
    await assertSucceeds(getDoc(doc(doctor(A), `${name}/t1`)));
    await assertFails(getDoc(doc(doctor(B), `${name}/t1`)));
    await assertFails(setDoc(doc(doctor(B), `${name}/t2`), { doctorId: A }));
    await assertFails(updateDoc(doc(doctor(A), `${name}/t1`), { status: 'x' }));
    await assertSucceeds(updateDoc(doc(admin(), `${name}/t1`), { status: 'x' }));
  });

  // Receipts come only from the youpiWebhook function; see 'plan payments
  // and receipts' above for the doctor's side.
  it('payment_transactions: Super Admin may correct a receipt, a doctor may not', async () => {
    await seed('payment_transactions/t1', { doctorId: A, status: 'success' });
    await assertFails(updateDoc(doc(doctor(A), 'payment_transactions/t1'), { status: 'x' }));
    await assertSucceeds(updateDoc(doc(admin(), 'payment_transactions/t1'), { status: 'x' }));
  });
});

describe('admin-only collections', () => {
  for (const name of ['audit_logs', 'analytics', 'api_keys', 'api_logs', 'system_config']) {
    it(`${name}: Super Admin only`, async () => {
      await seed(`${name}/x`, { a: 1 });
      await assertFails(getDoc(doc(doctor(A), `${name}/x`)));
      await assertSucceeds(getDoc(doc(admin(), `${name}/x`)));
    });
  }

  it('audit logs cannot be changed or deleted, even by Super Admin', async () => {
    await seed('audit_logs/x', { a: 1 });
    await assertFails(updateDoc(doc(admin(), 'audit_logs/x'), { a: 2 }));
    await assertFails(deleteDoc(doc(admin(), 'audit_logs/x')));
  });

  it('any signed-in user can read the client keys', async () => {
    await seed('system_config/client_keys', { googleMapsApiKey: 'k' });
    await assertSucceeds(getDoc(doc(doctor(A), 'system_config/client_keys')));
    await assertFails(getDoc(doc(anonymous(), 'system_config/client_keys')));
    await assertFails(setDoc(doc(doctor(A), 'system_config/client_keys'), { k: 1 }));
  });

  it('plans are readable by any signed-in user, written by Super Admin', async () => {
    await seed('plans/p', { a: 1 });
    await assertSucceeds(getDoc(doc(doctor(A), 'plans/p')));
    await assertFails(setDoc(doc(doctor(A), 'plans/p'), { a: 2 }));
  });
});

describe('notifications and support tickets', () => {
  it('a doctor reads and marks their own notification only', async () => {
    await seed('notifications/n1', { doctorId: A, read: false });
    await assertSucceeds(getDoc(doc(doctor(A), 'notifications/n1')));
    await assertSucceeds(updateDoc(doc(doctor(A), 'notifications/n1'), { read: true }));
    await assertFails(getDoc(doc(doctor(B), 'notifications/n1')));
    await assertFails(setDoc(doc(doctor(A), 'notifications/n2'), { doctorId: A }));
  });

  // What SupportTicketService writes for a bug report or feedback.
  const ticket = (uid, extra = {}) => ({
    doctorId: uid,
    doctorName: 'Dr A',
    doctorEmail: `${uid}@clinic.test`,
    category: 'bug',
    subject: 'Swiping a patient row changes the tab.',
    description: 'Swiping a patient row changes the tab.',
    priority: 'medium',
    status: 'open',
    isArchived: false,
    createdAt: serverTimestamp(),
    updatedAt: serverTimestamp(),
    platform: 'android',
    device: 'Android Mobile / Tablet',
    appVersion: '1.0.0+1',
    ...extra,
  });

  it('a doctor opens tickets in their own name only', async () => {
    await assertSucceeds(setDoc(doc(doctor(A), 'support_tickets/t1'), ticket(A)));
    await assertSucceeds(getDoc(doc(doctor(A), 'support_tickets/t1')));
    await assertFails(setDoc(doc(doctor(B), 'support_tickets/t2'), ticket(A)));
    await assertFails(getDoc(doc(doctor(B), 'support_tickets/t1')));
    await assertFails(setDoc(doc(anonymous(), 'support_tickets/t3'), ticket(A)));
  });

  it('a new ticket is an open bug or feedback with a short message', async () => {
    const ref = (id) => doc(doctor(A), `support_tickets/${id}`);
    await assertSucceeds(setDoc(ref('f1'), ticket(A, { category: 'feedback' })));
    await assertFails(setDoc(ref('k1'), ticket(A, { category: 'other' })));
    await assertFails(setDoc(ref('s1'), ticket(A, { status: 'resolved' })));
    await assertFails(setDoc(ref('a1'), ticket(A, { isArchived: true })));
    await assertFails(setDoc(ref('m1'), ticket(A, { description: '' })));
    await assertFails(setDoc(ref('m2'), ticket(A, { description: 'x'.repeat(4001) })));
    await assertFails(setDoc(ref('m4'), ticket(A, { subject: 'x'.repeat(201) })));
    await assertFails(setDoc(ref('m3'), { doctorId: A }));
  });

  it('the Super Admin sees every bug report and feedback', async () => {
    await assertSucceeds(setDoc(doc(doctor(A), 'support_tickets/a1'), ticket(A)));
    await assertSucceeds(
      setDoc(doc(doctor(B), 'support_tickets/b1'), ticket(B, { category: 'feedback' })),
    );
    const all = await assertSucceeds(getDocs(collection(admin(), 'support_tickets')));
    assert.deepEqual(all.docs.map((d) => d.id).sort(), ['a1', 'b1']);
    const bugs = await assertSucceeds(
      getDocs(query(collection(admin(), 'support_tickets'), where('category', '==', 'bug'))),
    );
    assert.deepEqual(bugs.docs.map((d) => d.data().doctorId), [A]);
    // And works it as the Support screen does.
    await assertSucceeds(
      updateDoc(doc(admin(), 'support_tickets/a1'), {
        status: 'resolved', updatedAt: serverTimestamp(),
        resolvedAt: serverTimestamp(), resolvedBy: 'admin@crudoc.test',
      }),
    );
    // Nobody else lists them all, and 2FA is required for the Super Admin.
    await assertFails(getDocs(collection(doctor(A), 'support_tickets')));
    await assertFails(
      getDocs(collection(as(ADMIN, { role: 'superAdmin' }), 'support_tickets')),
    );
  });
});

describe('whatsapp reminder log', () => {
  it('a doctor reads their own delivery rows but cannot write them', async () => {
    await seed('whatsapp_notification_logs/appt-1', {
      doctorId: A, status: 'sent', recipientPhone: '919876543210',
    });
    await assertSucceeds(getDoc(doc(doctor(A), 'whatsapp_notification_logs/appt-1')));
    await assertSucceeds(getDocs(query(
      collection(doctor(A), 'whatsapp_notification_logs'),
      where('doctorId', '==', A),
    )));

    // Only the functions that actually sent the message may say what happened.
    await assertFails(
      setDoc(doc(doctor(A), 'whatsapp_notification_logs/appt-2'), { doctorId: A }),
    );
    await assertFails(
      updateDoc(doc(doctor(A), 'whatsapp_notification_logs/appt-1'), { status: 'read' }),
    );
    await assertFails(deleteDoc(doc(doctor(A), 'whatsapp_notification_logs/appt-1')));
  });

  it('keeps one doctor out of another doctor\'s delivery rows', async () => {
    await seed('whatsapp_notification_logs/appt-1', { doctorId: A, status: 'sent' });
    await assertFails(getDoc(doc(doctor(B), 'whatsapp_notification_logs/appt-1')));
    await assertFails(getDocs(collection(doctor(B), 'whatsapp_notification_logs')));
  });

  it('hides opt-outs and auto-reply timers from everyone', async () => {
    // Keyed by phone and shared across clinics, so a readable row would tell
    // one doctor that a number also belongs to another practice's patient.
    await seed('whatsapp_optouts/919876543210', { phone: '919876543210' });
    await seed('whatsapp_autoreplies/919876543210', { phone: '919876543210' });
    await assertFails(getDoc(doc(doctor(A), 'whatsapp_optouts/919876543210')));
    await assertFails(getDocs(collection(doctor(A), 'whatsapp_optouts')));
    await assertFails(getDoc(doc(doctor(A), 'whatsapp_autoreplies/919876543210')));
    await assertFails(
      setDoc(doc(doctor(A), 'whatsapp_optouts/919876543210'), { phone: 'x' }),
    );
  });
});

describe('ai receptionist', () => {
  const RECEP = 'recep-ai';
  const NURSE = 'nurse-ai';

  beforeEach(async () => {
    await seed(`clinics/${A}`, { name: 'Clinic A', ownerUid: A });
    await seed(`clinics/${A}/members/${RECEP}`, {
      active: true, roleId: 'receptionist', perms: ['schedule'], name: 'Recep',
    });
    await seed(`clinics/${A}/members/${NURSE}`, {
      active: true, roleId: 'nurse', perms: ['clinical.view'], name: 'Nurse',
    });
    await seed('voice_lines/918064261740', { doctorId: A, status: 'active' });
    await seed(`voice_usage/${A}_202610`, { doctorId: A, calls: 3 });
    await seed('voice_calls/int_1', { doctorId: A, outcome: 'booked' });
    await seed('voice_callbacks/cb1', { doctorId: A, status: 'open', note: 'enc:v1:x' });
    await seed('slot_locks/l1', { appointmentId: 'a1' });
  });

  it('the owner reads lines, usage and calls but writes none of them', async () => {
    const db = doctor(A);
    await assertSucceeds(getDoc(doc(db, 'voice_lines/918064261740')));
    await assertSucceeds(getDoc(doc(db, `voice_usage/${A}_202610`)));
    await assertSucceeds(getDocs(query(collection(db, 'voice_calls'), where('doctorId', '==', A))));
    await assertFails(setDoc(doc(db, 'voice_lines/919999999999'), { doctorId: A }));
    await assertFails(updateDoc(doc(db, `voice_usage/${A}_202610`), { calls: 0 }));
    await assertFails(updateDoc(doc(db, 'voice_calls/int_1'), { outcome: 'info' }));
  });

  it('reception sees callback cards and can only mark them done', async () => {
    const db = as(RECEP, { email: 'recep@clinic.test' });
    await assertSucceeds(getDocs(query(collection(db, 'voice_callbacks'), where('doctorId', '==', A))));
    await assertSucceeds(updateDoc(doc(db, 'voice_callbacks/cb1'), {
      status: 'done', doneAt: serverTimestamp(), doneBy: RECEP,
    }));
    await assertFails(updateDoc(doc(db, 'voice_callbacks/cb1'), { note: 'changed' }));
    await assertFails(updateDoc(doc(db, 'voice_callbacks/cb1'), { status: 'deleted' }));
    await assertFails(updateDoc(doc(db, 'voice_callbacks/cb1'), { status: 'done', doneBy: A }));
    await assertFails(setDoc(doc(db, 'voice_callbacks/cb2'), { doctorId: A, status: 'open' }));
    await assertFails(deleteDoc(doc(db, 'voice_callbacks/cb1')));
    // Reception has no 'ai' permission: calls and usage stay hidden.
    await assertFails(getDoc(doc(db, 'voice_calls/int_1')));
  });

  it('keeps other clinics, staff without access and Super Admin out of patient details', async () => {
    await assertFails(getDoc(doc(doctor(B), 'voice_callbacks/cb1')));
    await assertFails(getDocs(collection(doctor(B), 'voice_calls')));
    await assertFails(getDoc(doc(doctor(B), 'voice_lines/918064261740')));
    const nurse = as(NURSE, { email: 'nurse@clinic.test' });
    await assertFails(getDoc(doc(nurse, 'voice_callbacks/cb1')));
    await assertFails(getDoc(doc(admin(), 'voice_callbacks/cb1')));
    await assertFails(getDoc(doc(admin(), 'voice_calls/int_1')));
    await assertSucceeds(getDoc(doc(admin(), `voice_usage/${A}_202610`)));
    await assertSucceeds(getDoc(doc(admin(), 'voice_lines/918064261740')));
  });

  it('hides slot locks from everyone', async () => {
    await assertFails(getDoc(doc(doctor(A), 'slot_locks/l1')));
    await assertFails(setDoc(doc(doctor(A), 'slot_locks/l2'), { appointmentId: 'x' }));
  });
});

describe('whatsapp per-clinic credentials', () => {
  it('keeps a doctor out of their own tenant record', async () => {
    // It names the Secret Manager entry holding the token that sends to this
    // clinic's patients. Only the Admin SDK may touch it.
    await seed(`whatsapp_tenants/${A}`, {
      doctorId: A,
      wabaId: 'waba-1',
      phoneNumberId: 'pn-1',
      tokenSecretName: 'projects/p/secrets/wa_token_doctor-a',
    });
    await assertFails(getDoc(doc(doctor(A), `whatsapp_tenants/${A}`)));
    await assertFails(getDocs(collection(doctor(A), 'whatsapp_tenants')));
    await assertFails(setDoc(doc(doctor(A), `whatsapp_tenants/${A}`), { wabaId: 'x' }));
    await assertFails(deleteDoc(doc(doctor(A), `whatsapp_tenants/${A}`)));
  });

  it('keeps a doctor out of the template subcollection too', async () => {
    await seed(`whatsapp_tenants/${A}/templates/appt_confirmation`, { status: 'APPROVED' });
    await assertFails(
      getDoc(doc(doctor(A), `whatsapp_tenants/${A}/templates/appt_confirmation`)),
    );
    await assertFails(
      setDoc(doc(doctor(A), `whatsapp_tenants/${A}/templates/x`), { status: 'APPROVED' }),
    );
  });

  it('hides the message index and onboarding nonces from everyone', async () => {
    await seed('whatsapp_message_index/wamid.abc', { doctorId: A });
    await seed('whatsapp_onboarding_sessions/nonce-1', { doctorId: A });
    await assertFails(getDoc(doc(doctor(A), 'whatsapp_message_index/wamid.abc')));
    await assertFails(getDoc(doc(doctor(A), 'whatsapp_onboarding_sessions/nonce-1')));
    // A readable nonce would let someone attach their own WhatsApp account to
    // another doctor.
    await assertFails(getDocs(collection(doctor(A), 'whatsapp_onboarding_sessions')));
  });

  it('lets a doctor read only their own connection status, and never write it', async () => {
    await seed(`whatsapp_connections/${A}`, {
      doctorId: A,
      connected: true,
      displayPhoneNumber: '+91 98765 43210',
    });
    await assertSucceeds(getDoc(doc(doctor(A), `whatsapp_connections/${A}`)));
    await assertFails(getDoc(doc(doctor(B), `whatsapp_connections/${A}`)));
    await assertFails(getDocs(collection(doctor(A), 'whatsapp_connections')));
    // Marking yourself connected must not be possible from a client.
    await assertFails(
      setDoc(doc(doctor(A), `whatsapp_connections/${A}`), { connected: true }),
    );
    await assertFails(
      updateDoc(doc(doctor(A), `whatsapp_connections/${A}`), { needsReauth: false }),
    );
  });
});

describe('everything else', () => {
  it('is denied by default, even for a signed-in doctor', async () => {
    await seed('medical_documents/m1', { doctorId: A });
    await assertFails(getDoc(doc(doctor(A), 'medical_documents/m1')));
    await assertFails(setDoc(doc(doctor(A), 'anything/x'), { doctorId: A }));
  });
});

describe('clinic members', () => {
  const RECEP = 'recep-1';
  const ADMIN2 = 'admin-2';
  const GONE = 'gone-1';

  beforeEach(async () => {
    await seed(`clinics/${A}`, { name: 'Clinic A', ownerUid: A });
    await seed(`clinics/${A}/members/${RECEP}`, {
      active: true,
      roleId: 'receptionist',
      perms: ['patients.view', 'patients.edit', 'schedule', 'billing', 'messaging'],
      name: 'Recep',
    });
    await seed(`clinics/${A}/members/${ADMIN2}`, {
      active: true,
      roleId: 'admin',
      perms: [],
      name: 'Admin 2',
    });
    await seed(`clinics/${A}/members/${GONE}`, {
      active: false,
      roleId: 'doctor',
      perms: ['patients.view', 'clinical.view'],
      name: 'Gone Doctor',
    });
  });

  it('1. RECEP can create, get, update and list patients with doctorId: A', async () => {
    const db = as(RECEP, { email: 'recep@clinic.test' });
    await assertSucceeds(setDoc(doc(db, 'patients/p1'), { doctorId: A, name: 'Alice' }));
    await assertSucceeds(getDoc(doc(db, 'patients/p1')));
    await assertSucceeds(updateDoc(doc(db, 'patients/p1'), { name: 'Alice Updated', doctorId: A }));
    await assertSucceeds(
      getDocs(query(collection(db, 'patients'), where('doctorId', '==', A))),
    );
  });

  it('2. RECEP can create appointments and invoices for A; can create but cannot list revenue_entries', async () => {
    const db = as(RECEP, { email: 'recep@clinic.test' });
    await assertSucceeds(setDoc(doc(db, 'appointments/apt1'), { doctorId: A }));
    await assertSucceeds(setDoc(doc(db, 'invoices/inv1'), { doctorId: A }));
    await assertSucceeds(setDoc(doc(db, 'revenue_entries/rev1'), { doctorId: A }));
    await assertFails(
      getDocs(query(collection(db, 'revenue_entries'), where('doctorId', '==', A))),
    );
  });

  it('3. RECEP cannot get or list dental_records / radiology_docs of A', async () => {
    await seed('dental_records/dr1', { doctorId: A });
    await seed('radiology_docs/rad1', { doctorId: A });
    const db = as(RECEP, { email: 'recep@clinic.test' });
    await assertFails(getDoc(doc(db, 'dental_records/dr1')));
    await assertFails(
      getDocs(query(collection(db, 'dental_records'), where('doctorId', '==', A))),
    );
    await assertFails(getDoc(doc(db, 'radiology_docs/rad1')));
    await assertFails(
      getDocs(query(collection(db, 'radiology_docs'), where('doctorId', '==', A))),
    );
  });

  it('3b. RECEP cannot read or write session notes (consultation_notes) of A', async () => {
    await seed('consultation_notes/cn1', { doctorId: A, patientId: 'p1' });
    const db = as(RECEP, { email: 'recep@clinic.test' });
    await assertFails(getDoc(doc(db, 'consultation_notes/cn1')));
    await assertFails(
      getDocs(
        query(
          collection(db, 'consultation_notes'),
          where('doctorId', '==', A),
          where('patientId', '==', 'p1'),
        ),
      ),
    );
    await assertFails(updateDoc(doc(db, 'consultation_notes/cn1'), { advice: 'x' }));
  });

  it('4. RECEP cannot change doctorId of a patient from A to RECEP', async () => {
    await seed('patients/p2', { doctorId: A, name: 'Bob' });
    const db = as(RECEP, { email: 'recep@clinic.test' });
    await assertFails(updateDoc(doc(db, 'patients/p2'), { doctorId: RECEP }));
  });

  it('5. ADMIN2 can list revenue_entries and dental_records of A', async () => {
    await seed('revenue_entries/rev2', { doctorId: A });
    await seed('dental_records/dr2', { doctorId: A });
    const db = as(ADMIN2, { email: 'admin2@clinic.test' });
    await assertSucceeds(
      getDocs(query(collection(db, 'revenue_entries'), where('doctorId', '==', A))),
    );
    await assertSucceeds(
      getDocs(query(collection(db, 'dental_records'), where('doctorId', '==', A))),
    );
  });

  it("6. GONE can't read anything of A", async () => {
    await seed('patients/p3', { doctorId: A, name: 'Charlie' });
    const db = as(GONE, { email: 'gone@clinic.test' });
    await assertFails(getDoc(doc(db, 'patients/p3')));
    await assertFails(
      getDocs(query(collection(db, 'patients'), where('doctorId', '==', A))),
    );
  });

  it("7. Doctor B (not a member) can't read anything of A", async () => {
    await seed('patients/p4', { doctorId: A });
    const db = doctor(B);
    await assertFails(
      getDocs(query(collection(db, 'patients'), where('doctorId', '==', A))),
    );
  });

  it('8. RECEP can read clinics/A, list clinics/A/members, read clinics/A/roles/x; cannot read clinics/A/invites/x; ADMIN2 can', async () => {
    await seed(`clinics/${A}/roles/role1`, { name: 'Nurse' });
    await seed(`clinics/${A}/invites/inv1`, { name: 'Pending Person', status: 'pending' });
    const recepDb = as(RECEP, { email: 'recep@clinic.test' });
    await assertSucceeds(getDoc(doc(recepDb, `clinics/${A}`)));
    await assertSucceeds(getDocs(collection(recepDb, `clinics/${A}/members`)));
    await assertSucceeds(getDoc(doc(recepDb, `clinics/${A}/roles/role1`)));
    await assertFails(getDoc(doc(recepDb, `clinics/${A}/invites/inv1`)));

    const adminDb = as(ADMIN2, { email: 'admin2@clinic.test' });
    await assertSucceeds(getDoc(doc(adminDb, `clinics/${A}/invites/inv1`)));
  });

  it("9. RECEP can update their own member doc's name and modules; cannot set modules to string; cannot update perms or roleId; cannot update another member", async () => {
    const db = as(RECEP, { email: 'recep@clinic.test' });
    await assertSucceeds(
      updateDoc(doc(db, `clinics/${A}/members/${RECEP}`), {
        name: 'Recep New',
        modules: ['patients'],
      }),
    );
    await assertFails(
      updateDoc(doc(db, `clinics/${A}/members/${RECEP}`), { modules: 'not-a-list' }),
    );
    await assertFails(
      updateDoc(doc(db, `clinics/${A}/members/${RECEP}`), { perms: ['team'] }),
    );
    await assertFails(
      updateDoc(doc(db, `clinics/${A}/members/${RECEP}`), { roleId: 'admin' }),
    );
    await assertFails(
      updateDoc(doc(db, `clinics/${A}/members/${ADMIN2}`), { name: 'Hacked' }),
    );
  });

  it('10. Nobody (RECEP, ADMIN2, A) can create a member, role or invite doc directly', async () => {
    for (const uid of [RECEP, ADMIN2, A]) {
      const db = as(uid, { email: `${uid}@clinic.test` });
      await assertFails(setDoc(doc(db, `clinics/${A}/members/m_new`), { active: true }));
      await assertFails(setDoc(doc(db, `clinics/${A}/roles/r_new`), { name: 'Custom' }));
      await assertFails(setDoc(doc(db, `clinics/${A}/invites/i_new`), { status: 'pending' }));
    }
  });

  it('11. RECEP can get doctor_keys/A; B cannot', async () => {
    await seed(`doctor_keys/${A}`, { wrappedKey: 'secret_key' });
    const recepDb = as(RECEP, { email: 'recep@clinic.test' });
    await assertSucceeds(getDoc(doc(recepDb, `doctor_keys/${A}`)));
    const bDb = doctor(B);
    await assertFails(getDoc(doc(bDb, `doctor_keys/${A}`)));
  });

  it('12. A user cannot create or update users/{self} with clinicId or memberKind', async () => {
    const selfDb = as('user-new', { email: 'new@clinic.test' });
    await assertFails(setDoc(doc(selfDb, 'users/user-new'), { clinicId: 'c1' }));
    await assertFails(setDoc(doc(selfDb, 'users/user-new'), { memberKind: 'doctor' }));
    await assertSucceeds(setDoc(doc(selfDb, 'users/user-new'), { name: 'Valid User' }));
    await assertFails(updateDoc(doc(selfDb, 'users/user-new'), { clinicId: 'c1' }));
    await assertFails(updateDoc(doc(selfDb, 'users/user-new'), { memberKind: 'staff' }));
  });

  it('13. RECEP writes 25 patients docs for A in one writeBatch -> succeeds', async () => {
    const db = as(RECEP, { email: 'recep@clinic.test' });
    const batch = writeBatch(db);
    for (let i = 0; i < 25; i++) {
      batch.set(doc(db, `patients/batch_${i}`), { doctorId: A, index: i });
    }
    await assertSucceeds(batch.commit());
  });

  it("14. access_logs: RECEP can create an entry with doctorId: A, actorUid: RECEP; cannot list A's log; ADMIN2 can", async () => {
    const recepDb = as(RECEP, { email: 'recep@clinic.test' });
    await assertSucceeds(
      setDoc(doc(recepDb, 'access_logs/log_recep'), {
        doctorId: A,
        actorUid: RECEP,
        action: 'patient.view',
        patientId: 'p1',
        target: 'patients/p1',
        platform: 'windows',
        at: serverTimestamp(),
      }),
    );
    await assertFails(
      getDocs(query(collection(recepDb, 'access_logs'), where('doctorId', '==', A))),
    );

    const adminDb = as(ADMIN2, { email: 'admin2@clinic.test' });
    await assertSucceeds(
      getDocs(query(collection(adminDb, 'access_logs'), where('doctorId', '==', A))),
    );
  });
});

describe('patient assignment (clinicalAccessScope)', () => {
  const DOC1 = 'doc-1';
  const DOC2 = 'doc-2';
  const RECEP = 'recep-1';

  async function seedClinic(scope) {
    const clinicDoc = { name: 'Clinic A', ownerUid: A };
    if (scope !== undefined) clinicDoc.clinicalAccessScope = scope;
    await seed(`clinics/${A}`, clinicDoc);
    for (const uid of [DOC1, DOC2]) {
      await seed(`clinics/${A}/members/${uid}`, {
        active: true,
        kind: 'doctor',
        roleId: 'doctor',
        perms: ['patients.view', 'patients.edit', 'clinical.view', 'clinical.edit'],
        name: uid,
      });
    }
    await seed(`clinics/${A}/members/${RECEP}`, {
      active: true,
      kind: 'staff',
      roleId: 'receptionist',
      perms: ['patients.view', 'patients.edit', 'schedule', 'billing'],
      name: 'Recep',
    });
  }

  const patient = (over = {}) => ({ doctorId: A, name: 'Alice', ...over });
  const listPatients = (db) =>
    getDocs(query(collection(db, 'patients'), where('doctorId', '==', A)));

  it('scopes a doctor to their assigned patients when the clinic says so', async () => {
    await seedClinic('assigned');
    await seed('patients/p1', patient({ assignedDoctorUids: [DOC1] }));
    await seed('patients/p2', patient({ assignedDoctorUids: [DOC2] }));

    const db1 = as(DOC1, { email: `${DOC1}@clinic.test` });
    await assertSucceeds(getDoc(doc(db1, 'patients/p1')));
    await assertFails(getDoc(doc(db1, 'patients/p2')));
    // Editing someone else's patient is refused too.
    await assertFails(updateDoc(doc(db1, 'patients/p2'), { doctorId: A, name: 'X' }));
    await assertSucceeds(updateDoc(doc(db1, 'patients/p1'), { doctorId: A, name: 'Ok' }));
  });

  it('shares a patient assigned to several doctors', async () => {
    await seedClinic('assigned');
    await seed('patients/p1', patient({ assignedDoctorUids: [DOC1, DOC2] }));
    for (const uid of [DOC1, DOC2]) {
      await assertSucceeds(
        getDoc(doc(as(uid, { email: `${uid}@clinic.test` }), 'patients/p1')),
      );
    }
  });

  it('keeps an unassigned patient readable by every doctor', async () => {
    // A walk-in registered at the desk must not be invisible to whoever is
    // about to see them. Reachable by id; the scoped list below is narrower.
    await seedClinic('assigned');
    await seed('patients/p1', patient());
    await seed('patients/p2', patient({ assignedDoctorUids: [] }));
    const db1 = as(DOC1, { email: `${DOC1}@clinic.test` });
    await assertSucceeds(getDoc(doc(db1, 'patients/p1')));
    await assertSucceeds(getDoc(doc(db1, 'patients/p2')));
  });

  it('does not scope the front desk, which needs the whole appointment book', async () => {
    await seedClinic('assigned');
    await seed('patients/p1', patient({ assignedDoctorUids: [DOC1] }));
    await seed('patients/p2', patient({ assignedDoctorUids: [DOC2] }));
    const db = as(RECEP, { email: `${RECEP}@clinic.test` });
    await assertSucceeds(getDoc(doc(db, 'patients/p1')));
    await assertSucceeds(getDoc(doc(db, 'patients/p2')));
    await assertSucceeds(listPatients(db));
  });

  it('does not scope the owner', async () => {
    await seedClinic('assigned');
    await seed('patients/p1', patient({ assignedDoctorUids: [DOC2] }));
    await assertSucceeds(getDoc(doc(doctor(A), 'patients/p1')));
    await assertSucceeds(listPatients(doctor(A)));
  });

  it('ignores assignment entirely in a clinic-wide clinic', async () => {
    await seedClinic('clinic');
    await seed('patients/p1', patient({ assignedDoctorUids: [DOC2] }));
    const db1 = as(DOC1, { email: `${DOC1}@clinic.test` });
    await assertSucceeds(getDoc(doc(db1, 'patients/p1')));
    await assertSucceeds(listPatients(db1));
  });

  it('treats an absent clinicalAccessScope as clinic-wide', async () => {
    await seedClinic(undefined);
    await seed('patients/p1', patient({ assignedDoctorUids: [DOC2] }));
    await assertSucceeds(
      getDoc(doc(as(DOC1, { email: `${DOC1}@clinic.test` }), 'patients/p1')),
    );
  });

  it('requires a scoped doctor to narrow their patient query to themselves', async () => {
    // A rule for a query is satisfied from the query's filters, not by
    // reading each result, so an unfiltered list cannot be judged per
    // patient and is refused outright. The client narrows it instead.
    await seedClinic('assigned');
    for (let i = 0; i < 12; i++) {
      await seed(`patients/mine-${i}`, patient({ assignedDoctorUids: [DOC1] }));
    }
    await seed('patients/theirs', patient({ assignedDoctorUids: [DOC2] }));
    const db1 = as(DOC1, { email: `${DOC1}@clinic.test` });

    // Unfiltered: refused, even though most results would be in scope.
    await assertFails(listPatients(db1));

    // Narrowed to the caller: allowed, and returns only their patients.
    const mine = await assertSucceeds(
      getDocs(query(collection(db1, 'patients'),
        where('doctorId', '==', A),
        where('assignedDoctorUids', 'array-contains', DOC1))),
    );
    if (mine.size !== 12) throw new Error(`expected 12 patients, got ${mine.size}`);

    // Narrowing to somebody else is refused, so the filter cannot be abused
    // to read another doctor's list.
    await assertFails(
      getDocs(query(collection(db1, 'patients'),
        where('doctorId', '==', A),
        where('assignedDoctorUids', 'array-contains', DOC2))),
    );
  });

  it('does not let a scoped doctor assign themselves to another patient', async () => {
    await seedClinic('assigned');
    await seed('patients/p2', patient({ assignedDoctorUids: [DOC2] }));
    const db1 = as(DOC1, { email: `${DOC1}@clinic.test` });
    // The update is judged against the stored document, so a doctor cannot
    // write their own uid into a patient they cannot already reach.
    await assertFails(
      updateDoc(doc(db1, 'patients/p2'), { doctorId: A, assignedDoctorUids: [DOC2, DOC1] }),
    );
  });

  it('still refuses a non-member and another clinic\'s doctor', async () => {
    await seedClinic('assigned');
    await seed('patients/p1', patient({ assignedDoctorUids: [DOC1] }));
    await assertFails(getDoc(doc(doctor(B), 'patients/p1')));
  });
});

describe('a manager who owns the clinic (nonClinicalOwner)', () => {
  // The claim ensureClinic sets when the person setting up the clinic says
  // they manage it rather than treat patients.
  const manager = () => as(A, { email: `${A}@clinic.test`, nonClinicalOwner: true });

  beforeEach(async () => {
    await seed(`clinics/${A}`, { name: 'Clinic A', ownerUid: A, ownerIsDoctor: false });
    await seed('patients/p1', { doctorId: A, name: 'Alice' });
    await seed('dental_records/d1', { doctorId: A, patientId: 'p1', note: 'private' });
  });

  it('runs the clinic: patients, schedule, billing, revenue, stock, team, settings', async () => {
    const db = manager();
    await assertSucceeds(getDoc(doc(db, 'patients/p1')));
    await assertSucceeds(setDoc(doc(db, 'patients/p2'), { doctorId: A, name: 'Bob' }));
    await assertSucceeds(setDoc(doc(db, 'appointments/a1'), { doctorId: A }));
    await assertSucceeds(setDoc(doc(db, 'invoices/i1'), { doctorId: A }));
    await assertSucceeds(getDocs(query(collection(db, 'revenue_entries'), where('doctorId', '==', A))));
    await assertSucceeds(getDocs(query(collection(db, 'medicines'), where('doctorId', '==', A))));
    await assertSucceeds(getDoc(doc(db, `clinics/${A}/invites/x`)));
    await assertSucceeds(updateDoc(doc(db, `clinics/${A}`), { name: 'Renamed' }));
  });

  it('never opens medical records', async () => {
    const db = manager();
    await assertFails(getDoc(doc(db, 'dental_records/d1')));
    await assertFails(getDocs(query(collection(db, 'dental_records'), where('doctorId', '==', A))));
    await assertFails(setDoc(doc(db, 'dental_records/d2'), { doctorId: A, patientId: 'p1' }));
    await assertFails(getDocs(query(collection(db, 'patient_files'),
      where('doctorId', '==', A), where('visibleTo', 'array-contains', 'team'))));
  });

  it('is not let in by the admins\' clinical-access setting', async () => {
    // Granting admins clinical access is the owner's call about other people;
    // it must not quietly restore the owner's own access.
    await seed(`clinics/${A}`, { name: 'Clinic A', ownerUid: A, ownerIsDoctor: false, adminClinicalAccess: true });
    await seed(`clinics/${A}/members/${A}`, { active: true, kind: 'staff', roleId: 'admin', perms: [] });
    await assertFails(getDoc(doc(manager(), 'dental_records/d1')));
  });

  it('leaves a doctor-owner, and every solo doctor, exactly as before', async () => {
    // No claim: the owner path is the same expression it always was.
    await assertSucceeds(getDoc(doc(doctor(A), 'dental_records/d1')));
    await assertSucceeds(getDocs(query(collection(doctor(A), 'dental_records'), where('doctorId', '==', A))));
    await assertSucceeds(getDoc(doc(doctor(B), 'patients/none-yet')));
  });

  it('means nothing on anyone but the owner', async () => {
    // A member who somehow carried the claim is judged as a member.
    await seed(`clinics/${A}/members/doc-2`, {
      active: true, kind: 'doctor', roleId: 'doctor', perms: ['patients.view', 'clinical.view'],
    });
    const db = as('doc-2', { email: 'doc-2@clinic.test', nonClinicalOwner: true });
    await assertSucceeds(getDoc(doc(db, 'dental_records/d1')));
  });
});

describe('clinical records under patient assignment', () => {
  const DOC1 = 'doc-1';
  const DOC2 = 'doc-2';
  const NURSE = 'nurse-1';
  const RECEP = 'recep-1';
  const OTHER = 'other-clinic';

  const clinicalPerms = ['patients.view', 'patients.edit', 'clinical.view', 'clinical.edit'];

  async function seedClinic(scope) {
    const clinicDoc = { name: 'Clinic A', ownerUid: A };
    if (scope !== undefined) clinicDoc.clinicalAccessScope = scope;
    await seed(`clinics/${A}`, clinicDoc);
    for (const uid of [DOC1, DOC2]) {
      await seed(`clinics/${A}/members/${uid}`, {
        active: true, kind: 'doctor', roleId: 'doctor', perms: clinicalPerms, name: uid,
      });
    }
    await seed(`clinics/${A}/members/${NURSE}`, {
      active: true, kind: 'staff', roleId: 'assistant',
      perms: ['patients.view', 'clinical.view'], name: 'Nurse',
    });
    await seed(`clinics/${A}/members/${RECEP}`, {
      active: true, kind: 'staff', roleId: 'receptionist',
      perms: ['patients.view', 'patients.edit', 'schedule'], name: 'Recep',
    });
    await seed('patients/mine', { doctorId: A, assignedDoctorUids: [DOC1] });
    await seed('patients/theirs', { doctorId: A, assignedDoctorUids: [DOC2] });
    await seed('patients/open', { doctorId: A, assignedDoctorUids: [] });
    await seed('patients/foreign', { doctorId: OTHER, assignedDoctorUids: [] });
    // Records carry a copy of their patient's assignment, as the server keeps it.
    await seed('dental_records/r-mine', { doctorId: A, patientId: 'mine', assignedDoctorUids: [DOC1] });
    await seed('dental_records/r-theirs', { doctorId: A, patientId: 'theirs', assignedDoctorUids: [DOC2] });
    await seed('dental_records/r-open', { doctorId: A, patientId: 'open', assignedDoctorUids: [] });
  }

  const d1 = () => as(DOC1, { email: `${DOC1}@clinic.test` });
  const forPatient = (db, pid) => getDocs(query(collection(db, 'dental_records'),
    where('doctorId', '==', A), where('patientId', '==', pid)));

  it('lets a scoped doctor open records of their own and of unassigned patients', async () => {
    await seedClinic('assigned');
    await assertSucceeds(getDoc(doc(d1(), 'dental_records/r-mine')));
    await assertSucceeds(getDoc(doc(d1(), 'dental_records/r-open')));
  });

  it("keeps a scoped doctor out of another doctor's patient's records", async () => {
    await seedClinic('assigned');
    await assertFails(getDoc(doc(d1(), 'dental_records/r-theirs')));
    await assertFails(forPatient(d1(), 'theirs'));
    await assertFails(updateDoc(doc(d1(), 'dental_records/r-theirs'), { doctorId: A, note: 'x' }));
    await assertFails(deleteDoc(doc(d1(), 'dental_records/r-theirs')));
  });

  it("allows a patient's own screen to query that patient's records", async () => {
    // How the homeopathy screens read: narrowed to one patient.
    await seedClinic('assigned');
    await assertSucceeds(forPatient(d1(), 'mine'));
    await assertSucceeds(forPatient(d1(), 'open'));
  });

  it('allows the clinic-wide sync only when narrowed to the caller', async () => {
    await seedClinic('assigned');
    const all = (db) => getDocs(query(collection(db, 'dental_records'), where('doctorId', '==', A)));
    await assertFails(all(d1()));
    await assertSucceeds(getDocs(query(collection(d1(), 'dental_records'),
      where('doctorId', '==', A), where('assignedDoctorUids', 'array-contains', DOC1))));
    // Narrowing to somebody else does not work either.
    await assertFails(getDocs(query(collection(d1(), 'dental_records'),
      where('doctorId', '==', A), where('assignedDoctorUids', 'array-contains', DOC2))));
  });

  it("refuses creating a record for another doctor's patient", async () => {
    await seedClinic('assigned');
    await assertFails(setDoc(doc(d1(), 'dental_records/new1'), { doctorId: A, patientId: 'theirs' }));
    await assertSucceeds(setDoc(doc(d1(), 'dental_records/new2'), { doctorId: A, patientId: 'mine' }));
  });

  it("refuses moving a record onto a patient the caller cannot reach", async () => {
    await seedClinic('assigned');
    await assertFails(updateDoc(doc(d1(), 'dental_records/r-mine'), { doctorId: A, patientId: 'theirs' }));
  });

  it("refuses a record that points at another clinic's patient", async () => {
    // Otherwise a record could borrow the open assignment of a foreign patient.
    await seedClinic('assigned');
    await assertFails(setDoc(doc(d1(), 'dental_records/borrow'), { doctorId: A, patientId: 'foreign' }));
  });

  it('refuses a record whose patient cannot be found', async () => {
    await seedClinic('assigned');
    await seed('dental_records/orphan', { doctorId: A, patientId: 'ghost', assignedDoctorUids: [] });
    await assertFails(getDoc(doc(d1(), 'dental_records/orphan')));
  });

  it('applies to every clinical collection, not just dental records', async () => {
    await seedClinic('assigned');
    for (const coll of ['radiology_docs', 'homeopathy_case_sheets', 'homeopathy_session_notes',
      'tooth_chart_entries', 'procedure_log_entries', 'treatment_plan_line_items']) {
      await seed(`${coll}/t`, { doctorId: A, patientId: 'theirs', assignedDoctorUids: [DOC2] });
      await assertFails(getDoc(doc(d1(), `${coll}/t`)));
      await seed(`${coll}/m`, { doctorId: A, patientId: 'mine', assignedDoctorUids: [DOC1] });
      await assertSucceeds(getDoc(doc(d1(), `${coll}/m`)));
    }
  });

  it('applies to session notes, which carry no copy of the assignment', async () => {
    await seedClinic('assigned');
    await seed('consultation_notes/t', { doctorId: A, patientId: 'theirs' });
    await seed('consultation_notes/m', { doctorId: A, patientId: 'mine' });
    const notes = collection(d1(), 'consultation_notes');

    await assertFails(getDoc(doc(d1(), 'consultation_notes/t')));
    await assertFails(getDocs(query(notes, where('doctorId', '==', A))));
    await assertFails(getDocs(query(notes,
      where('doctorId', '==', A), where('patientId', '==', 'theirs'))));
    await assertFails(setDoc(doc(d1(), 'consultation_notes/new'), { doctorId: A, patientId: 'theirs' }));

    // How the app reads and saves them.
    await assertSucceeds(getDoc(doc(d1(), 'consultation_notes/m')));
    await assertSucceeds(getDocs(query(notes,
      where('doctorId', '==', A), where('patientId', '==', 'mine'))));
    await assertSucceeds(setDoc(doc(d1(), 'consultation_notes/m'),
      { doctorId: A, patientId: 'mine', advice: 'x' }));
  });

  it('CHARACTERISES staff with clinical access as not scoped', async () => {
    // An assistant or nurse reads charts across the clinic; scoping applies to
    // doctors. Pinned so that changing it is a visible decision.
    await seedClinic('assigned');
    const nurse = as(NURSE, { email: 'nurse@clinic.test' });
    await assertSucceeds(getDoc(doc(nurse, 'dental_records/r-theirs')));
  });

  it('still keeps the front desk out of clinical records altogether', async () => {
    await seedClinic('assigned');
    await assertFails(getDoc(doc(as(RECEP, { email: 'r@clinic.test' }), 'dental_records/r-open')));
  });

  it('does not restrict the owner, or anyone in a clinic-wide clinic', async () => {
    await seedClinic('assigned');
    await assertSucceeds(getDoc(doc(doctor(A), 'dental_records/r-theirs')));
    await assertSucceeds(getDocs(query(collection(doctor(A), 'dental_records'), where('doctorId', '==', A))));
  });

  it('is a no-op in a clinic-wide clinic', async () => {
    await seedClinic('clinic');
    await assertSucceeds(getDoc(doc(d1(), 'dental_records/r-theirs')));
    await assertSucceeds(getDocs(query(collection(d1(), 'dental_records'), where('doctorId', '==', A))));
    await assertSucceeds(setDoc(doc(d1(), 'dental_records/n'), { doctorId: A, patientId: 'theirs' }));
  });
});

describe('who may set a patient assignment', () => {
  const DOC1 = 'doc-1';
  const RECEP = 'recep-1';

  beforeEach(async () => {
    await seed(`clinics/${A}`, { name: 'Clinic A', ownerUid: A, clinicalAccessScope: 'assigned' });
    await seed(`clinics/${A}/members/${DOC1}`, {
      active: true, kind: 'doctor', roleId: 'doctor',
      perms: ['patients.view', 'patients.edit', 'clinical.view', 'clinical.edit'],
    });
    await seed(`clinics/${A}/members/${RECEP}`, {
      active: true, kind: 'staff', roleId: 'receptionist',
      perms: ['patients.view', 'patients.edit', 'schedule'],
    });
    await seed('patients/p', { doctorId: A, name: 'P', assignedDoctorUids: [DOC1] });
  });

  const d1 = () => as(DOC1, { email: `${DOC1}@clinic.test` });
  const recep = () => as(RECEP, { email: `${RECEP}@clinic.test` });

  it('lets a client create a patient assigned to nobody or to itself only', async () => {
    await assertSucceeds(setDoc(doc(d1(), 'patients/n1'), { doctorId: A }));
    await assertSucceeds(setDoc(doc(d1(), 'patients/n2'), { doctorId: A, assignedDoctorUids: [] }));
    await assertSucceeds(setDoc(doc(d1(), 'patients/n3'), { doctorId: A, assignedDoctorUids: [DOC1] }));
    await assertFails(setDoc(doc(d1(), 'patients/n4'), { doctorId: A, assignedDoctorUids: ['doc-2'] }));
    await assertFails(setDoc(doc(d1(), 'patients/n5'), { doctorId: A, assignedDoctorUids: [DOC1, 'doc-2'] }));
    // The desk cannot pre-assign a doctor directly; that goes through assignPatient.
    await assertFails(setDoc(doc(recep(), 'patients/n6'), { doctorId: A, assignedDoctorUids: [DOC1] }));
  });

  it('never lets a client change an assignment, not even the owner', async () => {
    await assertFails(updateDoc(doc(d1(), 'patients/p'), { doctorId: A, assignedDoctorUids: [] }));
    await assertFails(updateDoc(doc(recep(), 'patients/p'), { doctorId: A, assignedDoctorUids: [DOC1, RECEP] }));
    await assertFails(updateDoc(doc(doctor(A), 'patients/p'), { doctorId: A, assignedDoctorUids: [] }));
  });

  it('still lets an assigned doctor edit the rest of the patient', async () => {
    await assertSucceeds(updateDoc(doc(d1(), 'patients/p'), { doctorId: A, name: 'Renamed' }));
  });

  it('never lets a client set the copy on a clinical record', async () => {
    await assertFails(setDoc(doc(d1(), 'dental_records/x'), {
      doctorId: A, patientId: 'p', assignedDoctorUids: [DOC1],
    }));
    await seed('dental_records/y', { doctorId: A, patientId: 'p', assignedDoctorUids: [DOC1] });
    await assertFails(updateDoc(doc(d1(), 'dental_records/y'), { doctorId: A, assignedDoctorUids: [] }));
    // Editing the record otherwise is fine; the server-kept copy is untouched.
    await assertSucceeds(updateDoc(doc(d1(), 'dental_records/y'), { doctorId: A, note: 'ok' }));
  });
});

describe('admin clinical access (administrative vs clinical authority)', () => {
  const MGR = 'manager-1';

  /** An admin-role member of clinic A, with the clinic's flag set to `flag`. */
  async function seedClinic(flag) {
    const clinicDoc = { name: 'Clinic A', ownerUid: A };
    if (flag !== undefined) clinicDoc.adminClinicalAccess = flag;
    await seed(`clinics/${A}`, clinicDoc);
    // perms is empty on purpose: everything this member can do comes from
    // holding the admin role, which is what the separation governs.
    await seed(`clinics/${A}/members/${MGR}`, {
      active: true,
      roleId: 'admin',
      perms: [],
      name: 'Practice Manager',
    });
  }

  const clinicalRead = (db) =>
    getDocs(query(collection(db, 'dental_records'), where('doctorId', '==', A)));

  it('denies clinical records to an admin when the clinic says no', async () => {
    await seedClinic(false);
    await seed('dental_records/d1', { doctorId: A, note: 'private' });
    const db = as(MGR, { email: `${MGR}@clinic.test` });

    await assertFails(getDoc(doc(db, 'dental_records/d1')));
    await assertFails(clinicalRead(db));
    await assertFails(
      setDoc(doc(db, 'dental_records/d2'), { doctorId: A, note: 'nope' }),
    );
    // Files follow clinical.view too.
    await assertFails(
      getDocs(query(collection(db, 'patient_files'), where('doctorId', '==', A))),
    );
  });

  it('still lets that admin run the clinic', async () => {
    await seedClinic(false);
    const db = as(MGR, { email: `${MGR}@clinic.test` });

    // Patients, scheduling, billing, revenue, inventory and team all remain.
    await assertSucceeds(setDoc(doc(db, 'patients/p1'), { doctorId: A, name: 'Alice' }));
    await assertSucceeds(
      getDocs(query(collection(db, 'patients'), where('doctorId', '==', A))),
    );
    await assertSucceeds(setDoc(doc(db, 'appointments/a1'), { doctorId: A }));
    await assertSucceeds(setDoc(doc(db, 'invoices/i1'), { doctorId: A }));
    await assertSucceeds(
      getDocs(query(collection(db, 'revenue_entries'), where('doctorId', '==', A))),
    );
    await assertSucceeds(
      getDocs(query(collection(db, 'medicines'), where('doctorId', '==', A))),
    );
    await assertSucceeds(getDoc(doc(db, `clinics/${A}`)));
    await assertSucceeds(getDoc(doc(db, `clinics/${A}/invites/x`)));
  });

  it('grants clinical records to an admin when the clinic says yes', async () => {
    await seedClinic(true);
    await seed('dental_records/d1', { doctorId: A, note: 'shared' });
    const db = as(MGR, { email: `${MGR}@clinic.test` });

    await assertSucceeds(getDoc(doc(db, 'dental_records/d1')));
    await assertSucceeds(clinicalRead(db));
    await assertSucceeds(
      setDoc(doc(db, 'dental_records/d2'), { doctorId: A, note: 'ok' }),
    );
  });

  it('reads an absent flag permissively, so an un-backfilled clinic keeps working', async () => {
    await seedClinic(undefined);
    await seed('dental_records/d1', { doctorId: A, note: 'legacy' });
    const db = as(MGR, { email: `${MGR}@clinic.test` });

    await assertSucceeds(getDoc(doc(db, 'dental_records/d1')));
    await assertSucceeds(clinicalRead(db));
  });

  it('never restricts the owner, whatever the flag says', async () => {
    await seedClinic(false);
    await seed('dental_records/d1', { doctorId: A, note: 'mine' });

    await assertSucceeds(getDoc(doc(doctor(A), 'dental_records/d1')));
    await assertSucceeds(clinicalRead(doctor(A)));
  });

  it('never restricts a doctor who holds clinical access in their own right', async () => {
    await seedClinic(false);
    await seed(`clinics/${A}/members/doc-2`, {
      active: true,
      roleId: 'doctor',
      perms: ['patients.view', 'clinical.view', 'clinical.edit'],
      name: 'Dr Two',
    });
    await seed('dental_records/d1', { doctorId: A, note: 'clinical' });
    const db = as('doc-2', { email: 'doc-2@clinic.test' });

    await assertSucceeds(getDoc(doc(db, 'dental_records/d1')));
    await assertSucceeds(clinicalRead(db));
  });

  it('does not let the admin flip the flag by writing the clinic document', async () => {
    await seedClinic(false);
    const db = as(MGR, { email: `${MGR}@clinic.test` });
    // `settings` only permits name/updatedAt, so this must be refused: the
    // flag is changed through the owner-only clinicTeam action.
    await assertFails(
      updateDoc(doc(db, `clinics/${A}`), { adminClinicalAccess: true }),
    );
    await assertFails(
      updateDoc(doc(db, `clinics/${A}`), { name: 'Renamed', adminClinicalAccess: true }),
    );
    // Renaming alone is still allowed.
    await assertSucceeds(updateDoc(doc(db, `clinics/${A}`), { name: 'Renamed' }));
  });

  it('does not let the owner flip it by a direct client write either', async () => {
    await seedClinic(false);
    await assertFails(
      updateDoc(doc(doctor(A), `clinics/${A}`), { adminClinicalAccess: true }),
    );
  });
});

describe('super admin clinic monitoring (read only)', () => {
  const OWNER = 'owner-1';
  const seedClinic = async () => {
    await seed(`clinics/${OWNER}`, { name: 'Clinic', ownerUid: OWNER });
    await seed(`clinics/${OWNER}/members/m1`, { name: 'Dr M', roleId: 'doctor', perms: [], active: true });
    await seed(`clinics/${OWNER}/roles/r1`, { name: 'Nurse', perms: [] });
    await seed(`clinics/${OWNER}/invites/i1`, { name: 'Pending', status: 'pending' });
    await seed('access_logs/team1', { doctorId: OWNER, actorUid: OWNER, action: 'team.invite', platform: 'server' });
    await seed('access_logs/view1', { doctorId: OWNER, actorUid: 'm1', action: 'patient.view', patientId: 'p1', platform: 'windows' });
  };

  it('reads clinics, members, roles and invites', async () => {
    await seedClinic();
    const db = admin();
    await assertSucceeds(getDocs(collection(db, 'clinics')));
    await assertSucceeds(getDocs(collection(db, `clinics/${OWNER}/members`)));
    await assertSucceeds(getDocs(collection(db, `clinics/${OWNER}/roles`)));
    await assertSucceeds(getDocs(collection(db, `clinics/${OWNER}/invites`)));
  });

  it('reads members and invites across all clinics (collection group)', async () => {
    await seedClinic();
    await assertSucceeds(getDocs(collectionGroup(admin(), 'members')));
    await assertSucceeds(getDocs(collectionGroup(admin(), 'invites')));
    await assertFails(getDocs(collectionGroup(doctor(B), 'members')));
    await assertFails(getDocs(collectionGroup(as('x', { role: 'superAdmin' }), 'invites')));
  });

  it('cannot write members, roles or invites', async () => {
    await seedClinic();
    const db = admin();
    await assertFails(updateDoc(doc(db, `clinics/${OWNER}/members/m1`), { active: false }));
    await assertFails(setDoc(doc(db, `clinics/${OWNER}/roles/r2`), { name: 'x' }));
    await assertFails(deleteDoc(doc(db, `clinics/${OWNER}/invites/i1`)));
  });

  it('reads team events but never patient.view entries', async () => {
    await seedClinic();
    const db = admin();
    await assertSucceeds(
      getDocs(query(collection(db, 'access_logs'), where('platform', '==', 'server'))),
    );
    await assertSucceeds(getDoc(doc(db, 'access_logs/team1')));
    await assertFails(getDoc(doc(db, 'access_logs/view1')));
    await assertFails(getDocs(collection(db, 'access_logs')));
  });

  it('keeps a half-verified admin and other doctors out', async () => {
    await seedClinic();
    const half = as('x', { role: 'superAdmin' });
    await assertFails(getDocs(collection(half, `clinics/${OWNER}/members`)));
    await assertFails(getDocs(collection(doctor(B), `clinics/${OWNER}/members`)));
  });
});

describe('files screen: folders and patient files', () => {
  const DOC2 = 'doctor-2'; // other doctors in clinic A
  const DOC3 = 'doctor-3';
  const RECEP = 'recep-1'; // no clinical access
  const ADMIN2 = 'admin-2';

  const folder = (over = {}) => ({
    doctorId: A,
    ownerUid: A,
    parentId: '',
    rootId: 'f1',
    name: 'X-rays',
    sharing: 'private',
    visibleTo: [A],
    isDeleted: false,
    ...over,
  });
  const file = (over = {}) => ({
    doctorId: A,
    ownerUid: A,
    patientId: 'p1',
    folderId: '',
    rootId: '',
    name: 'opg.jpg',
    contentType: 'image/jpeg',
    sizeBytes: 1200,
    storagePath: '',
    visibleTo: [A],
    isDeleted: false,
    ...over,
  });
  const mine = (db, uid) =>
    query(
      collection(db, 'patient_files'),
      where('doctorId', '==', A),
      where('visibleTo', 'array-contains', uid),
    );
  const team = (db, name = 'patient_files') =>
    query(
      collection(db, name),
      where('doctorId', '==', A),
      where('visibleTo', 'array-contains', 'team'),
    );

  beforeEach(async () => {
    await seed(`clinics/${A}`, { name: 'Clinic A', ownerUid: A });
    for (const uid of [DOC2, DOC3]) {
      await seed(`clinics/${A}/members/${uid}`, {
        active: true,
        roleId: 'doctor',
        perms: ['patients.view', 'clinical.view', 'clinical.edit'],
        name: uid,
      });
    }
    await seed(`clinics/${A}/members/${RECEP}`, {
      active: true,
      roleId: 'receptionist',
      perms: ['patients.view', 'schedule'],
      name: 'Recep',
    });
    await seed(`clinics/${A}/members/${ADMIN2}`, {
      active: true,
      roleId: 'admin',
      perms: [],
      name: 'Admin 2',
    });
  });

  it('lets a doctor keep private folders and files', async () => {
    const db = doctor(A);
    await assertSucceeds(setDoc(doc(db, 'file_folders/f1'), folder()));
    await assertSucceeds(
      setDoc(doc(db, 'patient_files/x1'), file({ folderId: 'f1', rootId: 'f1' })),
    );
    await assertSucceeds(setDoc(doc(db, 'patient_files/x2'), file()));
    await assertSucceeds(getDocs(mine(db, A)));
    await assertSucceeds(getDoc(doc(db, 'patient_files/x1')));
  });

  it('keeps a private folder from colleagues, other clinics and Super Admin', async () => {
    await seed('file_folders/f1', folder());
    await seed('patient_files/x1', file({ folderId: 'f1', rootId: 'f1' }));
    for (const db of [as(DOC2), doctor(B), admin()]) {
      await assertFails(getDoc(doc(db, 'file_folders/f1')));
      await assertFails(getDoc(doc(db, 'patient_files/x1')));
    }
    // Listing what is shared with the team returns nothing, without error.
    await assertSucceeds(getDocs(team(as(DOC2))));
    // Listing someone else's private files is refused.
    await assertFails(getDocs(mine(as(DOC2), A)));
  });

  it('refuses a list without the visibility filter', async () => {
    await seed('patient_files/x1', file());
    await assertFails(
      getDocs(query(collection(doctor(A), 'patient_files'), where('doctorId', '==', A))),
    );
  });

  it('shares a folder with the clinic, but not with people without clinical access', async () => {
    await seed('file_folders/f1', folder({ sharing: 'team', visibleTo: [A, 'team'] }));
    await seed(
      'patient_files/x1',
      file({ folderId: 'f1', rootId: 'f1', visibleTo: [A, 'team'] }),
    );
    await assertSucceeds(getDoc(doc(as(DOC2), 'patient_files/x1')));
    await assertSucceeds(getDocs(team(as(DOC2))));
    await assertSucceeds(getDocs(team(as(DOC2), 'file_folders')));
    await assertFails(getDoc(doc(as(RECEP), 'patient_files/x1')));
    await assertFails(getDocs(team(as(RECEP))));
    await assertFails(getDoc(doc(doctor(B), 'patient_files/x1')));
  });

  it('shares a folder with chosen doctors only', async () => {
    await seed('file_folders/f1', folder({ sharing: 'people', visibleTo: [A, DOC2] }));
    await seed(
      'patient_files/x1',
      file({ folderId: 'f1', rootId: 'f1', visibleTo: [A, DOC2] }),
    );
    await assertSucceeds(getDoc(doc(as(DOC2), 'patient_files/x1')));
    await assertSucceeds(getDocs(mine(as(DOC2), DOC2)));
    await assertFails(getDoc(doc(as(DOC3), 'patient_files/x1')));
  });

  it('lets a colleague add their own files and folders to a shared folder', async () => {
    await seed('file_folders/f1', folder({ sharing: 'team', visibleTo: [A, 'team'] }));
    const db = as(DOC2);
    await assertSucceeds(
      setDoc(
        doc(db, 'patient_files/x9'),
        file({ ownerUid: DOC2, folderId: 'f1', rootId: 'f1', visibleTo: [A, 'team'] }),
      ),
    );
    await assertSucceeds(
      setDoc(
        doc(db, 'file_folders/f9'),
        folder({
          ownerUid: DOC2,
          parentId: 'f1',
          rootId: 'f1',
          visibleTo: [A, 'team'],
          sharing: 'team',
        }),
      ),
    );
  });

  it('refuses files with no patient, the wrong visibility or a faked owner', async () => {
    await seed('file_folders/f1', folder({ sharing: 'team', visibleTo: [A, 'team'] }));
    const db = as(DOC2);
    // No patient.
    await assertFails(
      setDoc(
        doc(db, 'patient_files/n1'),
        file({ ownerUid: DOC2, visibleTo: [DOC2], patientId: '' }),
      ),
    );
    // Visibility that isn't the folder's.
    await assertFails(
      setDoc(
        doc(db, 'patient_files/n2'),
        file({ ownerUid: DOC2, folderId: 'f1', rootId: 'f1', visibleTo: [DOC2] }),
      ),
    );
    // A loose file shared with the team.
    await assertFails(
      setDoc(
        doc(db, 'patient_files/n3'),
        file({ ownerUid: DOC2, visibleTo: [DOC2, 'team'] }),
      ),
    );
    // In someone else's name.
    await assertFails(
      setDoc(doc(db, 'patient_files/n4'), file({ ownerUid: A, visibleTo: [A] })),
    );
    // Into a private folder that isn't theirs.
    await seed('file_folders/p1', folder({ rootId: 'p1' }));
    await assertFails(
      setDoc(
        doc(db, 'patient_files/n5'),
        file({ ownerUid: DOC2, folderId: 'p1', rootId: 'p1', visibleTo: [A] }),
      ),
    );
  });

  it('lets only the owner, the folder owner or an admin change a shared file', async () => {
    await seed('file_folders/f1', folder({ sharing: 'team', visibleTo: [A, 'team'] }));
    await seed(
      'patient_files/x1',
      file({ ownerUid: DOC2, folderId: 'f1', rootId: 'f1', visibleTo: [A, 'team'] }),
    );
    await assertFails(updateDoc(doc(as(DOC3), 'patient_files/x1'), { name: 'mine now' }));
    await assertSucceeds(updateDoc(doc(as(DOC2), 'patient_files/x1'), { name: 'a.jpg' }));
    await assertSucceeds(updateDoc(doc(doctor(A), 'patient_files/x1'), { name: 'b.jpg' }));
    await assertSucceeds(updateDoc(doc(as(ADMIN2), 'patient_files/x1'), { name: 'c.jpg' }));
    await assertFails(updateDoc(doc(as(DOC2), 'patient_files/x1'), { ownerUid: DOC3 }));
    await assertFails(updateDoc(doc(as(DOC2), 'patient_files/x1'), { doctorId: B }));
  });

  it('lets the folder owner stop sharing, then restamp what is inside', async () => {
    await seed('file_folders/f1', folder({ sharing: 'team', visibleTo: [A, 'team'] }));
    await seed(
      'patient_files/x1',
      file({ ownerUid: DOC2, folderId: 'f1', rootId: 'f1', visibleTo: [A, 'team'] }),
    );
    const db = doctor(A);
    await assertSucceeds(
      updateDoc(doc(db, 'file_folders/f1'), { sharing: 'private', visibleTo: [A] }),
    );
    await assertSucceeds(updateDoc(doc(db, 'patient_files/x1'), { visibleTo: [A] }));
    await assertFails(getDoc(doc(as(DOC2), 'patient_files/x1')));
  });

  it('only shares top-level folders, and never deletes', async () => {
    await seed('file_folders/f1', folder());
    const db = doctor(A);
    // An inner folder that claims its own sharing.
    await assertFails(
      setDoc(
        doc(db, 'file_folders/f2'),
        folder({ parentId: 'f1', rootId: 'f1', visibleTo: [A, 'team'], sharing: 'team' }),
      ),
    );
    await assertSucceeds(
      setDoc(doc(db, 'file_folders/f2'), folder({ parentId: 'f1', rootId: 'f1' })),
    );
    await assertFails(deleteDoc(doc(db, 'file_folders/f1')));
    await seed('patient_files/x1', file());
    await assertFails(deleteDoc(doc(db, 'patient_files/x1')));
    await assertSucceeds(updateDoc(doc(db, 'patient_files/x1'), { isDeleted: true }));
  });

  it('validates sha256 format and clinic-blobs path consistency', async () => {
    const db = doctor(A);
    const validSha = 'a'.repeat(64);

    // Valid sha256 and matching storagePath + viewPath succeeds
    await assertSucceeds(
      setDoc(
        doc(db, 'patient_files/b1'),
        file({
          sha256: validSha,
          storagePath: `clinic-blobs/${A}/${validSha}/original`,
          viewPath: `clinic-blobs/${A}/${validSha}/view`,
        }),
      ),
    );

    // Invalid sha256 (not 64 hex characters) fails
    await assertFails(
      setDoc(doc(db, 'patient_files/bad_sha'), file({ sha256: 'tooshort' })),
    );
    await assertFails(
      setDoc(doc(db, 'patient_files/bad_sha2'), file({ sha256: 'G'.repeat(64) })),
    );

    // storagePath starting with clinic-blobs/ but pointing to another clinic fails
    await assertFails(
      setDoc(
        doc(db, 'patient_files/bad_clinic'),
        file({
          sha256: validSha,
          storagePath: `clinic-blobs/${B}/${validSha}/original`,
        }),
      ),
    );

    // storagePath starting with clinic-blobs/ but mismatching sha256 fails
    await assertFails(
      setDoc(
        doc(db, 'patient_files/bad_match'),
        file({
          sha256: validSha,
          storagePath: `clinic-blobs/${A}/${'b'.repeat(64)}/original`,
        }),
      ),
    );

    // storagePath starting with clinic-blobs/ with no sha256 fails
    await assertFails(
      setDoc(
        doc(db, 'patient_files/no_sha'),
        file({
          storagePath: `clinic-blobs/${A}/${validSha}/original`,
        }),
      ),
    );
  });

  it('enforces read-only permissions on clinics/{c}/blobs/**', async () => {
    const validSha = 'f'.repeat(64);
    await seed(`clinics/${A}/blobs/${validSha}`, {
      sizeBytes: 12345,
      contentType: 'application/pdf',
      state: 'ready',
      refCount: 1,
    });
    await seed(`clinics/${A}/blobs/${validSha}/refs/x1`, {
      refId: 'x1',
      createdAt: 1000,
    });

    // Clinical members can read blob doc and refs
    await assertSucceeds(getDoc(doc(doctor(A), `clinics/${A}/blobs/${validSha}`)));
    await assertSucceeds(getDoc(doc(as(DOC2), `clinics/${A}/blobs/${validSha}`)));
    await assertSucceeds(getDoc(doc(as(DOC2), `clinics/${A}/blobs/${validSha}/refs/x1`)));

    // Receptionist (non-clinical) and stranger cannot read
    await assertFails(getDoc(doc(as(RECEP), `clinics/${A}/blobs/${validSha}`)));
    await assertFails(getDoc(doc(doctor(B), `clinics/${A}/blobs/${validSha}`)));

    // Clients cannot write (only server writes)
    await assertFails(
      setDoc(doc(doctor(A), `clinics/${A}/blobs/${validSha}`), { state: 'tampered' }),
    );
    await assertFails(
      deleteDoc(doc(doctor(A), `clinics/${A}/blobs/${validSha}`)),
    );
    await assertFails(
      deleteDoc(doc(doctor(A), `clinics/${A}/blobs/${validSha}/refs/x1`)),
    );
  });

  it('file_offers: sender creates offer, recipient accepts/declines, sender cancels, strangers blocked, delete blocked', async () => {
    const validSha = 'c'.repeat(64);
    const offerData = (extra = {}) => ({
      from: A,
      to: DOC2,
      batchId: 'batch-1',
      fileId: 'file-1',
      sha256: validSha,
      sizeBytes: 1024,
      contentType: 'application/pdf',
      patientId: 'p1',
      name: 'enc:name',
      status: 'sent',
      createdAt: 1000,
      expireAt: 1000 + 30 * 86400 * 1000,
      ...extra,
    });

    // 1. Clinical sender (A) creates offer to active member (DOC2)
    await assertSucceeds(
      setDoc(doc(doctor(A), `clinics/${A}/file_offers/o1`), offerData()),
    );

    // 2. Non-clinical member (RECEP) cannot create an offer
    await assertFails(
      setDoc(doc(as(RECEP), `clinics/${A}/file_offers/o_recep`), offerData({ from: RECEP })),
    );

    // 3. Cannot send offer to self
    await assertFails(
      setDoc(doc(doctor(A), `clinics/${A}/file_offers/o_self`), offerData({ to: A })),
    );

    // 4. Cannot send offer to stranger outside clinic (B)
    await assertFails(
      setDoc(doc(doctor(A), `clinics/${A}/file_offers/o_stranger`), offerData({ to: B })),
    );

    // 5. Read permissions: only from (A) and to (DOC2) can read
    await assertSucceeds(getDoc(doc(doctor(A), `clinics/${A}/file_offers/o1`)));
    await assertSucceeds(getDoc(doc(as(DOC2), `clinics/${A}/file_offers/o1`)));
    await assertFails(getDoc(doc(doctor(B), `clinics/${A}/file_offers/o1`)));
    await assertFails(getDoc(doc(as(RECEP), `clinics/${A}/file_offers/o1`)));

    // 6. Recipient (DOC2) updates status to accepted or declined
    await assertSucceeds(
      updateDoc(doc(as(DOC2), `clinics/${A}/file_offers/o1`), {
        status: 'accepted',
        updatedAt: 2000,
      }),
    );

    // Reset status to 'sent' for other update tests
    await seed(`clinics/${A}/file_offers/o1`, offerData());

    // Sender (A) can cancel
    await assertSucceeds(
      updateDoc(doc(doctor(A), `clinics/${A}/file_offers/o1`), {
        status: 'cancelled',
        updatedAt: 2000,
      }),
    );

    // Reset status
    await seed(`clinics/${A}/file_offers/o1`, offerData());

    // Tampering with other fields is forbidden
    await assertFails(
      updateDoc(doc(as(DOC2), `clinics/${A}/file_offers/o1`), {
        status: 'accepted',
        sizeBytes: 9999,
      }),
    );

    // Third party cannot update
    await assertFails(
      updateDoc(doc(doctor(B), `clinics/${A}/file_offers/o1`), {
        status: 'declined',
      }),
    );

    // Deleting offer is forbidden
    await assertFails(deleteDoc(doc(doctor(A), `clinics/${A}/file_offers/o1`)));
    await assertFails(deleteDoc(doc(as(DOC2), `clinics/${A}/file_offers/o1`)));
  });

  it('devices: members register devices, clinical members discover, owner updates/deletes, cert immutable', async () => {
    const validCertSha = 'd'.repeat(64);
    const deviceData = (extra = {}) => ({
      uid: DOC2,
      name: "Dr Mehta's Pixel",
      platform: 'android',
      certPem: '-----BEGIN CERTIFICATE-----\n...\n-----END CERTIFICATE-----',
      certSha256: validCertSha,
      lan: { ips: ['192.168.1.50'], port: 47811, updatedAt: 1000 },
      createdAt: 1000,
      lastSeenAt: 1000,
      ...extra,
    });

    // 1. Member (DOC2) registers their device
    await assertSucceeds(
      setDoc(doc(as(DOC2), `clinics/${A}/devices/dev1`), deviceData()),
    );

    // 2. Cannot register a device for another user
    await assertFails(
      setDoc(doc(as(DOC2), `clinics/${A}/devices/dev2`), deviceData({ uid: A })),
    );

    // 3. Clinical members (A, DOC2) can discover devices
    await assertSucceeds(getDoc(doc(doctor(A), `clinics/${A}/devices/dev1`)));
    await assertSucceeds(getDoc(doc(as(DOC2), `clinics/${A}/devices/dev1`)));

    // Receptionist (non-clinical) and stranger cannot discover
    await assertFails(getDoc(doc(as(RECEP), `clinics/${A}/devices/dev1`)));
    await assertFails(getDoc(doc(doctor(B), `clinics/${A}/devices/dev1`)));

    // 4. Owner updates LAN info and name
    await assertSucceeds(
      updateDoc(doc(as(DOC2), `clinics/${A}/devices/dev1`), {
        name: "Dr Mehta's Pixel (Updated)",
        'lan.port': 47812,
        lastSeenAt: 2000,
      }),
    );

    // 5. Changing immutable certificate fields fails
    await assertFails(
      updateDoc(doc(as(DOC2), `clinics/${A}/devices/dev1`), {
        certSha256: 'e'.repeat(64),
      }),
    );

    // 6. Another user cannot delete, but owner or admin can
    await assertFails(deleteDoc(doc(doctor(B), `clinics/${A}/devices/dev1`)));
    await assertSucceeds(deleteDoc(doc(doctor(A), `clinics/${A}/devices/dev1`))); // A is clinic owner/admin
  });
});

describe('referrals between doctors', () => {
  const SMIT = 'doctor-smit';
  const share = (extra = {}) => ({
    senderUid: A,
    senderClinicId: A,
    recipientUid: SMIT,
    status: 'sent',
    reason: 'enc:v1:x.y',
    ...extra,
  });

  it('lets exactly the sender and the recipient read a share', async () => {
    await seed('referral_shares/s1', share());
    await assertSucceeds(getDoc(doc(doctor(A), 'referral_shares/s1')));
    await assertSucceeds(getDoc(doc(doctor(SMIT), 'referral_shares/s1')));
    await assertFails(getDoc(doc(doctor(B), 'referral_shares/s1')));
    await assertFails(getDoc(doc(admin(), 'referral_shares/s1')));
    await assertFails(getDoc(doc(anonymous(), 'referral_shares/s1')));
  });

  it('keeps the sender\'s clinic team out', async () => {
    // A member of the sender's clinic with full clinical access still
    // can't read a share the owner sent: it is between two doctors.
    await seed(`clinics/${A}`, { name: 'A clinic' });
    await seed(`clinics/${A}/members/member-doc`, {
      active: true, roleId: 'doctor', perms: ['clinical.view', 'clinical.edit', 'patients.view'],
    });
    await seed('referral_shares/s1', share());
    await assertFails(getDoc(doc(doctor('member-doc'), 'referral_shares/s1')));
    await assertFails(
      getDocs(query(collection(doctor('member-doc'), 'referral_shares'),
        where('senderClinicId', '==', A))),
    );
  });

  it('lists only with a filter on your own uid', async () => {
    await seed('referral_shares/s1', share());
    await seed('referral_shares/s2', share({ senderUid: B, recipientUid: SMIT }));
    await assertSucceeds(
      getDocs(query(collection(doctor(SMIT), 'referral_shares'), where('recipientUid', '==', SMIT))),
    );
    await assertSucceeds(
      getDocs(query(collection(doctor(A), 'referral_shares'), where('senderUid', '==', A))),
    );
    // Someone else's inbox, or everything.
    await assertFails(
      getDocs(query(collection(doctor(A), 'referral_shares'), where('recipientUid', '==', SMIT))),
    );
    await assertFails(getDocs(collection(doctor(A), 'referral_shares')));
  });

  it('never lets a client write a share, not even its own', async () => {
    await seed('referral_shares/s1', share());
    await assertFails(setDoc(doc(doctor(A), 'referral_shares/s9'), share()));
    await assertFails(updateDoc(doc(doctor(SMIT), 'referral_shares/s1'), { status: 'completed' }));
    await assertFails(updateDoc(doc(doctor(A), 'referral_shares/s1'), { recipientUid: B }));
    await assertFails(deleteDoc(doc(doctor(A), 'referral_shares/s1')));
  });

  it('shows directory cards only when listed, and never takes client writes', async () => {
    await seed(`doctor_directory/${SMIT}`, { listed: true, displayName: 'Smit', searchTokens: ['sm'] });
    await seed(`doctor_directory/${B}`, { listed: false, displayName: 'B', searchTokens: [] });
    await assertSucceeds(getDoc(doc(doctor(A), `doctor_directory/${SMIT}`)));
    await assertFails(getDoc(doc(doctor(A), `doctor_directory/${B}`)));
    await assertSucceeds(getDoc(doc(doctor(B), `doctor_directory/${B}`)));
    await assertFails(getDoc(doc(anonymous(), `doctor_directory/${SMIT}`)));

    await assertSucceeds(
      getDocs(query(collection(doctor(A), 'doctor_directory'),
        where('listed', '==', true), where('searchTokens', 'array-contains', 'sm'))),
    );
    await assertFails(getDocs(collection(doctor(A), 'doctor_directory')));

    await assertFails(setDoc(doc(doctor(A), `doctor_directory/${A}`), { listed: true }));
    await assertFails(updateDoc(doc(doctor(SMIT), `doctor_directory/${SMIT}`), { handle: 'x' }));
    await assertFails(getDoc(doc(doctor(A), 'doctor_handles/smit')));
    await assertFails(setDoc(doc(doctor(A), 'doctor_handles/smit'), { uid: A }));
  });

  it('keeps device tokens private to their owner', async () => {
    const db = doctor(SMIT);
    await assertSucceeds(
      setDoc(doc(db, `users/${SMIT}/device_tokens/t1`), { token: 't1', platform: 'android' }),
    );
    await assertFails(getDoc(doc(doctor(A), `users/${SMIT}/device_tokens/t1`)));
    await assertFails(setDoc(doc(doctor(A), `users/${SMIT}/device_tokens/t2`), { token: 'x' }));
  });
});

describe('printable documents (doc_settings, doc_doctors, doc_templates, doc_counters)', () => {
  const DOC_A = 'doc-user-a';
  const DOC_B = 'doc-user-b';
  const RECEP_USER = 'recep-user';
  const ADMIN_USER = 'admin-user';

  beforeEach(async () => {
    await seed(`clinics/${A}`, { name: 'Clinic A', ownerUid: A });
    await seed(`clinics/${A}/members/${DOC_A}`, {
      active: true,
      roleId: 'doctor',
      perms: ['patients.view', 'clinical.view', 'clinical.edit', 'billing'],
      name: 'Dr. A',
    });
    await seed(`clinics/${A}/members/${DOC_B}`, {
      active: true,
      roleId: 'doctor',
      perms: ['patients.view', 'clinical.view', 'clinical.edit', 'billing'],
      name: 'Dr. B',
    });
    await seed(`clinics/${A}/members/${RECEP_USER}`, {
      active: true,
      roleId: 'receptionist',
      perms: ['patients.view', 'schedule'],
      name: 'Receptionist',
    });
    await seed(`clinics/${A}/members/${ADMIN_USER}`, {
      active: true,
      roleId: 'admin',
      perms: ['patients.view', 'settings', 'billing'],
      name: 'Admin',
    });
  });

  it('member reads doc_settings/clinic; receptionist without settings cannot write; admin with settings can write', async () => {
    await seed(`clinics/${A}/doc_settings/clinic`, { name: 'Old Clinic' });
    await assertSucceeds(getDoc(doc(as(RECEP_USER), `clinics/${A}/doc_settings/clinic`)));
    await assertSucceeds(getDoc(doc(as(DOC_A), `clinics/${A}/doc_settings/clinic`)));
    await assertFails(setDoc(doc(as(RECEP_USER), `clinics/${A}/doc_settings/clinic`), { name: 'New Clinic' }));
    await assertSucceeds(setDoc(doc(as(ADMIN_USER), `clinics/${A}/doc_settings/clinic`), { name: 'New Clinic' }));
  });

  it('doctor A writes doc_doctors/A; doctor B writes doc_doctors/A fails; owner writes doc_doctors/A fails; doctor A writes with uid: B fails', async () => {
    await assertSucceeds(setDoc(doc(as(DOC_A), `clinics/${A}/doc_doctors/${DOC_A}`), { uid: DOC_A, nameOnDocs: 'Dr. A' }));
    await assertFails(setDoc(doc(as(DOC_B), `clinics/${A}/doc_doctors/${DOC_A}`), { uid: DOC_A, nameOnDocs: 'Hacked' }));
    await assertFails(setDoc(doc(as(A), `clinics/${A}/doc_doctors/${DOC_A}`), { uid: DOC_A, nameOnDocs: 'Owner change' }));
    await assertFails(setDoc(doc(as(DOC_A), `clinics/${A}/doc_doctors/${DOC_A}`), { uid: DOC_B, nameOnDocs: 'Mismatch' }));
    await assertSucceeds(getDoc(doc(as(DOC_B), `clinics/${A}/doc_doctors/${DOC_A}`)));
  });

  it('templates: doctor creates doctor template; receptionist cannot create clinic template; admin can; cannot update another\'s; cannot change scope/ownerUid', async () => {
    await assertSucceeds(setDoc(doc(as(DOC_A), `clinics/${A}/doc_templates/t1`), {
      name: 'T1', scope: 'doctor', ownerUid: DOC_A,
    }));
    await assertFails(setDoc(doc(as(DOC_A), `clinics/${A}/doc_templates/t2`), {
      name: 'T2', scope: 'doctor', ownerUid: DOC_B,
    }));
    await assertFails(setDoc(doc(as(RECEP_USER), `clinics/${A}/doc_templates/t3`), {
      name: 'T3', scope: 'clinic', ownerUid: '',
    }));
    await assertSucceeds(setDoc(doc(as(ADMIN_USER), `clinics/${A}/doc_templates/t3`), {
      name: 'T3', scope: 'clinic', ownerUid: '',
    }));
    await assertFails(updateDoc(doc(as(DOC_B), `clinics/${A}/doc_templates/t1`), { name: 'T1 modified' }));
    await assertSucceeds(updateDoc(doc(as(DOC_A), `clinics/${A}/doc_templates/t1`), {
      name: 'T1 modified', scope: 'doctor', ownerUid: DOC_A,
    }));
    await assertFails(updateDoc(doc(as(DOC_A), `clinics/${A}/doc_templates/t1`), {
      scope: 'clinic', ownerUid: DOC_A,
    }));
    await assertFails(updateDoc(doc(as(DOC_A), `clinics/${A}/doc_templates/t1`), {
      scope: 'doctor', ownerUid: DOC_B,
    }));
  });

  it('counter: create last: 1 succeeds, last: 5 fails; update 4->5 succeeds, 4->6 fails, 4->3 fails; extra key fails; delete fails; receptionist fails', async () => {
    await assertFails(setDoc(doc(as(RECEP_USER), `clinics/${A}/doc_counters/invoice_26-27`), {
      last: 1, updatedAt: '2026-04-01',
    }));
    await assertSucceeds(setDoc(doc(as(DOC_A), `clinics/${A}/doc_counters/invoice_26-27`), {
      last: 1, updatedAt: '2026-04-01',
    }));
    await assertFails(setDoc(doc(as(DOC_A), `clinics/${A}/doc_counters/rx_26-27`), {
      last: 5, updatedAt: '2026-04-01',
    }));
    await seed(`clinics/${A}/doc_counters/invoice_26-27`, { last: 4, updatedAt: '2026-04-01' });
    await assertSucceeds(updateDoc(doc(as(DOC_A), `clinics/${A}/doc_counters/invoice_26-27`), {
      last: 5, updatedAt: '2026-04-02',
    }));
    await seed(`clinics/${A}/doc_counters/invoice_26-27`, { last: 4, updatedAt: '2026-04-01' });
    await assertFails(updateDoc(doc(as(DOC_A), `clinics/${A}/doc_counters/invoice_26-27`), {
      last: 6, updatedAt: '2026-04-02',
    }));
    await assertFails(updateDoc(doc(as(DOC_A), `clinics/${A}/doc_counters/invoice_26-27`), {
      last: 3, updatedAt: '2026-04-02',
    }));
    await assertFails(updateDoc(doc(as(DOC_A), `clinics/${A}/doc_counters/invoice_26-27`), {
      last: 5, updatedAt: '2026-04-02', extra: true,
    }));
    await assertFails(deleteDoc(doc(as(DOC_A), `clinics/${A}/doc_counters/invoice_26-27`)));
  });
});

describe('online payments', () => {
  const RECEP = 'recep-pay';
  const NURSE = 'nurse-pay';
  const request = `clinics/${A}/payment_requests/p1`;

  beforeEach(async () => {
    await seed(`clinics/${A}`, { name: 'Clinic A' });
    await seed(`clinics/${A}/members/${RECEP}`, { active: true, roleId: 'receptionist', perms: ['billing'] });
    await seed(`clinics/${A}/members/${NURSE}`, { active: true, roleId: 'assistant', perms: ['schedule'] });
    await seed(`clinics/${A}/private/razorpay`, { keyId: 'rzp_test_x' });
    await seed(`clinics/${A}/online_payments/razorpay`, { connected: true });
    await seed(request, { invoiceId: 'i1', amountPaise: 500, status: 'paid' });
  });

  it('keeps the keys closed and the rest read-only to billing members', async () => {
    await assertFails(getDoc(doc(as(A), `clinics/${A}/private/razorpay`)));
    for (const db of [as(A), as(RECEP)]) {
      await assertSucceeds(getDoc(doc(db, `clinics/${A}/online_payments/razorpay`)));
      await assertSucceeds(getDoc(doc(db, request)));
      await assertSucceeds(getDocs(query(
        collection(db, `clinics/${A}/payment_requests`), where('invoiceId', '==', 'i1'))));
    }
    for (const db of [as(NURSE), as(B), admin(), anonymous()]) {
      await assertFails(getDoc(doc(db, `clinics/${A}/online_payments/razorpay`)));
      await assertFails(getDoc(doc(db, request)));
    }
    await assertFails(setDoc(doc(as(A), `clinics/${A}/online_payments/razorpay`), { connected: true }));
    await assertFails(setDoc(doc(as(A), `clinics/${A}/payment_requests/p2`), { status: 'paid' }));
    await assertFails(deleteDoc(doc(as(A), request)));
  });

  it('lets a paid request be marked applied, once, and nothing else', async () => {
    const db = as(RECEP);
    const by = `${RECEP}/run1`;
    const mark = { applied: true, appliedBy: by, appliedAt: serverTimestamp() };
    await assertFails(updateDoc(doc(as(NURSE), request), { applied: true }));
    await assertFails(updateDoc(doc(db, request), { ...mark, amountPaise: 1 }));
    await assertFails(updateDoc(doc(db, request), { status: 'cancelled' }));
    await assertFails(updateDoc(doc(db, request), { ...mark, applied: 'yes' }));
    await assertFails(updateDoc(doc(db, request), { ...mark, paidBefore: 'none' }));
    // First a claim (who is applying it, and what the bill had), then done.
    await assertSucceeds(updateDoc(doc(db, request),
      { appliedBy: by, appliedAt: serverTimestamp(), paidBefore: 0 }));
    await assertSucceeds(updateDoc(doc(db, request), mark));
    await assertFails(updateDoc(doc(db, request), mark));
    await assertFails(updateDoc(doc(db, request), { applied: false }));
  });

  it('refuses to mark a request that is not paid', async () => {
    for (const status of ['waiting', 'cancelled', 'expired']) {
      await seed(request, { invoiceId: 'i1', amountPaise: 500, status });
      await assertFails(updateDoc(doc(as(A), request), { applied: true }));
    }
  });
});

describe('DigiLocker', () => {
  const RECEP = 'recep-dl';
  const RECEP2 = 'recep2-dl';
  const NURSE = 'nurse-dl';
  const request = `clinics/${A}/digilocker_requests/s1`;
  const received = { status: 'received', createdBy: RECEP, profile: { name: 'Asha' } };

  beforeEach(async () => {
    await seed(`clinics/${A}`, { name: 'Clinic A' });
    for (const uid of [RECEP, RECEP2]) {
      await seed(`clinics/${A}/members/${uid}`,
        { active: true, roleId: 'receptionist', perms: ['patients.view', 'patients.edit'] });
    }
    await seed(`clinics/${A}/members/${NURSE}`,
      { active: true, roleId: 'assistant', perms: ['patients.view'] });
    await seed(request, received);
    await seed('server_config/digilocker', { clientSecret: 'x', enabled: true });
    await seed('app_config/digilocker', { enabled: true });
    await seed('digilocker_sessions/s1', { clinicId: A, uid: RECEP });
  });

  it('shows a request only to whoever started it, who may only delete it', async () => {
    const db = as(RECEP);
    for (const other of [as(A), as(RECEP2), as(NURSE), as(B), admin(), anonymous()]) {
      await assertFails(getDoc(doc(other, request)));
      await assertFails(deleteDoc(doc(other, request)));
    }
    await assertSucceeds(getDoc(doc(db, request)));
    await assertFails(updateDoc(doc(db, request), { status: 'waiting' }));
    await assertFails(setDoc(doc(db, `clinics/${A}/digilocker_requests/s2`), received));
    await assertSucceeds(deleteDoc(doc(db, request)));
    // Gone: still not an error for the desk that was listening.
    await assertSucceeds(getDoc(doc(db, request)));
  });

  it('closes a request to its starter once they may not edit patients', async () => {
    await seed(`clinics/${A}/members/${RECEP}`,
      { active: true, roleId: 'receptionist', perms: ['patients.view'] });
    await assertFails(getDoc(doc(as(RECEP), request)));
    await assertFails(deleteDoc(doc(as(RECEP), request)));
  });

  it('keeps credentials and sessions closed, and the flag read-only', async () => {
    for (const db of [as(A), as(RECEP), admin(), anonymous()]) {
      await assertFails(getDoc(doc(db, 'server_config/digilocker')));
      await assertFails(setDoc(doc(db, 'server_config/digilocker'), { enabled: false }));
      await assertFails(getDoc(doc(db, 'digilocker_sessions/s1')));
      await assertFails(setDoc(doc(db, 'app_config/digilocker'), { enabled: false }));
    }
    await assertSucceeds(getDoc(doc(as(RECEP), 'app_config/digilocker')));
    await assertFails(getDoc(doc(anonymous(), 'app_config/digilocker')));
  });
});
