import 'dart:io' show Platform;

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// The unread count on the app's icon (messages/0018-live-updates-push/ §2.3). A push carries
/// the count the server knew; the app corrects it whenever it learns the true one, and clears
/// it when the Notifications page has been read.
///
/// iOS shows the number on the icon. Android has no number of its own: its dot stands for the
/// notifications in the shade, so there zero removes those and any other count does nothing.
/// A hand-written channel (`AppDelegate.swift`, `MainActivity.kt`), not a plugin.
class AppBadge {
  static const _channel = MethodChannel('club.makapix.app/badge');

  final bool enabled;
  int? _last;

  AppBadge({required this.enabled});

  Future<void> set(int count) async {
    if (!enabled || count == _last) return;
    _last = count;
    try {
      await _channel.invokeMethod<void>('set', count < 0 ? 0 : count);
    } catch (_) {
      // Cosmetic: a host without the channel just keeps the count the last push set.
    }
  }
}

final appBadgeProvider = Provider<AppBadge>(
    (ref) => AppBadge(enabled: Platform.isAndroid || Platform.isIOS));
