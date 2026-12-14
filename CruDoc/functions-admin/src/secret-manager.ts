import {SecretManagerServiceClient} from "@google-cloud/secret-manager";
import * as admin from "firebase-admin";

let client: SecretManagerServiceClient | null = null;

/** Returns a lazily initialized Secret Manager client singleton. */
export function getSecretManagerClient(): SecretManagerServiceClient {
  if (!client) {
    client = new SecretManagerServiceClient();
  }
  return client;
}

/** Resolves the active GCP project ID from Firebase/Cloud Run environment. */
export function getProjectId(): string {
  const id =
    process.env.GCLOUD_PROJECT ||
    process.env.GOOGLE_CLOUD_PROJECT ||
    process.env.GCP_PROJECT ||
    process.env.FIREBASE_CONFIG_PROJECT_ID ||
    admin.app().options.projectId;
  if (!id) {
    throw new Error("Project id is unavailable; cannot address Secret Manager.");
  }
  return id;
}
