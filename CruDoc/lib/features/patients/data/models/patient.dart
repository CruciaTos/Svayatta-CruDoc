import 'package:doctor_management_app/features/patients/domain/patient_completeness.dart';
import 'dart:convert';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart' show listEquals;

/// Core Patient data model.
///
/// Represents a single patient document stored in the `patients`
/// Firestore collection. Kept as a plain, hand-written model (no
/// freezed/json_serializable) to match the rest of the app's
/// current simplicity — this can be migrated to freezed later if
/// the project adopts it more broadly.
class Patient {
  final String id;

  /// UID of the doctor this patient belongs to. Every read/write of this
  /// model must be scoped to the signed-in doctor's UID — see
  /// PatientRepository and FirestoreSyncService for where that's enforced.
  final String doctorId;
  final String firstName;
  final String lastName;
  final String phone;
  final String email;
  final String gender;
  final DateTime dateOfBirth;

  /// Up to [maxDiagnoses] distinct diagnoses for this patient.
  final List<String> diagnosis;

  /// Free-form clinical note the doctor can attach to this patient,
  /// edited from the patient details screen.
  final String notes;

  /// The patient's id in whatever software the clinic used before CruDoc,
  /// as captured by the patient import. Kept as its own field (rather than a
  /// line inside [notes]) so imported visit history and case data can be
  /// matched back to the right patient reliably. Empty for a patient added
  /// in CruDoc itself.
  final String oldId;

  /// Home address, optional. Either typed text or a Google Maps link.
  final String address;

  /// The map pin for [address], when known (picked from a suggestion or
  /// read from a pasted Maps link).
  final double? addressLat;
  final double? addressLng;
  final String abhaNumber;
  final String abhaAddress;
  final DateTime? abhaVerifiedAt;

  /// Only ever the last 4 digits, kept with the patient's consent. A full
  /// Aadhaar number is never accepted or stored, and this never goes to AI,
  /// payments or documents.
  final String aadhaarLast4;
  final DateTime? aadhaarConsentAt;

  final double packageBalance;
  final bool isArchived;
  final DateTime createdAt;
  final DateTime updatedAt;

  /// The doctors treating this patient, in a clinic that scopes its doctors
  /// to the patients they treat (`clinics/{id}.clinicalAccessScope` set to
  /// `'assigned'`). Empty means nobody in particular: the patient stays
  /// readable by every doctor, so a walk-in just registered at the desk is
  /// never invisible to the person about to see them.
  ///
  /// Ignored entirely in a clinic-wide clinic, which is the default.
  /// Enforced by firestore.rules; see `patientScopeAllowsGet`.
  final List<String> assignedDoctorUids;

  /// A patient may have at most this many diagnoses recorded.
  static const int maxDiagnoses = 4;

  const Patient({
    required this.id,
    this.doctorId = '',
    required this.firstName,
    required this.lastName,
    required this.phone,
    this.email = '',
    required this.gender,
    required this.dateOfBirth,
    required this.diagnosis,
    this.notes = '',
    this.oldId = '',
    this.address = '',
    this.addressLat,
    this.addressLng,
    this.abhaNumber = '',
    this.abhaAddress = '',
    this.abhaVerifiedAt,
    this.aadhaarLast4 = '',
    this.aadhaarConsentAt,
    required this.packageBalance,
    required this.isArchived,
    required this.createdAt,
    required this.updatedAt,
    this.assignedDoctorUids = const [],
  });

  /// Convenience getter for display purposes.
  String get fullName => '$firstName $lastName';

  /// Comma-separated diagnoses, for single-line UI contexts (list rows,
  /// cards) that don't have room to render one pill per diagnosis.
  String get diagnosisDisplay => diagnosis.join(', ');

  /// [value] when it is exactly 4 digits, else ''.
  static String validAadhaarLast4(Object? value) =>
      value is String && RegExp(r'^\d{4}$').hasMatch(value) ? value : '';

  /// Whether a search for [query] hits this patient's ABHA number (4 or more
  /// of its digits) or ABHA address.
  bool matchesAbha(String query) {
    final q = query.trim().toLowerCase();
    if (q.length >= 3 && abhaAddress.toLowerCase().contains(q)) return true;
    if (!RegExp(r'^[\d\s-]+$').hasMatch(q)) return false;
    final digits = q.replaceAll(RegExp(r'\D'), '');
    return digits.length >= 4 &&
        abhaNumber.replaceAll(RegExp(r'\D'), '').contains(digits);
  }

  /// The date of birth, or null when not known (see [dobIsPlaceholder]).
  DateTime? get knownDateOfBirth => dobIsPlaceholder(this) ? null : dateOfBirth;

  /// Current age in years; null when the date of birth is not known.
  int? get age {
    if (dobIsPlaceholder(this)) return null;
    final today = DateTime.now();
    var years = today.year - dateOfBirth.year;
    final hasHadBirthdayThisYear =
        today.month > dateOfBirth.month ||
        (today.month == dateOfBirth.month && today.day >= dateOfBirth.day);

    if (!hasHadBirthdayThisYear) years--;
    return years < 0 ? 0 : years;
  }

  /// Builds a [Patient] from a Firestore document snapshot.
  factory Patient.fromFirestore(DocumentSnapshot<Map<String, dynamic>> doc) {
    final data = doc.data() ?? <String, dynamic>{};
    return Patient.fromMap(data, id: doc.id);
  }

  /// Builds a [Patient] from a raw map (e.g. Firestore data payload).
  factory Patient.fromMap(Map<String, dynamic> map, {required String id}) {
    return Patient(
      id: id,
      doctorId: map['doctorId'] as String? ?? '',
      firstName: map['firstName'] as String? ?? '',
      lastName: map['lastName'] as String? ?? '',
      phone: map['phone'] as String? ?? '',
      email: map['email'] as String? ?? '',
      gender: map['gender'] as String? ?? '',
      dateOfBirth: _timestampToDate(map['dateOfBirth']),
      diagnosis: diagnosisFromStored(map['diagnosis']),
      notes: map['notes'] as String? ?? '',
      oldId: map['oldId'] as String? ?? '',
      address: map['address'] as String? ?? '',
      addressLat: (map['addressLat'] as num?)?.toDouble(),
      addressLng: (map['addressLng'] as num?)?.toDouble(),
      abhaNumber: map['abhaNumber'] as String? ?? '',
      abhaAddress: map['abhaAddress'] as String? ?? '',
      abhaVerifiedAt: _nullableTimestampToDate(map['abhaVerifiedAt']),
      aadhaarLast4: validAadhaarLast4(map['aadhaarLast4']),
      aadhaarConsentAt: _nullableTimestampToDate(map['aadhaarConsentAt']),
      packageBalance: (map['packageBalance'] as num?)?.toDouble() ?? 0.0,
      isArchived: map['isArchived'] as bool? ?? false,
      createdAt: _timestampToDate(map['createdAt']),
      updatedAt: _timestampToDate(map['updatedAt']),
      assignedDoctorUids: assignedFromStored(map['assignedDoctorUids']),
    );
  }

  /// Encodes for the SQLite column, which holds a JSON array (or '' for
  /// none, so the column can stay NOT NULL with a simple default).
  static String assignedToStored(List<String> uids) {
    final cleaned = uids
        .map((u) => u.trim())
        .where((u) => u.isNotEmpty)
        .toSet()
        .toList();
    return cleaned.isEmpty ? '' : jsonEncode(cleaned);
  }

  /// Accepts a Firestore list or the JSON string SQLite holds.
  static List<String> assignedFromStored(Object? value) {
    if (value is Iterable) {
      return value
          .map((e) => e.toString().trim())
          .where((e) => e.isNotEmpty)
          .toSet()
          .toList();
    }
    if (value is String && value.trim().isNotEmpty) {
      try {
        final decoded = jsonDecode(value);
        if (decoded is Iterable) return assignedFromStored(decoded);
      } catch (_) {
        // Not JSON: treat it as a single uid.
        return [value.trim()];
      }
    }
    return const [];
  }

  /// Converts this [Patient] into a Firestore-writable map.
  /// The document id is not included, since it is the document key.
  Map<String, dynamic> toMap() {
    return {
      'doctorId': doctorId,
      'firstName': firstName,
      'lastName': lastName,
      'phone': phone,
      'email': email,
      'gender': gender,
      'dateOfBirth': Timestamp.fromDate(dateOfBirth),
      'diagnosis': diagnosisToStored(diagnosis),
      'notes': notes,
      'oldId': oldId,
      'address': address,
      'addressLat': addressLat,
      'addressLng': addressLng,
      'abhaNumber': abhaNumber,
      'abhaAddress': abhaAddress,
      'abhaVerifiedAt': abhaVerifiedAt != null
          ? Timestamp.fromDate(abhaVerifiedAt!)
          : null,
      'aadhaarLast4': aadhaarLast4,
      'aadhaarConsentAt': aadhaarConsentAt != null
          ? Timestamp.fromDate(aadhaarConsentAt!)
          : null,
      'packageBalance': packageBalance,
      'isArchived': isArchived,
      'createdAt': Timestamp.fromDate(createdAt),
      'updatedAt': Timestamp.fromDate(updatedAt),
      'assignedDoctorUids': assignedDoctorUids,
    };
  }

  Patient copyWith({
    String? firstName,
    String? lastName,
    String? phone,
    String? email,
    String? gender,
    DateTime? dateOfBirth,
    List<String>? diagnosis,
    String? notes,
    String? oldId,
    String? address,
    double? addressLat,
    double? addressLng,
    String? abhaNumber,
    String? abhaAddress,
    DateTime? abhaVerifiedAt,
    String? aadhaarLast4,
    DateTime? aadhaarConsentAt,
    double? packageBalance,
    bool? isArchived,
    DateTime? createdAt,
    DateTime? updatedAt,
    List<String>? assignedDoctorUids,
  }) {
    return Patient(
      id: id,
      doctorId: doctorId,
      assignedDoctorUids: assignedDoctorUids ?? this.assignedDoctorUids,
      firstName: firstName ?? this.firstName,
      lastName: lastName ?? this.lastName,
      phone: phone ?? this.phone,
      email: email ?? this.email,
      gender: gender ?? this.gender,
      dateOfBirth: dateOfBirth ?? this.dateOfBirth,
      diagnosis: diagnosis ?? this.diagnosis,
      notes: notes ?? this.notes,
      oldId: oldId ?? this.oldId,
      address: address ?? this.address,
      addressLat: addressLat ?? this.addressLat,
      addressLng: addressLng ?? this.addressLng,
      abhaNumber: abhaNumber ?? this.abhaNumber,
      abhaAddress: abhaAddress ?? this.abhaAddress,
      abhaVerifiedAt: abhaVerifiedAt ?? this.abhaVerifiedAt,
      aadhaarLast4: aadhaarLast4 ?? this.aadhaarLast4,
      aadhaarConsentAt: aadhaarConsentAt ?? this.aadhaarConsentAt,
      packageBalance: packageBalance ?? this.packageBalance,
      isArchived: isArchived ?? this.isArchived,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }

  static DateTime _timestampToDate(dynamic value) {
    if (value is Timestamp) return value.toDate();
    if (value is DateTime) return value;
    return DateTime.now();
  }

  static DateTime? _nullableTimestampToDate(dynamic value) {
    if (value is Timestamp) return value.toDate();
    if (value is DateTime) return value;
    if (value is int) return DateTime.fromMillisecondsSinceEpoch(value);
    return null;
  }

  /// Serializes a diagnosis list into the single TEXT value stored in the
  /// `diagnosis` column/field (SQLite + Firestore both keep this as a
  /// plain string, so no schema change was needed to support multiple
  /// diagnoses). Encoded as JSON rather than a delimiter-joined string so
  /// a diagnosis containing punctuation can't be mis-split on read.
  /// Trims blanks and caps at [maxDiagnoses].
  static String diagnosisToStored(List<String> diagnoses) {
    final cleaned = diagnoses
        .map((d) => d.trim())
        .where((d) => d.isNotEmpty)
        .take(maxDiagnoses)
        .toList();
    return jsonEncode(cleaned);
  }

  /// Parses the stored `diagnosis` value back into a list. Also accepts a
  /// plain (pre-existing) string or a native list, so patients written
  /// before this field supported multiple diagnoses still load correctly.
  static List<String> diagnosisFromStored(Object? value) {
    if (value == null) return const [];

    if (value is List) {
      return value
          .map((e) => e.toString().trim())
          .where((e) => e.isNotEmpty)
          .take(maxDiagnoses)
          .toList();
    }

    final raw = (value as String? ?? '').trim();
    if (raw.isEmpty) return const [];

    if (raw.startsWith('[')) {
      try {
        final decoded = jsonDecode(raw);
        if (decoded is List) {
          return decoded
              .map((e) => e.toString().trim())
              .where((e) => e.isNotEmpty)
              .take(maxDiagnoses)
              .toList();
        }
      } catch (_) {
        // Not actually JSON — fall through and treat as a legacy
        // single-diagnosis string below.
      }
    }

    return [raw];
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is Patient &&
        other.id == id &&
        other.doctorId == doctorId &&
        other.firstName == firstName &&
        other.lastName == lastName &&
        other.phone == phone &&
        other.email == email &&
        other.gender == gender &&
        other.dateOfBirth == dateOfBirth &&
        listEquals(other.diagnosis, diagnosis) &&
        other.notes == notes &&
        other.oldId == oldId &&
        other.address == address &&
        other.addressLat == addressLat &&
        other.addressLng == addressLng &&
        other.abhaNumber == abhaNumber &&
        other.abhaAddress == abhaAddress &&
        other.abhaVerifiedAt == abhaVerifiedAt &&
        other.aadhaarLast4 == aadhaarLast4 &&
        other.aadhaarConsentAt == aadhaarConsentAt &&
        other.packageBalance == packageBalance &&
        other.isArchived == isArchived &&
        other.createdAt == createdAt &&
        other.updatedAt == updatedAt &&
        listEquals(other.assignedDoctorUids, assignedDoctorUids);
  }

  @override
  int get hashCode => Object.hashAll([
    id,
    doctorId,
    firstName,
    lastName,
    phone,
    email,
    gender,
    dateOfBirth,
    Object.hashAll(diagnosis),
    notes,
    oldId,
    address,
    addressLat,
    addressLng,
    abhaNumber,
    abhaAddress,
    abhaVerifiedAt,
    aadhaarLast4,
    aadhaarConsentAt,
    packageBalance,
    isArchived,
    createdAt,
    updatedAt,
    Object.hashAll(assignedDoctorUids),
  ]);
}
