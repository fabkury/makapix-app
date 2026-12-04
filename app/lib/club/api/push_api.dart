import '../models/push_preferences.dart';
import 'club_api_client.dart';

/// OS push notifications over REST (messages/0018-live-updates-push/ Part 2): the device's FCM
/// token, and the member's per-category switches.
class PushApi {
  final ClubApiClient client;
  PushApi(this.client);

  /// `POST /me/push-tokens`. Idempotent; also tells the server the device is alive. A token
  /// belongs to one member at a time: registering it under another account moves it.
  /// [platform] is `android` or `ios`.
  Future<void> registerToken(String token, String platform) => client.guard(() =>
      client.dio.post('/me/push-tokens', data: {'token': token, 'platform': platform}));

  /// `POST /me/push-tokens/unregister`.
  Future<void> unregisterToken(String token) => client
      .guard(() => client.dio.post('/me/push-tokens/unregister', data: {'token': token}));

  /// `GET /me/notification-preferences`.
  Future<PushPreferences> preferences() => client.guard(() async {
        final resp = await client.dio.get('/me/notification-preferences');
        return PushPreferences.fromJson((resp.data as Map).cast<String, dynamic>());
      });

  /// `PATCH /me/notification-preferences`: changes only [category] and returns all of them.
  Future<PushPreferences> setPreference(PushCategory category, bool on) =>
      client.guard(() async {
        final resp = await client.dio.patch('/me/notification-preferences', data: {
          'push': {category.wire: on}
        });
        return PushPreferences.fromJson((resp.data as Map).cast<String, dynamic>());
      });
}
