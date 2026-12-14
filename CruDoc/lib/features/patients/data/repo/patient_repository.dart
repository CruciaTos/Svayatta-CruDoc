import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:uuid/uuid.dart';

import 'package:doctor_management_app/core/services/encryption_key_manager.dart';
import 'package:doctor_management_app/core/errors/patient_exceptions.dart';
import 'package:doctor_management_app/core/services/field_cipher.dart';
import 'package:doctor_management_app/core/services/firestore_sync_service.dart';
import 'package:doctor_management_app/features/patients/data/models/patient.dart';
import 'package:doctor_management_app/features/patients/data/services/patient_local_service.dart';
import 'package:doctor_management_app/core/clinic/clinic_session.dart';

/// Clean API the presentation layer talks to for anything patient-related.
///
/// Reads and writes go through SQLite on mobile, and directly through Cloud Firestore
/// on Web to ensure Web & Mobile stay 100% connected with identical live data.
class PatientRepository {
  PatientRepository({
    PatientLocalService? localService,
    FirestoreSyncService? syncService,
  }) : _localService = localService ?? PatientLocalService(),
       _syncService = syncService ?? FirestoreSyncService.instance;

  final PatientLocalService _localService;
  final FirestoreSyncService _syncService;

  /// The signed-in doctor's UID. Every patient read/write is scoped to
  /// this — without it, the Web branch below (which talks to Firestore
  /// directly) would read and write every doctor's shared `patients`
  /// collection instead of just this doctor's own data.
  String get _currentDoctorId {
    final uid = ClinicSession.instance.tenantId;
    if (uid != null && uid.isNotEmpty) return uid;
    if (!kIsWeb) return 'doc_omr';
    throw StateError('No signed-in doctor — cannot access patient data.');
  }

  /// Encrypts the free-text PHI fields of a patient map before it leaves
  /// the device for Firestore. Structural fields (ids, dates, flags,
  /// `doctorId`) are left as-is so Firestore can still query/sort on them.
  Map<String, dynamic> _encryptedForFirestore(Map<String, dynamic> map) {
    final out = Map<String, dynamic>.from(map);
    if (out.containsKey('firstName')) {
      out['firstName'] = FieldCipher.encrypt(out['firstName'] as String?);
    }
    if (out.containsKey('lastName')) {
      out['lastName'] = FieldCipher.encrypt(out['lastName'] as String?);
    }
    if (out.containsKey('phone')) {
      out['phone'] = FieldCipher.encrypt(out['phone'] as String?);
    }
    if (out.containsKey('email')) {
      out['email'] = out['email'] as String? ?? '';
    }
    if (out.containsKey('diagnosis')) {
      if (out['diagnosis'] is List) {
        out['diagnosis'] = (out['diagnosis'] as List)
            .map((d) => FieldCipher.encrypt(d.toString()))
            .toList();
      } else if (out['diagnosis'] is String) {
        out['diagnosis'] = FieldCipher.encrypt(out['diagnosis'] as String?);
      }
    }
    if (out.containsKey('notes')) {
      out['notes'] = FieldCipher.encrypt(out['notes'] as String?);
    }
    if (out.containsKey('oldId')) {
      out['oldId'] = FieldCipher.encrypt(out['oldId'] as String?);
    }
    if (out.containsKey('address')) {
      out['address'] = FieldCipher.encrypt(out['address'] as String?);
    }
    if (out.containsKey('abhaNumber')) {
      out['abhaNumber'] = FieldCipher.encrypt(out['abhaNumber'] as String?);
    }
    if (out.containsKey('abhaAddress')) {
      out['abhaAddress'] = FieldCipher.encrypt(out['abhaAddress'] as String?);
    }
    if (out.containsKey('abhaVerifiedAt') && out['abhaVerifiedAt'] is DateTime) {
      out['abhaVerifiedAt'] = Timestamp.fromDate(
        out['abhaVerifiedAt'] as DateTime,
      );
    }
    if (out.containsKey('aadhaarLast4')) {
      out['aadhaarLast4'] = FieldCipher.encrypt(out['aadhaarLast4'] as String?);
    }
    if (out['aadhaarConsentAt'] is DateTime) {
      out['aadhaarConsentAt'] = Timestamp.fromDate(
        out['aadhaarConsentAt'] as DateTime,
      );
    }
    return out;
  }

  Map<String, dynamic> _decryptedFromFirestore(Map<String, dynamic> map) {
    final out = Map<String, dynamic>.from(map);
    if (out['firstName'] is String) {
      out['firstName'] = FieldCipher.decrypt(out['firstName'] as String);
    }
    if (out['lastName'] is String) {
      out['lastName'] = FieldCipher.decrypt(out['lastName'] as String);
    }
    if (out['phone'] is String) {
      out['phone'] = FieldCipher.decrypt(out['phone'] as String);
    }
    // email is stored in plaintext — no decryption needed
    if (out['diagnosis'] is String) {
      out['diagnosis'] = FieldCipher.decrypt(out['diagnosis'] as String);
    } else if (out['diagnosis'] is List) {
      out['diagnosis'] = (out['diagnosis'] as List)
          .map((d) => FieldCipher.decrypt(d.toString()))
          .toList();
    }
    if (out['notes'] is String) {
      out['notes'] = FieldCipher.decrypt(out['notes'] as String);
    }
    if (out['oldId'] is String) {
      out['oldId'] = FieldCipher.decrypt(out['oldId'] as String);
    }
    if (out['address'] is String) {
      out['address'] = FieldCipher.decrypt(out['address'] as String);
    }
    if (out['abhaNumber'] is String) {
      out['abhaNumber'] = FieldCipher.decrypt(out['abhaNumber'] as String);
    }
    if (out['abhaAddress'] is String) {
      out['abhaAddress'] = FieldCipher.decrypt(out['abhaAddress'] as String);
    }
    if (out['aadhaarLast4'] is String) {
      out['aadhaarLast4'] = FieldCipher.decrypt(out['aadhaarLast4'] as String);
    }
    return out;
  }

  /// Who a new patient is assigned to.
  ///
  /// A doctor confined to their own patients gets the patient they register:
  /// otherwise it would be unassigned, so absent from their own patient list
  /// the moment it synced. Anyone else starts it unassigned (the front desk
  /// assigns afterwards, through assignPatient). The rules allow a client
  /// exactly these two values on create — nobody, or itself.
  static List<String> _initialAssignment(Patient patient) {
    final access = ClinicSession.instance.access;
    if (access != null && access.scopedToAssignedPatients) {
      return [access.uid];
    }
    return const [];
  }

  /// Creates a new patient and returns the newly assigned patient id.
  Future<String> createPatient(Patient patient) async {
    _validate(patient);

    final now = DateTime.now();
    final id = patient.id.trim().isEmpty ? const Uuid().v4() : patient.id;
    final patientWithId = Patient(
      id: id,
      doctorId: _currentDoctorId,
      firstName: patient.firstName,
      lastName: patient.lastName,
      phone: patient.phone,
      email: patient.email,
      gender: patient.gender,
      dateOfBirth: patient.dateOfBirth,
      diagnosis: patient.diagnosis,
      notes: patient.notes,
      oldId: patient.oldId,
      address: patient.address,
      addressLat: patient.addressLat,
      addressLng: patient.addressLng,
      abhaNumber: patient.abhaNumber,
      abhaAddress: patient.abhaAddress,
      abhaVerifiedAt: patient.abhaVerifiedAt,
      aadhaarLast4: patient.aadhaarLast4,
      aadhaarConsentAt: patient.aadhaarConsentAt,
      packageBalance: patient.packageBalance,
      isArchived: patient.isArchived,
      createdAt: now,
      updatedAt: now,
      assignedDoctorUids: _initialAssignment(patient),
    );

    if (kIsWeb) {
      if (!FieldCipher.isReady) {
        await EncryptionKeyManager.instance.loadForDoctor(_currentDoctorId);
      }
      await FirebaseFirestore.instance
          .collection('patients')
          .doc(id)
          .set(_encryptedForFirestore(patientWithId.toMap()));
      return id;
    }

    await _localService.upsertPatient(patientWithId);
    unawaited(_syncService.triggerPostWriteSync());
    return id;
  }

  /// Updates an existing patient's fields.
  Future<void> updatePatient(
    String patientId,
    Map<String, dynamic> data,
  ) async {
    if (data.containsKey('firstName')) {
      final firstName = data['firstName'] as String? ?? '';
      if (firstName.trim().isEmpty) {
        throw const PatientValidationException('First name cannot be empty.');
      }
    }

    final localData = Map<String, dynamic>.from(data)
      ..['updatedAt'] = DateTime.now()
      // doctorId is set once at creation and must never change on update.
      ..remove('doctorId');
    if (localData.containsKey('aadhaarLast4')) {
      final last4 = localData['aadhaarLast4'] as String? ?? '';
      if (last4.isEmpty) {
        localData['aadhaarLast4'] = '';
        localData['aadhaarConsentAt'] = null;
      } else {
        _validateAadhaar(last4, localData['aadhaarConsentAt']);
      }
    }
    // Someone without clinical access never sees the real notes and
    // conditions, so whatever their form holds for them would overwrite
    // the patient's (see ClinicSession.holdsClinicalFields).
    if (!ClinicSession.instance.holdsClinicalFields) {
      localData
        ..remove('diagnosis')
        ..remove('notes');
    }

    if (kIsWeb) {
      if (!FieldCipher.isReady) {
        await EncryptionKeyManager.instance.loadForDoctor(_currentDoctorId);
      }
      await FirebaseFirestore.instance
          .collection('patients')
          .doc(patientId)
          .update(_encryptedForFirestore(localData));
      return;
    }

    await _localService.updatePatient(patientId, localData);
    unawaited(_syncService.triggerPostWriteSync());
  }

  /// Saves the doctor's free-form note for a patient.
  Future<void> updateDoctorsNote(String patientId, String note) {
    return updatePatient(patientId, {'notes': note.trim()});
  }

  /// Soft-deletes a patient locally, then mirrors the existing Firestore delete.
  Future<void> deletePatient(String patientId) async {
    if (kIsWeb) {
      await FirebaseFirestore.instance
          .collection('patients')
          .doc(patientId)
          .update({
            'isArchived': true,
            'updatedAt': FieldValue.serverTimestamp(),
          });
      return;
    }
    await _localService.softDeletePatient(patientId);
    unawaited(_syncService.triggerPostWriteSync());
  }

  /// Fetches a single patient by id.
  Future<Patient?> getPatient(String patientId) async {
    if (kIsWeb) {
      final user = FirebaseAuth.instance.currentUser;
      if (user == null || user.uid.isEmpty) return null;
      if (!FieldCipher.isReady) {
        await EncryptionKeyManager.instance.loadForDoctor(
          ClinicSession.instance.access?.clinicId ?? user.uid,
        );
      }
      final doc = await FirebaseFirestore.instance
          .collection('patients')
          .doc(patientId)
          .get();
      if (!doc.exists || doc.data() == null) return null;
      return Patient.fromMap(_decryptedFromFirestore(doc.data()!), id: doc.id);
    }
    final local = await _localService.getPatient(patientId);
    if (local != null) return local;

    // Fallback: If not found in local SQLite, query Firestore directly and cache locally
    try {
      final user = FirebaseAuth.instance.currentUser;
      if (user != null && user.uid.isNotEmpty) {
        if (!FieldCipher.isReady) {
          await EncryptionKeyManager.instance.loadForDoctor(
            ClinicSession.instance.access?.clinicId ?? user.uid,
          );
        }
        final doc = await FirebaseFirestore.instance
            .collection('patients')
            .doc(patientId)
            .get();
        if (doc.exists && doc.data() != null) {
          final p = Patient.fromMap(
            _decryptedFromFirestore(doc.data()!),
            id: doc.id,
          );
          // Mark it as having come from the server: without a lastSyncedAt a
          // later edit would be taken for this device's own first upload.
          await _localService.upsertPatient(
            p,
            syncStatus: 'synced',
            lastSyncedAt: DateTime.now().millisecondsSinceEpoch,
          );
          return p;
        }
      }
    } catch (_) {}

    return null;
  }

  /// Streams the live list of active (non-archived) patients.
  ///
  /// The [encryptionKey] should be provided by the caller (e.g. a
  /// FutureProvider that loads the key once). When provided, this method
  /// will not await key-loading and will synchronously map snapshots.
  Stream<List<Patient>> watchPatients({String? encryptionKey}) async* {
    if (kIsWeb) {
      final user = FirebaseAuth.instance.currentUser;
      if (user == null || user.uid.isEmpty) {
        yield const [];
        return;
      }

      // If a key was passed in, assume caller has loaded it and FieldCipher
      // is ready. If not, attempt to load as a fallback.
      if (encryptionKey == null && !FieldCipher.isReady) {
        await EncryptionKeyManager.instance.loadForDoctor(
          ClinicSession.instance.access?.clinicId ?? user.uid,
        );
      }

      // Now yield from the Firestore snapshot stream and do synchronous
      // mapping/decryption using FieldCipher which relies on the loaded key.
      yield* _scopedPatientQuery(user.uid)
          .snapshots()
          .map((snapshot) {
            final list = snapshot.docs
                .map(
                  (doc) => Patient.fromMap(
                    _decryptedFromFirestore(doc.data()),
                    id: doc.id,
                  ),
                )
                .where((p) => !p.isArchived)
                .toList();
            list.sort((a, b) => b.createdAt.compareTo(a.createdAt));
            return list;
          });
    } else {
      // Mobile: stream from local database.
      yield* _localService.watchPatients();
    }
  }

  /// The clinic's patients, narrowed to the signed-in person's own when the
  /// clinic scopes its doctors to the patients they treat.
  ///
  /// The narrowing is not cosmetic: a rule for a query is satisfied from the
  /// query's own filters, so without `array-contains` here the rules refuse
  /// the read outright rather than returning a subset. See
  /// `patientScopeAllowsList` in firestore.rules.
  Query<Map<String, dynamic>> _scopedPatientQuery(String fallbackUid) {
    final access = ClinicSession.instance.access;
    final query = FirebaseFirestore.instance
        .collection('patients')
        .where('doctorId', isEqualTo: access?.clinicId ?? fallbackUid);
    if (access != null && access.scopedToAssignedPatients) {
      return query.where(
        'assignedDoctorUids',
        arrayContains: access.uid,
      );
    }
    return query;
  }

  /// Fetches all active patients once.
  Future<List<Patient>> getAllPatients() async {
    return watchPatients().first;
  }

  /// Searches patients by name, phone, or exact patient id.
  Future<List<Patient>> searchPatients(
    String query, {
    bool includeArchived = true,
  }) async {
    final cleanQuery = query.trim().toLowerCase();
    if (cleanQuery.isEmpty) return const [];

    if (kIsWeb) {
      final user = FirebaseAuth.instance.currentUser;
      if (user == null || user.uid.isEmpty) return const [];
      if (!FieldCipher.isReady) {
        await EncryptionKeyManager.instance.loadForDoctor(
          ClinicSession.instance.access?.clinicId ?? user.uid,
        );
      }
      final snap = await _scopedPatientQuery(user.uid).get();

      final list = snap.docs
          .map(
            (doc) => Patient.fromMap(
              _decryptedFromFirestore(doc.data()),
              id: doc.id,
            ),
          )
          .where((p) => includeArchived || !p.isArchived)
          .where((p) {
            final nameMatch = p.fullName.toLowerCase().contains(cleanQuery);
            final phoneMatch = p.phone.toLowerCase().contains(cleanQuery);
            final diagMatch = p.diagnosisDisplay.toLowerCase().contains(
              cleanQuery,
            );
            final idMatch = p.id.toLowerCase() == cleanQuery;
            return nameMatch ||
                phoneMatch ||
                diagMatch ||
                idMatch ||
                p.matchesAbha(cleanQuery);
          })
          .toList();

      list.sort((a, b) => b.createdAt.compareTo(a.createdAt));
      return list;
    }

    return _localService.searchPatients(
      query,
      includeArchived: includeArchived,
    );
  }

  void _validate(Patient patient) {
    if (patient.firstName.trim().isEmpty) {
      throw const PatientValidationException('First name cannot be empty.');
    }
    if (patient.aadhaarLast4.isNotEmpty) {
      _validateAadhaar(patient.aadhaarLast4, patient.aadhaarConsentAt);
    }
  }

  /// The message never repeats the value.
  void _validateAadhaar(String last4, Object? consentAt) {
    if (Patient.validAadhaarLast4(last4).isEmpty) {
      throw const PatientValidationException(
        'Enter only the last 4 Aadhaar digits.',
      );
    }
    if (consentAt is! DateTime) {
      throw const PatientValidationException(
        'Patient consent is needed to store Aadhaar digits.',
      );
    }
  }
}
