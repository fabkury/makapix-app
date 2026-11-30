import '../models/page.dart';
import '../models/post.dart';
import '../models/user_profile.dart';
import 'club_api_client.dart';

/// Profiles + the follow graph. (Reuses [PostOwner] as a lightweight user card
/// for follower/following lists, whose shape matches.)
class ProfileApi {
  final ClubApiClient client;
  ProfileApi(this.client);

  Future<UserProfile> profile(String sqid) => client.guard(() async {
        final resp = await client.dio.get('/user/u/${Uri.encodeComponent(sqid)}/profile');
        return UserProfile.fromJson((resp.data as Map).cast<String, dynamic>());
      });

  /// `PUT /user/me/banner`: choose the signed-in member's profile banner, or move the current
  /// one (sending the same artwork again only changes [position], 0 top .. 100 bottom).
  /// Returns the banner as the server now shows it. 403 `banner_post_not_eligible` when the
  /// artwork cannot be this member's banner; 429 past 120 changes an hour.
  Future<ProfileBanner?> setBanner(String postSqid, int position) => client.guard(() async {
        final resp = await client.dio
            .put('/user/me/banner', data: {'post_sqid': postSqid, 'position': position});
        return ProfileBanner.fromJson(resp.data);
      });

  /// `DELETE /user/me/banner` (204, idempotent).
  Future<void> removeBanner() => client.guard(() async {
        await client.dio.delete('/user/me/banner');
      });

  /// Follow → returns the new follower_count (or -1 if absent).
  Future<int> follow(String sqid) => _followCall('post', sqid);
  Future<int> unfollow(String sqid) => _followCall('delete', sqid);

  Future<int> _followCall(String method, String sqid) => client.guard(() async {
        final path = '/user/u/${Uri.encodeComponent(sqid)}/follow';
        final resp = method == 'post' ? await client.dio.post(path) : await client.dio.delete(path);
        return ((resp.data as Map?)?['follower_count'] as num?)?.toInt() ?? -1;
      });

  /// Posts the user reacted to (favorites). Tolerates either a Page or a bare
  /// `{items:[...]}` response; a server that ignores `cursor` simply yields a
  /// single page (no `next_cursor` → the caller's paging ends).
  Future<Page<Post>> reactedPosts(String sqid, {String? cursor}) => client.guard(() async {
        final resp = await client.dio.get('/user/u/${Uri.encodeComponent(sqid)}/reacted-posts',
            queryParameters: {'cursor': ?cursor});
        return Page<Post>.fromJson((resp.data as Map).cast<String, dynamic>(), Post.fromJson);
      });

  /// The full badge catalog (`GET /badge` → `{items: [BadgeDefinition]}`) —
  /// enriches a profile's granted badges with label/description/icon.
  Future<List<BadgeDefinition>> badgeCatalog() => client.guard(() async {
        final resp = await client.dio.get('/badge');
        final items = ((resp.data as Map)['items'] as List?) ?? const [];
        return items
            .map((e) => BadgeDefinition.fromJson((e as Map).cast<String, dynamic>()))
            .toList();
      });

  /// Cursor-paged people lists: `{items: UserPublic[], next_cursor, total}` —
  /// the `Page` envelope (verified-users only, newest follow first).
  Future<Page<PostOwner>> followers(String sqid, {String? cursor}) =>
      _people('/user/u/${Uri.encodeComponent(sqid)}/followers', cursor);
  Future<Page<PostOwner>> following(String sqid, {String? cursor}) =>
      _people('/user/u/${Uri.encodeComponent(sqid)}/following', cursor);

  Future<Page<PostOwner>> _people(String path, String? cursor) => client.guard(() async {
        final resp = await client.dio.get(path, queryParameters: {'cursor': ?cursor});
        return Page<PostOwner>.fromJson(
            (resp.data as Map).cast<String, dynamic>(), PostOwner.fromJson);
      });
}
