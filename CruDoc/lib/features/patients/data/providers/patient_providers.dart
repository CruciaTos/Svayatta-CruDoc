import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart' as riverpod_legacy;

import 'package:doctor_management_app/core/services/auth_providers.dart';
import 'package:doctor_management_app/core/utils/search_normalisation.dart';
import 'package:doctor_management_app/features/appointments/data/model/visits_model.dart';
import 'package:doctor_management_app/features/appointments/data/providers/visit_providers.dart';
import 'package:doctor_management_app/features/patients/data/models/patient.dart';
import 'package:doctor_management_app/features/patients/data/repo/patient_repository.dart';
import 'package:doctor_management_app/core/services/encryption_key_manager.dart';
import 'package:doctor_management_app/core/clinic/clinic_session.dart';

final patientRepositoryProvider = Provider<PatientRepository>(
  (ref) => PatientRepository(),
);

/// Loads the doctor's encryption key once. Consumers can watch this
/// FutureProvider and react to loading/error/data states before
/// subscribing to the live Firestore stream.
final encryptionKeyProvider = FutureProvider<String>((ref) async {
  final user = ref.watch(authStateProvider).value;
  if (user == null || user.uid.isEmpty) {
    throw StateError('No signed-in doctor — cannot load encryption key.');
  }
  final clinicId = ref.watch(clinicAccessProvider).value?.clinicId;
  await EncryptionKeyManager.instance.loadForDoctor(clinicId ?? user.uid);
  final key = EncryptionKeyManager.instance.currentKey;
  if (key == null) throw StateError('Failed to load encryption key.');
  return base64Encode(key.bytes);
});

final patientsStreamProvider = StreamProvider<List<Patient>>((ref) {
  // Keep stream registration reactive to auth and clinic changes.
  ref.watch(authStateProvider);
  ref.watch(clinicAccessProvider);

  final keyAsync = ref.watch(encryptionKeyProvider);

  return keyAsync.when(
    data: (keyBase64) {
      // Pass loaded key into the repository so it can map/decrypt snapshots synchronously.
      return ref
          .watch(patientRepositoryProvider)
          .watchPatients(encryptionKey: keyBase64);
    },
    loading: () {
      // While key is loading, return an empty stream; the provider will be in loading state.
      return const Stream<List<Patient>>.empty();
    },
    error: (e, s) {
      final controller = StreamController<List<Patient>>();
      controller.addError(e, s);
      controller.close();
      return controller.stream;
    },
  );
});

final searchQueryProvider = riverpod_legacy.StateProvider<String>((ref) => '');

final filteredPatientsProvider = Provider<AsyncValue<List<Patient>>>((ref) {
  final patientsAsync = ref.watch(patientsStreamProvider);
  final query = ref.watch(searchQueryProvider).trim();

  if (query.isEmpty) return patientsAsync;

  final normalizedQuery = normalizeForSearch(query);
  final normalizedPhoneQuery = normalizePhoneDigits(query);
  final canMatchPhone = normalizedPhoneQuery.isNotEmpty;

  return patientsAsync.whenData((patients) {
    return patients.where((patient) {
      final nameMatch = normalizeForSearch(
        patient.fullName,
      ).contains(normalizedQuery);
      final phoneMatch =
          canMatchPhone &&
          normalizePhoneDigits(patient.phone).contains(normalizedPhoneQuery);
      final diagnosisMatch = normalizeForSearch(
        patient.diagnosisDisplay,
      ).contains(normalizedQuery);

      return nameMatch ||
          phoneMatch ||
          diagnosisMatch ||
          patient.matchesAbha(query);
    }).toList();
  });
});

/// A patient paired with one of their visits — used by the "Last Patient"
/// and "Upcoming Patient" summary cards.
typedef PatientVisit = ({Patient patient, Visit visit});

Patient? _findPatientById(List<Patient> patients, String patientId) {
  for (final patient in patients) {
    if (patient.id == patientId) return patient;
  }
  return null;
}

/// The most recently created or updated patient, or null if no patients exist.
/// Feeds [LastPatientsCard].
final lastPatientProvider = Provider<AsyncValue<PatientVisit?>>((ref) {
  final patientsAsync = ref.watch(patientsStreamProvider);
  final lastVisitsAsync = ref.watch(lastVisitPerPatientProvider);

  return patientsAsync.when(
    loading: () => const AsyncValue.loading(),
    error: (error, stack) => AsyncValue.error(error, stack),
    data: (patients) {
      if (patients.isEmpty) return const AsyncValue.data(null);

      // Sort patients by updatedAt descending to get the newest patient added
      final sortedPatients = List<Patient>.from(patients)
        ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));

      final newestPatient = sortedPatients.first;

      return lastVisitsAsync.when(
        loading: () => AsyncValue.data((
          patient: newestPatient,
          visit: Visit(
            id: '',
            patientId: newestPatient.id,
            scheduledStart: newestPatient.updatedAt,
            durationMinutes: 30,
            address: '',
            status: VisitStatus.scheduled,
            createdAt: newestPatient.createdAt,
            updatedAt: newestPatient.updatedAt,
          ),
        )),
        error: (_, _) => AsyncValue.data((
          patient: newestPatient,
          visit: Visit(
            id: '',
            patientId: newestPatient.id,
            scheduledStart: newestPatient.updatedAt,
            durationMinutes: 30,
            address: '',
            status: VisitStatus.scheduled,
            createdAt: newestPatient.createdAt,
            updatedAt: newestPatient.updatedAt,
          ),
        )),
        data: (lastVisits) {
          final patientVisit = lastVisits[newestPatient.id];
          final visitToUse =
              patientVisit ??
              Visit(
                id: '',
                patientId: newestPatient.id,
                scheduledStart: newestPatient.updatedAt,
                durationMinutes: 30,
                address: '',
                status: VisitStatus.scheduled,
                createdAt: newestPatient.createdAt,
                updatedAt: newestPatient.updatedAt,
              );

          return AsyncValue.data((patient: newestPatient, visit: visitToUse));
        },
      );
    },
  );
});

/// The patient from the earliest upcoming scheduled visit, or null if
/// nothing is scheduled. Feeds [UpcomingPatientCard].
final upcomingPatientProvider = Provider<AsyncValue<PatientVisit?>>((ref) {
  final patientsAsync = ref.watch(patientsStreamProvider);
  final upcomingAsync = ref.watch(upcomingVisitsProvider);

  return patientsAsync.when(
    loading: () => const AsyncValue.loading(),
    error: (error, stack) => AsyncValue.error(error, stack),
    data: (patients) => upcomingAsync.when(
      loading: () => const AsyncValue.loading(),
      error: (error, stack) => AsyncValue.error(error, stack),
      data: (upcoming) {
        if (upcoming.isEmpty) return const AsyncValue.data(null);

        final nextVisit = upcoming.first; // already ordered soonest-first
        final patient = _findPatientById(patients, nextVisit.patientId);
        if (patient == null) return const AsyncValue.data(null);

        return AsyncValue.data((patient: patient, visit: nextVisit));
      },
    ),
  );
});
