import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../push/push_messaging.dart';
import '../state/api_providers.dart';
import '../state/auth_controller.dart' show isModeratorProvider;
import '../state/moderation_providers.dart' show modQueueEnabledProvider;
import '../state/notifications_providers.dart';
import 'artwork_detail_page.dart';
import 'mod_queue_routes.dart';
import 'notifications_page.dart';
import 'profile_page.dart';

/// Opens what a tapped push is about, and marks its inbox item read
/// (messages/0018-live-updates-push/ §2.3): the same place the item's tile opens in the
/// Notifications page (an artwork, on its comment when there is one, or a profile), and that
/// page itself for an item whose tile opens nothing.
void openPush(BuildContext context, PushOpen open) {
  final container = ProviderScope.containerOf(context, listen: false);
  final id = open.notificationId;
  if (id != null) {
    unawaited(() async {
      try {
        await container.read(notificationsApiProvider).markRead([id]);
      } catch (_) {/* it stays unread: the Notifications page marks it later */}
      await container.read(unreadCountProvider.notifier).refresh();
    }());
  }
  final queue = modQueueDestination(open.type,
      isModerator: container.read(isModeratorProvider),
      modQueue: container.read(modQueueEnabledProvider));
  final link = open.link;
  Navigator.push(
    context,
    MaterialPageRoute(
        builder: (_) => queue ?? (link == null
            ? const NotificationsPage()
            : link.isPost
                ? ArtworkDetailPage(sqid: link.sqid, focusCommentId: open.commentId)
                : ProfilePage(sqid: link.sqid))),
  );
}
