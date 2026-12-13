import 'dart:async';
import 'dart:convert';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:doctor_management_app/core/services/demo_session_service.dart';

import 'package:doctor_management_app/core/clinic/clinic_access.dart';
import 'package:doctor_management_app/core/clinic/clinic_models.dart';
import 'package:doctor_management_app/core/clinic/clinic_permission.dart';

/// Which clinic the signed-in person works in and what they may do there.
///
/// [tenantId] is the value stamped into every record's `doctorId` field and
/// used in `doctors/{id}/` storage paths. For a clinic owner, or a doctor
/// working alone, it equals their own uid.
class ClinicSession {
  ClinicSession._();
  static final ClinicSession instance = ClinicSession._();

  ClinicAccess? _access;
  ClinicMember? _member;
  String? _previousClinicId;
  String? _lastLoadedUid;
  StreamSubscription<DocumentSnapshot<Map<String, dynamic>>>?
  _memberSubscription;
  StreamSubscription<DocumentSnapshot<Map<String, dynamic>>>?
  _clinicSubscription;

  /// The clinic-level settings the current access was built from. Kept so a
  /// change to the member doc and a change to the clinic doc can each
  /// rebuild access without re-reading the other.
  ({bool adminClinicalAccess, String clinicalAccessScope})? _clinicSettings;

  final StreamController<ClinicAccess?> _streamController =
      StreamController<ClinicAccess?>.broadcast();
  final StreamController<void> _removedController =
      StreamController<void>.broadcast();

  ClinicAccess? get access => _access;
  ClinicMember? get member =>
      _member; // last loaded member doc; null for a solo owner
  Stream<ClinicAccess?> get stream =>
      _streamController.stream; // emits on load, role change, removal, clear

  /// Tenant for data. Falls back to the signed-in uid (solo doctor).
  String? get tenantId {
    final fromAccess = access?.clinicId;
    if (fromAccess != null && fromAccess.isNotEmpty) return fromAccess;
    try {
      return FirebaseAuth.instance.currentUser?.uid;
    } catch (_) {
      return null;
    }
  }

  /// Whether this person may hold a patient's notes and conditions.
  ///
  /// Those live on the patient record itself, which the front desk and
  /// admins read too, so for anyone without clinical access they are kept
  /// off the device, hidden, and never sent up from an edit. No access yet
  /// (a solo doctor, the demo) holds them, like every other permission here.
  bool get holdsClinicalFields =>
      access?.can(ClinicPermission.clinicalView) ?? true;

  @visibleForTesting
  void setAccessForTesting(ClinicAccess? access) {
    _access = access;
  }

  /// Emits once when the member doc goes inactive or disappears.
  Stream<void> get removed => _removedController.stream;

  /// The cached `clinic.activeId.<uid>` from before the last [load], when it
  /// differs from the clinic just loaded (used by T21 to clean up).
  String? get previousClinicId => _previousClinicId;

  /// 0. Owner only: if the last answer was "your own clinic", emit the cached
  ///    access at once, then carry on; the server answer emits again.
  /// 1. users/{uid}.clinicId (missing/empty → uid).
  /// 2. clinicId == uid → ClinicAccess.owner(uid).
  ///    Else read clinics/{clinicId}/members/{uid}: active → fromMember;
  ///    missing or inactive → ClinicAccess.owner(uid) and emit removed.
  /// 3. Cache clinicId and access.toJson() in SharedPreferences
  ///    (`clinic.activeId.<uid>`, `clinic.access.<uid>`). If Firestore is
  ///    unreachable, use the cache; no cache → owner(uid).
  /// 4. Keep a snapshot listener on the member doc (non-owners) and re-emit
  ///    when perms/role/active change.
  Future<ClinicAccess> load(String uid) async {
    _lastLoadedUid = uid;
    await _cancelListeners();

    final prefs = await SharedPreferences.getInstance();
    final cachedActiveBefore = prefs.getString('clinic.activeId.$uid');
    // Owner only: open from the last answer so the first screen doesn't wait
    // on the network. Members of someone else's clinic wait for the server.
    // Skipped if a sign-out or another load came in meanwhile.
    if (cachedActiveBefore == uid && _lastLoadedUid == uid) {
      _emitCachedOwner(prefs, uid);
    }
    // Whether this person, as owner, may open medical records. Read from the
    // token (no Firestore read), so a solo doctor's start-up is unchanged.
    final ownerClinical = !await _carriesNonClinicalOwnerClaim();

    try {
      // 1. users/{uid}.clinicId (missing/empty → uid).
      final userSnap = await FirebaseFirestore.instance
          .collection('users')
          .doc(uid)
          .get();

      final userData = userSnap.data();
      final rawClinicId = userData?['clinicId'] as String?;
      final clinicId = (rawClinicId != null && rawClinicId.trim().isNotEmpty)
          ? rawClinicId.trim()
          : uid;

      // 2. clinicId == uid → ClinicAccess.owner(uid).
      if (clinicId == uid) {
        _member = null;
        final access = ClinicAccess.owner(uid, clinical: ownerClinical);
        _access = access;

        _setPreviousClinicId(cachedActiveBefore, clinicId);
        await _saveCache(prefs, uid, clinicId, access);

        _streamController.add(access);
        return access;
      }

      // Else read clinics/{clinicId}/members/{uid}
      final memberSnap = await FirebaseFirestore.instance
          .collection('clinics')
          .doc(clinicId)
          .collection('members')
          .doc(uid)
          .get();

      if (!memberSnap.exists || memberSnap.data() == null) {
        _member = null;
        final access = ClinicAccess.owner(uid);
        _access = access;

        _setPreviousClinicId(cachedActiveBefore, uid);
        await _saveCache(prefs, uid, uid, access);

        _streamController.add(access);
        _removedController.add(null);
        return access;
      }

      final memberData = memberSnap.data()!;
      final member = ClinicMember.fromMap(uid, memberData);

      if (!member.active) {
        _member = null;
        final access = ClinicAccess.owner(uid);
        _access = access;

        _setPreviousClinicId(cachedActiveBefore, uid);
        await _saveCache(prefs, uid, uid, access);

        _streamController.add(access);
        _removedController.add(null);
        return access;
      }

      // active → fromMember
      _member = member;
      final settings = await _readClinicSettings(clinicId);
      _clinicSettings = settings;
      final access = ClinicAccess.fromMember(
        clinicId,
        member,
        adminClinicalAccess: settings.adminClinicalAccess,
        clinicalAccessScope: settings.clinicalAccessScope,
      );
      _access = access;

      _setPreviousClinicId(cachedActiveBefore, clinicId);
      await _saveCache(prefs, uid, clinicId, access);

      _streamController.add(access);

      // 4. Keep snapshot listeners on the member doc and the clinic doc
      //    (non-owners) and re-emit when perms/role/active change, or when
      //    the owner changes adminClinicalAccess / clinicalAccessScope.
      _listenToMemberDoc(clinicId, uid);
      _listenToClinicDoc(clinicId);

      return access;
    } on FirebaseException catch (e) {
      if (e.code != 'permission-denied') {
        return _loadFromCache(prefs, uid, cachedActiveBefore, ownerClinical);
      }
      // The rules hide a member doc once it is inactive or gone, so a
      // denied read means this person was removed from the clinic. Falling
      // back to the cache here would hand them their old role.
      _member = null;
      final access = ClinicAccess.owner(uid);
      _access = access;
      _setPreviousClinicId(cachedActiveBefore, uid);
      await _saveCache(prefs, uid, uid, access);
      _streamController.add(access);
      _removedController.add(null);
      return access;
    } catch (_) {
      return _loadFromCache(prefs, uid, cachedActiveBefore, ownerClinical);
    }
  }

  /// Reads the cached [ClinicAccess] for [uid] without touching Firestore.
  /// Returns null when nothing has been cached yet.
  Future<ClinicAccess?> loadCachedOnly(String uid) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final cachedJsonStr = prefs.getString('clinic.access.$uid');
      if (cachedJsonStr != null) {
        final decoded = jsonDecode(cachedJsonStr) as Map<String, dynamic>;
        final access = ClinicAccess.fromJson(decoded);
        _access = access;
        _member = null;
        return access;
      }
    } catch (_) {}
    return null;
  }

  /// Emits the cached access when it is this person's own clinic. Anything
  /// missing or unreadable does nothing: [load] then waits for the server.
  void _emitCachedOwner(SharedPreferences prefs, String uid) {
    try {
      final cachedJsonStr = prefs.getString('clinic.access.$uid');
      if (cachedJsonStr == null) return;
      final access = ClinicAccess.fromJson(
        jsonDecode(cachedJsonStr) as Map<String, dynamic>,
      );
      if (access.clinicId != uid) return;
      _access = access;
      _member = null;
      _setPreviousClinicId(uid, uid);
      _streamController.add(access);
    } catch (_) {}
  }

  /// 3. Firestore unreachable: use the cache; no cache → owner(uid).
  ClinicAccess _loadFromCache(
    SharedPreferences prefs,
    String uid,
    String? cachedActiveBefore, [
    bool ownerClinical = true,
  ]) {
    final cachedJsonStr = prefs.getString('clinic.access.$uid');
    if (cachedJsonStr != null) {
      try {
        final decoded = jsonDecode(cachedJsonStr) as Map<String, dynamic>;
        final access = ClinicAccess.fromJson(decoded);
        _access = access;
        _member = null;
        _setPreviousClinicId(cachedActiveBefore, access.clinicId);
        _streamController.add(access);
        return access;
      } catch (_) {}
    }

    final fallback = ClinicAccess.owner(uid, clinical: ownerClinical);
    _access = fallback;
    _member = null;
    _setPreviousClinicId(cachedActiveBefore, uid);
    _streamController.add(fallback);
    return fallback;
  }

  /// The nonClinicalOwner claim ensureClinic puts on a manager who owns the
  /// clinic. Uses the cached token, so it works offline; anything unreadable
  /// counts as no claim, the same as every solo doctor.
  Future<bool> _carriesNonClinicalOwnerClaim() async {
    try {
      final token = await FirebaseAuth.instance.currentUser?.getIdTokenResult();
      return token?.claims?['nonClinicalOwner'] == true;
    } catch (_) {
      return false;
    }
  }

  /// The two clinic-level access settings, read in one fetch.
  ///
  /// An absent `adminClinicalAccess` or an unreachable clinic reads as
  /// `true`, the same permissive default the rules use for a clinic whose
  /// backfill has not run; an absent scope reads as `'clinic'`, which is
  /// what every clinic did before the setting existed.
  Future<({bool adminClinicalAccess, String clinicalAccessScope})>
  _readClinicSettings(String clinicId) async {
    try {
      final snap = await FirebaseFirestore.instance
          .collection('clinics')
          .doc(clinicId)
          .get();
      return _settingsFrom(snap.data());
    } catch (_) {
      return (adminClinicalAccess: true, clinicalAccessScope: 'clinic');
    }
  }

  static ({bool adminClinicalAccess, String clinicalAccessScope}) _settingsFrom(
    Map<String, dynamic>? data,
  ) => (
    adminClinicalAccess: data?['adminClinicalAccess'] != false,
    clinicalAccessScope: data?['clinicalAccessScope'] == 'assigned'
        ? 'assigned'
        : 'clinic',
  );

  /// Rebuilds access from the current member and clinic settings and emits it.
  void _emitMemberAccess(String clinicId) {
    final m = _member;
    final s = _clinicSettings;
    if (m == null || s == null) return;
    final newAccess = ClinicAccess.fromMember(
      clinicId,
      m,
      adminClinicalAccess: s.adminClinicalAccess,
      clinicalAccessScope: s.clinicalAccessScope,
    );
    _access = newAccess;
    _streamController.add(newAccess);
    // Keep the offline cache in step, so a restart without a connection
    // does not bring back the access from before the change.
    final uid = _lastLoadedUid;
    if (uid != null) {
      unawaited(
        SharedPreferences.getInstance()
            .then((prefs) => _saveCache(prefs, uid, clinicId, newAccess))
            .catchError((_) {}),
      );
    }
  }

  /// The owner's adminClinicalAccess and clinicalAccessScope live on the
  /// clinic doc, not on anyone's member doc. Without this listener an admin
  /// or doctor kept their old access until they restarted the app.
  void _listenToClinicDoc(String clinicId) {
    _clinicSubscription = FirebaseFirestore.instance
        .collection('clinics')
        .doc(clinicId)
        .snapshots()
        .listen(
          (snap) {
            if (!snap.exists) return;
            final s = _settingsFrom(snap.data());
            if (s == _clinicSettings) return;
            _clinicSettings = s;
            _emitMemberAccess(clinicId);
          },
          // A denied read here means this person left the clinic; the
          // member listener reports that.
          onError: (_) {},
        );
  }

  /// Fields are cleared before awaiting, so a [load] that starts while this
  /// is still cancelling never has its new listeners wiped.
  Future<void> _cancelListeners() async {
    final member = _memberSubscription;
    final clinic = _clinicSubscription;
    _memberSubscription = null;
    _clinicSubscription = null;
    _clinicSettings = null;
    await member?.cancel();
    await clinic?.cancel();
  }

  void _listenToMemberDoc(String clinicId, String uid) {
    _memberSubscription = FirebaseFirestore.instance
        .collection('clinics')
        .doc(clinicId)
        .collection('members')
        .doc(uid)
        .snapshots()
        .listen(
          (snap) async {
            if (!snap.exists || snap.data() == null) {
              _leaveClinic(uid);
              return;
            }

            final m = ClinicMember.fromMap(uid, snap.data()!);
            if (!m.active) {
              _leaveClinic(uid);
              return;
            }

            _member = m;
            _clinicSettings ??= await _readClinicSettings(clinicId);
            _emitMemberAccess(clinicId);
          },
          onError: (Object error) {
            // The rules hide a member doc as soon as it is switched off or
            // deleted, so that change arrives as a refusal rather than a
            // snapshot. Before this, a deactivated person stayed in the
            // clinic until they restarted the app.
            if (error is FirebaseException &&
                error.code == 'permission-denied') {
              _leaveClinic(uid);
            } else {
              _removedController.add(null);
            }
          },
        );
  }

  /// This person no longer works in the clinic: fall back to their own
  /// practice, which signs them out of the clinic (see main.dart), and keep
  /// the offline cache in step so a restart without a connection doesn't
  /// bring the clinic back.
  void _leaveClinic(String uid) {
    _member = null;
    final fallback = ClinicAccess.owner(uid);
    _access = fallback;
    _streamController.add(fallback);
    _removedController.add(null);
    unawaited(
      SharedPreferences.getInstance()
          .then((prefs) => _saveCache(prefs, uid, uid, fallback))
          .catchError((_) {}),
    );
  }

  void _setPreviousClinicId(String? cachedBefore, String loadedClinicId) {
    if (cachedBefore != null &&
        cachedBefore.isNotEmpty &&
        cachedBefore != loadedClinicId) {
      _previousClinicId = cachedBefore;
    } else {
      _previousClinicId = null;
    }
  }

  Future<void> _saveCache(
    SharedPreferences prefs,
    String uid,
    String clinicId,
    ClinicAccess access,
  ) async {
    await prefs.setString('clinic.activeId.$uid', clinicId);
    await prefs.setString('clinic.access.$uid', jsonEncode(access.toJson()));
  }

  /// Re-runs [load] for the current user (after joining a clinic).
  Future<ClinicAccess?> reload() async {
    final uid = _lastLoadedUid ?? FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) return null;
    return load(uid);
  }

  void clear() {
    unawaited(_cancelListeners());
    _access = null;
    _member = null;
    _previousClinicId = null;
    _lastLoadedUid = null;
    _streamController.add(null);
  }
}

final clinicAccessProvider = StreamProvider<ClinicAccess?>((ref) async* {
  yield ClinicSession.instance.access;
  yield* ClinicSession.instance.stream;
});

/// clinics/{tenantId} as a [Clinic]; null when the doc doesn't exist (solo).
final activeClinicProvider = StreamProvider<Clinic?>((ref) {
  final access = ref.watch(clinicAccessProvider).value;
  final tenantId = access?.clinicId ?? ClinicSession.instance.tenantId;
  if (tenantId == null) {
    return Stream.value(null);
  }

  return FirebaseFirestore.instance
      .collection('clinics')
      .doc(tenantId)
      .snapshots()
      .map((snap) {
        if (!snap.exists || snap.data() == null) {
          return null;
        }
        return Clinic.fromMap(snap.id, snap.data()!);
      });
});

/// Whether the signed-in person may do [ClinicPermission] in their clinic.
/// Always true for an owner or a doctor working alone (their access grants
/// every permission).
///
/// Denies while no clinic access has resolved. [ResponsiveShell] holds the
/// app on a loading screen until it has, so the only case that reaches here
/// is the demo session, which has no clinic of its own and is allowed
/// everything. Defaulting to allow instead would briefly offer actions the
/// person may not have, and in a medical app the wrong default is the
/// permissive one.
final clinicCanProvider = Provider.family<bool, ClinicPermission>((ref, p) {
  final access = ref.watch(clinicAccessProvider).value;
  if (access != null) return access.can(p);
  return DemoSessionService.isDemoMode;
});
