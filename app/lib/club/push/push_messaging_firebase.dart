// The Firebase Cloud Messaging side of [PushMessaging] (FCM on both platforms, APNs behind
// it on iOS; messages/0018-live-updates-push/ Part 2). The only file that imports Firebase.
//
// Firebase is started from Dart with the four values below, given to the build as
// `--dart-define`s. No `google-services.json` or `GoogleService-Info.plist` is compiled in and
// the Google Services Gradle plugin stays unapplied: this repository is public and those files
// are not in it, and a build that lacks the values must still build and run, just without
// push. The build scripts read the values from the owner's files (docs/push-notifications.md).
import 'dart:async';
import 'dart:io' show Platform;

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';

import 'push_messaging.dart';

/// The Firebase project values of this build, per platform (the Android and the iOS app of
/// the project have their own app id and API key).
class PushConfig {
  static const String apiKey = String.fromEnvironment('FCM_API_KEY');
  static const String appId = String.fromEnvironment('FCM_APP_ID');
  static const String senderId = String.fromEnvironment('FCM_SENDER_ID');
  static const String projectId = String.fromEnvironment('FCM_PROJECT_ID');

  static bool get isConfigured =>
      apiKey.isNotEmpty && appId.isNotEmpty && senderId.isNotEmpty && projectId.isNotEmpty;
}

/// Push for this device and build: Firebase on a phone or tablet whose build has the values,
/// nothing anywhere else (Windows; a developer build without them).
PushMessaging createPushMessaging() {
  final mobile = Platform.isAndroid || Platform.isIOS;
  if (!mobile || !PushConfig.isConfigured) return const NoPushMessaging();
  return FirebasePushMessaging();
}

///
/// firebase_messaging 17 deprecates the registration-token calls (`getToken`,
/// `onTokenRefresh`, `deleteToken`) in favor of `register()` and Firebase Installation IDs. The
/// server's contract is the FCM registration token (§2.1), so the token calls stay until the
/// two sides agree to move (raised in messages/0018-live-updates-push/0003).
class FirebasePushMessaging implements PushMessaging {
  Future<bool>? _init;

  @override
  bool get supported => true;

  @override
  String get platform => Platform.isIOS ? 'ios' : 'android';

  FirebaseMessaging get _fm => FirebaseMessaging.instance;

  @override
  Future<bool> init() => _init ??= _start();

  Future<bool> _start() async {
    try {
      await Firebase.initializeApp(
        options: const FirebaseOptions(
          apiKey: PushConfig.apiKey,
          appId: PushConfig.appId,
          messagingSenderId: PushConfig.senderId,
          projectId: PushConfig.projectId,
        ),
      );
      // The server always sends, and the stream has already delivered the same item while
      // the app is in the foreground: show nothing then (§2.3). Android shows none by itself.
      await _fm.setForegroundNotificationPresentationOptions(
          alert: false, badge: true, sound: false);
      return true;
    } catch (e) {
      debugPrint('[push] not started: $e');
      return false;
    }
  }

  @override
  Future<String?> token() async {
    try {
      // On iOS this is the FCM token, never the raw APNs one; it exists only once the
      // system has given the app its APNs token.
      // ignore: deprecated_member_use
      return await _fm.getToken();
    } catch (e) {
      debugPrint('[push] no token yet: $e');
      return null;
    }
  }

  @override
  // ignore: deprecated_member_use
  Stream<String> get onTokenRefresh => _fm.onTokenRefresh;

  @override
  // ignore: deprecated_member_use
  Future<void> deleteToken() => _fm.deleteToken();

  static PushPermission _map(AuthorizationStatus s) => switch (s) {
        AuthorizationStatus.authorized || AuthorizationStatus.provisional => PushPermission.granted,
        AuthorizationStatus.notDetermined => PushPermission.notDetermined,
        _ => PushPermission.denied,
      };

  @override
  Future<PushPermission> permission() async =>
      _map((await _fm.getNotificationSettings()).authorizationStatus);

  @override
  Future<PushPermission> requestPermission() async =>
      _map((await _fm.requestPermission()).authorizationStatus);

  @override
  Future<PushOpen?> initialOpen() async {
    final m = await _fm.getInitialMessage();
    return m == null ? null : PushOpen.fromData(m.data);
  }

  @override
  Stream<PushOpen> get onOpened =>
      FirebaseMessaging.onMessageOpenedApp.map((m) => PushOpen.fromData(m.data));
}
