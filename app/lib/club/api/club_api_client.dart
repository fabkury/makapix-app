import 'dart:convert';
import 'dart:io' show HttpClient;

import 'package:dio/dio.dart';
import 'package:dio/io.dart' show IOHttpClientAdapter;
import 'package:flutter/foundation.dart' show kReleaseMode;

import '../../dev/battery_stats.dart';
import '../auth/club_session.dart';
import '../config/club_config.dart';
import '../models/account.dart';
import '../models/club_error.dart';
import '../models/member_text.dart';
import 'club_user_agent.dart';

/// Authenticated Dio for all Club endpoints. Attaches the bearer token and, on
/// 401, performs a single-flight refresh (via [ClubSession]) and retries the
/// original request once.
///
/// Two clients share that behavior: [dio] (the versioned `/api/v1` base, used by
/// almost everything) and [dioRoot] (the unversioned `/api` base, used by the Post
/// Management Dashboard `/pmd/*`, which the server mounts outside `/v1`).
class ClubApiClient {
  final ClubSession session;
  late final Dio dio;
  late final Dio dioRoot;

  ClubApiClient(this.session) {
    dio = _build(session.config.apiBase);
    dioRoot = _build(session.config.apiRoot);
  }

  Dio _build(String baseUrl) {
    final client = Dio(BaseOptions(
      baseUrl: baseUrl,
      contentType: 'application/json',
      connectTimeout: ClubConfig.connectTimeout, // [audit F-7]
      receiveTimeout: ClubConfig.ioTimeout,
      sendTimeout: ClubConfig.ioTimeout,
      headers: ClubUserAgent.headers, // MakapixClub/<ver> (<platform>; …) — server device buckets
    ));
    // Keep pooled connections alive past the app's periodic-request cadences: dart:io's
    // default idleTimeout is exactly 15 s — the player poll's period — so recurring
    // requests kept paying a fresh TCP+TLS handshake instead of reusing the socket.
    // (Tests that swap in a fake adapter skip this via the type check.) [battery F8]
    final adapter = client.httpClientAdapter;
    if (adapter is IOHttpClientAdapter) {
      adapter.createHttpClient =
          () => HttpClient()..idleTimeout = const Duration(seconds: 65);
    }
    if (!kReleaseMode) {
      // Battery debug counter (docs/battery/, Phase 0): one tick per outgoing request.
      client.interceptors.add(InterceptorsWrapper(onRequest: (options, handler) {
        BatteryStats.httpRequest();
        handler.next(options);
      }));
    }
    // Member text stored before the server's combining-mark cap can stack ~29 marks on a
    // letter; cut every run to the cap once, here, so no screen has to
    // (messages/0022-international-text/).
    client.interceptors.add(InterceptorsWrapper(onResponse: (response, handler) {
      final data = response.data;
      if (data is Map || data is List) capMarksDeep(data);
      handler.next(response);
    }));
    client.interceptors.add(InterceptorsWrapper(
      onRequest: (options, handler) {
        final tok = session.accessToken;
        if (tok != null) options.headers['Authorization'] = 'Bearer $tok'; // l10n-ignore: HTTP header
        handler.next(options);
      },
      onError: (e, handler) async {
        // A banned or deactivated account is refused on every call (403, never 401): end the
        // session at the first one, with the reason (messages/0005-localized-text/0003 §1).
        if (e.response?.statusCode == 403 && session.isSignedIn) {
          final err = ClubError.fromDio(e);
          if (err.isAccountBlocked) {
            await session.clear();
            session.onSessionInvalidated?.call(err);
          }
        }
        final retried = e.requestOptions.extra['__retried'] == true;
        final canRefresh = e.response?.statusCode == 401 &&
            !retried &&
            session.tokens?.refreshToken != null;
        if (canRefresh) {
          final ok = await session.refresh();
          if (ok) {
            final opts = e.requestOptions;
            opts.extra['__retried'] = true;
            opts.headers['Authorization'] = 'Bearer ${session.accessToken}'; // l10n-ignore: HTTP header
            try {
              return handler.resolve(await client.fetch(opts));
            } on DioException catch (e2) {
              return handler.next(e2);
            }
          }
        }
        handler.next(e);
      },
    ));
    return client;
  }

  /// Run a Dio call and normalize any [DioException] to a [ClubError] — the single place that
  /// mapping lives, instead of the same try/catch repeated in every API method. [audit F-22]
  Future<T> guard<T>(Future<T> Function() call) async {
    try {
      return await call();
    } on DioException catch (e) {
      throw ClubError.fromDio(e);
    }
  }

  /// `GET /auth/me` as raw JSON (caller maps to [ClubMe]).
  Future<Map<String, dynamic>> me() => guard(() async {
        final resp = await dio.get('/auth/me');
        return (resp.data as Map).cast<String, dynamic>();
      });

  // ---- Zero-Tap Sign-In: Restore Credentials registration (authenticated) ----
  // The unauthenticated halves (challenge + the restore_credential grant) live on [ClubSession],
  // which owns the interceptor-free Dio. See docs/zero-tap-signin/DESIGN.md.

  /// `POST /auth/restore/options` → WebAuthn creation options, re-encoded as a JSON string
  /// because that is what Credential Manager takes. The server picks `rp.id` per environment,
  /// so nothing here branches on dev vs prod.
  Future<String> restoreOptions() => guard(() async {
        final resp = await dio.post('/auth/restore/options');
        return jsonEncode(resp.data);
      });

  /// `POST /auth/restore/register` → 204. [responseJson] is the platform's registration response;
  /// it is decoded because the contract types `response` as an object, not a string.
  Future<void> restoreRegister(String responseJson) => guard(() async {
        await dio.post('/auth/restore/register', data: {'response': jsonDecode(responseJson)});
      });

  // ---- account management (authenticated; SPEC-CLUB §6 / C0b) ----

  /// `POST /auth/change-password`. Also the wizard's "set your password" step
  /// (where `current` is the server-emailed temporary password).
  /// `PATCH /user/{userKey} {locale}` — the language of this user's emails.
  Future<void> setLocale(String userKey, String locale) => guard(() async {
        await dio.patch('/user/${Uri.encodeComponent(userKey)}', data: {'locale': locale});
      });

  Future<void> changePassword(String current, String next) => guard(() async {
        await dio.post('/auth/change-password',
            data: {'current_password': current, 'new_password': next});
      });

  /// `POST /auth/check-handle-availability` (authed → excludes the caller's own
  /// handle, so re-saving an unchanged handle reads as available).
  Future<HandleAvailability> checkHandle(String handle) => guard(() async {
        final resp = await dio.post('/auth/check-handle-availability', data: {'handle': handle});
        return HandleAvailability.fromJson((resp.data as Map).cast<String, dynamic>());
      });

  /// `POST /auth/change-handle` → the server's resulting handle.
  Future<String> changeHandle(String newHandle) => guard(() async {
        final resp = await dio.post('/auth/change-handle', data: {'new_handle': newHandle});
        return ((resp.data as Map?)?['handle'] ?? newHandle).toString();
      });

  /// `POST /auth/complete-welcome` — finishes onboarding (flips `needs_welcome`).
  Future<void> completeWelcome() => guard(() async {
        await dio.post('/auth/complete-welcome');
      });

  /// `GET /auth/providers` — the user's linked authentication methods.
  Future<List<AuthIdentity>> listProviders() => guard(() async {
        final resp = await dio.get('/auth/providers');
        final list = (resp.data as Map?)?['identities'] as List? ?? const [];
        return list
            .map((e) => AuthIdentity.fromJson((e as Map).cast<String, dynamic>()))
            .toList(growable: false);
      });

  /// `DELETE /auth/providers/{provider}/{identity_id}` — unlink a method
  /// (server rejects unlinking the last one with 400).
  Future<void> unlinkProvider(String provider, String identityId) => guard(() async {
        await dio.delete(
            '/auth/providers/${Uri.encodeComponent(provider)}/${Uri.encodeComponent(identityId)}');
      });

  /// `PATCH /user/{user_key}` (path resolves by UUID only). Only non-null
  /// arguments are sent; `''` clears a field server-side (stored as an empty
  /// string, not NULL), while an omitted field is left unchanged.
  ///
  /// Returns the bio and tagline as the server stored them, which can differ from what was
  /// sent: the server trims extra combining marks (messages/0022-international-text/ §2.2).
  Future<({String? bio, String? tagline})> updateProfile(String userKey,
          {String? bio, String? tagline}) =>
      guard(() async {
        final resp = await dio.patch('/user/${Uri.encodeComponent(userKey)}',
            data: {'bio': ?bio, 'tagline': ?tagline});
        final j = resp.data is Map ? resp.data as Map : const {};
        return (bio: j['bio'] as String?, tagline: j['tagline'] as String?);
      });

  /// `POST /user/{user_key}/avatar` (multipart) → the new avatar URL, if returned.
  Future<String?> uploadAvatar(String userKey, List<int> bytes, String filename) =>
      guard(() async {
        final form = FormData.fromMap(
            {'image': MultipartFile.fromBytes(bytes, filename: filename)});
        final resp = await dio.post('/user/${Uri.encodeComponent(userKey)}/avatar', data: form);
        return (resp.data as Map?)?['avatar_url'] as String?;
      });

  /// `DELETE /user/{user_key}/avatar` — clears the avatar (server also
  /// best-effort deletes the stored file).
  Future<void> deleteAvatar(String userKey) => guard(() async {
        await dio.delete('/user/${Uri.encodeComponent(userKey)}/avatar');
      });

  /// `POST /user/{user_key}/avatar/from-post` — snapshot a viewable post's
  /// artwork into the avatar vault (server copies the bytes; the avatar
  /// survives later deletion of the source post). 201 → `UserFull`; returns
  /// its `avatar_url` (a fresh UUID file per change — never cache-bust).
  Future<String?> avatarFromPost(String userKey, String postSqid) => guard(() async {
        final resp = await dio.post(
            '/user/${Uri.encodeComponent(userKey)}/avatar/from-post',
            data: {'post_sqid': postSqid});
        return (resp.data as Map?)?['avatar_url'] as String?;
      });

  /// `POST /user/delete-account` → 202 — request permanent deletion of the
  /// signed-in account. The server deactivates the account immediately (login
  /// stops working) and deletes all user data asynchronously; owner-role
  /// accounts are refused. App Store guideline 5.1.1(v).
  Future<void> requestAccountDeletion() => guard(() async {
        await dio.post('/user/delete-account');
      });
}
