// "Live on players": what players are showing right now, on the Contribute page
// (messages/0021-live-impressions/). The rows are held by the section itself
// (ui/widgets/live_on_players.dart); these are the switches it reads.
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'auth_controller.dart' show authControllerProvider;
import 'notifications_sse.dart' show notificationsSseProvider;
import 'publish_providers.dart' show serverConfigProvider;

/// Whether the section may show: a signed-in member, on a server whose `GET /config` says
/// `live_impressions: true`. Until the config has arrived this is false.
final liveImpressionsEnabledProvider = Provider.autoDispose<bool>((ref) {
  final signedIn = ref.watch(authControllerProvider.select((s) => s.isSignedIn));
  if (!signedIn) return false;
  return ref.watch(serverConfigProvider).valueOrNull?.liveImpressions ?? false;
});

/// Whether the hinted notification stream is connected. While it is, the section waits for
/// `live.impressions` hints and never polls. Tests override it.
final liveStreamUpProvider = Provider<bool>((ref) => ref.watch(notificationsSseProvider));

/// How many showings the section asks for.
const int kLiveImpressionsLimit = 20;

/// The fallback poll while the stream is down (the server allows one request per 30 s), and
/// how often the "2m" labels are brought up to date.
const Duration kLiveImpressionsTick = Duration(seconds: 30);

/// The server lists showings of the last 60 minutes. A row that grows older than that while it
/// is on screen may be a device still showing the same artwork (the server sends no hint for a
/// repeat), so the server is asked once; a row it was already asked about is dropped.
const Duration kLiveImpressionsWindow = Duration(minutes: 60);

/// Coming back to the section sooner than this after a fetch does not fetch again.
const Duration kLiveImpressionsFresh = Duration(seconds: 5);
