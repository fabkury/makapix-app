import '../models/live_impression.dart';
import 'club_api_client.dart';

/// What players are showing right now: `GET /live/impressions`
/// (messages/0021-live-impressions/0001). Signed-in members only (401 otherwise); only on a
/// server whose `GET /config` says `live_impressions: true`.
class LiveApi {
  final ClubApiClient client;
  LiveApi(this.client);

  /// The newest showings of the last 60 minutes, newest first. No cursor: it is a window on
  /// "now", not a history. May be empty. [limit] is 1 to 50.
  Future<List<LiveImpression>> impressions({int limit = 20}) => client.guard(() async {
        final resp =
            await client.dio.get('/live/impressions', queryParameters: {'limit': limit});
        return LiveImpression.listFromJson((resp.data as Map)['items']);
      });
}
