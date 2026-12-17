import '../models/artist_stats.dart';
import '../models/post_stats.dart';
import 'club_api_client.dart';

/// Analytics (`SPEC-CLUB.md` §16): the artist dashboard aggregate and the
/// per-post drill-in.
class StatsApi {
  final ClubApiClient client;
  StatsApi(this.client);

  /// `GET /post/{id}/stats` — post owner or moderator only (403 otherwise).
  /// Both the all-viewers and authenticated-only variants arrive in one
  /// payload; [refresh] forces the server to recompute its cached stats.
  Future<PostStats> postStats(int postId, {bool refresh = false}) => client.guard(() async {
        final resp = await client.dio.get('/post/$postId/stats',
            queryParameters: refresh ? {'refresh': true} : null);
        return PostStats.fromJson((resp.data as Map).cast<String, dynamic>());
      });

  /// `GET /user/{userKey}/artist-dashboard` — owner/moderator only. `userKey`
  /// accepts the public_sqid or the UUID. The smallest page is asked for because the
  /// response's per-post table is not used, and the server computes each of its rows.
  Future<ArtistStats> artistDashboard(String userKey) => client.guard(() async {
        final resp = await client.dio.get(
          '/user/${Uri.encodeComponent(userKey)}/artist-dashboard',
          queryParameters: {'page': 1, 'page_size': 1},
        );
        final j = (resp.data as Map).cast<String, dynamic>();
        return ArtistStats.fromJson(
            ((j['artist_stats'] as Map?) ?? const {}).cast<String, dynamic>());
      });
}
