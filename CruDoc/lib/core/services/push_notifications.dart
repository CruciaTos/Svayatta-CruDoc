import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:crypto/crypto.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:timezone/data/latest_all.dart' as tz_data;
import 'package:timezone/timezone.dart' as tz;

import 'package:doctor_management_app/core/utils/app_notice.dart';
import 'package:doctor_management_app/features/advisor/data/advisor_notice_handler.dart';
import 'package:doctor_management_app/features/app_lock/app_lock_controller.dart';
import 'package:doctor_management_app/features/advisor/domain/advisor_notice_actions.dart';

/// Opens what a tapped notification is about. Gets the message data; its
/// 'type' says what it is ('referral', 'file_offer'...).
typedef PushRoute = void Function(Map<String, dynamic> data);

/// System notifications for this device, and its push registration.
///
/// Pushes (Firebase Cloud Messaging) reach Android and iOS even when the app
/// is closed: the server sends them to every token in
/// `users/{uid}/device_tokens`. Windows and macOS have no such push, so
/// while the app runs they show the same news as a native notification,
/// raised from a Firestore listener ([show]).
///
/// Never throws: a missing permission or plugin only means no notification.
class PushNotifications {
  PushNotifications._();

  static final PushNotifications instance = PushNotifications._();

  /// Android channel for referrals; the server sends pushes to it too.
  static const referralChannel = AndroidNotificationChannel(
    'referrals',
    'Referrals',
    description: 'Referrals other doctors send you, and their replies',
    importance: Importance.high,
  );

  /// Android channel for files colleagues send (pushes of type
  /// 'file_offer'; functions/src/file_offers.ts sends them to it).
  static const filesChannel = AndroidNotificationChannel(
    'files',
    'Files',
    description: 'Files colleagues in your clinic send you',
    importance: Importance.high,
  );

  /// Android channel for answers to bug reports and feedback (pushes of
  /// type 'support_ticket'; functions/src/support_tickets.ts sends them).
  static const supportChannel = AndroidNotificationChannel(
    'support',
    'Support',
    description: 'When an issue you reported is resolved',
    importance: Importance.high,
  );

  /// Android channel for to-do reminders (bills, renewals, chores) and
  /// tasks a colleague assigns you. Scheduled on the device itself.
  static const tasksChannel = AndroidNotificationChannel(
    'tasks',
    'Tasks and reminders',
    description: 'Reminders for your to-dos and tasks assigned to you',
    importance: Importance.high,
  );

  /// Android channel for clinic advisor alerts and morning summaries.
  static const advisorChannel = AndroidNotificationChannel(
    'advisor',
    'Clinic advisor',
    description: 'Urgent clinic suggestions and morning summaries',
    importance: Importance.high,
  );

  final FlutterLocalNotificationsPlugin _plugin =
      FlutterLocalNotificationsPlugin();
  Future<bool>? _ready;
  StreamSubscription<String>? _tokenSub;
  final List<StreamSubscription<RemoteMessage>> _openSubs = [];
  String? _registeredUid;
  Map<String, dynamic>? _pendingLaunchData;

  /// What a tapped notification (local or push) opens, by its data
  /// 'type'; [_fallbackRoute] for any type without a route of its own.
  final Map<String, PushRoute> _routes = {};
  PushRoute? _fallbackRoute;

  /// Sets what tapping a notification whose data 'type' is [type] opens.
  /// A null [type] covers every type without a route of its own.
  void setRoute(String? type, PushRoute open) {
    if (type == null) {
      _fallbackRoute = open;
    } else {
      _routes[type] = open;
    }
    final pending = _pendingLaunchData;
    if (pending != null) {
      final pendingType = pending['type'];
      if (type == null || (pendingType is String && pendingType == type)) {
        _pendingLaunchData = null;
        scheduleMicrotask(
          () => AppLockController.runWhenUnlocked(() => open(pending)),
        );
      }
    }
  }

  /// Removes [open] from [type] (null: the fallback), if it is still the
  /// route there.
  void clearRoute(String? type, PushRoute open) {
    if (type == null) {
      if (_fallbackRoute == open) _fallbackRoute = null;
    } else if (_routes[type] == open) {
      _routes.remove(type);
    }
  }

  void _open(Map<String, dynamic> data) {
    final type = data['type'];
    final route = (type is String ? _routes[type] : null) ?? _fallbackRoute;
    if (route == null) return;
    // A tapped notification opens its target once the app is unlocked.
    AppLockController.runWhenUnlocked(() => route(data));
  }

  /// A local notification's payload (its data as JSON) back as data.
  static Map<String, dynamic> _payloadData(String? payload) {
    if (payload == null || payload.isEmpty) return const {};
    try {
      final data = jsonDecode(payload);
      return data is Map ? Map<String, dynamic>.from(data) : const {};
    } catch (_) {
      return const {};
    }
  }

  /// The payload's data, plus 'do' when one of its buttons was tapped.
  static Map<String, dynamic> _responseData(NotificationResponse? response) {
    final data = _payloadData(response?.payload);
    final action = response?.actionId;
    if (data.isEmpty || action == null || action.isEmpty) return data;
    return {...data, 'do': action};
  }

  /// Android details for [channel]; long text expands, and [actions] become
  /// buttons under it.
  static AndroidNotificationDetails _androidDetails(
    AndroidNotificationChannel channel,
    String body,
    List<NoticeAction> actions,
  ) => AndroidNotificationDetails(
    channel.id,
    channel.name,
    channelDescription: channel.description,
    importance: Importance.high,
    priority: Priority.high,
    styleInformation: BigTextStyleInformation(body),
    actions: [
      for (final a in actions)
        AndroidNotificationAction(
          a.id,
          a.label,
          showsUserInterface: !kAdviceBackgroundActions.contains(a.id),
          // A reply keeps its notification until the answer replaces it.
          cancelNotification: a.hint == null,
          inputs: [
            if (a.hint case final hint?)
              AndroidNotificationActionInput(label: hint),
          ],
        ),
    ],
  );

  /// Whether a system notification would actually appear on this phone.
  Future<bool> canNotify() async {
    if (kIsWeb || !Platform.isAndroid || !await _init()) return false;
    final android = _plugin
        .resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin
        >();
    return await android?.areNotificationsEnabled() ?? false;
  }

  static bool get _hasPush => !kIsWeb && (Platform.isAndroid || Platform.isIOS);

  /// Initializes the local notification plugin (safe to call repeatedly).
  Future<bool> ensureInitialized({bool requestPermissions = true}) =>
      _init(requestPermissions: requestPermissions);

  Future<bool> _init({bool requestPermissions = true}) =>
      _ready ??= _doInit(requestPermissions: requestPermissions);

  Future<bool> _doInit({bool requestPermissions = true}) async {
    if (kIsWeb || Platform.isLinux) return false;
    try {
      const darwin = DarwinInitializationSettings(
        requestAlertPermission: false,
        requestBadgePermission: false,
        requestSoundPermission: false,
      );
      await _plugin.initialize(
        settings: const InitializationSettings(
          android: AndroidInitializationSettings('@mipmap/ic_launcher'),
          iOS: darwin,
          macOS: darwin,
          windows: WindowsInitializationSettings(
            appName: 'CruDoc',
            appUserModelId: 'Svayatta.CruDoc.Desktop',
            guid: '6f1d6c1e-5a43-4c8e-9b7e-2f6a1d3c9e41',
          ),
        ),
        onDidReceiveNotificationResponse: (r) => _open(_responseData(r)),
        // Only the advisor has buttons that work with the app closed.
        onDidReceiveBackgroundNotificationResponse: onAdvisorNotificationAction,
      );
      final android = _plugin
          .resolvePlatformSpecificImplementation<
            AndroidFlutterLocalNotificationsPlugin
          >();
      await android?.createNotificationChannel(referralChannel);
      await android?.createNotificationChannel(filesChannel);
      await android?.createNotificationChannel(supportChannel);
      await android?.createNotificationChannel(tasksChannel);
      await android?.createNotificationChannel(advisorChannel);
      tz_data.initializeTimeZones();
      if (requestPermissions) {
        await android?.requestNotificationsPermission();
      }
      final launch = await _plugin.getNotificationAppLaunchDetails();
      if (launch?.didNotificationLaunchApp == true) {
        final data = _responseData(launch?.notificationResponse);
        if (data.isNotEmpty) {
          final type = data['type'];
          final route =
              (type is String ? _routes[type] : null) ?? _fallbackRoute;
          if (route != null) {
            scheduleMicrotask(
              () => AppLockController.runWhenUnlocked(() => route(data)),
            );
          } else {
            _pendingLaunchData = data;
          }
        }
      }
      return true;
    } catch (e) {
      debugPrint('[PushNotifications] init failed: $e');
      return false;
    }
  }

  /// Shows a notification now, on any platform the plugin supports. On a
  /// phone with the app open it shows in the island instead, after a
  /// short buzz (unless [forceSystemNotification] is true, e.g. from a
  /// background worker).
  /// [data] is what a push would carry ('type' and ids): tapping it opens
  /// the route for that type.
  Future<void> show({
    required int id,
    required String title,
    required String body,
    Map<String, String> data = const {},
    bool forceSystemNotification = false,
    bool requestPermissions = true,
    List<NoticeAction> actions = const [],
  }) async {
    if (!forceSystemNotification && _toIsland) {
      AppNotices.show(
        AppNotice(
          text: body.isEmpty
              ? title
              : (title.isEmpty ? body : '$title · $body'),
          actionLabel: 'Open',
          onAction: () => _open(data),
          duration: const Duration(seconds: 6),
          buzz: true,
        ),
      );
      return;
    }
    if (!await _init(requestPermissions: requestPermissions)) return;
    final channel = switch (data['type']) {
      'file_offer' => filesChannel,
      'support_ticket' => supportChannel,
      'todo' || 'collect' => tasksChannel,
      'advisor' => advisorChannel,
      _ => referralChannel,
    };
    try {
      await _plugin.show(
        id: id,
        title: title,
        body: body,
        payload: data.isEmpty ? null : jsonEncode(data),
        notificationDetails: NotificationDetails(
          android: _androidDetails(channel, body, actions),
          iOS: const DarwinNotificationDetails(),
          macOS: const DarwinNotificationDetails(),
          windows: const WindowsNotificationDetails(),
        ),
      );
    } catch (e) {
      debugPrint('[PushNotifications] show failed: $e');
    }
  }

  /// Schedules a notification for [when] (a to-do reminder). The OS shows
  /// it even if the app is closed, on Android and Windows. Replaces any
  /// notification already scheduled with [id]. A time already past is
  /// skipped.
  Future<void> schedule({
    required int id,
    required String title,
    required String body,
    required DateTime when,
    Map<String, String> data = const {},
    bool requestPermissions = true,
    List<NoticeAction> actions = const [],
  }) async {
    if (!when.isAfter(DateTime.now())) return;
    if (!await _init(requestPermissions: requestPermissions)) return;
    final channel = switch (data['type']) {
      'advisor' => advisorChannel,
      _ => tasksChannel,
    };
    try {
      await _plugin.zonedSchedule(
        id: id,
        title: title,
        body: body,
        scheduledDate: tz.TZDateTime.from(when.toUtc(), tz.UTC),
        payload: data.isEmpty ? null : jsonEncode(data),
        // Inexact needs no special permission; Android may delay it by a
        // few minutes while the phone sleeps.
        androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
        notificationDetails: NotificationDetails(
          android: _androidDetails(channel, body, actions),
          iOS: const DarwinNotificationDetails(),
          macOS: const DarwinNotificationDetails(),
          windows: const WindowsNotificationDetails(),
        ),
      );
    } catch (e) {
      debugPrint('[PushNotifications] schedule failed: $e');
    }
  }

  /// Cancels a scheduled (or shown) notification.
  Future<void> cancel(int id) async {
    if (!await _init()) return;
    try {
      await _plugin.cancel(id: id);
    } catch (e) {
      debugPrint('[PushNotifications] cancel failed: $e');
    }
  }

  /// Registers this device for pushes to [uid] (Android and iOS only). Asks
  /// for permission the first time. Safe to call again.
  Future<void> register(String uid) async {
    await _init();
    if (!_hasPush || _registeredUid == uid) return;
    try {
      final fm = FirebaseMessaging.instance;
      final settings = await fm.requestPermission();
      if (settings.authorizationStatus == AuthorizationStatus.denied) return;
      final token = await fm.getToken();
      if (token == null) return;
      await _saveToken(uid, token);
      _registeredUid = uid;
      await _tokenSub?.cancel();
      _tokenSub = fm.onTokenRefresh.listen((t) => _saveToken(uid, t));
      if (_openSubs.isEmpty) {
        _openSubs.add(
          FirebaseMessaging.onMessageOpenedApp.listen((m) => _open(m.data)),
        );
        // While the app is open the phone shows no push at all: say it in
        // the island instead (or as a normal notification when no island
        // is on screen, e.g. during sign-in).
        _openSubs.add(FirebaseMessaging.onMessage.listen(_inForeground));
        // Opened from a push while the app was closed.
        final initial = await fm.getInitialMessage();
        if (initial != null) _open(initial.data);
      }
    } catch (e) {
      debugPrint('[PushNotifications] register failed: $e');
    }
  }

  /// Push types an in-app watcher already announces while the app is
  /// open (TodoReminderWatcher, SupportTicketWatcher,
  /// ReferralNetworkWatcher). Their push is skipped in the foreground so
  /// the same news isn't said twice.
  static const _watchedTypes = {'todo', 'support_ticket', 'referral'};

  void _inForeground(RemoteMessage m) {
    final title = m.notification?.title ?? '';
    final body = m.notification?.body ?? '';
    if (title.isEmpty && body.isEmpty) return;
    if (_watchedTypes.contains(m.data['type'])) return;
    show(
      id: (m.messageId ?? '$title$body').hashCode & 0x7fffffff,
      title: title,
      body: body,
      data: m.data.map((k, v) => MapEntry(k, '$v')),
    );
  }

  /// A phone with the app open on screen and an island to speak through:
  /// news goes to the island, not the notification shade.
  static bool get _toIsland =>
      _hasPush &&
      AppNotices.hosted &&
      WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;

  /// Stops pushes to this device for the signed-in person. Call before
  /// signing out, while the rules still let them delete their own token.
  Future<void> forgetThisDevice() async {
    _registeredUid = null;
    await _tokenSub?.cancel();
    _tokenSub = null;
    if (!_hasPush) return;
    try {
      final uid = FirebaseAuth.instance.currentUser?.uid;
      if (uid == null) return;
      // Offline none of these finish; signing out must not wait for them.
      const limit = Duration(seconds: 4);
      final token = await FirebaseMessaging.instance.getToken().timeout(limit);
      if (token != null) {
        await _tokenRef(uid, token).delete().timeout(limit, onTimeout: () {});
      }
      await FirebaseMessaging.instance.deleteToken().timeout(limit);
    } catch (e) {
      debugPrint('[PushNotifications] forget failed: $e');
    }
  }

  DocumentReference<Map<String, dynamic>> _tokenRef(String uid, String token) =>
      FirebaseFirestore.instance
          .collection('users')
          .doc(uid)
          .collection('device_tokens')
          // Tokens are long and may hold characters ids shouldn't.
          .doc(sha256.convert(utf8.encode(token)).toString().substring(0, 40));

  Future<void> _saveToken(String uid, String token) =>
      _tokenRef(uid, token).set({
        'token': token,
        'platform': Platform.operatingSystem,
        'updatedAt': FieldValue.serverTimestamp(),
      });
}
