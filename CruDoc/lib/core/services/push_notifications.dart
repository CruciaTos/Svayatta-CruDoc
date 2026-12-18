import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:crypto/crypto.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';

import 'package:doctor_management_app/features/todos/data/todo_actions.dart';
import 'package:doctor_management_app/firebase_options.dart';
import 'package:timezone/data/latest_all.dart' as tz_data;
import 'package:timezone/timezone.dart' as tz;

/// Draws a message the server sent as data only, with its buttons.
///
/// Shared by the background handler and the foreground listener so a
/// notification looks the same whichever one caught it. A message with no
/// `actions` is left alone: that is an ordinary push Android drew itself.
Future<void> showDataOnlyMessage(Map<String, dynamic> data) async {
  final wanted = (data['actions'] ?? '').toString();
  if (wanted.isEmpty) return;
  final title = (data['title'] ?? '').toString();
  if (title.isEmpty) return;

  final actions = <AndroidNotificationAction>[
    for (final id in wanted.split(','))
      if (id.trim() == 'create_task')
        const AndroidNotificationAction(
          createTaskActionId,
          'Create task',
          // Answer it from the shade; opening the app is what the
          // button is there to save.
          showsUserInterface: false,
          cancelNotification: true,
        ),
  ];
  if (actions.isEmpty) return;

  await PushNotifications.instance.show(
    // Stable per notification, so a redelivery replaces rather than
    // stacks.
    id: (data['taskKey'] ?? title).toString().hashCode & 0x7fffffff,
    title: title,
    body: (data['body'] ?? '').toString(),
    data: {
      for (final e in data.entries)
        if (e.value != null) e.key: e.value.toString(),
    },
    actions: actions,
  );
}

/// Receives a data-only push while the app is in the background or shut.
///
/// Registered with FirebaseMessaging.onBackgroundMessage, which runs it
/// in an isolate of its own: hence the entry point marker and the
/// Firebase set-up it does for itself.
@pragma('vm:entry-point')
Future<void> notificationMessageInBackground(RemoteMessage message) async {
  try {
    if (Firebase.apps.isEmpty) {
      await Firebase.initializeApp(
        options: DefaultFirebaseOptions.currentPlatform,
      );
    }
    await showDataOnlyMessage(message.data);
  } catch (e) {
    debugPrint('[PushNotifications] background message failed: $e');
  }
}

/// Answers a notification button pressed while the app is not running.
///
/// Android starts this in an isolate of its own, with no app, no
/// providers and no ClinicSession, so it stands up the little it needs:
/// Firebase, and the ids the notification carried. Marked as an entry
/// point because nothing in the app calls it and tree shaking would
/// otherwise remove it from the release build.
///
/// Never throws. A button that fails is a button that did nothing; it
/// must not take the isolate down with it.
@pragma('vm:entry-point')
Future<void> notificationActionInBackground(NotificationResponse r) async {
  final action = TodoAction.byId(r.actionId);
  if (action == null && r.actionId != createTaskActionId) return;
  try {
    WidgetsFlutterBinding.ensureInitialized();
    if (Firebase.apps.isEmpty) {
      await Firebase.initializeApp(
        options: DefaultFirebaseOptions.currentPlatform,
      );
    }
    // Signed out since the notification was scheduled: the write would be
    // refused anyway, and there is no one to attribute it to.
    if (FirebaseAuth.instance.currentUser == null) return;
    final data = PushNotifications.payloadData(r.payload);
    await handleNotificationAction(r.actionId, data);
  } catch (e) {
    debugPrint('[PushNotifications] background action failed: $e');
  }
}

/// Carries out the button that was pressed, wherever it was pressed.
///
/// One place for it, so the answer is the same whether the app was open,
/// in the background, or not running at all.
Future<void> handleNotificationAction(
  String? actionId,
  Map<String, dynamic> data,
) async {
  final clinicId = data['clinicId'];
  if (clinicId is! String || clinicId.isEmpty) return;

  if (actionId == createTaskActionId) {
    final taskKey = data['taskKey'];
    final taskTitle = data['taskTitle'];
    if (taskKey is! String || taskTitle is! String) return;
    await createTaskFromNotification(
      clinicId: clinicId,
      taskKey: taskKey,
      title: taskTitle,
    );
    return;
  }

  final action = TodoAction.byId(actionId);
  final todoId = data['id'];
  if (action == null || todoId is! String) return;
  await applyTodoAction(clinicId: clinicId, todoId: todoId, action: action);
}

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

  final FlutterLocalNotificationsPlugin _plugin =
      FlutterLocalNotificationsPlugin();
  Future<bool>? _ready;
  StreamSubscription<String>? _tokenSub;
  final List<StreamSubscription<RemoteMessage>> _openSubs = [];
  String? _registeredUid;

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
    route?.call(data);
  }

  /// A tap on the notification, or on one of its buttons.
  ///
  /// A button does its work and leaves the app where it was: pressing
  /// "Done" from the lock screen should tick the task off, not haul the
  /// doctor into the app. Only a tap on the body opens anything.
  void _onResponse(NotificationResponse r) {
    final data = payloadData(r.payload);
    final isAction = r.actionId != null &&
        (TodoAction.byId(r.actionId) != null ||
            r.actionId == createTaskActionId);
    if (!isAction) {
      _open(data);
      return;
    }
    unawaited(handleNotificationAction(r.actionId, data));
  }

  /// A local notification's payload (its data as JSON) back as data.
  /// Public so the background entry point above can read the same thing.
  static Map<String, dynamic> payloadData(String? payload) {
    if (payload == null || payload.isEmpty) return const {};
    try {
      final data = jsonDecode(payload);
      return data is Map ? Map<String, dynamic>.from(data) : const {};
    } catch (_) {
      return const {};
    }
  }

  static bool get _hasPush => !kIsWeb && (Platform.isAndroid || Platform.isIOS);

  Future<bool> _init() => _ready ??= _doInit();

  Future<bool> _doInit() async {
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
        // A button press and a tap on the notification body arrive the
        // same way; only a press carries an actionId.
        onDidReceiveNotificationResponse: _onResponse,
        // The app is closed or in the background: Android runs this in
        // an isolate of its own, so it has to be a top-level function.
        onDidReceiveBackgroundNotificationResponse:
            notificationActionInBackground,
      );
      final android = _plugin
          .resolvePlatformSpecificImplementation<
            AndroidFlutterLocalNotificationsPlugin
          >();
      await android?.createNotificationChannel(referralChannel);
      await android?.createNotificationChannel(filesChannel);
      await android?.createNotificationChannel(supportChannel);
      await android?.createNotificationChannel(tasksChannel);
      tz_data.initializeTimeZones();
      // Asking for the permission needs an Activity. A background isolate
      // has none and the plugin throws on the null context, but it can
      // still draw notifications there, so a failure to ask must not fail
      // init. The app asks for real on its first foreground run.
      try {
        await android?.requestNotificationsPermission();
      } catch (e) {
        debugPrint('[PushNotifications] permission ask skipped: $e');
      }
      return true;
    } catch (e) {
      debugPrint('[PushNotifications] init failed: $e');
      return false;
    }
  }

  /// Shows a notification now, on any platform the plugin supports.
  /// [data] is what a push would carry ('type' and ids): tapping it opens
  /// the route for that type.
  Future<void> show({
    required int id,
    required String title,
    required String body,
    Map<String, String> data = const {},
    List<AndroidNotificationAction> actions = const [],
  }) async {
    if (!await _init()) return;
    final channel = switch (data['type']) {
      'file_offer' => filesChannel,
      'support_ticket' => supportChannel,
      'todo' => tasksChannel,
      _ => referralChannel,
    };
    try {
      await _plugin.show(
        id: id,
        title: title,
        body: body,
        payload: data.isEmpty ? null : jsonEncode(data),
        notificationDetails: NotificationDetails(
          android: AndroidNotificationDetails(
            channel.id,
            channel.name,
            channelDescription: channel.description,
            importance: Importance.high,
            priority: Priority.high,
            actions: actions,
          ),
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
    List<AndroidNotificationAction> actions = const [],
  }) async {
    if (!when.isAfter(DateTime.now())) return;
    if (!await _init()) return;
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
          android: AndroidNotificationDetails(
            tasksChannel.id,
            tasksChannel.name,
            channelDescription: tasksChannel.description,
            importance: Importance.high,
            priority: Priority.high,
            actions: actions,
          ),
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
        // A message the server sent as data only reaches the shade
        // through us or not at all, in the background...
        FirebaseMessaging.onBackgroundMessage(
          notificationMessageInBackground,
        );
        // ...and while the app is open, where Android would not have
        // drawn it either.
        _openSubs.add(
          FirebaseMessaging.onMessage.listen(
            (m) => unawaited(showDataOnlyMessage(m.data)),
          ),
        );
        // Opened from a push while the app was closed.
        final initial = await fm.getInitialMessage();
        if (initial != null) _open(initial.data);
      }
    } catch (e) {
      debugPrint('[PushNotifications] register failed: $e');
    }
  }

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
      final token = await FirebaseMessaging.instance.getToken();
      if (token != null) await _tokenRef(uid, token).delete();
      await FirebaseMessaging.instance.deleteToken();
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
