// The app's view of the OS push service (messages/0018-live-updates-push/ Part 2). Everything
// above this file talks to [PushMessaging]; only push_messaging_firebase.dart knows Firebase.
// A device or build that has no push (Windows, or a build without the Firebase values) gets
// [NoPushMessaging], and every caller then does nothing.
import 'dart:async';

import '../models/club_notification.dart';

/// Whether the OS lets the app show notifications.
enum PushPermission {
  granted,

  /// Refused, or (Android) never asked: Android does not tell the two apart.
  denied,

  /// iOS only: the system prompt has not been shown yet.
  notDetermined,
}

/// The `data` block of a push the member tapped (§2.3). All values arrive as strings; a field
/// that does not apply is absent.
class PushOpen {
  final String? notificationId;
  final String? type;
  final String? postSqid;
  final String? commentId;
  final String? actorSqid;
  final int? contentCount;

  const PushOpen({
    this.notificationId,
    this.type,
    this.postSqid,
    this.commentId,
    this.actorSqid,
    this.contentCount,
  });

  factory PushOpen.fromData(Map<String, dynamic> data) {
    String? s(String key) {
      final v = data[key]?.toString();
      return v == null || v.isEmpty ? null : v;
    }

    return PushOpen(
      notificationId: s('notification_id'),
      type: s('type'),
      postSqid: s('post_sqid'),
      commentId: s('comment_id'),
      actorSqid: s('actor_sqid'),
      contentCount: int.tryParse(s('content_count') ?? ''),
    );
  }

  /// Where the tap goes: what tapping the same item in the Notifications page does. Null when
  /// that tile opens nothing (a new follower, a role change): the tap then opens the page.
  NotificationLink? get link => ClubNotification(
        id: notificationId ?? '',
        type: type ?? '',
        isRead: false,
        createdAt: null,
        actorPublicSqid: actorSqid,
        contentSqid: postSqid,
        commentId: commentId,
        contentCount: contentCount,
      ).link;
}

abstract class PushMessaging {
  /// False where this device or build has no push; then nothing else is to be called.
  bool get supported;

  /// `android` or `ios`, as `POST /me/push-tokens` wants it.
  String get platform;

  /// Starts the push service once. False when it is not [supported] or failed to start.
  /// Never waits on the network.
  Future<bool> init();

  /// The device's FCM registration token, or null when there is none yet (iOS hands one out
  /// only after the system gave the app its APNs token; [onTokenRefresh] then fires).
  Future<String?> token();

  Stream<String> get onTokenRefresh;

  /// Forgets the local token, so a signed-out device stops receiving a member's pushes even
  /// if the unregister call did not reach the server.
  Future<void> deleteToken();

  Future<PushPermission> permission();

  /// Shows the system prompt where the OS still allows it, and returns the outcome.
  Future<PushPermission> requestPermission();

  /// The push that started the app from a terminated state, once.
  Future<PushOpen?> initialOpen();

  /// Pushes tapped while the app was running or in the background.
  Stream<PushOpen> get onOpened;
}

class NoPushMessaging implements PushMessaging {
  const NoPushMessaging();

  @override
  bool get supported => false;
  @override
  String get platform => '';
  @override
  Future<bool> init() async => false;
  @override
  Future<String?> token() async => null;
  @override
  Stream<String> get onTokenRefresh => const Stream.empty();
  @override
  Future<void> deleteToken() async {}
  @override
  Future<PushPermission> permission() async => PushPermission.denied;
  @override
  Future<PushPermission> requestPermission() async => PushPermission.denied;
  @override
  Future<PushOpen?> initialOpen() async => null;
  @override
  Stream<PushOpen> get onOpened => const Stream.empty();
}
