import 'dart:convert';

import 'package:cloud_firestore/cloud_firestore.dart';

import 'package:doctor_management_app/features/scribe/data/models/physio_findings.dart';

/// Status lifecycle of a consultation note produced by the AI Scribe.
enum ConsultationNoteStatus {
  /// AI has produced a draft; doctor has not yet reviewed it.
  draft,

  /// Doctor reviewed and confirmed the draft into the patient record.
  confirmed,

  /// Doctor dismissed the draft; no patient-record changes were made.
  discarded;

  String get value => name;

  static ConsultationNoteStatus fromValue(String? raw) {
    return ConsultationNoteStatus.values.firstWhere(
      (s) => s.value == raw,
      orElse: () => ConsultationNoteStatus.draft,
    );
  }
}

/// Which specialty's session a note records. Stored as a plain string so
/// older notes (written before this field existed) read back as [none].
abstract final class SessionSpecialty {
  static const none = '';
  static const homeopathy = 'homeopathy';
  static const physiotherapy = 'physiotherapy';
}

/// A medicine mentioned during a consultation, extracted by the AI.
///
/// Stored as JSON inside the `medicines` column/field — same approach
/// as [Patient.diagnosis] using JSON-in-TEXT to avoid a schema change.
class NotedMedicine {
  final String name;
  final String dosage;
  final String instructions;

  const NotedMedicine({
    required this.name,
    this.dosage = '',
    this.instructions = '',
  });

  Map<String, dynamic> toMap() => {
    'name': name,
    'dosage': dosage,
    'instructions': instructions,
  };

  factory NotedMedicine.fromMap(Map<String, dynamic> map) => NotedMedicine(
    name: map['name'] as String? ?? '',
    dosage: map['dosage'] as String? ?? '',
    instructions: map['instructions'] as String? ?? '',
  );

  static String listToStored(List<NotedMedicine> medicines) =>
      jsonEncode(medicines.map((m) => m.toMap()).toList());

  static List<NotedMedicine> listFromStored(Object? value) {
    if (value == null || (value is String && value.isEmpty)) {
      return const [];
    }
    try {
      final decoded = jsonDecode(value as String);
      if (decoded is List) {
        return decoded
            .whereType<Map<String, dynamic>>()
            .map(NotedMedicine.fromMap)
            .toList();
      }
    } catch (_) {}
    return const [];
  }
}

/// A session note: what the AI Scribe wrote from the conversation between
/// the doctor and the patient, kept in the patient's session history.
///
/// The scribe saves what the AI wrote as a [ConsultationNoteStatus.draft],
/// kept on this device only. It joins the patient's record (the visit and
/// the clinic's session history) only when a clinician reviews it and
/// confirms it ([confirmedByUid]); anyone who writes clinical records can
/// edit it later.
/// Notes from before the scribe wrote free-text [notes] keep their
/// structured fields ([symptoms], [vitals], [physio]…) instead, and may be
/// [ConsultationNoteStatus.draft] if they were never reviewed.
///
/// PHI fields ([notes], [transcript], [chiefComplaint], [symptoms],
/// [diagnosisSuggestions], [advice], [medicines]) are encrypted with
/// [FieldCipher] before leaving the device, exactly like
/// [Patient.notes] and [Patient.diagnosis].
class ConsultationNote {
  final String id;

  /// The clinic (tenant) the note belongs to — the owner's uid for a solo
  /// practice. Confirmed notes are shared with everyone in the clinic who
  /// has clinical access, so this is never an individual member's uid.
  final String doctorId;
  final String patientId;
  final String visitId;

  /// [SessionSpecialty] of the session this note records.
  final String specialty;

  /// The queue token whose consultation was recorded, when the scribe was
  /// started from the queue.
  final String? queueEntryId;

  /// Uid of the person who recorded the session.
  final String authorUid;

  /// When a confirmed note was last changed after the session, and by whom.
  /// Null for a note that hasn't been edited since it was confirmed.
  final DateTime? editedAt;
  final String? editedByUid;

  /// The conversation as transcribed on the device.
  final String transcript;

  /// The session notes the scribe wrote from the conversation: short
  /// headings, each followed by its content. Empty on older notes, which
  /// hold the structured fields below instead.
  final String notes;

  /// What the session was about, in one line — the note's title.
  final String chiefComplaint;
  final List<String> symptoms;
  final List<String> diagnosisSuggestions;
  final List<NotedMedicine> medicines;
  final String advice;

  /// Follow-up date suggested by the doctor during the consultation,
  /// if the model extracted one.
  final DateTime? followUpDate;

  /// Vitals mentioned during the consultation (bp / temp / pulse).
  /// Only populated if the doctor actually stated them during the visit.
  final Map<String, String?> vitals;

  /// Physiotherapy SOAP details (pain scores, ROM, MMT, special tests,
  /// treatment given, home exercises, goals), on older structured notes.
  final PhysioFindings physio;

  /// What the model was unsure of when writing the notes (unclear words,
  /// a medicine or number it couldn't make out). Shown with the note.
  final String confidenceNote;

  /// Whether the patient gave consent before the recording started.
  /// Always true for a recorded session (the UI gate prevents recording
  /// without consent) — stored so the consent event is auditable.
  final bool consentGiven;
  final DateTime? consentAt;

  /// Firebase Storage path for the raw audio file, or null once the
  /// audio has been deleted per the retention policy (after confirm/discard).
  final String? audioStoragePath;

  /// Patient files holding the handwritten pages this note was read from
  /// (the Scan quick action), in page order. Empty for spoken sessions.
  final List<String> scanFileIds;

  final ConsultationNoteStatus status;
  final DateTime createdAt;
  final DateTime? confirmedAt;

  /// Who reviewed the note and confirmed it into the patient's record.
  /// Null for drafts and for notes confirmed before this was recorded.
  final String? confirmedByUid;
  final DateTime? updatedAt;

  const ConsultationNote({
    required this.id,
    required this.doctorId,
    required this.patientId,
    required this.visitId,
    this.specialty = SessionSpecialty.none,
    this.queueEntryId,
    this.authorUid = '',
    this.editedAt,
    this.editedByUid,
    this.transcript = '',
    this.notes = '',
    this.chiefComplaint = '',
    this.symptoms = const [],
    this.diagnosisSuggestions = const [],
    this.medicines = const [],
    this.advice = '',
    this.followUpDate,
    this.vitals = const {},
    this.physio = PhysioFindings.empty,
    this.confidenceNote = '',
    this.consentGiven = true,
    this.consentAt,
    this.audioStoragePath,
    this.scanFileIds = const [],
    this.status = ConsultationNoteStatus.draft,
    required this.createdAt,
    this.confirmedAt,
    this.confirmedByUid,
    this.updatedAt,
  });

  /// Serializes this note to a Firestore-writable map.
  /// Callers in [ConsultationNoteRepository] must run PHI fields through
  /// [FieldCipher] before writing to Firestore — they are stored plain here.
  Map<String, dynamic> toMap() {
    return {
      'doctorId': doctorId,
      'patientId': patientId,
      'visitId': visitId,
      'specialty': specialty,
      'queueEntryId': queueEntryId,
      'authorUid': authorUid,
      'editedAt': editedAt != null ? Timestamp.fromDate(editedAt!) : null,
      'editedByUid': editedByUid,
      'transcript': transcript,
      'notes': notes,
      'chiefComplaint': chiefComplaint,
      'symptoms': jsonEncode(symptoms),
      'diagnosisSuggestions': jsonEncode(diagnosisSuggestions),
      'medicines': NotedMedicine.listToStored(medicines),
      'advice': advice,
      'followUpDate': followUpDate != null
          ? Timestamp.fromDate(followUpDate!)
          : null,
      'vitals': jsonEncode(vitals),
      'physio': physio.toStored(),
      'confidenceNote': confidenceNote,
      'consentGiven': consentGiven,
      'consentAt': consentAt != null ? Timestamp.fromDate(consentAt!) : null,
      'audioStoragePath': audioStoragePath,
      'scanFileIds': jsonEncode(scanFileIds),
      'status': status.value,
      'createdAt': Timestamp.fromDate(createdAt),
      'confirmedAt': confirmedAt != null
          ? Timestamp.fromDate(confirmedAt!)
          : null,
      'confirmedByUid': confirmedByUid,
      'updatedAt': updatedAt != null ? Timestamp.fromDate(updatedAt!) : null,
    };
  }

  /// Serializes this note for local SQLite storage (integers for timestamps,
  /// JSON strings for lists/maps).
  Map<String, dynamic> toLocalMap() {
    return {
      'id': id,
      'doctorId': doctorId,
      'patientId': patientId,
      'visitId': visitId,
      'specialty': specialty,
      'queueEntryId': queueEntryId,
      'authorUid': authorUid,
      'editedAt': editedAt?.millisecondsSinceEpoch,
      'editedByUid': editedByUid,
      'transcript': transcript,
      'notes': notes,
      'chiefComplaint': chiefComplaint,
      'symptoms': jsonEncode(symptoms),
      'diagnosisSuggestions': jsonEncode(diagnosisSuggestions),
      'medicines': NotedMedicine.listToStored(medicines),
      'advice': advice,
      'followUpDate': followUpDate?.millisecondsSinceEpoch,
      'vitals': jsonEncode(vitals),
      'physio': physio.toStored(),
      'confidenceNote': confidenceNote,
      'consentGiven': consentGiven ? 1 : 0,
      'consentAt': consentAt?.millisecondsSinceEpoch,
      'audioStoragePath': audioStoragePath,
      'scanFileIds': jsonEncode(scanFileIds),
      'status': status.value,
      'createdAt': createdAt.millisecondsSinceEpoch,
      'confirmedAt': confirmedAt?.millisecondsSinceEpoch,
      'confirmedByUid': confirmedByUid,
      'updatedAt': updatedAt?.millisecondsSinceEpoch,
    };
  }

  factory ConsultationNote.fromMap(
    Map<String, dynamic> map, {
    required String id,
  }) {
    return ConsultationNote(
      id: id,
      doctorId: map['doctorId'] as String? ?? '',
      patientId: map['patientId'] as String? ?? '',
      visitId: map['visitId'] as String? ?? '',
      specialty: map['specialty'] as String? ?? SessionSpecialty.none,
      queueEntryId: map['queueEntryId'] as String?,
      authorUid: map['authorUid'] as String? ?? '',
      editedAt: _parseNullableDate(map['editedAt']),
      editedByUid: map['editedByUid'] as String?,
      transcript: map['transcript'] as String? ?? '',
      notes: map['notes'] as String? ?? '',
      chiefComplaint: map['chiefComplaint'] as String? ?? '',
      symptoms: _parseStringList(map['symptoms']),
      diagnosisSuggestions: _parseStringList(map['diagnosisSuggestions']),
      medicines: NotedMedicine.listFromStored(map['medicines']),
      advice: map['advice'] as String? ?? '',
      followUpDate: _parseNullableDate(map['followUpDate']),
      vitals: _parseVitals(map['vitals']),
      physio: PhysioFindings.fromStored(map['physio']),
      confidenceNote: map['confidenceNote'] as String? ?? '',
      consentGiven: (map['consentGiven'] is bool)
          ? map['consentGiven'] as bool
          : (map['consentGiven'] as int? ?? 0) == 1,
      consentAt: _parseNullableDate(map['consentAt']),
      audioStoragePath: map['audioStoragePath'] as String?,
      scanFileIds: _parseStringList(map['scanFileIds']),
      status: ConsultationNoteStatus.fromValue(map['status'] as String?),
      createdAt: _parseDate(map['createdAt']),
      confirmedAt: _parseNullableDate(map['confirmedAt']),
      confirmedByUid: map['confirmedByUid'] as String?,
      updatedAt: _parseNullableDate(map['updatedAt']),
    );
  }

  factory ConsultationNote.fromFirestore(
    DocumentSnapshot<Map<String, dynamic>> doc,
  ) {
    final data = doc.data() ?? const <String, dynamic>{};
    return ConsultationNote.fromMap(data, id: doc.id);
  }

  /// True once a confirmed note has been changed after the session.
  bool get isEdited => editedAt != null;

  /// Written by the AI and not yet reviewed: not part of the record.
  bool get needsReview => status == ConsultationNoteStatus.draft;

  ConsultationNote copyWith({
    String? doctorId,
    String? specialty,
    String? queueEntryId,
    String? authorUid,
    DateTime? editedAt,
    String? editedByUid,
    String? transcript,
    String? notes,
    String? chiefComplaint,
    List<String>? symptoms,
    List<String>? diagnosisSuggestions,
    List<NotedMedicine>? medicines,
    String? advice,
    DateTime? followUpDate,
    bool clearFollowUpDate = false,
    Map<String, String?>? vitals,
    PhysioFindings? physio,
    String? confidenceNote,
    String? audioStoragePath,
    bool clearAudioStoragePath = false,
    List<String>? scanFileIds,
    ConsultationNoteStatus? status,
    DateTime? confirmedAt,
    String? confirmedByUid,
    DateTime? updatedAt,
  }) {
    return ConsultationNote(
      id: id,
      doctorId: doctorId ?? this.doctorId,
      patientId: patientId,
      visitId: visitId,
      specialty: specialty ?? this.specialty,
      queueEntryId: queueEntryId ?? this.queueEntryId,
      authorUid: authorUid ?? this.authorUid,
      editedAt: editedAt ?? this.editedAt,
      editedByUid: editedByUid ?? this.editedByUid,
      transcript: transcript ?? this.transcript,
      notes: notes ?? this.notes,
      chiefComplaint: chiefComplaint ?? this.chiefComplaint,
      symptoms: symptoms ?? this.symptoms,
      diagnosisSuggestions: diagnosisSuggestions ?? this.diagnosisSuggestions,
      medicines: medicines ?? this.medicines,
      advice: advice ?? this.advice,
      followUpDate: clearFollowUpDate
          ? null
          : (followUpDate ?? this.followUpDate),
      vitals: vitals ?? this.vitals,
      physio: physio ?? this.physio,
      confidenceNote: confidenceNote ?? this.confidenceNote,
      consentGiven: consentGiven,
      consentAt: consentAt,
      audioStoragePath: clearAudioStoragePath
          ? null
          : (audioStoragePath ?? this.audioStoragePath),
      scanFileIds: scanFileIds ?? this.scanFileIds,
      status: status ?? this.status,
      createdAt: createdAt,
      confirmedAt: confirmedAt ?? this.confirmedAt,
      confirmedByUid: confirmedByUid ?? this.confirmedByUid,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }

  // ---- Parsing helpers ----

  static DateTime _parseDate(dynamic value) {
    if (value is Timestamp) return value.toDate();
    if (value is DateTime) return value;
    if (value is int) return DateTime.fromMillisecondsSinceEpoch(value);
    return DateTime.now();
  }

  static DateTime? _parseNullableDate(dynamic value) {
    if (value == null) return null;
    if (value is Timestamp) return value.toDate();
    if (value is DateTime) return value;
    if (value is int) return DateTime.fromMillisecondsSinceEpoch(value);
    return null;
  }

  static List<String> _parseStringList(Object? value) {
    if (value == null) return const [];
    if (value is List) {
      return value
          .map((e) => e.toString().trim())
          .where((e) => e.isNotEmpty)
          .toList();
    }
    if (value is String && value.isNotEmpty) {
      try {
        final decoded = jsonDecode(value);
        if (decoded is List) {
          return decoded
              .map((e) => e.toString().trim())
              .where((e) => e.isNotEmpty)
              .toList();
        }
      } catch (_) {}
    }
    return const [];
  }

  static Map<String, String?> _parseVitals(Object? value) {
    if (value == null) return const {};
    try {
      final decoded = jsonDecode(value as String);
      if (decoded is Map) {
        return decoded.map((k, v) => MapEntry(k.toString(), v?.toString()));
      }
    } catch (_) {}
    return const {};
  }
}
