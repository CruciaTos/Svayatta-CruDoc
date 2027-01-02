import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:doctor_management_app/core/services/maps_key.dart';

/// The maximum number of visits allowed to overlap in time.
///
/// A single practice may run more than one simultaneous appointment (e.g.
/// several therapists each seeing a different patient at once), so
/// overlapping visits are allowed — but capped, so a scheduling mistake
/// can't silently pile up an unbounded number of visits on one slot.
const int kMaxOverlappingVisits = 4;

/// Most patients one appointment can hold (a couple, a parent with
/// children): visits sharing a [Visit.groupId].
const int kMaxGroupPatients = 4;

/// Sanity bounds for a visit's duration, in minutes. These exist to catch
/// obvious data-entry mistakes (a duration of 0, or a stray extra digit
/// like 4800) — not to constrain real-world scheduling.
const int kMinVisitDurationMinutes = 5;
const int kMaxVisitDurationMinutes = 480; // 8 hours

/// Builds a Google Static Maps image URL for the given coordinates, or
/// `null` if either coordinate is missing or no Maps key is set up
/// ([MapsKey]).
///
/// Deliberately parameter-stable (no timestamps, session tokens, or other
/// varying values) so `CachedNetworkImage` derives the same cache key for
/// the same visit across app launches, instead of re-downloading the image
/// every time.
String? staticMapUrlFor({
  required double? latitude,
  required double? longitude,
}) {
  // TODO(api-gateway): route static map images through POST /v1/maps/static
  // (returns image bytes rather than a URL).
  if (latitude == null || longitude == null || !MapsKey.isSet) return null;
  return 'https://maps.googleapis.com/maps/api/staticmap'
      '?center=$latitude,$longitude'
      '&zoom=15&size=600x300&scale=2'
      '&markers=color:red%7C$latitude,$longitude'
      '&key=${MapsKey.value}';
}

/// Predefined visit lifecycle states.
///
/// Deliberately an enum rather than a free-text string, so an invalid
/// status can never be written from within the app — see
/// [VisitStatus.fromValue] for how unrecognized Firestore data is
/// handled defensively on the read side.
enum VisitStatus {
  scheduled,
  completed,
  cancelled,
  missed;

  /// The exact string stored in Firestore for this status.
  String get value => name;

  /// Parses a raw Firestore string into a [VisitStatus]. Falls back to
  /// [VisitStatus.scheduled] for anything unrecognized (missing field,
  /// legacy data, a manual Firestore console edit) rather than throwing,
  /// so one corrupted document can't crash an entire visit list.
  static VisitStatus fromValue(String? raw) {
    return VisitStatus.values.firstWhere(
      (status) => status.value == raw,
      orElse: () => VisitStatus.scheduled,
    );
  }
}

/// Where a visit takes place: at the clinic, or at the patient's home.
///
/// Deliberately an enum for the same reason as [VisitStatus] — it keeps
/// an invalid booking type from ever being written from within the app.
/// Defaults to [VisitType.clinic] wherever a value isn't explicitly
/// supplied (see [Visit]'s constructor and [VisitType.fromValue]), since
/// that was this app's only supported booking type before this field
/// existed.
enum VisitType {
  clinic,
  home;

  /// The exact string stored in Firestore/SQLite for this type.
  String get value => name;

  /// Parses a raw stored string into a [VisitType]. Falls back to
  /// [VisitType.clinic] for anything unrecognized (missing field, legacy
  /// data predating this field, or a manual Firestore console edit)
  /// rather than throwing, so one corrupted document can't crash an
  /// entire visit list.
  static VisitType fromValue(String? raw) {
    return VisitType.values.firstWhere(
      (type) => type.value == raw,
      orElse: () => VisitType.clinic,
    );
  }
}

/// Core Visit (appointment) data model.
///
/// Represents a single in-person / home-visit appointment stored in the
/// `visits` Firestore collection. Written as a plain, hand-rolled model
/// (no freezed/json_serializable) to match [Patient]'s style.
///
/// A [Visit] deliberately stores only [patientId] — never the patient's
/// name, phone, gender, DOB, or diagnosis. Those live on the Patient
/// document and are looked up by id whenever needed for display, so
/// there is exactly one place they can go stale.
///
/// Scoped to offline/in-person visits only: there is no meeting link,
/// platform, or other video-call field here on purpose. Those belong to
/// the separate online-sessions module, which is a distinct Firestore
/// collection built on its own, not a variant of this one.
class Visit {
  final String id;

  /// UID of the doctor this visit belongs to — scoped the same way as
  /// [Patient.doctorId]; see VisitRepository for enforcement.
  final String doctorId;
  final String patientId;

  /// The moment the visit is scheduled to start.
  final DateTime scheduledStart;

  /// Length of the visit in minutes. [scheduledEnd] is derived from this.
  final int durationMinutes;

  /// Physical location for this specific visit (e.g. the patient's
  /// home). Stored per-visit rather than copied from the patient, since
  /// where a visit happens can change from appointment to appointment.
  final String address;

  /// Coordinates geocoded from [address]. Both are null until a successful
  /// Geocoding API call has resolved this visit's address — never written
  /// as invalid/partial data (see [VisitRepository]'s create/update flow).
  final double? latitude;
  final double? longitude;

  /// Optional direct Google Maps link (e.g. a pasted share link or place
  /// URL), supplied by hand instead of relying on [address] geocoding.
  /// When present, this is what "open in maps" launches — it takes
  /// priority over the coordinates/address-built search link. Null for
  /// the common case, where the geocoded address is enough.
  final String? mapsLink;

  /// Where this visit takes place — at the clinic, or at the patient's
  /// home. Defaults to [VisitType.clinic] (see the constructor) for any
  /// visit created before this field existed.
  final VisitType visitType;

  final VisitStatus status;

  /// True once this specific session has been paid for. Distinct from
  /// [status] — a visit can be [VisitStatus.completed] and still unpaid,
  /// or paid in advance while still [VisitStatus.scheduled]. Flipped by
  /// `VisitRepository.recordPayment`, which also creates the matching
  /// `RevenueEntry` in the same step — never set directly via
  /// `VisitRepository.updateVisit`.
  final bool isPaid;

  /// The amount charged for this session, set at the same time as
  /// [isPaid] by `VisitRepository.recordPayment`. Null until a payment
  /// has been recorded — never a stand-in zero, so "unpaid" and "paid
  /// ₹0" are never confused.
  final double? amountCharged;

  /// True once this visit has been soft-deleted (e.g. it was created by
  /// mistake). Distinct from `status == cancelled`, which represents a
  /// real appointment that was legitimately called off. A soft-deleted
  /// visit is hidden from every default query, but the document itself
  /// is never removed from Firestore — history is fully preserved.
  final bool isDeleted;

  // ---- Future-proofing fields ----
  // All nullable and unused today. They exist so invoicing, packages,
  // treatment tracking, therapist notes, reminders, and calendar sync
  // can be wired up later without a schema migration or a breaking
  // model change.
  final String? invoiceId;
  final String? packageId;

  /// Visits booked together (a couple, a parent with children) share one
  /// group id: one slot, one queue token, shown as one appointment
  /// everywhere except each patient's own history. Null for a single
  /// visit.
  final String? groupId;
  final String? treatmentType;
  final String? therapistNotes;

  /// When [therapistNotes] last changed; not the visit's own date.
  final DateTime? therapistNotesAt;

  /// An urgent patient pushed this visit to [quietStart] without the patient
  /// being told; they still go by [givenStart]. Both count only while the
  /// visit is at [quietStart]: see [patientStart]. The server reads them too
  /// (functions/src/reminders/visit_updates.ts). [quietStart] without
  /// [givenStart]: the server is to tell the patient about the move.
  final DateTime? givenStart;
  final DateTime? quietStart;
  final String? reminderStatus;
  final String? calendarEventId;
  final String attendingDoctorUid;
  final String createdByUid;

  final DateTime createdAt;
  final DateTime updatedAt;

  const Visit({
    required this.id,
    this.doctorId = '',
    required this.patientId,
    required this.scheduledStart,
    required this.durationMinutes,
    required this.address,
    required this.status,
    required this.createdAt,
    required this.updatedAt,
    this.latitude,
    this.longitude,
    this.mapsLink,
    this.visitType = VisitType.clinic,
    this.isPaid = false,
    this.amountCharged,
    this.isDeleted = false,
    this.invoiceId,
    this.packageId,
    this.groupId,
    this.treatmentType,
    this.therapistNotes,
    this.therapistNotesAt,
    this.givenStart,
    this.quietStart,
    this.reminderStatus,
    this.calendarEventId,
    this.attendingDoctorUid = '',
    this.createdByUid = '',
  });

  /// The moment the visit is scheduled to end, derived from
  /// [scheduledStart] + [durationMinutes].
  DateTime get scheduledEnd =>
      scheduledStart.add(Duration(minutes: durationMinutes));

  /// The start the patient was given, which an unannounced move leaves as it
  /// was.
  DateTime get patientStart =>
      givenStart != null &&
          quietStart?.millisecondsSinceEpoch ==
              scheduledStart.millisecondsSinceEpoch
      ? givenStart!
      : scheduledStart;

  /// Google Static Maps image URL for this visit's stored coordinates, or
  /// null if it hasn't been geocoded yet.
  String? get staticMapUrl =>
      staticMapUrlFor(latitude: latitude, longitude: longitude);

  /// True if this visit's time range intersects [other]'s. Two visits
  /// with abutting edges (one ends exactly when the other starts) do
  /// NOT count as overlapping.
  bool overlapsWith(Visit other) {
    return scheduledStart.isBefore(other.scheduledEnd) &&
        other.scheduledStart.isBefore(scheduledEnd);
  }

  /// Builds a [Visit] from a Firestore document snapshot.
  factory Visit.fromFirestore(DocumentSnapshot<Map<String, dynamic>> doc) {
    final data = doc.data() ?? <String, dynamic>{};
    return Visit.fromMap(data, id: doc.id);
  }

  /// Builds a [Visit] from a raw map (e.g. Firestore data payload).
  factory Visit.fromMap(Map<String, dynamic> map, {required String id}) {
    return Visit(
      id: id,
      doctorId: map['doctorId'] as String? ?? '',
      patientId: map['patientId'] as String? ?? '',
      scheduledStart: _timestampToDate(map['scheduledStart']),
      durationMinutes: (map['durationMinutes'] as num?)?.toInt() ?? 30,
      address: map['address'] as String? ?? '',
      latitude: (map['latitude'] as num?)?.toDouble(),
      longitude: (map['longitude'] as num?)?.toDouble(),
      mapsLink: map['mapsLink'] as String?,
      visitType: VisitType.fromValue(map['visitType'] as String?),
      status: VisitStatus.fromValue(map['status'] as String?),
      isPaid: map['isPaid'] as bool? ?? false,
      amountCharged: (map['amountCharged'] as num?)?.toDouble(),
      isDeleted: map['isDeleted'] as bool? ?? false,
      invoiceId: map['invoiceId'] as String?,
      packageId: map['packageId'] as String?,
      groupId: map['groupId'] as String?,
      treatmentType: map['treatmentType'] as String?,
      therapistNotes: map['therapistNotes'] as String?,
      therapistNotesAt: map['therapistNotesAt'] == null
          ? null
          : _timestampToDate(map['therapistNotesAt']),
      givenStart: map['givenStart'] == null
          ? null
          : _timestampToDate(map['givenStart']),
      quietStart: map['quietStart'] == null
          ? null
          : _timestampToDate(map['quietStart']),
      reminderStatus: map['reminderStatus'] as String?,
      calendarEventId: map['calendarEventId'] as String?,
      attendingDoctorUid: map['attendingDoctorUid'] as String? ?? '',
      createdByUid: map['createdByUid'] as String? ?? '',
      createdAt: _timestampToDate(map['createdAt']),
      updatedAt: _timestampToDate(map['updatedAt']),
    );
  }

  /// Converts this [Visit] into a Firestore-writable map. The document
  /// id is not included, since it is the document key.
  Map<String, dynamic> toMap() {
    return {
      'doctorId': doctorId,
      'patientId': patientId,
      'scheduledStart': Timestamp.fromDate(scheduledStart),
      'durationMinutes': durationMinutes,
      'address': address,
      'latitude': latitude,
      'longitude': longitude,
      'mapsLink': mapsLink,
      'visitType': visitType.value,
      'status': status.value,
      'isPaid': isPaid,
      'amountCharged': amountCharged,
      'isDeleted': isDeleted,
      'invoiceId': invoiceId,
      'packageId': packageId,
      'groupId': groupId,
      'treatmentType': treatmentType,
      'therapistNotes': therapistNotes,
      'therapistNotesAt': therapistNotesAt == null
          ? null
          : Timestamp.fromDate(therapistNotesAt!),
      'givenStart': givenStart == null ? null : Timestamp.fromDate(givenStart!),
      'quietStart': quietStart == null ? null : Timestamp.fromDate(quietStart!),
      'reminderStatus': reminderStatus,
      'calendarEventId': calendarEventId,
      'attendingDoctorUid': attendingDoctorUid,
      'createdByUid': createdByUid,
      'createdAt': Timestamp.fromDate(createdAt),
      'updatedAt': Timestamp.fromDate(updatedAt),
    };
  }

  Visit copyWith({
    String? id,
    String? doctorId,
    String? patientId,
    DateTime? scheduledStart,
    int? durationMinutes,
    String? address,
    double? latitude,
    double? longitude,
    String? mapsLink,
    VisitType? visitType,
    VisitStatus? status,
    bool? isPaid,
    double? amountCharged,
    bool? isDeleted,
    String? invoiceId,
    String? packageId,
    String? groupId,
    bool clearGroupId = false,
    String? treatmentType,
    String? therapistNotes,
    DateTime? therapistNotesAt,
    DateTime? givenStart,
    DateTime? quietStart,
    String? reminderStatus,
    String? calendarEventId,
    String? attendingDoctorUid,
    String? createdByUid,
    DateTime? createdAt,
    DateTime? updatedAt,
  }) {
    return Visit(
      id: id ?? this.id,
      doctorId: doctorId ?? this.doctorId,
      patientId: patientId ?? this.patientId,
      scheduledStart: scheduledStart ?? this.scheduledStart,
      durationMinutes: durationMinutes ?? this.durationMinutes,
      address: address ?? this.address,
      latitude: latitude ?? this.latitude,
      longitude: longitude ?? this.longitude,
      mapsLink: mapsLink ?? this.mapsLink,
      visitType: visitType ?? this.visitType,
      status: status ?? this.status,
      isPaid: isPaid ?? this.isPaid,
      amountCharged: amountCharged ?? this.amountCharged,
      isDeleted: isDeleted ?? this.isDeleted,
      invoiceId: invoiceId ?? this.invoiceId,
      packageId: packageId ?? this.packageId,
      groupId: clearGroupId ? null : (groupId ?? this.groupId),
      treatmentType: treatmentType ?? this.treatmentType,
      therapistNotes: therapistNotes ?? this.therapistNotes,
      therapistNotesAt: therapistNotesAt ?? this.therapistNotesAt,
      givenStart: givenStart ?? this.givenStart,
      quietStart: quietStart ?? this.quietStart,
      reminderStatus: reminderStatus ?? this.reminderStatus,
      calendarEventId: calendarEventId ?? this.calendarEventId,
      attendingDoctorUid: attendingDoctorUid ?? this.attendingDoctorUid,
      createdByUid: createdByUid ?? this.createdByUid,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }

  static DateTime _timestampToDate(dynamic value) {
    if (value is Timestamp) return value.toDate();
    if (value is DateTime) return value;
    return DateTime.now();
  }
}
