import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:makapix_club/l10n/l10n.dart';

import '../api/config_api.dart';
import '../api/upload_api.dart';
import '../models/club_error.dart';
import '../models/license_option.dart';
import '../models/post.dart';
import '../models/replace_result.dart';
import '../models/server_config.dart';
import 'auth_controller.dart' show clubApiClientProvider;
import 'publish_refetch.dart';

final configApiProvider = Provider<ConfigApi>((ref) => ConfigApi(ref.watch(clubApiClientProvider)));
final uploadApiProvider = Provider<UploadApi>((ref) => UploadApi(ref.watch(clubApiClientProvider)));

/// Server config; falls back to the baked-in copy on failure. autoDispose so a transient failure
/// isn't cached for the whole session — it retries on next entry to the publish flow. [audit F-19/F-30]
final serverConfigProvider = FutureProvider.autoDispose<ClubServerConfig>((ref) async {
  try {
    return await ref.read(configApiProvider).fetch();
  } catch (_) {
    return ClubServerConfig.fallback;
  }
});

// autoDispose so a transient failure (→ empty license list) isn't cached for the session. [F-19/F-30]
final licensesProvider = FutureProvider.autoDispose<List<LicenseOption>>((ref) async {
  try {
    return await ref.read(uploadApiProvider).licenses();
  } catch (_) {
    return const [];
  }
});

enum PublishStatus { editing, uploading, success, error }

class PublishState {
  final PublishStatus status;
  final Post? post;
  final String? error;

  /// The stable server error code ('remix_not_allowed', 'parent_not_found', …)
  /// so the UI can offer targeted remedies; null for transport/unknown errors.
  final String? errorCode;

  /// Set when the success was a replace: what happened to the post's place in
  /// the feeds. Null after a new upload.
  final ReplaceResult? replaced;
  const PublishState(this.status, {this.post, this.error, this.errorCode, this.replaced});

  /// A lineage refusal (0002 §2): a declared parent is gone or no longer
  /// Remixable. The publish page offers the explicit "publish without the
  /// remix claim" choice — never stripped automatically.
  bool get isLineageRefusal =>
      errorCode == 'remix_not_allowed' || errorCode == 'parent_not_found';
}

class PublishController extends StateNotifier<PublishState> {
  final Ref ref;
  PublishController(this.ref) : super(const PublishState(PublishStatus.editing));

  Future<void> submit({
    required List<int> bytes,
    required String filename,
    required String title,
    required String description,
    required String hashtags,
    required bool hidden,
    int? licenseId,
    List<int>? mkpxBytes,
    Map<String, String> provenanceFields = const {},
  }) async {
    state = const PublishState(PublishStatus.uploading);
    try {
      final post = await ref.read(uploadApiProvider).uploadArtwork(
            bytes: bytes,
            filename: filename,
            title: title,
            description: description,
            hashtags: hashtags,
            hiddenByUser: hidden,
            licenseId: licenseId,
            mkpxBytes: mkpxBytes,
            provenanceFields: provenanceFields,
          );
      state = PublishState(PublishStatus.success, post: post);
      ref.read(publishRefetchProvider).afterPublish(post);
    } on ClubError catch (e) {
      state = PublishState(PublishStatus.error,
          error: e.describe(appL10n.publishUploadFailed), errorCode: e.code);
    } catch (_) {
      state = PublishState(PublishStatus.error, error: appL10n.publishUploadFailed);
    }
  }

  /// Replace an existing post's artwork in place (owner).
  Future<void> replace({
    required int postId,
    required List<int> bytes,
    required String filename,
    required bool bump,
    List<int>? mkpxBytes,
    Map<String, String> provenanceFields = const {},
  }) async {
    state = const PublishState(PublishStatus.uploading);
    try {
      final result = await ref.read(uploadApiProvider).replaceArtwork(postId, bytes, filename,
          bump: bump, mkpxBytes: mkpxBytes, provenanceFields: provenanceFields);
      state = PublishState(PublishStatus.success, post: result.post, replaced: result);
      ref.read(publishRefetchProvider).afterReplace(result.post);
    } on ClubError catch (e) {
      state = PublishState(PublishStatus.error,
          error: e.describe(appL10n.publishReplaceFailed), errorCode: e.code);
    } catch (_) {
      state = PublishState(PublishStatus.error, error: appL10n.publishReplaceFailed);
    }
  }

  void reset() => state = const PublishState(PublishStatus.editing);
}

final publishControllerProvider =
    StateNotifierProvider<PublishController, PublishState>((ref) => PublishController(ref));
