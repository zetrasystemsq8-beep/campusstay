import 'dart:async';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../core/app_keys.dart';
import '../../core/config.dart';
import '../../core/errors.dart';
import '../../core/theme/tokens.dart';
import 'push_router.dart';

enum PushState { unavailable, off, denied, on }

/// Registers this phone for notifications and shows them. Every failure is kept (in [problem] and the log),
/// never swallowed, and none of it can stop the app from working.
class PushService {
  static final ValueNotifier<PushState> state = ValueNotifier(PushState.off);
  static final ValueNotifier<String?> problem = ValueNotifier(null);
  static bool _started = false;
  static String? _token;
  static final List<StreamSubscription<dynamic>> _subs = [];
  static final FlutterLocalNotificationsPlugin _local = FlutterLocalNotificationsPlugin();
  static bool _localReady = false;

  /// The same channel id is set in the Android manifest, so messages that arrive while the app is
  /// closed also use this loud channel and pop up on screen.
  static const _channel = AndroidNotificationChannel('cs_alerts', 'CampusStay alerts',
      description: 'Messages, viewing requests and decisions', importance: Importance.high);

  static Future<void> _initLocal() async {
    if (_localReady) return;
    try {
      await _local.initialize(
        const InitializationSettings(android: AndroidInitializationSettings('@mipmap/ic_launcher')),
        onDidReceiveNotificationResponse: (r) => openFromPush(decodePushPayload(r.payload)),
      );
      await _local.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>()?.createNotificationChannel(_channel);
      _localReady = true;
    } catch (e) {
      debugPrint('push: could not set up the alert channel: $e'); // alerts still arrive, just less loudly
    }
  }

  /// Call after sign-in. Safe to call again.
  static Future<void> start() async {
    if (AppConfig.devMode || _started) return;
    _started = true;
    try {
      await Firebase.initializeApp();
    } catch (e) {
      problem.value = 'Notifications are not set up in this build (${classify(e).detail ?? e}).';
      state.value = PushState.unavailable;
      debugPrint('push: Firebase is not available: $e');
      return;
    }
    await _initLocal();
    final fm = FirebaseMessaging.instance;
    try {
      var s = await fm.getNotificationSettings();
      if (s.authorizationStatus == AuthorizationStatus.notDetermined) s = await fm.requestPermission();
      if (s.authorizationStatus == AuthorizationStatus.denied) {
        state.value = PushState.denied;
      } else {
        await _register();
      }
    } catch (e) {
      problem.value = describe(e).message;
      debugPrint('push: could not register this phone: ${classify(e)}');
    }
    _subs
      ..add(fm.onTokenRefresh.listen((_) async {
        try {
          await _register();
        } catch (e) {
          problem.value = describe(e).message;
          debugPrint('push: token refresh failed: ${classify(e)}');
        }
      }))
      ..add(FirebaseMessaging.onMessage.listen(_showInApp))
      ..add(FirebaseMessaging.onMessageOpenedApp.listen((m) => openFromPush(m.data)));
    try {
      final first = await fm.getInitialMessage(); // the app was closed and a notification opened it
      if (first != null) Future<void>.delayed(const Duration(milliseconds: 1200), () => openFromPush(first.data));
    } catch (e) {
      debugPrint('push: initial message failed: $e');
    }
  }

  static Future<void> _register() async {
    final t = await FirebaseMessaging.instance.getToken();
    if (t == null) {
      throw const AppException(AppErrorKind.pushUnavailable, detail: 'No notification address was issued. Check your connection and that Google Play services is up to date.');
    }
    await Net.run(() => Supabase.instance.client.rpc('cs_register_device', params: {'p_token': t, 'p_platform': 'android'}));
    _token = t;
    problem.value = null;
    state.value = PushState.on;
  }

  /// Asks for permission (if it can) and registers this phone.
  static Future<void> enable() async {
    if (state.value == PushState.unavailable) throw AppException(AppErrorKind.pushUnavailable, detail: problem.value);
    final s = await FirebaseMessaging.instance.requestPermission();
    if (s.authorizationStatus == AuthorizationStatus.denied) {
      state.value = PushState.denied;
      throw const AppException(AppErrorKind.pushDenied);
    }
    await _register();
  }

  /// Makes the server send this person a notification, to prove the whole chain works.
  static Future<void> sendTest() => Net.run(() => Supabase.instance.client.rpc('cs_send_test_push'));

  /// Call on log out, while still signed in, so this phone stops getting that person's alerts.
  /// With [serverSide] false (the account is already gone) it only clears this phone.
  static Future<void> stop({bool serverSide = true}) async {
    for (final s in _subs) {
      await s.cancel();
    }
    _subs.clear();
    if (state.value != PushState.unavailable && !AppConfig.devMode && _started) {
      final t = _token;
      if (serverSide && t != null) {
        try {
          await Net.run(() => Supabase.instance.client.rpc('cs_unregister_device', params: {'p_token': t}));
        } catch (e) {
          debugPrint('push: could not unregister this phone on the server: ${classify(e)}');
        }
      }
      try {
        await FirebaseMessaging.instance.deleteToken();
      } catch (e) {
        debugPrint('push: could not delete the local token: $e');
      }
    }
    _token = null;
    _started = false;
    state.value = PushState.off;
    problem.value = null;
  }

  /// While the app is open Android shows nothing by itself, so show a real phone notification.
  static Future<void> _showInApp(RemoteMessage m) async {
    final n = m.notification;
    if (n == null) return;
    if (_localReady) {
      try {
        await _local.show(
          (m.messageId ?? '${DateTime.now().microsecondsSinceEpoch}').hashCode & 0x7fffffff,
          n.title,
          n.body,
          NotificationDetails(
            android: AndroidNotificationDetails(_channel.id, _channel.name,
                channelDescription: _channel.description, importance: Importance.high, priority: Priority.high),
          ),
          payload: encodePushPayload(m.data),
        );
        return;
      } catch (e) {
        debugPrint('push: could not show a phone notification, using the in-app banner: $e');
      }
    }
    _showBanner(m, n);
  }

  /// The fallback: a banner inside the app.
  static void _showBanner(RemoteMessage m, RemoteNotification n) {
    final messenger = appMessengerKey.currentState;
    if (messenger == null) return;
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
        backgroundColor: CS.navy,
        duration: const Duration(seconds: 6),
        action: SnackBarAction(label: 'Open', textColor: Colors.white, onPressed: () => openFromPush(m.data)),
        content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          if ((n.title ?? '').isNotEmpty) Text(n.title!, style: const TextStyle(fontWeight: FontWeight.w800, color: Colors.white)),
          if ((n.body ?? '').isNotEmpty) Text(n.body!, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white)),
        ]),
      ));
  }
}
