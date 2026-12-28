import 'package:doctor_management_app/core/layout/device_layout.dart';
import 'package:doctor_management_app/core/ui/cru_route.dart';
import 'package:doctor_management_app/core/utils/app_notice.dart';
import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:inspire_blur/inspire_blur.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:firebase_storage/firebase_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:doctor_management_app/firebase_options.dart';
import 'package:doctor_management_app/core/clinic/clinic_access.dart';
import 'package:doctor_management_app/core/clinic/clinic_models.dart';
import 'package:doctor_management_app/core/clinic/clinic_permission.dart';
import 'package:doctor_management_app/core/clinic/clinic_session.dart';
import 'package:doctor_management_app/core/models/doctor_specialty.dart';
import 'package:doctor_management_app/core/providers/specialty_provider.dart';
import 'package:doctor_management_app/features/dental/dental_features.dart';
import 'package:doctor_management_app/core/router/app_router.dart';
import 'package:doctor_management_app/core/startup/startup_cover.dart';
import 'package:doctor_management_app/features/advisor/data/advisor_background.dart';
import 'package:doctor_management_app/features/app_lock/app_lock_gate.dart';
import 'package:doctor_management_app/core/services/auth_service.dart';
import 'package:doctor_management_app/core/services/home_widget_channel.dart';
import 'package:doctor_management_app/core/services/account_server_check.dart';
import 'package:doctor_management_app/core/services/app_check_setup.dart';
import 'package:doctor_management_app/core/utils/plan_modules.dart';
import 'package:doctor_management_app/core/services/cipher_heal.dart';
import 'package:doctor_management_app/core/services/encryption_key_manager.dart';
import 'package:doctor_management_app/core/services/device_session_service.dart';
import 'package:doctor_management_app/core/services/firestore_account_reset.dart';
import 'package:doctor_management_app/core/services/firestore_sync_service.dart';
import 'package:doctor_management_app/core/services/initial_firestore_migration_service.dart';
import 'package:doctor_management_app/core/services/local_database_service.dart';
import 'package:doctor_management_app/core/services/low_end_mode.dart';
import 'package:doctor_management_app/core/services/map_sdk.dart';
import 'package:doctor_management_app/core/services/maps_key.dart';
import 'package:doctor_management_app/core/pdf/services/generated_document_sync.dart';
import 'package:doctor_management_app/core/services/storage_sync_queue.dart';
import 'package:doctor_management_app/features/dental/records/dental_photo_cloud_sync.dart';
import 'package:doctor_management_app/features/dental/records/recall_rule_sync.dart';
import 'package:doctor_management_app/features/inventory/data/services/inventory_receipt_sync.dart';
import 'package:doctor_management_app/core/services/local_storage_manager.dart';
import 'package:doctor_management_app/features/radiology/data/radiology_cloud_sync.dart';
import 'package:doctor_management_app/features/scribe/data/services/scribe_audio_sync.dart';
import 'package:doctor_management_app/features/scribe/presentation/consultation_scribe_launcher.dart';
import 'package:doctor_management_app/core/theme/cru_theme.dart';
import 'package:doctor_management_app/features/calendar_sync/calendar_sync_providers.dart';
import 'package:doctor_management_app/features/settings/data/appearance_provider.dart';
import 'package:doctor_management_app/features/voice/presentation/voice_overlay.dart';
import 'package:doctor_management_app/shared/widgets/live_cursor/live_cursor_overlay.dart';
import 'package:doctor_management_app/features/tutorial/presentation/tutorial_overlay.dart';
import 'package:doctor_management_app/features/files/data/files_cloud_sync.dart';
import 'package:doctor_management_app/features/files/data/files_repository.dart';
import 'package:doctor_management_app/features/files/lan/device_registry_service.dart';
import 'package:doctor_management_app/features/files/lan/lan_mdns_service.dart';
import 'package:doctor_management_app/features/files/lan/lan_lifecycle.dart';
import 'package:doctor_management_app/features/files/lan/lan_server.dart';
import 'package:doctor_management_app/features/files/lan/lan_startup.dart';
import 'package:doctor_management_app/features/files/data/incoming_open_in.dart';
import 'package:doctor_management_app/features/files/lan/offline_offer_queue.dart';
import 'package:doctor_management_app/features/files/data/wifi_offers.dart';
import 'package:doctor_management_app/features/files/presentation/incoming_card.dart'
    show markOfferHandled;

const bool _useFirebaseEmulators = bool.fromEnvironment(
  'USE_FIREBASE_EMULATORS',
  defaultValue: false,
);

/// 10.0.2.2 is the host machine as seen from the Android emulator. Pass
/// `--dart-define=EMULATOR_HOST=<pc-lan-ip>` for a physical phone, or
/// `localhost` for Windows / web.
const String _emulatorHost = String.fromEnvironment(
  'EMULATOR_HOST',
  defaultValue: '10.0.2.2',
);

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // The nav glass's shaders, loaded early so its first frame doesn't jank.
  unawaited(Inspire.warmUp());
  // The stored look (Day or Evening, text size) is read before the first
  // frame, so the app doesn't open in the default look and then switch.
  await preloadAppearance();

  // The splash is on screen from the first frame while everything else
  // starts (_boot), then carries on over the app until the first screen has
  // settled, and fades away over it (see StartupHost).
  runApp(
    ProviderScope(
      child: StartupHost(boot: _boot(), app: const MoodyDashboardApp()),
    ),
  );
}

/// Everything that must be ready before the app can be built: Firebase, the
/// data layer's wiring, and the feature sync registrations.
Future<void> _boot() async {
  await MapSdk.load();
  try {
    await Firebase.initializeApp(
      options: DefaultFirebaseOptions.currentPlatform,
    );
  } on FirebaseException catch (e) {
    // Android starts the default app natively from google-services.json; if
    // its options differ from ours, keep the native one rather than crash.
    if (e.code != 'duplicate-app') rethrow;
  }

  await setupAppCheck();

  if (_useFirebaseEmulators) {
    await FirebaseAuth.instance.useAuthEmulator(_emulatorHost, 9099);

    // Without this, every read and write goes to the real database while the
    // emulators are running — the same trap the storage line below avoids.
    FirebaseFirestore.instance.useFirestoreEmulator(_emulatorHost, 8080);

    FirebaseFunctions.instanceFor(
      region: 'asia-south1',
    ).useFunctionsEmulator(_emulatorHost, 5001);

    // Without this, debug uploads go to the real bucket even while the
    // emulators are running.
    await FirebaseStorage.instance.useStorageEmulator(_emulatorHost, 9199);
  }

  // The default retry window is about ten minutes, far too long for a clinic
  // that is offline: give up quickly and let StorageSyncQueue retry later.
  FirebaseStorage.instance.setMaxUploadRetryTime(const Duration(seconds: 30));
  FirebaseStorage.instance.setMaxOperationRetryTime(
    const Duration(seconds: 30),
  );

  FirebaseFirestore.instance.settings = const Settings(
    persistenceEnabled: false,
  );

  if (kIsWeb) {
    _wireWebEncryptionKeyLoading();
  } else {
    // Windows, like mobile, is local-first: it has a full SQLite backend
    // (see WindowsDatabase / LocalDatabaseService) and its repositories read
    // from that local DB. It must therefore run the doctor-scoped startup so
    // the local DB is initialised, migrated and kept in sync — otherwise the
    // DB is never populated and every screen is empty. Only Web reads
    // Firestore directly.
    _wireDoctorScopedStartup();
  }
  MapsKey.loadOnSignIn();
  AccountServerCheck.start(onSignedOut: _showForcedLogoutSnackBar);
  PlanModules.instance.start();
  // Each feature that keeps a cloud path on its own record says how, before
  // the queue can finish an upload it left waiting.
  RadiologyCloudSync.register();
  ScribeAudioSync.register();
  GeneratedDocumentSync.register();
  InventoryReceiptSync.register();
  DentalPhotoCloudSync.register();
  FilesRepository.register();
  StorageSyncQueue.instance.start();

  IncomingOpenIn.start();

  if (!kIsWeb && Platform.isAndroid) {
    unawaited(registerAdvisorBackgroundWork());
  }

  // One prefs read and one channel call; a failure leaves Low-end mode off.
  try {
    await LowEndMode.init();
  } catch (_) {}
}

final GlobalKey<ScaffoldMessengerState> rootScaffoldMessengerKey =
    GlobalKey<ScaffoldMessengerState>();

void _showForcedLogoutSnackBar(String reason) {
  WidgetsBinding.instance.addPostFrameCallback((_) {
    final messenger = rootScaffoldMessengerKey.currentState;

    if (messenger != null && messenger.mounted) {
      try {
        messenger.showIsland(
          // The app's toast (see CruTheme): never red, red is for allergies.
          SnackBar(content: Text(reason), duration: const Duration(seconds: 5)),
        );
      } catch (e) {
        debugPrint('Could not show forced logout snackbar: $e');
      }
    }
  });
}

/// On Web there's no background sync to start — repositories read/write
/// Firestore directly — but they still call FieldCipher.encrypt/decrypt, so
/// the clinic's key still needs to be loaded as soon as someone signs in, and
/// cleared on sign-out. (Windows is local-first; see [_wireDoctorScopedStartup].)
void _wireWebEncryptionKeyLoading() {
  _followClinic(
    platform: 'Web',
    open: (user, access) async {
      await EncryptionKeyManager.instance.loadForDoctor(access.clinicId);
      // Nothing local to open on Web: the key is all the first screen needs.
      StartupCover.dataReady.value = true;
    },
    close: () async {
      // Started on first use here (see FilesCloudSync).
      FilesCloudSync.instance.stop();
      if (!kIsWeb) await LocalDatabaseService.instance.close();
      EncryptionKeyManager.instance.clear();
    },
  );
}

/// Runs the first-time pull, then starts sync, off the startup path. Does
/// nothing if the person signed out or switched clinic while it ran, so a
/// stale session never starts sync after its own shutdown.
Future<void> _migrateThenSync(
  InitialFirestoreMigrationService migration, {
  required String clinicId,
  required String uid,
}) async {
  try {
    await migration.runIfNeeded();
  } catch (e) {
    debugPrint('Background first sync failed: $e');
  }
  final stillSignedIn =
      FirebaseAuth.instance.currentUser?.uid == uid &&
      ClinicSession.instance.access?.clinicId == clinicId;
  if (!stillSignedIn) return;
  try {
    await FirestoreSyncService.instance.start();
  } catch (e) {
    debugPrint('Starting sync failed: $e');
  }
}

/// Starts (and re-starts) the local-first data layer strictly in response
/// to actual sign-in state, rather than unconditionally at cold start.
///
/// This matters for two reasons:
/// 1. At a cold start, nobody may be signed in yet (Google/Phone-OTP
///    happens *inside* the app) — running migration/sync before that would
///    either be denied by Firestore rules or, if rules were ever loosened,
///    pull every doctor's data onto the device. See
///    InitialFirestoreMigrationService for the bug this used to cause.
/// 2. It's also what catches a *different* doctor signing in on a device
///    that already has another doctor's data cached — before touching
///    anything else, it wipes the stale cache so the two doctors' data
///    can never mix locally.
void _wireDoctorScopedStartup() {
  _followClinic(
    platform: 'Local-first',
    // Order matters: the key must be loaded before migration/sync try to
    // decrypt anything, and the local cache must be confirmed to belong to
    // this clinic and person before anything is written into it.
    open: (user, access) async {
      await EncryptionKeyManager.instance.loadForDoctor(access.clinicId);
      await LocalDatabaseService.instance.ensureLocalDataMatchesSignedInDoctor(
        LocalDatabaseService.scopeFor(access.clinicId, user.uid),
      );
      // Turns any unreadable ciphertext left in the local rows back into text.
      await CipherHeal.run();
      // The local data is open and this person's: the dashboard, held back
      // under the opening splash until now, may be built.
      StartupCover.dataReady.value = true;
      // The first pull of a clinic's data (migration) needs the network, and
      // offline it can take a long while to give up. Only that case runs in
      // the background; once a device has done it, this is a quick local
      // check and start() below stays awaited, as before. Screens read from
      // the local database and are told when the rows land. Sync still starts
      // only after the migration, so the order is unchanged.
      final migration = InitialFirestoreMigrationService.instance;
      if (await migration.hasWorkToDo()) {
        unawaited(
          _migrateThenSync(migration, clinicId: access.clinicId, uid: user.uid),
        );
      } else {
        // Not while the opening splash is still fading away: starting sync
        // is database work that would stutter the fade.
        await StartupCover.afterReveal;
        await FirestoreSyncService.instance.start();
      }
      FilesCloudSync.instance.ensureStarted();
      // The rest can wait: run now, it competes with the first screen.
      _laterStartup?.cancel();
      _laterStartup = Timer(const Duration(seconds: 4), () {
        // Not if they signed out or changed clinic meanwhile. The latest
        // access is used, as the server may have corrected the cached one.
        final latest = ClinicSession.instance.access;
        if (FirebaseAuth.instance.currentUser?.uid != user.uid ||
            latest == null ||
            latest.clinicId != access.clinicId) {
          return;
        }
        // Turns recall rules into recall records for the server sweep (once).
        if (latest.can(ClinicPermission.clinicalView)) {
          unawaited(RecallRuleSync.backfillOnce(latest.clinicId));
        }
        // Study images that never reached the cloud (imported before uploads
        // existed, or before the study had a patient). In the background.
        unawaited(RadiologyCloudSync.catchUp());
        // Keeps this device within the storage limit set in Settings.
        LocalStorageManager.instance.start();
        // Start LAN HTTPS server, register presence, start offline queue & mDNS in background
        unawaited(_startLanServices(latest, user.uid));
      });
    },
    close: () async {
      _laterStartup?.cancel();
      _laterStartup = null;
      await _lanTeamWatch?.cancel();
      _lanTeamWatch = null;
      LanLifecycle.instance.stop();
      WifiOffers.instance.stop();
      await LanMdnsService.instance.stopBroadcast();
      OfflineOfferQueue.instance.stop();
      await DeviceRegistryService.instance.stop();
      await LanServer.instance.stop();
      LocalStorageManager.instance.stop();
      FilesCloudSync.instance.stop();
      await FirestoreSyncService.instance.stop();
      await LocalDatabaseService.instance.close();
      EncryptionKeyManager.instance.clear();
    },
  );
}

/// Start-up jobs held back until the first screen has settled (see
/// [_wireDoctorScopedStartup]).
Timer? _laterStartup;

/// Waits for an owner's first colleague (see [_startLanServices]).
StreamSubscription<QuerySnapshot<Map<String, dynamic>>>? _lanTeamWatch;

/// Nearby sharing runs only where it can be used: switched on in Settings
/// (on by default), for someone who may see clinical records, in a clinic
/// with more than one person. Anywhere else the server would only bring up
/// a Windows Firewall prompt. A member always has the owner as a colleague;
/// an owner watches the member list, so sharing starts as soon as someone
/// joins instead of on the next app start. The team answer is remembered
/// for starts without internet.
Future<void> _startLanServices(ClinicAccess access, String myUid) async {
  LanStartup.starter = () => _startLanServices(access, myUid);
  await _lanTeamWatch?.cancel();
  _lanTeamWatch = null;
  if (!access.can(ClinicPermission.clinicalView)) return;
  final prefs = await SharedPreferences.getInstance();
  if (!(prefs.getBool('crudoc.lan.enabled') ?? true)) return;
  if ((Platform.isIOS || Platform.isMacOS) &&
      !(prefs.getBool(LanStartup.askedKey) ?? false)) {
    return;
  }
  if (access.clinicId != myUid) return _runLanServices(access.clinicId, myUid);

  final key = 'crudoc.lan.team.${access.clinicId}';
  var started = false;
  Future<void> startOnce() async {
    if (started) return;
    started = true;
    await _lanTeamWatch?.cancel();
    _lanTeamWatch = null;
    await _runLanServices(access.clinicId, myUid);
  }

  // Offline start: trust the last answer.
  if (prefs.getBool(key) ?? false) unawaited(startOnce());
  _lanTeamWatch = FirebaseFirestore.instance
      .collection('clinics')
      .doc(access.clinicId)
      .collection('members')
      .where('active', isEqualTo: true)
      .snapshots()
      .listen((snap) async {
        final team = snap.docs.any((d) => d.id != myUid);
        await prefs.setBool(key, team);
        if (team) await startOnce();
      }, onError: (Object e) => debugPrint('[LanStartup] members: $e'));
}

Future<void> _runLanServices(String clinicId, String myUid) async {
  try {
    final lanPort = await LanServer.instance.start();
    await DeviceRegistryService.instance.start(
      clinicId: clinicId,
      myUid: myUid,
      port: lanPort,
    );
    OfflineOfferQueue.instance.start(clinicId: clinicId);
    WifiOffers.instance.start(
      clinicId: clinicId,
      uid: myUid,
      onReceived: markOfferHandled,
    );
    LanLifecycle.instance.start();
    unawaited(LanMdnsService.instance.startBroadcast(port: lanPort));
  } catch (e) {
    debugPrint('[LanStartup] Non-critical LAN startup notice: $e');
  }
}

/// Signs people in and out of their clinic's data. On sign-in it loads
/// which clinic they work in ([ClinicSession]); every time that answer
/// changes it closes the old clinic's data and [open]s the new one. Joining
/// a clinic re-opens; being removed from one (the answer falls back to
/// their own uid) clears that clinic off this device and signs them out.
/// Changes are handled one at a time, in order.
void _followClinic({
  required String platform,
  required Future<void> Function(User user, ClinicAccess access) open,
  required Future<void> Function() close,
}) {
  String? openedUid;
  String? openedClinicId;
  var queue = Future<void>.value();

  Future<void> onAccess(ClinicAccess? access) async {
    final user = FirebaseAuth.instance.currentUser;
    if (access == null || user == null) {
      if (openedUid != null) {
        StartupCover.dataReady.value = false;
        await close();
      }
      openedUid = null;
      openedClinicId = null;
      return;
    }
    if (access.uid != user.uid) return;
    if (openedUid == user.uid && openedClinicId == access.clinicId) return;

    final wasInClinic = openedUid == user.uid ? openedClinicId : null;
    if (openedUid != null) {
      StartupCover.dataReady.value = false;
      await close();
    }
    openedUid = null;
    openedClinicId = null;

    if (wasInClinic != null &&
        wasInClinic != user.uid &&
        access.clinicId == user.uid) {
      await _forgetClinicOnDevice(wasInClinic, user.uid);
      await FirebaseAuth.instance.signOut();
      _showForcedLogoutSnackBar('You no longer have access to this clinic.');
      return;
    }

    // Removed while signed out, or moved to another clinic: drop the old
    // clinic's copy from this device.
    final previous = ClinicSession.instance.previousClinicId;
    if (previous != null) await _forgetClinicOnDevice(previous, user.uid);

    await open(user, access);
    openedUid = user.uid;
    openedClinicId = access.clinicId;
    await _copyMemberProfile(user);
  }

  ClinicSession.instance.stream.listen((access) {
    queue = queue.then((_) async {
      try {
        await onAccess(access);
      } catch (error, stackTrace) {
        debugPrint('$platform clinic startup failed: $error');
        debugPrint(stackTrace.toString());
      }
    });
  });

  String? signedInUid;
  FirebaseAuth.instance.authStateChanges().listen((user) async {
    try {
      if (user == null) {
        DeviceSessionService.instance.stopSessionMonitoring();
        await DeviceSessionService.instance.clearSessionToken();
        ClinicSession.instance.clear();
        unawaited(HomeWidgetChannel.clear());
        if (signedInUid != null) {
          // Firestore is shut down only once the clinic's data layer has
          // stopped (the clear above queues that): shutting it down under a
          // running sync, say an edit still uploading, crashed the app.
          // Registered now so a quick sign-in waits; `queue` is read after
          // the clear has reached it.
          await FirestoreAccountReset.start(
            after: Future<void>.delayed(Duration.zero).then((_) => queue),
          );
        }
        signedInUid = null;
        return;
      }
      // Nothing reads Firestore for this person until the previous
      // person's cache is gone.
      await FirestoreAccountReset.done;
      signedInUid = user.uid;

      // A sign-in saved on this device is confirmed with the server, so a
      // deleted or suspended account doesn't keep working until its token
      // expires.
      unawaited(
        AccountServerCheck.check(onSignedOut: _showForcedLogoutSnackBar),
      );

      DeviceSessionService.instance.startSessionMonitoring(
        user.uid,
        onForcedLogout: (reason) {
          debugPrint('$platform forced logout: $reason');
          _showForcedLogoutSnackBar(reason);
        },
      );

      await ClinicSession.instance.load(user.uid);
    } catch (error, stackTrace) {
      debugPrint('$platform startup auth bootstrap failed: $error');
      debugPrint(stackTrace.toString());
    }
  });
}

/// Clears what this device kept for a clinic the person no longer works
/// in: its cache file and its cached data key. Never touches anyone's own
/// (owner) data.
Future<void> _forgetClinicOnDevice(String clinicId, String uid) async {
  if (clinicId == uid) return;
  try {
    if (!kIsWeb) {
      await LocalDatabaseService.instance.deleteDatabaseForScope(
        LocalDatabaseService.scopeFor(clinicId, uid),
      );
    }
    await EncryptionKeyManager.instance.forgetCachedKey(clinicId);
  } catch (error) {
    debugPrint('Could not clear clinic $clinicId from this device: $error');
  }
}

/// A doctor who joined a clinic, or whose specialty an admin changed, gets
/// the clinic's choice copied to their own profile (the app keeps an
/// encrypted copy there too, so the server doesn't write it). Dental
/// features are copied once only; after that the dentist changes them in
/// Settings.
Future<void> _copyMemberProfile(User user) async {
  final member = ClinicSession.instance.member;
  if (member == null || member.kind != MemberKind.doctor) return;
  try {
    final profile =
        (await FirebaseFirestore.instance
                .collection('users')
                .doc(user.uid)
                .get())
            .data() ??
        const <String, dynamic>{};
    if (member.specialty.isNotEmpty &&
        member.specialty != profile['specialty']) {
      await saveDoctorSpecialty(
        DoctorSpecialty.fromString(member.specialty),
        user: user,
      );
    }
    final dental = DentalFeature.parse(member.dentalFeatures);
    if (dental != null &&
        dental.isNotEmpty &&
        profile['dentalFeatures'] == null) {
      await saveDentalFeatures(dental);
    }
  } catch (error) {
    debugPrint('Could not copy the clinic profile: $error');
  }
}

Future<void> _signOutFromLock() async {
  try {
    await AuthService().signOut();
  } catch (e) {
    debugPrint('Sign out from the lock screen failed: $e');
  }
  appRouter.go('/auth');
}

ThemeData _withPageMotion(ThemeData t) =>
    t.copyWith(pageTransitionsTheme: CruPageMotion.theme);

class MoodyDashboardApp extends ConsumerWidget {
  const MoodyDashboardApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final appearance = ref.watch(resolvedAppearanceProvider);
    final textSize = ref.watch(textSizePreferenceProvider);
    // Copies upcoming visits to the phone's calendar while one is connected.
    ref.watch(calendarSyncRunnerProvider);
    final isEvening = appearance == CruAppearance.evening;

    return MaterialApp.router(
      scaffoldMessengerKey: rootScaffoldMessengerKey,
      debugShowCheckedModeBanner: false,
      title: 'CruDoc',
      // Starts in Calm Clinical Night (Evening) theme by default, fully toggleable across the app
      theme: _withPageMotion(CruTheme.day()),
      darkTheme: _withPageMotion(CruTheme.evening()),
      themeMode: isEvening ? ThemeMode.dark : ThemeMode.light,
      routerConfig: appRouter,
      builder: (context, child) {
        final mediaQuery = MediaQuery.of(context);
        final systemScale = mediaQuery.textScaler.scale(1);
        // The first-run tour dims everything, the voice pill included.
        final app = TutorialHost(
          // The live cursor floats above everything, the voice pill and
          // island included, and never takes a touch.
          child: LiveCursorOverlay(
            child: VoiceOverlay(
              child: ConsultationScribeLauncher(
                child: child ?? const SizedBox.shrink(),
              ),
            ),
          ),
        );
        // Low-end mode reads as "animations off" to everything below, the
        // backdrop, island and CruMotion.of included.
        return ValueListenableBuilder<bool>(
          valueListenable: LowEndMode.enabled,
          builder: (context, lowEnd, _) => MediaQuery(
            data: mediaQuery.copyWith(
              textScaler: TextScaler.linear(systemScale * textSize.scale),
              disableAnimations: lowEnd || mediaQuery.disableAnimations,
            ),
            // App lock sits over everything, the tour, voice and cursor
            // included.
            child: AppLockGate(
              onSignOut: _signOutFromLock,
              // Tablets and PCs get the PC layout; narrower than 1024 it is
              // scaled down, routes, dialogs and sheets included.
              child: usesDesktopLayout(context)
                  ? ScaleToMinWidth(child: app)
                  : app,
            ),
          ),
        );
      },
    );
  }
}
