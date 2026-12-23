import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:doctor_management_app/core/clinic/clinic_access.dart';
import 'package:doctor_management_app/core/clinic/clinic_session.dart';
import 'package:doctor_management_app/core/services/demo_session_service.dart';

/// Helper utility for real-time doctor feature locking and subscription expiry.
class DoctorFeatureGuard {
  /// Base modules that remain active during subscription expiry.
  static const List<String> baseModules = [
    'dashboard',
    'patients',
    'appointments',
    'inventory',
  ];

  /// Default set of modules if unspecified.
  static const List<String> defaultModules = [
    'dashboard',
    'revenue',
    'patients',
    'appointments',
    'inventory',
    'home_visits',
    'ai_assistant',
    'ai_agentic_calling',
    'omnichannel_messaging',
    'multi_device_access',
    'queue',
  ];

  /// Checks if a module is a core base module.
  static bool isBaseModule(String moduleKey) {
    return baseModules.contains(moduleKey.toLowerCase());
  }

  /// What to allow when the server has not answered: offline, refused, or
  /// still loading.
  ///
  /// Never [defaultModules]. That is the full paid list, so handing it out
  /// for want of an answer let an expired doctor unlock the app by turning
  /// off their wifi - the app asks who may use what, hears nothing, and
  /// used to read the silence as a yes.
  ///
  /// A doctor whose connection drops keeps the plan we last saw from the
  /// server, so paying for the app does not mean needing a signal. Past
  /// [PlanCache.maxAge] that answer is too old to trust and the base
  /// modules are all that is left.
  static List<String> get offlineFallback =>
      PlanCache.fresh ?? List<String>.from(baseModules);

  /// Listens to real-time updates for enabled modules of current logged-in doctor.
  /// Strictly reflects what the Super Admin sets in Firestore `users/{uid}.enabledModules`.
  ///
  /// This is the clinic's plan. Someone working in another person's clinic
  /// gets that clinic's plan (`clinics/{id}`, kept in step with the owner's
  /// account); what their role allows is applied by the shell
  /// (`clinic_tabs.dart`). Follows the person's clinic as it changes.
  static Stream<List<String>> watchEnabledModules([User? user]) {
    final currentUser = user ?? FirebaseAuth.instance.currentUser;
    if (currentUser == null) {
      // The demo has no Firebase user and is meant to show the whole app.
      // Nobody else gets the full list for want of a signed-in account.
      return Stream.value(
        DemoSessionService.isDemoMode ? defaultModules : offlineFallback,
      );
    }

    StreamSubscription<ClinicAccess?>? accessSub;
    StreamSubscription<DocumentSnapshot<Map<String, dynamic>>>? docSub;
    String? followedPath;
    late final StreamController<List<String>> controller;

    void follow(ClinicAccess? access) {
      final staff = access != null && !access.isOwner;
      final doc = staff
          ? FirebaseFirestore.instance
                .collection('clinics')
                .doc(access.clinicId)
          : FirebaseFirestore.instance.collection('users').doc(currentUser.uid);
      if (doc.path == followedPath) return;
      followedPath = doc.path;
      docSub?.cancel();
      docSub = doc.snapshots().listen(
        (snap) {
          final modules = _modulesFrom(snap.data());
          // The last answer from the server, kept so a later offline start
          // has something true to go on instead of a guess.
          if (snap.data() != null) PlanCache.save(modules);
          controller.add(modules);
        },
        // No answer is not a yes. Offline, or refused: the plan we last
        // saw, and failing that the base modules.
        onError: (_) => controller.add(offlineFallback),
      );
    }

    controller = StreamController<List<String>>(
      onListen: () {
        follow(ClinicSession.instance.access);
        accessSub = ClinicSession.instance.stream.listen(follow);
      },
      onCancel: () async {
        await accessSub?.cancel();
        await docSub?.cancel();
      },
    );
    return controller.stream;
  }

  /// The plan's modules from a `users` or `clinics` document: everything
  /// configured, or only the base modules once the plan has expired.
  static List<String> _modulesFrom(Map<String, dynamic>? data) {
    // No document for a signed-in doctor is not something to unlock on.
    if (data == null) return offlineFallback;
    final status = (data['status'] as String? ?? 'active').toLowerCase();

    DateTime? expiresDate;
    final rawExpires = data['expiresDate'];
    if (rawExpires is Timestamp) {
      expiresDate = rawExpires.toDate();
    } else if (rawExpires is String) {
      expiresDate = DateTime.tryParse(rawExpires);
    }

    final now = DateTime.now();
    final isExpired =
        (expiresDate != null && expiresDate.isBefore(now)) ||
        status == 'expired';

    // Read enabledModules list explicitly configured by Super Admin
    final rawList = data['enabledModules'] as List<dynamic>?;
    final modulesList = rawList != null
        ? rawList.map((e) => e.toString().toLowerCase()).toList()
        : List<String>.from(defaultModules);

    if (isExpired) {
      // If expired, only allow base modules that are configured in modulesList
      return modulesList.where((m) => baseModules.contains(m)).toList();
    }
    return modulesList;
  }

  /// Maps mobile shell tab index to feature module key.
  static String getModuleKeyForTab(int tabIndex) {
    switch (tabIndex) {
      case 0:
        return 'dashboard';
      case 1:
        return 'patients'; // Patient Records tab
      case 2:
        return 'inventory'; // Inventory tab
      case 3:
        return 'revenue'; // Revenue Analytics tab
      case 4:
        return 'appointments'; // Events / Visitation tab
      case 5:
        return 'campaigns'; // Patient Campaigns tab
      case 6:
        return 'queue'; // Walk-in Queue tab
      default:
        return 'dashboard';
    }
  }

  /// Returns user-friendly title for a tab.
  static String getTabTitle(int tabIndex) {
    switch (tabIndex) {
      case 0:
        return 'Dashboard';
      case 1:
        return 'Patient Records';
      case 2:
        return 'Inventory Management';
      case 3:
        return 'Revenue & Financials';
      case 4:
        return 'Appointments & Events';
      case 5:
        return 'Patient Campaigns';
      case 6:
        return 'Walk-in Queue';
      default:
        return 'Feature';
    }
  }

  /// Maps a **desktop shell** tab index to its feature module key.
  ///
  /// The desktop shell's tab order does not match the mobile shell's
  /// (an "Invoices" tab is inserted at index 1 and "Campaigns" is appended
  /// at the end), so it cannot reuse [getModuleKeyForTab] — doing so
  /// silently gated every desktop tab against the wrong module (e.g. the
  /// desktop "Patients" tab was being locked/unlocked based on whether
  /// `inventory` was enabled, not `patients`).
  static String getModuleKeyForDesktopTab(int tabIndex) {
    switch (tabIndex) {
      case 0:
        return 'dashboard';
      case 1:
        return 'patients';
      case 2:
        return 'inventory';
      case 3:
        return 'revenue';
      case 4:
        return 'appointments';
      case 5:
        return 'campaigns'; // Patient Campaigns tab
      case 6:
        return 'ai_assistant'; // Scribe tab
      case 7:
        return 'queue'; // Walk-in Queue tab
      default:
        return 'dashboard';
    }
  }

  /// Returns the user-friendly title for a **desktop shell** tab. Companion
  /// to [getModuleKeyForDesktopTab] — see that method for why this can't
  /// share [getTabTitle]'s mobile tab order.
  static String getDesktopTabTitle(int tabIndex) {
    switch (tabIndex) {
      case 0:
        return 'Dashboard';
      case 1:
        return 'Patient Records';
      case 2:
        return 'Inventory Management';
      case 3:
        return 'Revenue & Financials';
      case 4:
        return 'Appointments & Events';
      case 5:
        return 'Patient Campaigns';
      case 6:
        return 'Voice Scribe';
      case 7:
        return 'Walk-in Queue';
      default:
        return 'Feature';
    }
  }

  /// Checks if a module is enabled in the active modules list.
  /// Strictly respects what the Super Admin configures in `enabledModules`.
  static bool isEnabled(List<String> enabledModules, String moduleKey) {
    final key = moduleKey.toLowerCase();
    // Campaigns send WhatsApp, SMS and email, so they come with the
    // messaging module (Super Admin has no separate switch for them).
    if (key == 'campaigns') {
      return enabledModules.contains('campaigns') ||
          enabledModules.contains('omnichannel_messaging');
    }
    return enabledModules.contains(key);
  }
}

/// The last module list the server gave us, on this device, for this
/// doctor. Read when there is no answer to be had - see
/// [DoctorFeatureGuard.offlineFallback].
///
/// Not a security boundary: anything on the device can be edited by
/// someone determined enough. It is here so a network drop does not take
/// a paying doctor's features away, and so an expired one gains nothing
/// by pulling the plug. What actually costs money - AI, messaging,
/// reminders - is checked again on the server by `requirePlanModule`.
class PlanCache {
  PlanCache._();

  static const _base = 'plan.modules.v1';
  static const _savedAtSuffix = '.savedAt';

  /// How long a saved answer is worth trusting with no contact at all.
  static const maxAge = Duration(days: 7);

  static List<String>? _modules;
  static DateTime? _savedAt;
  static String? _forKey;

  static String get _key {
    String? uid;
    try {
      uid = FirebaseAuth.instance.currentUser?.uid;
    } catch (_) {}
    return uid == null || uid.isEmpty ? _base : '$_base.$uid';
  }

  /// Reads this device's saved answer into memory. Called at start-up, so
  /// the first frame after an offline launch already has it.
  static Future<void> load() async {
    final key = _key;
    try {
      final p = await SharedPreferences.getInstance();
      final list = p.getStringList(key);
      final at = p.getInt('$key$_savedAtSuffix');
      _forKey = key;
      _modules = list;
      _savedAt = at == null ? null : DateTime.fromMillisecondsSinceEpoch(at);
    } catch (_) {
      // A device that cannot read its own preferences gets the base
      // modules, which is what no answer means anyway.
      _forKey = key;
      _modules = null;
      _savedAt = null;
    }
  }

  /// Keeps [modules] as the answer for this doctor.
  static Future<void> save(List<String> modules) async {
    final key = _key;
    final now = DateTime.now();
    _forKey = key;
    _modules = List<String>.from(modules);
    _savedAt = now;
    try {
      final p = await SharedPreferences.getInstance();
      await p.setStringList(key, modules);
      await p.setInt('$key$_savedAtSuffix', now.millisecondsSinceEpoch);
    } catch (_) {
      // In memory for this run is better than nothing; the next start
      // falls back to the base modules.
    }
  }

  /// The saved answer if it is this doctor's and still young enough,
  /// otherwise null.
  static List<String>? get fresh {
    // Someone else signed in on this device: their plan is not this one's.
    if (_forKey != _key) return null;
    final modules = _modules;
    final at = _savedAt;
    if (modules == null || at == null) return null;
    if (DateTime.now().difference(at) > maxAge) return null;
    return List<String>.from(modules);
  }

  /// Forgets what is held for the signed-in doctor, on sign-out.
  static Future<void> clear() async {
    final key = _key;
    _modules = null;
    _savedAt = null;
    _forKey = null;
    try {
      final p = await SharedPreferences.getInstance();
      await p.remove(key);
      await p.remove('$key$_savedAtSuffix');
    } catch (_) {}
  }
}
