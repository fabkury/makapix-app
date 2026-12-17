import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:makapix_club/l10n/l10n.dart';

import 'package:makapix_club/ui/layout.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:share_plus/share_plus.dart';

import '../../editor/gallery/drawing_library_grid.dart';
import '../../editor/persistence/drawing_store_provider.dart';
import '../cache/artwork_cache.dart';
import '../config/club_config.dart';
import '../models/badge_text.dart';
import '../models/club_error.dart';
import '../models/post.dart';
import '../models/report.dart';
import '../models/safety_copy.dart';
import '../models/server_config.dart';
import '../models/user_profile.dart';
import '../state/api_providers.dart';
import '../state/auth_controller.dart';
import '../state/edit_bridge.dart';
import '../state/feed_providers.dart';
import '../state/live_hints.dart';
import '../state/player_providers.dart';
import '../state/profile_providers.dart';
import '../state/publish_providers.dart';
import '../state/safety_providers.dart';
import 'artist_dashboard_page.dart';
import 'artwork_detail_page.dart';
import 'club_account_page.dart';
import 'edit_profile_page.dart';
import 'follows_page.dart';
import 'report_page.dart';
import 'user_management_page.dart';
import 'widgets/badges_sheet.dart';
import 'widgets/banner_art.dart';
import 'widgets/common.dart';
import 'widgets/external_links.dart';
import 'widgets/feed_filter.dart';
import 'widgets/markdown_bio.dart';
import 'widgets/pixel_scaled_image.dart';
import 'widgets/feed_grid.dart';
import 'widgets/live_news.dart';
import 'widgets/send_target_binder.dart';

/// A user's profile: header + stats + follow + gallery. When the moderation
/// feature is live, an overflow menu adds report + block/unblock; a blocked
/// user renders a header + banner (never a fake 404 — contract D14).
class ProfilePage extends ConsumerStatefulWidget {
  final String sqid;
  const ProfilePage({super.key, required this.sqid});

  @override
  ConsumerState<ProfilePage> createState() => _ProfilePageState();
}

class _ProfilePageState extends ConsumerState<ProfilePage> {
  /// Outer controller of the body's NestedScrollView; drives the app bar's
  /// collapsed "mini-bar" state (small avatar + Follow) once the header has
  /// scrolled away — identity and the follow action stay reachable deep in
  /// the grid, with no pinned-sliver machinery.
  final ScrollController _scroll = ScrollController();
  final ValueNotifier<bool> _collapsed = ValueNotifier(false);

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_onScroll);
  }

  /// The collapse threshold — the header stack's height, refreshed each build (the scroll
  /// listener has no context, and the height depends on the window and the banner).
  double _headerStackH = 176;

  void _onScroll() {
    final v = _scroll.hasClients && _scroll.offset > _headerStackH;
    if (v != _collapsed.value) _collapsed.value = v;
  }

  @override
  void dispose() {
    _scroll.dispose();
    _collapsed.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final async = ref.watch(profileProvider(widget.sqid));
    _headerStackH = _Body._headerStackH(context, async.valueOrNull?.banner);
    // ref.watch so the menu appears once the config future resolves; the menu
    // needs the resolved profile (built before the fetch completes → hidden).
    final rules = ref.watch(serverConfigProvider).valueOrNull?.moderation;
    final signedIn = ref.watch(authControllerProvider).isSignedIn;
    final canModerate = ref.watch(isModeratorProvider);
    final profile = async.valueOrNull;
    return Scaffold(
      appBar: AppBar(
        title: _title(profile),
        actions: [
          _miniFollow(profile, signedIn),
          if (profile != null && !profile.isBlockedByViewer) _shareButton(context, ref, profile),
          // Report/block need the moderation config key; the moderator's
          // Manage entry is role-gated alone (like the website's UMD link).
          if ((rules != null || canModerate) && profile != null && !profile.isOwnProfile)
            _menu(context, ref, profile, signedIn, rules, canModerate),
        ],
      ),
      body: async.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => ClubErrorRetry(
          message: clubErrorText(e, context.l10n.profileLoadFailed),
          onRetry: () => ref.read(profileProvider(widget.sqid).notifier).load(),
        ),
        data: (p) => _Body(profile: p, scroll: _scroll),
      ),
    );
  }

  /// "@handle", gaining a small avatar when the header is scrolled away.
  Widget _title(UserProfile? p) {
    if (p == null) return Text(context.l10n.profileTitle);
    return ValueListenableBuilder<bool>(
      valueListenable: _collapsed,
      builder: (_, collapsed, _) => AnimatedSwitcher(
        duration: const Duration(milliseconds: 200),
        child: !collapsed
            ? Text('@${p.handle}', key: const ValueKey('title-plain'))
            : Row(key: const ValueKey('title-mini'), mainAxisSize: MainAxisSize.min, children: [
                HandleAvatar(url: p.avatarUrl, handle: p.handle, radius: 14),
                const SizedBox(width: 8),
                Flexible(child: Text('@${p.handle}', overflow: TextOverflow.ellipsis)),
              ]),
      ),
    );
  }

  /// Compact Follow action, shown only while collapsed on someone else's
  /// (unblocked) profile — the moment a convinced viewer needs it.
  Widget _miniFollow(UserProfile? p, bool signedIn) {
    if (p == null || p.isOwnProfile || p.isBlockedByViewer) return const SizedBox.shrink();
    return ValueListenableBuilder<bool>(
      valueListenable: _collapsed,
      builder: (_, collapsed, _) => AnimatedSwitcher(
        duration: const Duration(milliseconds: 200),
        child: !collapsed
            ? const SizedBox.shrink()
            : Padding(
                padding: const EdgeInsets.only(right: 4),
                child: _FollowButton(
                    sqid: p.sqid, isFollowing: p.isFollowing, signedIn: signedIn, compact: true),
              ),
      ),
    );
  }

  /// Tap shares the profile's web link; long-press copies just the link
  /// (mirrors the artwork page's share affordance).
  Widget _shareButton(BuildContext context, WidgetRef ref, UserProfile p) {
    final url = '${ref.watch(clubConfigProvider).baseUrl}/u/${p.sqid}';
    return GestureDetector(
      onLongPress: () {
        Clipboard.setData(ClipboardData(text: url));
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(context.l10n.linkCopiedShort)));
      },
      child: IconButton(
        icon: const Icon(Icons.share),
        tooltip: context.l10n.profileShareTooltip,
        onPressed: () => SharePlus.instance
            .share(ShareParams(text: context.l10n.profileShareText(p.handle, url))),
      ),
    );
  }

  Widget _menu(BuildContext context, WidgetRef ref, UserProfile p, bool signedIn,
      ModerationRules? rules, bool canModerate) {
    final l10n = context.l10n;
    return PopupMenuButton<String>(
      tooltip: l10n.commonMoreActions,
      onSelected: (v) {
        switch (v) {
          case 'report':
            Navigator.push(context,
                MaterialPageRoute(builder: (_) => ReportPage(target: ReportTarget.user(p))));
          case 'manage':
            Navigator.push(
                context,
                MaterialPageRoute(
                    builder: (_) => UserManagementPage(sqid: p.sqid, handle: p.handle)));
          case 'block':
            if (rules != null) _confirmBlock(context, ref, p, rules);
          case 'unblock':
            if (rules != null) _unblock(context, ref, p, rules);
        }
      },
      itemBuilder: (_) => [
        if (canModerate) ...[
          PopupMenuItem(
            value: 'manage',
            child: Row(children: [
              const Icon(Icons.shield_outlined, size: 18),
              const SizedBox(width: 10),
              Flexible(child: Text(l10n.profileMenuManage)),
            ]),
          ),
          if (rules != null) const PopupMenuDivider(),
        ],
        if (rules != null)
          PopupMenuItem(
            value: 'report',
            child: Row(children: [
              const Icon(Icons.flag_outlined, size: 18),
              const SizedBox(width: 10),
              Flexible(child: Text(l10n.profileMenuReport)),
            ]),
          ),
        if (rules != null && signedIn && !p.isBlockedByViewer)
          PopupMenuItem(
            value: 'block',
            child: Row(children: [
              const Icon(Icons.block, size: 18),
              const SizedBox(width: 10),
              Flexible(child: Text(l10n.profileMenuBlock(p.handle))),
            ]),
          ),
        if (rules != null && signedIn && p.isBlockedByViewer)
          PopupMenuItem(
            value: 'unblock',
            child: Row(children: [
              const Icon(Icons.lock_open, size: 18),
              const SizedBox(width: 10),
              Flexible(child: Text(l10n.profileMenuUnblock(p.handle))),
            ]),
          ),
      ],
    );
  }

  Future<void> _confirmBlock(
      BuildContext context, WidgetRef ref, UserProfile p, ModerationRules rules) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (dctx) => AlertDialog(
        // Scrolls on a small phone with a large font, where the explanation is taller than the dialog.
        scrollable: true,
        title: Text(dctx.l10n.blockConfirmTitle(p.handle)),
        content: Text(dctx.l10n.blockConfirmBody),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(dctx, false), child: Text(dctx.l10n.commonCancel)),
          FilledButton(
              onPressed: () => Navigator.pop(dctx, true), child: Text(dctx.l10n.blockAction)),
        ],
      ),
    );
    if (ok != true || !context.mounted) return;
    try {
      await blockUser(ref, p.sqid);
      if (context.mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(context.l10n.blockedToast(p.handle))));
      }
    } on ClubError catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text(blockErrorMessage(e, maxBlocksPerUser: rules.maxBlocksPerUser))));
      }
    } catch (_) {
      if (context.mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(context.l10n.blockUpdateFailed)));
      }
    }
  }

  Future<void> _unblock(
      BuildContext context, WidgetRef ref, UserProfile p, ModerationRules rules) async {
    try {
      await unblockUser(ref, p.sqid);
      if (context.mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(context.l10n.unblockedToast(p.handle))));
      }
    } on ClubError catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text(blockErrorMessage(e, maxBlocksPerUser: rules.maxBlocksPerUser))));
      }
    } catch (_) {
      if (context.mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(context.l10n.blockUpdateFailed)));
      }
    }
  }
}

/// The profile's tab set. Gallery is always present (and stays the default);
/// Private (your local "My Drawings") sits to its left on your own profile;
/// Reacted only for signed-in viewers. Highlights are not a tab — they get the
/// showcase strip between the header and the tab bar.
enum ProfileTab { private, gallery, reacted }

/// Private appears only on your own signed-in profile (own-profile always implies
/// signed-in in practice; requiring both keeps other-profile and signed-out views —
/// including the pure-Dart widget tests — off the local-library / engine path).
List<ProfileTab> profileTabsFor({required bool signedIn, required bool ownProfile}) => [
      if (ownProfile && signedIn) ProfileTab.private,
      ProfileTab.gallery,
      if (signedIn) ProfileTab.reacted,
    ];

class _Body extends ConsumerWidget {
  final UserProfile profile;

  /// Outer controller for the NestedScrollView, owned by the page state
  /// (drives the app bar's mini-bar collapse).
  final ScrollController scroll;
  const _Body({required this.profile, required this.scroll});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final signedIn = ref.watch(authControllerProvider).isSignedIn;
    // Blocked: keep the header, but hide the gallery + follow behind a banner.
    if (profile.isBlockedByViewer) {
      return Column(children: [
        _header(context, ref, signedIn),
        const Divider(height: 1),
        // Scrollable: on a short phone the header leaves less room than the banner needs.
        Expanded(child: SingleChildScrollView(child: _blockedBanner(context, ref))),
      ]);
    }
    final tabs = profileTabsFor(signedIn: signedIn, ownProfile: profile.isOwnProfile);
    // Gallery is the default even though Private may sit to its left.
    final galleryIndex = tabs.indexOf(ProfileTab.gallery);
    return SendTargetBinder(
      target: ChannelTarget(
        displayName: profile.handle,
        userSqid: profile.sqid,
        userHandle: profile.handle,
      ),
      child: DefaultTabController(
        length: tabs.length,
        initialIndex: galleryIndex < 0 ? 0 : galleryIndex,
        // Value-equal across rebuilds: the controller remounts only when the
        // tab set genuinely changes (sign-in/out) — not on ordinary rebuilds
        // or token refreshes.
        key: ValueKey('profile-tabs:${tabs.length}:$signedIn'),
        child: Builder(builder: (context) {
          return RefreshIndicator(
            // Grid pulls arrive at depth 2 (outer → TabBarView page → grid);
            // depth 0 keeps pulls on the expanded header working. The
            // indicator's own axis check filters the horizontal PageView.
            notificationPredicate: (n) => n.depth == 2 || n.depth == 0,
            onRefresh: () => _refresh(ref, tabs, DefaultTabController.of(context).index),
            child: NestedScrollView(
              controller: scroll,
              // Nothing pinned here: the TabBar lives in the body, so no
              // sliver-overlap machinery is needed.
              headerSliverBuilder: (_, _) => [
                SliverToBoxAdapter(
                    child: Column(children: [
                  _header(context, ref, signedIn),
                  if (profile.highlights.isNotEmpty) _HighlightsStrip(profile: profile),
                  const Divider(height: 1),
                ])),
              ],
              body: Column(children: [
                if (tabs.length > 1) ...[
                  TabBar(
                    tabs: [for (final t in tabs) _tab(t)],
                    labelStyle: const TextStyle(fontSize: 13),
                    // Three icon + word tabs: the default 16 px label padding leaves the word
                    // 52 px on a 320 px phone.
                    labelPadding: const EdgeInsets.symmetric(horizontal: 2),
                  ),
                  const Divider(height: 1),
                ],
                Expanded(
                  child: TabBarView(children: [
                    for (final t in tabs)
                      switch (t) {
                        ProfileTab.private => const _PrivateTab(),
                        ProfileTab.gallery => _GalleryTab(profile: profile),
                        ProfileTab.reacted => _ReactedTab(profile: profile),
                      },
                  ]),
                ),
              ]),
            ),
          );
        }),
      ),
    );
  }

  Widget _tab(ProfileTab t) {
    final l10n = appL10n;
    final (icon, label) = switch (t) {
      ProfileTab.private => (Icons.lock_outline, l10n.profileTabPrivate),
      ProfileTab.gallery => (Icons.grid_on, l10n.profileTabGallery),
      ProfileTab.reacted => (Icons.bolt, l10n.profileTabReacted),
    };
    return Tab(
      height: 40,
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        Icon(icon, size: 16),
        const SizedBox(width: 6),
        // Scales down a little before it would be cut ("Понравилось", "リアクション済み" on a
        // 320 px phone).
        Flexible(child: FittedBox(fit: BoxFit.scaleDown, child: Text(label, softWrap: false))),
      ]),
    );
  }

  /// Silent profile reload + refresh of only the active tab's feed. Never
  /// touches a notifier whose provider was never instantiated (creating an
  /// autoDispose provider just to refresh it double-fetches, then disposes
  /// mid-flight).
  Future<void> _refresh(WidgetRef ref, List<ProfileTab> tabs, int index) async {
    final futures = <Future<void>>[
      ref.read(profileProvider(profile.sqid).notifier).reload(),
    ];
    // The highlights strip rides along with the profile reload.
    switch (tabs[index]) {
      case ProfileTab.private:
        break; // local library — no network feed to refresh (the grid self-loads)
      case ProfileTab.gallery:
        futures.add(ref.read(ownerFeedProvider(profile.userKey).notifier).refresh());
      case ProfileTab.reacted:
        futures.add(ref.read(reactedFeedProvider(profile.sqid).notifier).refresh());
    }
    await Future.wait(futures);
  }

  Widget _blockedBanner(BuildContext context, WidgetRef ref) {
    final cs = Theme.of(context).colorScheme;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Icon(Icons.block, size: 40, color: cs.outline),
          const SizedBox(height: 12),
          Text(context.l10n.profileBlockedBanner(profile.handle),
              textAlign: TextAlign.center, style: TextStyle(color: cs.onSurfaceVariant)),
          const SizedBox(height: 16),
          FilledButton.icon(
            onPressed: () async {
              try {
                await unblockUser(ref, profile.sqid);
                if (context.mounted) {
                  ScaffoldMessenger.of(context)
                      .showSnackBar(SnackBar(
                          content: Text(context.l10n.unblockedToast(profile.handle))));
                }
              } catch (_) {
                if (context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(content: Text(context.l10n.blockUpdateFailed)));
                }
              }
            },
            icon: const Icon(Icons.lock_open, size: 18),
            label: Text(context.l10n.unblockAction),
          ),
        ]),
      ),
    );
  }

  // Header geometry: banner strip (when the member chose one), avatar centered on its bottom edge,
  // handle beside the avatar's protruding half, then the left-aligned info
  // block. The name block gets fixed room (the stack bottom), so the handle
  // stays overflow-safe; the bio flows below full-width. The tagline is not
  // shown on the profile page: it appears with the handle on artwork pages,
  // follow lists, and search results, and is edited from Edit profile.
  // Tablet-aware header geometry: a taller backdrop and larger avatar at ≥600dp so the header
  // keeps its proportions on tablets. The 56dp name band below the backdrop is constant, so
  // headerStackH stays derived (about 176 = 120 + 56 on phones). The strip ends on a whole row
  // of the banner's pixels, so its height differs a little from one banner to the next.
  //
  // A profile with no banner has no header art and no strip (server decision, messages/
  // 0011-profile-banner/): the header closes up to a short band that only makes room for the
  // avatar's upper half.
  static double _backdropH(BuildContext context, ProfileBanner? banner) {
    final tablet = isTabletish(context);
    if (banner == null) return _avatarR(tablet) + _kRing + 8;
    return bannerStripHeight(
        frameWidth: MediaQuery.sizeOf(context).width,
        targetHeight: profileBannerHeight(tablet),
        artWidth: banner.width,
        artHeight: banner.height,
        dpr: MediaQuery.devicePixelRatioOf(context));
  }

  static double _avatarR(bool tablet) => tablet ? 48 : 36;
  static const double _kRing = 3;
  static double _headerStackH(BuildContext context, ProfileBanner? banner) =>
      _backdropH(context, banner) + 56;

  Widget _header(BuildContext context, WidgetRef ref, bool signedIn) {
    final p = profile;
    final cs = Theme.of(context).colorScheme;
    final tablet = isTabletish(context);
    // The header carries art only when the profile has a banner to show. Nothing is picked
    // automatically and no pattern is drawn.
    final banner = p.banner;
    final backdropH = _backdropH(context, banner);
    final avatarD = 2 * (_avatarR(tablet) + _kRing);
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      SizedBox(
        height: _headerStackH(context, banner),
        width: double.infinity,
        child: Stack(children: [
          if (banner != null)
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              height: backdropH,
              child: _HeaderBanner(banner: banner, height: backdropH),
            ),
          Positioned(
            left: 16,
            top: backdropH - avatarD / 2,
            child: Container(
              padding: const EdgeInsets.all(_kRing),
              decoration: BoxDecoration(color: cs.surface, shape: BoxShape.circle),
              child: _avatar(context, p),
            ),
          ),
          Positioned(
            left: 16 + avatarD + 12,
            top: backdropH + 6,
            right: 16,
            bottom: 0,
            child: Row(children: [
              Flexible(
                child: Text(p.handle,
                    style: Theme.of(context).textTheme.titleLarge,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis),
              ),
              if (p.reputation > 0) ...[
                const SizedBox(width: 8),
                _RepChip(reputation: p.reputation),
              ],
            ]),
          ),
        ]),
      ),
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          if (p.bio != null && p.bio!.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              // Bio mini-markdown (bold/italic/link/code/color), website parity.
              child: MarkdownBio(bio: p.bio!),
            ),
          if (p.website != null && p.website!.isNotEmpty) _websiteLink(context, p.website!),
          if (p.tagBadges.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              // Tapping the badge area opens the full badges sheet (labels,
              // descriptions, grant dates — website BadgesOverlay parity).
              child: InkWell(
                onTap: () => showBadgesSheet(context, profile: p),
                borderRadius: BorderRadius.circular(8),
                child: Wrap(spacing: 6, children: [
                  for (final b in p.tagBadges)
                    Chip(
                      avatar: b.iconUrl16 == null
                          ? null
                          // A 16 px pixel-art icon, enlarged with hard pixels.
                          : ClipOval(
                              child: PixelScaledImage(
                                  image: CachedNetworkImageProvider(
                                      resolveClubUrl(b.iconUrl16!)))),
                      label: Text(badgeLabel(b.badge, b.label), style: const TextStyle(fontSize: 11)),
                      visualDensity: VisualDensity.compact,
                    ),
                ]),
              ),
            ),
          const SizedBox(height: 12),
          _StatsRow(profile: p, signedIn: signedIn),
          const SizedBox(height: 12),
          // Own profile → Edit; blocked → the banner owns Unblock (no button
          // here); otherwise → Follow.
          if (!p.isBlockedByViewer)
            Center(
              child: SizedBox(
                width: 220,
                child: p.isOwnProfile
                    ? OutlinedButton.icon(
                        onPressed: () async {
                          await Navigator.push(context,
                              MaterialPageRoute(builder: (_) => EditProfilePage(profile: p)));
                          // Avatar changes apply immediately and Save may have landed —
                          // re-fetch so the header reflects them (silently, so the
                          // tab selection and scroll survive the return).
                          ref.read(profileProvider(p.sqid).notifier).reload();
                        },
                        icon: const Icon(Icons.edit_outlined, size: 18),
                        label: Text(context.l10n.profileEdit),
                      )
                    : _FollowButton(sqid: p.sqid, isFollowing: p.isFollowing, signedIn: signedIn),
              ),
            ),
        ]),
      ),
    ]);
  }

  /// The header avatar; when an image exists, tap opens a full-size
  /// nearest-neighbor viewer (pixel avatars deserve a crisp zoom).
  Widget _avatar(BuildContext context, UserProfile p) {
    final avatar = HandleAvatar(url: p.avatarUrl, handle: p.handle, radius: _avatarR(isTabletish(context)));
    if (p.avatarUrl == null || p.avatarUrl!.isEmpty) return avatar;
    final tag = 'profile-avatar-${p.sqid}';
    return GestureDetector(
      onTap: () => Navigator.push(
          context,
          MaterialPageRoute(
              builder: (_) => AvatarViewerPage(
                  image: CachedNetworkImageProvider(resolveClubUrl(p.avatarUrl!),
                      cacheManager: avatarImageCache),
                  handle: p.handle,
                  heroTag: tag))),
      child: Hero(tag: tag, child: avatar),
    );
  }

  Widget _websiteLink(BuildContext context, String website) {
    final cs = Theme.of(context).colorScheme;
    // Display without the scheme; launch with one (the field may omit it).
    final label = website.replaceFirst(RegExp(r'^https?://'), '').replaceFirst(RegExp(r'/$'), '');
    final url = website.startsWith(RegExp(r'https?://')) ? website : 'https://$website';
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: InkWell(
        onTap: () => openExternalUrl(context, url),
        borderRadius: BorderRadius.circular(6),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Icon(Icons.link, size: 14, color: cs.primary),
            const SizedBox(width: 4),
            Flexible(
              child: Text(label,
                  style: TextStyle(fontSize: 12, color: cs.primary),
                  overflow: TextOverflow.ellipsis),
            ),
          ]),
        ),
      ),
    );
  }
}

/// The profile's stats row: Posts · Followers · Reactions · Views · Impressions, with a small
/// arrow chip at its start that flips the whole row between what the member received (▼, the
/// default) and what they gave (▲) (server `messages/0015-given-stats/`). The flip lives in
/// this widget's state only: every profile opens on received.
///
/// The Followers stat opens the followers/following lists on any profile (on the Following
/// tab when the row shows given); on your own profile the rest of the row opens the Artist
/// Dashboard (the inner tap target wins). The chip sits outside that tap target. While the
/// row shows given, the Reactions stat switches to the profile's Reacted tab, where that tab
/// exists (a signed-in viewer, a profile that is not blocked).
class _StatsRow extends StatefulWidget {
  final UserProfile profile;
  final bool signedIn;
  const _StatsRow({required this.profile, required this.signedIn});

  @override
  State<_StatsRow> createState() => _StatsRowState();
}

class _StatsRowState extends State<_StatsRow> {
  bool _showGiven = false;

  @override
  Widget build(BuildContext context) {
    final p = widget.profile;
    final l10n = context.l10n;
    // An older server sends no given figures: no chip, and the row is the received one.
    final given = p.stats.given;
    final g = _showGiven ? given : null;
    void openFollows() => Navigator.push(
        context,
        MaterialPageRoute(
            builder: (_) =>
                FollowsPage(sqid: p.sqid, handle: p.handle, initialTab: g == null ? 0 : 1)));
    // The Reacted tab lists the artworks the member reacted to: what "reactions given" counts.
    final tabs = DefaultTabController.maybeOf(context);
    final reactedTab = profileTabsFor(signedIn: widget.signedIn, ownProfile: p.isOwnProfile)
        .indexOf(ProfileTab.reacted);
    final openReacted = g == null || tabs == null || reactedTab < 0 || reactedTab >= tabs.length
        ? null
        : () => tabs.animateTo(reactedTab);
    // Each stat may shrink (Flexible + scale-down in _stat): five labels are wider than a
    // 320 px phone in the longer languages.
    final row = Row(mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: [
      Flexible(child: _stat(l10n.statPosts, p.stats.totalPosts)),
      Flexible(
        child: g == null
            ? _stat(l10n.statFollowers, p.stats.followerCount, onTap: openFollows)
            : _stat(l10n.statFollowing, g.followingCount, onTap: openFollows),
      ),
      Flexible(
          child: _stat(l10n.statReactions, g?.reactionsGiven ?? p.stats.totalReactionsReceived,
              onTap: openReacted)),
      // A null given figure is hidden by the member: a dash, never 0.
      Flexible(child: _stat(l10n.statViews, g == null ? p.stats.totalViews : g.viewsGiven)),
      // Impressions beside Views, as on the website's profile row: separate figures, never
      // summed (server artwork-views D17).
      Flexible(
          child: _stat(l10n.statImpressions,
              g == null ? p.stats.totalImpressions : g.impressionsGiven)),
    ]);
    final stats = !p.isOwnProfile
        ? row
        : Tooltip(
            message: l10n.profileViewStats,
            child: InkWell(
              onTap: () => Navigator.push(context,
                  MaterialPageRoute(builder: (_) => ArtistDashboardPage(userKey: p.sqid))),
              borderRadius: BorderRadius.circular(8),
              child: Padding(padding: const EdgeInsets.symmetric(vertical: 4), child: row),
            ),
          );
    if (given == null) return stats;
    return Row(children: [_flipChip(), const SizedBox(width: 4), Expanded(child: stats)]);
  }

  /// ▼ = received, ▲ = given. The tooltip names what a tap switches to.
  Widget _flipChip() {
    final cs = Theme.of(context).colorScheme;
    final color = _showGiven ? cs.primary : cs.onSurfaceVariant;
    final label =
        _showGiven ? context.l10n.statsShowReceived : context.l10n.statsShowGiven;
    return Tooltip(
      message: label,
      child: Semantics(
        button: true,
        label: label,
        excludeSemantics: true,
        child: InkWell(
          key: const ValueKey('stats-flip'),
          onTap: () => setState(() => _showGiven = !_showGiven),
          borderRadius: BorderRadius.circular(8),
          child: Padding(
            padding: const EdgeInsets.all(6),
            child: Container(
              width: 24,
              height: 24,
              decoration: BoxDecoration(
                border: Border.all(color: color),
                borderRadius: BorderRadius.circular(6),
              ),
              child: Icon(_showGiven ? Icons.arrow_upward : Icons.arrow_downward,
                  size: 16, color: color),
            ),
          ),
        ),
      ),
    );
  }

  /// [n] null draws a dash in place of the number.
  Widget _stat(String label, int? n, {VoidCallback? onTap}) {
    final col = FittedBox(
      fit: BoxFit.scaleDown,
      child: Column(children: [
        Text(n == null ? '–' : compactCount(n),
            style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
        Text(label,
            style:
                TextStyle(fontSize: 11, color: Theme.of(context).colorScheme.onSurfaceVariant)),
      ]),
    );
    if (onTap == null) return col;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(8),
      child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 2), child: col),
    );
  }
}


/// The member's chosen banner across the header (server `messages/0011-profile-banner/`):
/// any community artwork, cover-cropped with crisp pixels at the member's vertical focus,
/// animated when the artwork is. Tapping it opens the artwork's page; there is no credit
/// label. It fades into the page at the bottom, where the avatar straddles its edge.
class _HeaderBanner extends StatelessWidget {
  final ProfileBanner banner;
  final double height;
  const _HeaderBanner({required this.banner, required this.height});

  /// More than one device pixel at any density.
  static const double _fadeOverhang = 2;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Semantics(
      button: true,
      image: true,
      label: context.l10n.profileBannerLabel(banner.title, banner.ownerHandle),
      child: GestureDetector(
        key: const ValueKey('profile-banner'),
        behavior: HitTestBehavior.opaque,
        onTap: () => Navigator.push(context,
            MaterialPageRoute(builder: (_) => ArtworkDetailPage(sqid: banner.postSqid))),
        child: SizedBox(
          height: height,
          width: double.infinity,
          child: Stack(fit: StackFit.expand, clipBehavior: Clip.none, children: [
            const ColoredBox(color: kArtworkBackdrop),
            BannerArt(
              url: banner.artUrl,
              position: banner.position,
              width: banner.width,
              height: banner.height,
              frameCount: banner.frameCount,
            ),
            // The fade runs past the strip's bottom edge, over the page's own color, where it
            // cannot be seen. Ending on the edge, it left a bright line: where the edge falls
            // inside a device pixel, the antialiased fade covers only part of that last row
            // while the artwork fills all of it.
            Positioned(
              left: 0,
              right: 0,
              top: 0,
              bottom: -_fadeOverhang,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [
                      cs.surface.withValues(alpha: 0),
                      cs.surface.withValues(alpha: 0),
                      cs.surface.withValues(alpha: 0.9),
                    ],
                    stops: const [0, 0.55, 1],
                  ),
                ),
              ),
            ),
          ]),
        ),
      ),
    );
  }
}

/// Small reputation pill beside the handle; tap for the explainer tooltip.
class _RepChip extends StatelessWidget {
  final int reputation;
  const _RepChip({required this.reputation});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Tooltip(
      message: context.l10n.profileReputationTooltip(reputation),
      triggerMode: TooltipTriggerMode.tap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        decoration: BoxDecoration(
          color: cs.primaryContainer,
          borderRadius: BorderRadius.circular(999),
        ),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(Icons.auto_awesome, size: 12, color: cs.onPrimaryContainer),
          const SizedBox(width: 4),
          Text(compactCount(reputation),
              style: TextStyle(
                  fontSize: 11, fontWeight: FontWeight.w600, color: cs.onPrimaryContainer)),
        ]),
      ),
    );
  }
}

/// Full-screen avatar viewer: black backdrop, pinch-zoom with chunky pixels
/// (nearest-neighbor), tap anywhere to dismiss.
class AvatarViewerPage extends StatelessWidget {
  final ImageProvider image;
  final String handle;
  final String heroTag;
  const AvatarViewerPage(
      {super.key, required this.image, required this.handle, required this.heroTag});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      body: GestureDetector(
        onTap: () => Navigator.pop(context),
        child: SafeArea(
          child: Stack(children: [
            // Expanded to the viewport: the picture is scaled up until it touches the screen's
            // tighter side, with nearest neighbor (it is pixel art). Always nearest neighbor,
            // even for a picture larger than the viewport: this is the one surface that
            // zooms, and a smoothed picture would stay soft once zoomed in.
            Positioned.fill(
              child: Hero(
                tag: heroTag,
                child: InteractiveViewer(
                  maxScale: 16,
                  child: Image(
                    image: image,
                    width: double.infinity,
                    height: double.infinity,
                    filterQuality: FilterQuality.none,
                    fit: BoxFit.contain,
                    semanticLabel: context.l10n.profileAvatarLabel(handle),
                    errorBuilder: (_, _, _) =>
                        const Icon(Icons.broken_image, color: Colors.white24, size: 40),
                  ),
                ),
              ),
            ),
            Positioned(
              top: 4,
              left: 4,
              child: IconButton(
                icon: const Icon(Icons.close),
                tooltip: context.l10n.commonClose,
                onPressed: () => Navigator.pop(context),
              ),
            ),
          ]),
        ),
      ),
    );
  }
}

/// Your own local "My Drawings" library, surfaced on your profile (own-profile only). These live
/// on-device and are never seen by the server — hence the subdued "Only you can see this tab." line.
/// Tapping a drawing (or "New") hands off to the editor pillar via the local-library bridge; the
/// editor's own keep/discard prompt guards whatever drawing you currently have open. Rename/Delete
/// happen in-place inside the shared [DrawingLibraryGrid].
class _PrivateTab extends ConsumerWidget {
  const _PrivateTab();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final cs = Theme.of(context).colorScheme;
    final storeAsync = ref.watch(drawingStoreProvider);
    return Column(children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 10, 8, 6),
        child: Row(children: [
          Icon(Icons.lock_outline, size: 15, color: cs.onSurfaceVariant),
          const SizedBox(width: 6),
          Expanded(
            child: Text(context.l10n.profilePrivateNote,
                style: TextStyle(fontSize: 12.5, color: cs.onSurfaceVariant)),
          ),
          TextButton.icon(
            onPressed: () =>
                ref.read(pendingLocalLibraryProvider.notifier).state = const NewLocalDrawing(),
            icon: const Icon(Icons.add, size: 18),
            label: Text(context.l10n.commonNew),
          ),
        ]),
      ),
      const Divider(height: 1),
      Expanded(
        child: storeAsync.when(
          loading: () => const Center(child: CircularProgressIndicator()),
          error: (_, _) => Center(
            child: Text(context.l10n.profileLibraryError,
                style: TextStyle(color: cs.onSurfaceVariant)),
          ),
          data: (store) => DrawingLibraryGrid(
            store: store,
            // No "current" concept here: while you're on the profile the editor is unmounted and
            // autosave is stopped, so any drawing is safe to delete (a deleted last-open one just
            // falls back to a fresh Untitled on the next editor entry).
            onOpen: (id) =>
                ref.read(pendingLocalLibraryProvider.notifier).state = OpenLocalDrawing(id),
            onNew: () =>
                ref.read(pendingLocalLibraryProvider.notifier).state = const NewLocalDrawing(),
          ),
        ),
      ),
    ]);
  }
}

/// Each tab watches its own provider, so a feed is fetched only when its tab
/// actually builds (opening a profile never eagerly fetches reacted-posts).
class _GalleryTab extends ConsumerWidget {
  final UserProfile profile;
  const _GalleryTab({required this.profile});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(ownerFeedProvider(profile.userKey));
    final n = ref.read(ownerFeedProvider(profile.userKey).notifier);
    return FilterFabOverlay(
      filterKey: 'owner:${profile.userKey}', // l10n-ignore: provider key
      // Live: only this member's newly listed artworks concern the gallery.
      child: LiveFeedNews(
        feedKey: 'owner:${profile.userKey}', // l10n-ignore: provider key
        nested: true,
        state: state,
        concerns: (h) => h.topic == LiveHint.feedRecent && h.author == profile.sqid,
        probe: () => ref.read(feedApiProvider).byOwner(profile.userKey,
            filters: ref.read(feedFiltersProvider('owner:${profile.userKey}'))), // l10n-ignore: provider key
        onShow: n.refresh,
        builder: (_) => FeedGrid(
          key: const PageStorageKey('profile-gallery'),
          nested: true,
          state: state,
          onLoadMore: n.loadMore,
          onRefresh: () async {}, // the page owns refresh
          emptyMessage: context.l10n.profileNoPosts,
          // Your own empty gallery is the best moment to start creating.
          empty: profile.isOwnProfile ? const _CreateFirstArtEmpty() : null,
          onTap: (Post p) => Navigator.push(
              context,
              MaterialPageRoute(
                  builder: (_) => ArtworkDetailPage(
                        sqid: p.sqid,
                        feed: pagedArtworkSource(ownerFeedProvider(profile.userKey),
                            ownerFeedProvider(profile.userKey).notifier,
                            name: '@${profile.handle}'),
                      ))),
        ),
      ),
    );
  }
}

/// Empty-state CTA for your own gallery: jump straight into the editor.
class _CreateFirstArtEmpty extends ConsumerWidget {
  const _CreateFirstArtEmpty();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final cs = Theme.of(context).colorScheme;
    return Center(
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        Icon(Icons.brush_outlined, size: 40, color: cs.outline),
        const SizedBox(height: 12),
        Text(context.l10n.profileGalleryWaiting, style: TextStyle(color: cs.onSurfaceVariant)),
        const SizedBox(height: 16),
        FilledButton.icon(
          onPressed: () => ref.read(openEditorProvider.notifier).state++,
          icon: const Icon(Icons.add, size: 18),
          label: Text(context.l10n.profileCreateFirst),
        ),
      ]),
    );
  }
}

class _ReactedTab extends ConsumerWidget {
  final UserProfile profile;
  const _ReactedTab({required this.profile});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(reactedFeedProvider(profile.sqid));
    final n = ref.read(reactedFeedProvider(profile.sqid).notifier);
    return FeedGrid(
      key: const PageStorageKey('profile-reacted'),
      nested: true,
      state: state,
      onLoadMore: n.loadMore,
      onRefresh: () async {}, // the page owns refresh
      emptyMessage: context.l10n.profileNoReactions,
      onTap: (Post p) => Navigator.push(
          context,
          MaterialPageRoute(
              builder: (_) => ArtworkDetailPage(
                    sqid: p.sqid,
                    feed: pagedArtworkSource(reactedFeedProvider(profile.sqid),
                        reactedFeedProvider(profile.sqid).notifier,
                        name: context.l10n.profileFeedReacted(profile.handle)),
                  ))),
    );
  }
}

/// The artist's self-curated best work, showcased as a horizontal strip
/// between the header and the tab bar (display-only, §14: the highlights ride
/// in the profile payload; pin/unpin management is C4 backlog). The
/// RefreshIndicator's axis check keeps this horizontal scroll from
/// triggering pull-to-refresh.
class _HighlightsStrip extends StatelessWidget {
  final UserProfile profile;
  const _HighlightsStrip({required this.profile});

  @override
  Widget build(BuildContext context) {
    final tile = isTabletish(context) ? 132.0 : 108.0;
    final cs = Theme.of(context).colorScheme;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
        child: Row(children: [
          Icon(Icons.diamond_outlined, size: 14, color: cs.primary),
          const SizedBox(width: 6),
          Text(context.l10n.profileHighlights,
              style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  letterSpacing: 1.2,
                  color: cs.onSurfaceVariant)),
        ]),
      ),
      SizedBox(
        height: tile,
        child: ListView.separated(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 16),
          itemCount: profile.highlights.length,
          separatorBuilder: (_, _) => const SizedBox(width: 8),
          itemBuilder: (_, i) => _HighlightTile(
            post: profile.highlights[i],
            size: tile,
            onTap: () => Navigator.push(
                context,
                MaterialPageRoute(
                    builder: (_) => ArtworkDetailPage(
                          sqid: profile.highlights[i].sqid,
                          feed: ArtworkFeedSource.fixed(profile.highlights,
                              name: context.l10n.profileFeedHighlights(profile.handle)),
                        ))),
          ),
        ),
      ),
      const SizedBox(height: 12),
    ]);
  }
}

class _HighlightTile extends StatelessWidget {
  final Post post;
  final double size;
  final VoidCallback onTap;
  const _HighlightTile({required this.post, required this.size, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        width: size,
        decoration: BoxDecoration(
          color: kArtworkBackdrop,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: Theme.of(context).colorScheme.outlineVariant),
        ),
        clipBehavior: Clip.antiAlias,
        // Letterboxed (default contain) inside the square tile, like the grids.
        child: PixelArtImage(
          url: post.artUrl,
          frameCount: post.frameCount,
          width: post.width,
          height: post.height,
        ),
      ),
    );
  }
}

class _FollowButton extends ConsumerWidget {
  final String sqid;
  final bool isFollowing;
  final bool signedIn;

  /// Dense app-bar variant (the collapsed mini-bar).
  final bool compact;
  const _FollowButton(
      {required this.sqid,
      required this.isFollowing,
      required this.signedIn,
      this.compact = false});

  Future<void> _toggle(BuildContext context, WidgetRef ref) async {
    if (!signedIn) {
      Navigator.push(context, MaterialPageRoute(builder: (_) => const ClubAccountPage()));
      return;
    }
    final err = await ref.read(profileProvider(sqid).notifier).toggleFollow();
    if (err != null && context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: ClubMessageText(err)));
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final cs = Theme.of(context).colorScheme;
    if (compact) {
      return FilledButton(
        onPressed: () => _toggle(context, ref),
        style: FilledButton.styleFrom(
          visualDensity: VisualDensity.compact,
          padding: const EdgeInsets.symmetric(horizontal: 14),
          backgroundColor: isFollowing ? cs.surfaceContainerHighest : null,
          foregroundColor: isFollowing ? cs.onSurface : null,
        ),
        child: Text(isFollowing ? context.l10n.followingState : context.l10n.followAction,
            style: const TextStyle(fontSize: 13)),
      );
    }
    return FilledButton.icon(
      onPressed: () => _toggle(context, ref),
      style: isFollowing
          ? FilledButton.styleFrom(
              backgroundColor: cs.surfaceContainerHighest, foregroundColor: cs.onSurface)
          : null,
      icon: Icon(isFollowing ? Icons.check : Icons.person_add_alt_1, size: 18),
      label: Text(isFollowing ? context.l10n.followingState : context.l10n.followAction),
    );
  }
}
