import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';

import 'package:http/http.dart' as http;
import 'package:uuid/uuid.dart';

import 'package:doctor_management_app/core/config/money_tracking.dart';
import 'package:doctor_management_app/core/services/field_cipher.dart';
import 'package:doctor_management_app/core/services/firestore_sync_service.dart';
import 'package:doctor_management_app/features/patients/data/repo/patient_repository.dart';
import 'package:doctor_management_app/features/appointments/data/model/visits_model.dart';
import 'package:doctor_management_app/features/appointments/data/services/visits_local_service.dart';
import 'package:doctor_management_app/core/errors/visit_exceptions.dart';
import 'package:doctor_management_app/features/queue/data/model/queue_entry_model.dart';
import 'package:doctor_management_app/features/queue/data/services/queue_local_service.dart';
import 'package:doctor_management_app/features/revenue/data/models/revenue_entry.dart';
import 'package:doctor_management_app/features/revenue/domain/revenue_tags.dart';
import 'package:doctor_management_app/features/revenue/repo/revenue_repo.dart';
import 'package:doctor_management_app/features/messaging/data/repo/messaging_repository.dart';
import 'package:doctor_management_app/core/services/maps_key.dart';
import 'package:doctor_management_app/core/clinic/clinic_models.dart';
import 'package:doctor_management_app/core/clinic/clinic_session.dart';

/// Standard fee recorded when an appointment ([VisitType.clinic]) is
/// marked [VisitStatus.completed] — see [VisitRepository.updateStatus].
/// Visitations ([VisitType.home]) don't use this; see
/// [kVisitationPendingPaymentAmount] instead.
const double kAppointmentCompletionFee = 500.0;

/// Default amount pre-filled on the `PendingPayment` created when a
/// [VisitType.home] visitation is marked [VisitStatus.completed] — see
/// [VisitRepository.updateStatus]. Purely a starting value: it's
/// editable afterwards from the Pending Payment's details sheet, and
/// that edited amount is what's actually recorded once it's marked paid.
const double kVisitationPendingPaymentAmount = 500.0;

/// How long a walk-in's visit is put down for; nobody booked a length.
const int kWalkInVisitMinutes = 15;

/// Clean API the presentation layer talks to for anything visit-related.
///
/// Reads and writes go through SQLite. Writes are marked pending locally and
/// the central sync engine is triggered in the background. This is also where
/// every appointment business rule lives: patient existence/active checks,
/// the scheduled/completed/cancelled/missed status enum, soft delete, and
/// overlap detection with its max-4 hard limit.
class VisitRepository {
  VisitRepository({
    VisitLocalService? localService,
    FirestoreSyncService? syncService,
    PatientRepository? patientRepository,
    RevenueRepository? revenueRepository,
    MessagingRepository? messagingRepository,
    QueueLocalService? queueLocalService,
  }) : _localService = localService ?? VisitLocalService(),
       _syncService = syncService ?? FirestoreSyncService.instance,
       _patientRepository = patientRepository ?? PatientRepository(),
       _revenueRepository = revenueRepository ?? RevenueRepository(),
       _messagingRepository = messagingRepository ?? MessagingRepository(),
       _queueLocalServiceOverride = queueLocalService;

  final VisitLocalService _localService;
  final FirestoreSyncService _syncService;
  final PatientRepository _patientRepository;
  final RevenueRepository _revenueRepository;
  final MessagingRepository _messagingRepository;
  final QueueLocalService? _queueLocalServiceOverride;

  /// The walk-in queue, reached only when a visit's status or time changes
  /// (see [_followQueue]); built on first use.
  QueueLocalService get _queueLocal =>
      _queueLocalServiceOverride ?? QueueLocalService();

  /// The signed-in doctor's UID — see PatientRepository for why this
  /// matters and what it guards against.
  String get _currentDoctorId {
    final uid = ClinicSession.instance.tenantId;
    if (uid == null || uid.isEmpty) {
      throw StateError('No signed-in doctor — cannot access visit data.');
    }
    return uid;
  }

  Map<String, dynamic> _encryptedForFirestore(Map<String, dynamic> map) {
    final out = Map<String, dynamic>.from(map);
    if (out['address'] is String) {
      out['address'] = FieldCipher.encrypt(out['address'] as String);
    }
    if (out['therapistNotes'] is String) {
      out['therapistNotes'] = FieldCipher.encrypt(
        out['therapistNotes'] as String,
      );
    }
    return out;
  }

  Map<String, dynamic> _decryptedFromFirestore(Map<String, dynamic> map) {
    final out = Map<String, dynamic>.from(map);
    if (out['address'] is String) {
      out['address'] = FieldCipher.decrypt(out['address'] as String);
    }
    if (out['therapistNotes'] is String) {
      out['therapistNotes'] = FieldCipher.decrypt(
        out['therapistNotes'] as String,
      );
    }
    return out;
  }

  /// How far around now the web's live visit listener reaches by default.
  static const Duration _webWindowBack = Duration(days: 60);
  static const Duration _webWindowAhead = Duration(days: 365);

  /// Page size for one-time reads of older visits.
  static const int _webPageSize = 500;

  List<Visit> _visitsFromDocs(
    Iterable<QueryDocumentSnapshot<Map<String, dynamic>>> docs,
  ) => docs
      .map(
        (doc) => Visit.fromMap(_decryptedFromFirestore(doc.data()), id: doc.id),
      )
      .where((v) => !v.isDeleted)
      .toList();

  /// Live visits for the web, which has no local database to read from.
  ///
  /// Instead of listening to every visit the doctor ever had, this listens to
  /// the ones whose [field] lies within [back] before now and [ahead] after
  /// it (no upper bound when [ahead] is null). [patientId] narrows to one
  /// patient's whole history instead, which is small enough to listen to
  /// without a date range. Screens that need history beyond the window use
  /// [_watchWebVisitsWithHistory] or [_fetchWebVisitsBefore].
  ///
  /// If the range query is refused (the doctorId + date index is not deployed
  /// yet) it falls back to listening to everything, so a missing index slows
  /// the screen down rather than emptying it.
  Stream<List<Visit>> _watchWebVisits({
    String field = 'scheduledStart',
    Duration back = _webWindowBack,
    Duration? ahead = _webWindowAhead,
    String? patientId,
  }) {
    final doctorId = _currentDoctorId;
    final now = DateTime.now();
    final from = Timestamp.fromDate(now.subtract(back));
    final to = ahead == null ? null : Timestamp.fromDate(now.add(ahead));

    Query<Map<String, dynamic>> queryFor(String collection, bool ranged) {
      var q = FirebaseFirestore.instance
          .collection(collection)
          .where('doctorId', isEqualTo: doctorId);
      if (patientId != null) {
        return q.where('patientId', isEqualTo: patientId);
      }
      if (ranged) {
        q = q.where(field, isGreaterThanOrEqualTo: from);
        if (to != null) q = q.where(field, isLessThanOrEqualTo: to);
      }
      return q;
    }

    final controller = StreamController<List<Visit>>.broadcast();
    List<Visit> lastAppts = [];
    List<Visit> lastVisits = [];

    void emit() {
      if (controller.isClosed) return;
      controller.add([...lastAppts, ...lastVisits]);
    }

    final subs = <String, StreamSubscription>{};

    void listen(String collection, bool ranged) {
      subs[collection] = queryFor(collection, ranged).snapshots().listen(
        (snap) {
          final list = _visitsFromDocs(snap.docs);
          if (collection == 'appointments') {
            lastAppts = list;
          } else {
            lastVisits = list;
          }
          emit();
        },
        onError: (Object e) {
          if (ranged && patientId == null) {
            debugPrint('Ranged visit listener on $collection failed: $e');
            subs[collection]?.cancel();
            listen(collection, false);
          } else if (!controller.isClosed) {
            controller.addError(e);
          }
        },
      );
    }

    controller.onListen = () {
      listen('appointments', true);
      listen('visitations', true);
    };

    controller.onCancel = () {
      for (final sub in subs.values) {
        sub.cancel();
      }
      subs.clear();
    };

    return controller.stream;
  }

  /// One-time read of every visit scheduled before [before], newest first, in
  /// pages. For screens that show more than the live window covers.
  Future<List<Visit>> _fetchWebVisitsBefore(DateTime before) async {
    final doctorId = _currentDoctorId;
    final byId = <String, Visit>{};
    for (final collection in const ['appointments', 'visitations']) {
      final base = FirebaseFirestore.instance
          .collection(collection)
          .where('doctorId', isEqualTo: doctorId);
      try {
        final paged = base
            .where('scheduledStart', isLessThan: Timestamp.fromDate(before))
            .orderBy('scheduledStart', descending: true)
            .limit(_webPageSize);
        QueryDocumentSnapshot<Map<String, dynamic>>? last;
        while (true) {
          final snap =
              await (last == null ? paged : paged.startAfterDocument(last))
                  .get();
          for (final v in _visitsFromDocs(snap.docs)) {
            byId[v.id] = v;
          }
          if (snap.docs.length < _webPageSize) break;
          last = snap.docs.last;
        }
      } on FirebaseException catch (e) {
        // Index not deployed yet: read everything once and cut it here.
        if (e.code != 'failed-precondition') rethrow;
        final snap = await base.get();
        for (final v in _visitsFromDocs(snap.docs)) {
          if (v.scheduledStart.isBefore(before)) byId[v.id] = v;
        }
      }
    }
    return byId.values.toList();
  }

  /// The live window plus a one-time read of everything older, merged. For
  /// screens that need the whole history (the calendar, each patient's last
  /// visit) without keeping a listener on all of it. Older visits are read
  /// once per subscription, so an edit to one shows after the screen reloads.
  Stream<List<Visit>> _watchWebVisitsWithHistory() {
    final windowStart = DateTime.now().subtract(_webWindowBack);
    final controller = StreamController<List<Visit>>.broadcast();
    var live = <Visit>[];
    var older = <Visit>[];
    var liveSeen = false;
    StreamSubscription<List<Visit>>? sub;

    void emit() {
      if (!liveSeen || controller.isClosed) return;
      controller.add([...live, ...older]);
    }

    controller.onListen = () {
      sub = _watchWebVisits().listen((list) {
        live = list;
        liveSeen = true;
        emit();
      }, onError: controller.addError);
      _fetchWebVisitsBefore(windowStart)
          .then((list) {
            older = list;
            emit();
          })
          .catchError((Object e) {
            debugPrint('Older visits could not be read: $e');
            if (!controller.isClosed) controller.addError(e);
          });
    };
    controller.onCancel = () => sub?.cancel();
    return controller.stream;
  }

  /// Creates a new visit for an existing patient.
  ///
  /// Always pass a [visit] whose `patientId` refers to a patient that
  /// already exists — create the patient first (via [PatientRepository])
  /// and use the id it returns here. This method never creates a
  /// patient, and never should.
  ///
  /// Note: The overlap check and same-patient double booking check are enabled
  /// (reading from local database). The patient-existence check remains disabled
  /// for now as its pre-create Firestore read crashed the app.
  ///
  /// Throws:
  /// - [VisitValidationException] for missing/invalid fields.
  /// - [PatientNotFoundException] if `visit.patientId` doesn't exist. —
  ///   currently disabled, see above.
  /// - [InactivePatientException] if that patient is archived. —
  ///   currently disabled, see above.
  /// - [SamePatientDoubleBookingException] if the same patient already
  ///   has an overlapping visit — never bypassable.
  /// - [VisitOverlapWarning] if a *different* patient has an overlapping
  ///   visit and [acknowledgeOverlap] is false. Catch this, show the
  ///   doctor the conflicting visits, and call again with
  ///   `acknowledgeOverlap: true` if they confirm.
  /// - [VisitOverlapLimitExceededException] if saving would exceed
  ///   [kMaxOverlappingVisits] simultaneous active visits — never
  ///   bypassable, regardless of [acknowledgeOverlap].
  ///
  /// Note: geocoding the address is best-effort and never throws — see
  /// [_resolveCoords]. A visit always saves successfully regardless of
  /// whether the address is blank, unresolvable, or the Maps API key
  /// isn't configured yet.
  Future<String> createVisit(
    Visit visit, {
    bool acknowledgeOverlap = false,
  }) async {
    _validate(visit);
    // await _checkPatient(visit.patientId);
    // The check reads the local database, which the web build doesn't have.
    if (!kIsWeb) {
      await _checkOverlap(
        patientId: visit.patientId,
        start: visit.scheduledStart,
        end: visit.scheduledEnd,
        acknowledgeOverlap: acknowledgeOverlap,
      );
    }

    // Geocoding is a nice-to-have (map preview / tap-to-navigate), not a
    // requirement for saving a visit — the address field is optional.
    // If the caller already supplied coordinates, use those. Otherwise,
    // only attempt to geocode when an address was actually entered, and
    // never let a geocoding failure (bad address, no network, or no
    // Google Maps key set up yet — see MapsKey)
    // block the visit from being saved. On failure the visit is simply
    // saved without coordinates; the map preview falls back to a
    // placeholder image until a real address/API key is in place.
    final coords = await _resolveCoords(
      existingLatitude: visit.latitude,
      existingLongitude: visit.longitude,
      address: visit.address,
    );

    final now = DateTime.now();
    final id = visit.id.trim().isEmpty ? const Uuid().v4() : visit.id;
    final visitWithId = Visit(
      id: id,
      doctorId: _currentDoctorId,
      patientId: visit.patientId,
      scheduledStart: visit.scheduledStart,
      durationMinutes: visit.durationMinutes,
      address: visit.address,
      latitude: coords?.latitude,
      longitude: coords?.longitude,
      mapsLink: visit.mapsLink,
      visitType: visit.visitType,
      status: visit.status,
      isPaid: visit.isPaid,
      amountCharged: visit.amountCharged,
      isDeleted: visit.isDeleted,
      invoiceId: visit.invoiceId,
      packageId: visit.packageId,
      groupId: visit.groupId,
      treatmentType: visit.treatmentType,
      therapistNotes: visit.therapistNotes,
      reminderStatus: visit.reminderStatus,
      calendarEventId: visit.calendarEventId,
      // No doctor chosen: a doctor books for themselves; staff book for the
      // owner (empty means the owner), never for themselves.
      attendingDoctorUid: visit.attendingDoctorUid.isNotEmpty
          ? visit.attendingDoctorUid
          : (ClinicSession.instance.access?.kind == MemberKind.doctor
                ? (FirebaseAuth.instance.currentUser?.uid ?? '')
                : ''),
      createdByUid: visit.createdByUid.isNotEmpty
          ? visit.createdByUid
          : (FirebaseAuth.instance.currentUser?.uid ?? ''),
      createdAt: now,
      updatedAt: now,
    );

    if (kIsWeb) {
      final collection = visitWithId.visitType == VisitType.home
          ? 'visitations'
          : 'appointments';
      await FirebaseFirestore.instance
          .collection(collection)
          .doc(id)
          .set(_encryptedForFirestore(visitWithId.toMap()));
      unawaited(
        _messagingRepository.sendAppointmentConfirmation(visit: visitWithId),
      );
      return id;
    }

    await _localService.upsertVisit(visitWithId);
    unawaited(_syncService.triggerPostWriteSync());
    unawaited(
      _messagingRepository.sendAppointmentConfirmation(visit: visitWithId),
    );
    return id;
  }

  /// Saves one past visit brought in by the visit-history import.
  ///
  /// Deliberately not [createVisit], which is built for booking a visit that
  /// is still to happen and does three things that are wrong for history:
  ///
  /// * it checks the slot for overlaps, and a day of old records would hit
  ///   [kMaxOverlappingVisits] and be refused;
  /// * it geocodes the address, which an imported visit does not have;
  /// * it sends the patient an appointment confirmation — these visits
  ///   already happened, often years ago, and nobody may be messaged about
  ///   them.
  ///
  /// The visit is still validated, so a bad duration or a missing patient is
  /// refused here as anywhere else.
  Future<String> importVisit(Visit visit) async {
    _validate(visit);
    final now = DateTime.now();
    final id = visit.id.trim().isEmpty ? const Uuid().v4() : visit.id;
    final visitWithId = Visit(
      id: id,
      doctorId: _currentDoctorId,
      patientId: visit.patientId,
      scheduledStart: visit.scheduledStart,
      durationMinutes: visit.durationMinutes,
      address: visit.address,
      visitType: visit.visitType,
      status: visit.status,
      isPaid: visit.isPaid,
      amountCharged: visit.amountCharged,
      treatmentType: visit.treatmentType,
      therapistNotes: visit.therapistNotes,
      // The server reads this: an imported visit still to come is not news to
      // the patient (functions/src/reminders/visit_updates.ts).
      reminderStatus: 'imported',
      createdByUid: FirebaseAuth.instance.currentUser?.uid ?? '',
      // The visit happened before CruDoc: createdAt is when it was recorded
      // here, scheduledStart is when the patient was actually seen.
      createdAt: now,
      updatedAt: now,
    );

    if (kIsWeb) {
      final collection = visitWithId.visitType == VisitType.home
          ? 'visitations'
          : 'appointments';
      await FirebaseFirestore.instance
          .collection(collection)
          .doc(id)
          .set(_encryptedForFirestore(visitWithId.toMap()));
      return id;
    }

    await _localService.upsertVisit(visitWithId);
    unawaited(_syncService.triggerPostWriteSync());
    return id;
  }

  /// The visit of a registered walk-in who is being seen (see
  /// `QueueRepository`). Like [importVisit] it skips the slot check and the
  /// confirmation message: the patient is already here. An [id] that exists
  /// is left alone.
  Future<void> recordWalkInVisit({
    required String id,
    required String patientId,
    required DateTime start,
    String? reason,
    String? groupId,
    String attendingDoctorUid = '',
  }) async {
    if (await _localService.getVisit(id) != null) return;
    final now = DateTime.now();
    final visit = Visit(
      id: id,
      doctorId: _currentDoctorId,
      patientId: patientId,
      scheduledStart: start,
      durationMinutes: kWalkInVisitMinutes,
      address: '',
      status: VisitStatus.scheduled,
      treatmentType: reason,
      groupId: groupId,
      attendingDoctorUid: attendingDoctorUid,
      createdByUid: FirebaseAuth.instance.currentUser?.uid ?? '',
      createdAt: now,
      updatedAt: now,
    );
    _validate(visit);
    await _localService.upsertVisit(visit);
    unawaited(_syncService.triggerPostWriteSync());
  }

  /// Updates arbitrary fields on an existing visit. Prefer
  /// [rescheduleVisit], [updateStatus], [cancelVisit], or
  /// [softDeleteVisit] for those specific operations — they carry the
  /// right guardrails. `updatedAt` is stamped automatically by the
  /// service layer regardless of what's passed here.
  ///
  /// If [data] contains an `address` key, it's compared against the
  /// visit's current stored address. Only a genuine change triggers a
  /// fresh Geocoding API call — re-saving the same address never
  /// re-geocodes. Geocoding is best-effort: a blank new address or a
  /// failed geocode never blocks the save — see [_resolveCoords]. On a
  /// genuine address change that can't be geocoded, coordinates are
  /// cleared (rather than left pointing at the old address) so the map
  /// preview honestly falls back to a placeholder.
  ///
  /// Throws [VisitValidationException] if [data] contains a `status`
  /// key that isn't one of the predefined [VisitStatus] values — this
  /// is the backstop that keeps free-text statuses out even if a
  /// caller bypasses [updateStatus].
  /// Books [visits] (one slot, one patient each) as one appointment: they
  /// share a new group id. A single visit is booked on its own. Returns
  /// the saved visits (with ids and the group id) in order.
  Future<List<Visit>> createVisitGroup(
    List<Visit> visits, {
    bool acknowledgeOverlap = false,
  }) async {
    if (visits.length > kMaxGroupPatients) {
      throw VisitValidationException(
        'One appointment can hold at most $kMaxGroupPatients patients.',
      );
    }
    final groupId = visits.length > 1 ? const Uuid().v4() : null;
    final saved = <Visit>[];
    for (final v in visits) {
      final grouped = v.copyWith(groupId: groupId);
      final id = await createVisit(
        grouped,
        acknowledgeOverlap: acknowledgeOverlap,
      );
      saved.add(grouped.copyWith(id: id));
    }
    return saved;
  }

  /// Adds [visit]'s patient to [lead]'s appointment: same slot, place and
  /// group. [lead] joins a new group if it was on its own.
  Future<({String visitId, String groupId})> addToGroup(
    Visit lead,
    Visit visit,
  ) async {
    var groupId = lead.groupId;
    if (groupId == null || groupId.isEmpty) {
      groupId = const Uuid().v4();
      await updateVisit(lead.id, {
        'groupId': groupId,
        'updatedAt': DateTime.now(),
      });
    }
    final id = await createVisit(
      visit.copyWith(
        groupId: groupId,
        scheduledStart: lead.scheduledStart,
        durationMinutes: lead.durationMinutes,
        visitType: lead.visitType,
        address: lead.address,
        latitude: lead.latitude,
        longitude: lead.longitude,
        mapsLink: lead.mapsLink,
      ),
      acknowledgeOverlap: true,
    );
    return (visitId: id, groupId: groupId);
  }

  /// Combines separately booked visits (seen together) into one
  /// appointment: all move to the earliest start, cover the whole span,
  /// and share one group id.
  Future<String> combineVisits(List<Visit> visits) async {
    if (visits.length < 2) return visits.firstOrNull?.groupId ?? '';
    if (visits.length > kMaxGroupPatients) {
      throw VisitValidationException(
        'One appointment can hold at most $kMaxGroupPatients patients.',
      );
    }
    final groupId =
        visits
            .map((v) => v.groupId)
            .firstWhere((g) => g != null && g.isNotEmpty, orElse: () => null) ??
        const Uuid().v4();
    final start = visits
        .map((v) => v.scheduledStart)
        .reduce((a, b) => a.isBefore(b) ? a : b);
    final end = visits
        .map((v) => v.scheduledEnd)
        .reduce((a, b) => a.isAfter(b) ? a : b);
    final minutes = end.difference(start).inMinutes;
    for (final v in visits) {
      if (v.scheduledStart != start || v.durationMinutes != minutes) {
        await rescheduleVisit(
          v.id,
          newStart: start,
          newDurationMinutes: minutes,
          acknowledgeOverlap: true,
        );
      }
      await updateVisit(v.id, {
        'groupId': groupId,
        'updatedAt': DateTime.now(),
      });
    }
    return groupId;
  }

  /// Takes [visit] out of its appointment (e.g. to cancel just one
  /// patient). When only one other patient is left, that visit becomes a
  /// single visit again.
  Future<void> leaveGroup(Visit visit, List<Visit> others) async {
    await updateVisit(visit.id, {'groupId': null, 'updatedAt': DateTime.now()});
    if (others.length == 1) {
      await updateVisit(others.first.id, {
        'groupId': null,
        'updatedAt': DateTime.now(),
      });
    }
  }

  Future<void> updateVisit(String visitId, Map<String, dynamic> data) async {
    if (data.containsKey('status')) {
      final raw = data['status'];
      final validValues = VisitStatus.values.map((s) => s.value).toSet();
      if (raw is! String || !validValues.contains(raw)) {
        throw VisitValidationException(
          'Invalid status "$raw". Must be one of: ${validValues.join(', ')}.',
        );
      }
    }

    if (data.containsKey('visitType')) {
      final raw = data['visitType'];
      final validValues = VisitType.values.map((t) => t.value).toSet();
      if (raw is! String || !validValues.contains(raw)) {
        throw VisitValidationException(
          'Invalid visitType "$raw". Must be one of: ${validValues.join(', ')}.',
        );
      }
    }

    final localData = Map<String, dynamic>.from(data);

    if (localData.containsKey('address')) {
      final newAddress = (localData['address'] as String?)?.trim() ?? '';
      final existing = await _localService.getVisit(visitId);
      final addressChanged =
          existing == null || existing.address.trim() != newAddress;

      if (addressChanged) {
        final coords = await _resolveCoords(
          existingLatitude: null,
          existingLongitude: null,
          address: newAddress,
        );
        localData['latitude'] = coords?.latitude;
        localData['longitude'] = coords?.longitude;
      }
    }

    localData['updatedAt'] = DateTime.now();
    // Whoever writes the session note (typed, Scribe, a scan, the assistant),
    // it is stamped, apart from the visit's own date.
    if (localData.containsKey('therapistNotes')) {
      localData.putIfAbsent('therapistNotesAt', () => localData['updatedAt']);
    }

    await _localService.updateVisit(visitId, localData);
    unawaited(_syncService.triggerPostWriteSync());
  }

  /// Moves an existing visit to a new start time and/or duration,
  /// re-running the same patient/overlap checks as [createVisit]
  /// (excluding the visit's own current slot from the conflict search).
  ///
  /// [quiet]: the server must not message the patient about it, and they
  /// still go by the time they had ([Visit.patientStart]). [tell]: the
  /// server messages them about it even with Visit updates off.
  Future<void> rescheduleVisit(
    String visitId, {
    required DateTime newStart,
    int? newDurationMinutes,
    bool acknowledgeOverlap = false,
    bool quiet = false,
    bool tell = false,
  }) async {
    final existing = await _localService.getVisit(visitId);
    if (existing == null) {
      throw VisitValidationException('No visit found with id "$visitId".');
    }

    final duration = newDurationMinutes ?? existing.durationMinutes;
    if (duration < kMinVisitDurationMinutes ||
        duration > kMaxVisitDurationMinutes) {
      throw VisitValidationException(
        'Visit duration must be between $kMinVisitDurationMinutes and '
        '$kMaxVisitDurationMinutes minutes.',
      );
    }

    final newEnd = newStart.add(Duration(minutes: duration));

    await _checkOverlap(
      patientId: existing.patientId,
      start: newStart,
      end: newEnd,
      excludeVisitId: visitId,
      acknowledgeOverlap: acknowledgeOverlap,
    );

    // A missed or cancelled visit given a time ahead is booked again.
    if (newStart.isAfter(DateTime.now()) &&
        (existing.status == VisitStatus.missed ||
            existing.status == VisitStatus.cancelled)) {
      await updateStatus(visitId, VisitStatus.scheduled);
    }
    await updateVisit(visitId, {
      'scheduledStart': newStart,
      'durationMinutes': duration,
      'givenStart': quiet ? existing.patientStart : null,
      'quietStart': quiet || tell ? newStart : null,
    });
    if (newStart != existing.scheduledStart) {
      await _followQueueReschedule(visitId, newStart);
    }
  }

  /// The clinic has told the patient the visit's present time itself, after
  /// a quiet move.
  Future<void> markPatientTold(String visitId) async {
    final visit = await _localService.getVisit(visitId);
    if (visit == null || visit.patientStart == visit.scheduledStart) return;
    await updateVisit(visitId, {'givenStart': visit.scheduledStart});
  }

  /// Updates only the [VisitStatus] — the enum is the only way to move
  /// a visit between states, so a free-text status can never slip in.
  ///
  /// With [autoMoneyTracking] on, marking a visit [VisitStatus.completed]
  /// also runs that type's completion workflow:
  /// - Appointments ([VisitType.clinic]): stamped [Visit.isPaid] at the
  ///   standard [kAppointmentCompletionFee] rate and a matching
  ///   [RevenueEntry] ([RevenueType.visit], income) is created in the
  ///   same step — same "flip the flag + create the ledger entry
  ///   together" shape as [recordPayment]. Skipped if the visit is
  ///   already paid, so re-completing a visit (e.g. Completed ->
  ///   Reopen -> Completed again) never creates a duplicate revenue
  ///   entry.
  /// - Visitations ([VisitType.home]): left unpaid (so the session
  ///   shows "Payment Pending" in the UI) and a linked [PendingPayment]
  ///   is created instead, at [kVisitationPendingPaymentAmount] —
  ///   editable from its details sheet — for the doctor to collect
  ///   later. See [RevenueRepository.markPendingPaymentAsPaid] and
  ///   [markVisitationPaymentPaid] for what happens once it's paid.
  ///   Skipped if a pending payment already exists for this visit, so
  ///   re-completing it never creates a duplicate.
  ///
  /// No separate write is needed to add this to the patient's Session
  /// History — that section renders live from this patient's [Visit]
  /// documents, so the completed visit (and its payment status) shows
  /// up there automatically.
  Future<void> updateStatus(String visitId, VisitStatus status) {
    // One at a time per visit, across every repository instance: the Schedule
    // and the Queue can both finish the same visit at once, and each reads
    // "not paid yet" before either writes. Without this both took the payment.
    final previous = _statusChains[visitId] ?? Future<void>.value();
    final run = previous
        .catchError((Object _) {})
        .then((_) => _applyStatus(visitId, status));
    _statusChains[visitId] = run;
    return run.whenComplete(() {
      if (identical(_statusChains[visitId], run)) _statusChains.remove(visitId);
    });
  }

  static final Map<String, Future<void>> _statusChains = {};

  static final _finished = StreamController<Visit>.broadcast();

  /// Every visit finished on this device and left unpaid, however it was
  /// finished (a screen, voice or Curo). The one place what follows a finish
  /// hangs from: CollectDueWatcher asks for the money and sets the reminders.
  static Stream<Visit> get finishedUnpaid => _finished.stream;

  Future<void> _applyStatus(String visitId, VisitStatus status) async {
    final before = await _localService.getVisit(visitId);

    await updateVisit(visitId, {'status': status.value});
    if (before != null) await _followQueue(before, status);

    if (status != VisitStatus.completed) return;
    if (before == null) return;
    if (before.isPaid) return;
    // Manual by default: the clinic records what it was actually paid. With
    // automatic money a clinic visit is booked below; a home one stays due.
    if (before.status != VisitStatus.completed &&
        (!autoMoneyTracking || before.visitType == VisitType.home)) {
      _finished.add(before);
    }
    if (!autoMoneyTracking) return;

    if (before.visitType == VisitType.clinic) {
      await updateVisit(visitId, {
        'isPaid': true,
        'amountCharged': kAppointmentCompletionFee,
      });

      final patient = await _patientRepository.getPatient(before.patientId);
      final now = DateTime.now();

      await _revenueRepository.createRevenueEntry(
        RevenueEntry(
          id: '',
          date: before.scheduledStart,
          description: 'Payment received for Appointment',
          amount: kAppointmentCompletionFee,
          type: RevenueType.visit,
          kind: TransactionKind.income,
          payer: patient?.fullName,
          patientId: before.patientId,
          visitId: before.id,
          createdAt: now,
          updatedAt: now,
        ),
      );
      return;
    }

    if (before.visitType == VisitType.home) {
      final existingPending = await _revenueRepository
          .getPendingPaymentForVisit(before.id);
      if (existingPending != null) return;

      final patient = await _patientRepository.getPatient(before.patientId);
      final now = DateTime.now();

      await _revenueRepository.createPendingPayment(
        PendingPayment(
          id: '',
          date: before.scheduledStart,
          description: 'Payment Received for Visitation',
          amount: kVisitationPendingPaymentAmount,
          payer: patient?.fullName,
          patientId: before.patientId,
          visitId: before.id,
          createdAt: now,
          updatedAt: now,
        ),
      );
    }
  }

  /// Keeps the visit's queue token in step when the Schedule changes the
  /// visit's status, so a token never outlives what it was for (a cancelled
  /// appointment still showing as Up next, a finished one still waiting).
  ///
  /// - completed: an open or skipped token is completed.
  /// - cancelled: an open or skipped token is cancelled.
  /// - missed: a waiting or called token is skipped (it can be requeued); one
  ///   already in consultation is left alone, the patient is here.
  /// - back to scheduled, from cancelled or missed: a cancelled or skipped
  ///   token is waiting again; from completed, a completed one is.
  ///
  /// Never blocks the visit change: a failure is logged.
  Future<void> _followQueue(Visit before, VisitStatus status) async {
    if (kIsWeb) return;
    try {
      final entry = await _queueLocal.getEntryByLinkedVisitId(before.id);
      if (entry == null) return;
      final s = entry.status;
      final open =
          s == QueueStatus.waiting ||
          s == QueueStatus.called ||
          s == QueueStatus.inConsultation;
      final now = DateTime.now();
      final data = <String, dynamic>{'updatedAt': now};
      switch (status) {
        case VisitStatus.completed:
          if (!open && s != QueueStatus.skipped) return;
          data['status'] = QueueStatus.completed.value;
          data['completedAt'] = now;
        case VisitStatus.cancelled:
          if (!open && s != QueueStatus.skipped) return;
          data['status'] = QueueStatus.cancelled.value;
        case VisitStatus.missed:
          if (s != QueueStatus.waiting && s != QueueStatus.called) return;
          data['status'] = QueueStatus.skipped.value;
        case VisitStatus.scheduled:
          final wasOff =
              before.status == VisitStatus.cancelled ||
              before.status == VisitStatus.missed;
          final reopened =
              before.status == VisitStatus.completed &&
              s == QueueStatus.completed;
          if (!reopened &&
              (!wasOff ||
                  (s != QueueStatus.cancelled && s != QueueStatus.skipped))) {
            return;
          }
          data['status'] = QueueStatus.waiting.value;
          if (wasOff) data['travelStartedAt'] = null;
          data['calledAt'] = null;
          data['consultationStartedAt'] = null;
          data['completedAt'] = null;
      }
      await _queueLocal.updateEntry(entry.id, data);
      unawaited(_syncService.triggerPostWriteSync());
    } catch (e) {
      debugPrint('Visit ${before.id}: queue token did not follow: $e');
    }
  }

  /// A visit that moved to a new time: its token moves with it, so no ghost
  /// is left at the old time. Same day: the token keeps its number and waits
  /// for the patient at the new time. Another day: the old token goes (the
  /// visit gets one on its new day). A token being seen or finished stays as
  /// it is, and so does a cancelled one on the same day.
  Future<void> _followQueueReschedule(String visitId, DateTime newStart) async {
    if (kIsWeb) return;
    try {
      final entry = await _queueLocal.getEntryByLinkedVisitId(visitId);
      if (entry == null ||
          entry.status == QueueStatus.inConsultation ||
          entry.status == QueueStatus.completed) {
        return;
      }
      if (queueDateKeyFor(newStart) == entry.queueDate) {
        if (entry.status == QueueStatus.cancelled) return;
        // Still missed (moved to a time already past): out of the line.
        final visit = await _localService.getVisit(visitId);
        if (visit?.status == VisitStatus.missed) return;
        // Already here, and moved to a time that has come: still waiting.
        final now = DateTime.now();
        if (entry.arrivedAt != null &&
            entry.status != QueueStatus.skipped &&
            !newStart.isAfter(now)) {
          return;
        }
        await _queueLocal.updateEntry(entry.id, {
          'status': QueueStatus.waiting.value,
          'checkedInAt': newStart,
          'travelStartedAt': null,
          'arrivedAt': null,
          'calledAt': null,
          'updatedAt': DateTime.now(),
        });
      } else {
        await _queueLocal.softDeleteEntry(entry.id);
      }
      unawaited(_syncService.triggerPostWriteSync());
    } catch (e) {
      debugPrint('Visit $visitId: queue token did not follow the move: $e');
    }
  }

  /// Settles the pending payment linked to a completed visitation:
  /// delegates to [RevenueRepository.markPendingPaymentAsPaid] (flips
  /// `PendingPayment.isPaid` and creates the matching income
  /// [RevenueEntry] using its current — possibly edited — amount,
  /// description, and date), then updates this visit's own
  /// [Visit.isPaid]/[Visit.amountCharged] to match, so the linked
  /// session in Session History flips from "Payment Pending" to "Paid"
  /// in the same step.
  ///
  /// Safe to call for a pending payment with no linked visit (e.g. a
  /// manually-added, standalone pending payment) — the visit-side
  /// update is simply skipped.
  Future<String> markVisitationPaymentPaid(
    String pendingPaymentId, {
    PaymentMode? mode,
    String? note,
  }) async {
    final pending = await _revenueRepository.getPendingPayment(
      pendingPaymentId,
    );

    final entryId = await _revenueRepository.markPendingPaymentAsPaid(
      pendingPaymentId,
      mode: mode,
      note: note,
    );

    if (pending?.visitId != null) {
      await updateVisit(pending!.visitId!, {
        'isPaid': true,
        'amountCharged': pending.amount,
      });
    }

    return entryId;
  }

  /// Updates only the [VisitType] — lets a booking be reclassified
  /// between clinic and home visitation after the fact without touching
  /// any other field.
  Future<void> updateVisitType(String visitId, VisitType visitType) {
    return updateVisit(visitId, {'visitType': visitType.value});
  }

  /// Marks a visit as cancelled. A real, legitimate cancellation
  /// (distinct from [softDeleteVisit]) — it stays visible in the
  /// patient's history as a cancelled appointment, and immediately
  /// frees up its slot for overlap purposes.
  Future<void> cancelVisit(String visitId) {
    return updateStatus(visitId, VisitStatus.cancelled);
  }

  /// Soft-deletes a visit (e.g. it was created by mistake). Deletes the
  /// document from Firestore and excludes it from local SQLite queries.
  Future<void> softDeleteVisit(String visitId) async {
    if (kIsWeb) {
      for (final collection in const ['appointments', 'visitations']) {
        await FirebaseFirestore.instance
            .collection(collection)
            .doc(visitId)
            .delete();
      }
      return;
    }

    // Local first: the sync deletes the cloud copy (from both collections)
    // when it can. Waiting for the cloud here hung the delete while offline.
    await _localService.updateVisit(visitId, {
      'isDeleted': true,
      'isActive': false,
      'updatedAt': DateTime.now(),
    }, pendingDelete: true);

    // Its token goes too, or the patient would stay in the line with no
    // visit behind them. A finished one stays as the day's record.
    try {
      final entry = await _queueLocal.getEntryByLinkedVisitId(visitId);
      if (entry != null && entry.status != QueueStatus.completed) {
        await _queueLocal.softDeleteEntry(entry.id);
      }
    } catch (e) {
      debugPrint('Visit $visitId: queue token was not removed: $e');
    }

    unawaited(_syncService.triggerPostWriteSync());
  }

  /// Records payment for a session: stamps `Visit.isPaid`/
  /// `Visit.amountCharged`, then creates the matching [RevenueEntry]
  /// ([RevenueType.visit], linked back via `patientId`/`visitId`) in the
  /// same step. Mirrors `RevenueRepository.markPendingPaymentAsPaid`'s
  /// "flip the flag + create the ledger entry together" shape, so a
  /// visit is never left paid-on-the-visit-record but missing from the
  /// revenue list, or vice versa.
  ///
  /// Looks up the patient's name for [RevenueEntry.payer] so the
  /// revenue list reads naturally without a separate join at read time.
  /// Falls back to a generic description if the patient record is
  /// missing (e.g. deleted after the visit) rather than blocking the
  /// payment from being recorded.
  ///
  /// Deliberately independent of [VisitStatus] — a session can be paid
  /// in advance while still [VisitStatus.scheduled], or marked
  /// completed and settled later, so this never requires the visit to
  /// already be completed.
  ///
  /// Throws [VisitValidationException] if [visitId] doesn't resolve to
  /// an existing visit, if it's already marked paid (call
  /// `RevenueRepository.softDeleteRevenueEntry` on the linked entry and
  /// revisit this method if a correction is genuinely needed — there is
  /// no bypass here), or if [amount] isn't greater than zero.
  Future<String> recordPayment(
    String visitId, {
    required double amount,
    PaymentMode? mode,
    String? note,
  }) async {
    final visit = await _localService.getVisit(visitId);
    if (visit == null) {
      throw VisitValidationException('No visit found with id "$visitId".');
    }
    if (visit.isPaid) {
      throw const VisitValidationException(
        'This visit is already marked as paid.',
      );
    }
    if (amount <= 0) {
      throw const VisitValidationException(
        'Payment amount must be greater than zero.',
      );
    }

    final patient = await _patientRepository.getPatient(visit.patientId);
    final now = DateTime.now();

    await updateVisit(visitId, {'isPaid': true, 'amountCharged': amount});

    final base = patient != null
        ? 'Session with ${patient.fullName}'
        : 'Session payment';
    final extra = note?.trim() ?? '';

    try {
      return await _revenueRepository.createRevenueEntry(
        RevenueEntry(
          id: '',
          date: now,
          description: extra.isEmpty ? base : '$base · $extra',
          amount: amount,
          type: RevenueType.visit,
          payer: patient?.fullName,
          paymentMode: mode?.value,
          patientId: visit.patientId,
          visitId: visit.id,
          createdAt: now,
          updatedAt: now,
        ),
      );
    } catch (_) {
      // No ledger entry, so not paid: a retry must be able to record it.
      await updateVisit(visitId, {
        'isPaid': false,
        'amountCharged': visit.amountCharged,
      });
      rethrow;
    }
  }

  /// Fetches a single visit by id, or null if it doesn't exist.
  Future<Visit?> getVisit(String visitId) async {
    if (kIsWeb) {
      final docA = await FirebaseFirestore.instance
          .collection('appointments')
          .doc(visitId)
          .get();
      if (docA.exists && docA.data() != null) {
        return Visit.fromMap(
          _decryptedFromFirestore(docA.data()!),
          id: docA.id,
        );
      }
      final docV = await FirebaseFirestore.instance
          .collection('visitations')
          .doc(visitId)
          .get();
      if (docV.exists && docV.data() != null) {
        return Visit.fromMap(
          _decryptedFromFirestore(docV.data()!),
          id: docV.id,
        );
      }
      return null;
    }
    return _localService.getVisit(visitId);
  }

  /// Streams active upcoming visits from [from] (defaults to now)
  /// onward, ordered by start time ascending.
  Stream<List<Visit>> watchUpcomingVisits({DateTime? from}) {
    if (kIsWeb) {
      final now = DateTime.now();
      final startFrom = from ?? now;
      // Reach back far enough to cover an explicit earlier [from].
      final reach = now.difference(startFrom) + const Duration(days: 1);
      return _watchWebVisits(
        back: reach > _webWindowBack ? reach : _webWindowBack,
      ).map((list) {
        final filtered = list
            .where((v) => !v.isDeleted && v.scheduledStart.isAfter(startFrom))
            .toList();
        filtered.sort((a, b) => a.scheduledStart.compareTo(b.scheduledStart));
        return filtered;
      });
    }
    return _localService.watchUpcomingVisits(from: from);
  }

  /// Streams today's scheduled visits (clinic + home combined).
  Stream<List<Visit>> watchTodaysVisits() {
    if (kIsWeb) {
      final now = DateTime.now();
      return _watchWebVisits().map((list) {
        final filtered = list
            .where(
              (v) =>
                  !v.isDeleted &&
                  v.scheduledStart.year == now.year &&
                  v.scheduledStart.month == now.month &&
                  v.scheduledStart.day == now.day,
            )
            .toList();
        filtered.sort((a, b) => a.scheduledStart.compareTo(b.scheduledStart));
        return filtered;
      });
    }
    return _localService.watchTodaysVisits();
  }

  /// Streams a single patient's visit history, most recent first.
  Stream<List<Visit>> watchVisitsForPatient(
    String patientId, {
    bool includeDeleted = false,
  }) {
    if (kIsWeb) {
      // One patient's whole history, not date-limited: it is small, and this
      // is the screen that must never be missing a visit.
      return _watchWebVisits(patientId: patientId).map((list) {
        final filtered = list
            .where(
              (v) =>
                  v.patientId == patientId && (includeDeleted || !v.isDeleted),
            )
            .toList();
        filtered.sort((a, b) => b.scheduledStart.compareTo(a.scheduledStart));
        return filtered;
      });
    }
    return _localService.watchVisitsForPatient(
      patientId,
      includeDeleted: includeDeleted,
    );
  }

  /// Streams patientId -> their most recent visit that has already
  /// occurred, refreshed automatically after every visit write. Powers
  /// the "Last Patient" summary card without querying per-patient.
  Stream<Map<String, Visit>> watchLastVisitPerPatient() {
    if (kIsWeb) {
      final now = DateTime.now();
      return _watchWebVisitsWithHistory().map((list) {
        final map = <String, Visit>{};
        final pastVisits = list
            .where((v) => !v.isDeleted && v.scheduledStart.isBefore(now))
            .toList();
        pastVisits.sort((a, b) => b.scheduledStart.compareTo(a.scheduledStart));
        for (final visit in pastVisits) {
          if (!map.containsKey(visit.patientId)) {
            map[visit.patientId] = visit;
          }
        }
        return map;
      });
    }
    return _localService.watchLastVisitPerPatient();
  }

  /// Streams the most recently created/updated visits (any status),
  /// newest first. Powers the dashboard's "Recent Activity" card.
  Stream<List<Visit>> watchRecentVisits() {
    if (kIsWeb) {
      // By last change, not by visit date: an old visit edited today belongs
      // here, so the window is on updatedAt.
      return _watchWebVisits(field: 'updatedAt', ahead: null).map((list) {
        final filtered = list.where((v) => !v.isDeleted).toList();
        filtered.sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
        return filtered;
      });
    }
    return _localService.watchRecentVisits();
  }

  /// Streams all non-deleted visits (past, present, and future) for calendar view.
  Stream<List<Visit>> watchAllVisits() {
    if (kIsWeb) {
      return _watchWebVisitsWithHistory().map((list) {
        final filtered = list.where((v) => !v.isDeleted).toList();
        filtered.sort((a, b) => b.scheduledStart.compareTo(a.scheduledStart));
        return filtered;
      });
    }
    return _localService.watchAllVisits();
  }

  /// Read-only overlap check for the UI to call live — e.g. as soon as
  /// the doctor picks a time — so it can show a warning *before* they
  /// even tap save. [createVisit] and [rescheduleVisit] re-run this
  /// check themselves regardless, so this is a courtesy for a
  /// responsive UI, never the only line of defense.
  Future<List<Visit>> findOverlapping({
    required DateTime start,
    required DateTime end,
    String? excludeVisitId,
  }) {
    return _localService.findOverlapping(
      start: start,
      end: end,
      excludeVisitId: excludeVisitId,
    );
  }

  // ---------------- internal helpers ----------------

  void _validate(Visit visit) {
    if (visit.patientId.trim().isEmpty) {
      throw const VisitValidationException('A visit must have a patientId.');
    }
    // Address is intentionally optional (matching _AddVisitDialog's
    // "Address (optional)" field) — this app is still offline/in-person
    // only, but a visit can be created before the address is nailed
    // down, or with maps support not yet configured. Geocoding is
    // handled separately as best-effort — see _resolveCoords.
    if (visit.durationMinutes < kMinVisitDurationMinutes ||
        visit.durationMinutes > kMaxVisitDurationMinutes) {
      throw VisitValidationException(
        'Visit duration must be between $kMinVisitDurationMinutes and '
        '$kMaxVisitDurationMinutes minutes.',
      );
    }
    if (!visit.scheduledStart.isBefore(visit.scheduledEnd)) {
      throw const VisitValidationException(
        'A visit must have a positive duration.',
      );
    }
  }

  // ignore: unused_element
  Future<void> _checkPatient(String patientId) async {
    final patient = await _patientRepository.getPatient(patientId);
    if (patient == null) {
      throw PatientNotFoundException(patientId);
    }
    if (patient.isArchived) {
      throw InactivePatientException(patientId);
    }
  }

  Future<void> _checkOverlap({
    required String patientId,
    required DateTime start,
    required DateTime end,
    String? excludeVisitId,
    required bool acknowledgeOverlap,
  }) async {
    final conflicts = await _localService.findOverlapping(
      start: start,
      end: end,
      excludeVisitId: excludeVisitId,
    );

    if (conflicts.isEmpty) return;

    // The same patient can never legitimately be at two visits at
    // once — that's never something to "acknowledge", it's just wrong,
    // regardless of how much headroom is left under the max-overlap cap.
    final samePatientConflicts = conflicts.where(
      (v) => v.patientId == patientId,
    );
    if (samePatientConflicts.isNotEmpty) {
      throw SamePatientDoubleBookingException(samePatientConflicts.first);
    }

    if (conflicts.length >= kMaxOverlappingVisits) {
      throw VisitOverlapLimitExceededException(conflicts);
    }

    if (!acknowledgeOverlap) {
      throw VisitOverlapWarning(conflicts);
    }
  }

  /// Resolves the coordinates to save for a visit, without ever blocking
  /// the save itself:
  /// - If [existingLatitude]/[existingLongitude] are both already
  ///   present, reuse them as-is (no network call).
  /// - If [address] is blank (it's an optional field), there's nothing
  ///   to geocode — returns `null`.
  /// - Otherwise attempts [_geocodeAddress]. If that fails for any
  ///   reason — bad/unrecognized address, no network, or no real Google
  ///   Maps key set up yet ([MapsKey] empty) — the failure is swallowed and `null` is returned
  ///   instead of propagating [GeocodingException]. The visit still
  ///   saves; the map preview just falls back to a placeholder image
  ///   until a resolvable address (and a real API key) are in place.
  Future<({double latitude, double longitude})?> _resolveCoords({
    required double? existingLatitude,
    required double? existingLongitude,
    required String address,
  }) async {
    if (existingLatitude != null && existingLongitude != null) {
      return (latitude: existingLatitude, longitude: existingLongitude);
    }
    if (address.trim().isEmpty) return null;
    try {
      return await _geocodeAddress(address);
    } on GeocodingException {
      return null;
    }
  }

  /// Calls the Google Geocoding API to resolve [address] into
  /// coordinates. Never returns partial/invalid data — any failure
  /// (network error, non-200 response, unparseable body, "not found"
  /// status, or a missing lat/lng in the result) surfaces as a
  /// [GeocodingException] instead. Callers that want a save to succeed
  /// regardless of geocoding outcome should go through [_resolveCoords]
  /// rather than calling this directly.
  Future<({double latitude, double longitude})> _geocodeAddress(
    String address,
  ) async {
    final trimmed = address.trim();
    late final Map<String, dynamic> body;
    final apiKey = await MapsKey.load();
    if (apiKey.isEmpty) {
      throw const GeocodingException('No Google Maps key is set up.');
    }
    final uri = Uri.https('maps.googleapis.com', '/maps/api/geocode/json', {
      'address': trimmed,
      'key': apiKey,
    });

    final http.Response response;
    try {
      response = await http.get(uri);
    } catch (_) {
      throw const GeocodingException(
        'Could not reach the geocoding service. Check your connection '
        'and try again.',
      );
    }

    if (response.statusCode != 200) {
      throw GeocodingException(
        'Geocoding request failed (HTTP ${response.statusCode}). '
        'Please try again.',
      );
    }

    try {
      body = jsonDecode(response.body) as Map<String, dynamic>;
    } catch (_) {
      throw const GeocodingException(
        'Received an unexpected response while locating this address.',
      );
    }

    final status = body['status'] as String?;
    final results = body['results'] as List<dynamic>?;
    if (status != 'OK' || results == null || results.isEmpty) {
      throw GeocodingException(
        'Could not find a location for "$trimmed". Please check the '
        'address and try again.',
      );
    }

    double? lat;
    double? lng;
    try {
      final location =
          (results.first as Map<String, dynamic>)['geometry']
              as Map<String, dynamic>?;
      final coords = location?['location'] as Map<String, dynamic>?;
      lat = (coords?['lat'] as num?)?.toDouble();
      lng = (coords?['lng'] as num?)?.toDouble();
    } catch (_) {
      // Fall through — handled by the null check below.
    }
    if (lat == null || lng == null) {
      throw GeocodingException(
        'Could not determine coordinates for "$trimmed".',
      );
    }

    return (latitude: lat, longitude: lng);
  }
}
