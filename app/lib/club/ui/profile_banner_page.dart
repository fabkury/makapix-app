import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:makapix_club/l10n/l10n.dart';
import 'package:makapix_club/ui/layout.dart';

import '../models/club_error.dart';
import '../models/post.dart';
import '../models/user_profile.dart';
import '../state/api_providers.dart';
import '../state/feed_providers.dart';
import '../state/paged.dart';
import '../state/profile_providers.dart';
import 'widgets/banner_art.dart';
import 'widgets/common.dart';

/// An artwork that could be the banner: what the preview and `PUT /user/me/banner` need.
class BannerCandidate {
  final String postSqid;
  final String artUrl;
  final int width;
  final int height;
  final int frameCount;
  const BannerCandidate({
    required this.postSqid,
    required this.artUrl,
    this.width = 0,
    this.height = 0,
    this.frameCount = 1,
  });

  BannerCandidate.fromPost(Post p)
      : postSqid = p.sqid,
        artUrl = p.artUrl,
        width = p.width,
        height = p.height,
        frameCount = p.frameCount;

  BannerCandidate.fromBanner(ProfileBanner b)
      : postSqid = b.postSqid,
        artUrl = b.artUrl,
        width = b.width,
        height = b.height,
        frameCount = b.frameCount;
}

/// Where the picker's lists come from: the member's own gallery and Reacted feeds, plus the
/// highlights that rode in with their profile.
class BannerPickerSource {
  final String userKey;
  final String sqid;
  final List<Post> highlights;
  const BannerPickerSource({required this.userKey, required this.sqid, required this.highlights});
}

/// Whether [p] may be offered as the banner of the member whose `user_key` is [memberKey].
/// Mirrors the server's rule so the lists do not offer what `PUT` would refuse with
/// `banner_post_not_eligible`: an artwork, not hidden, and, when it is another member's,
/// approved for public release. (Blocks are the server's to check.)
bool bannerPickable(Post p, String memberKey) {
  if (p.isPlaylist || p.artUrl.isEmpty || p.sqid.isEmpty) return false;
  if (p.hiddenByUser || p.hiddenByMod) return false;
  return p.owner.userKey == memberKey || p.publicVisibility;
}

enum _PickerTab { mine, reacted, highlights }

/// Choose or reposition the profile banner (server `messages/0011-profile-banner/`).
///
/// The banner is any community artwork, shown cover-cropped across the profile header. The
/// preview is the header's own size on this device; the member sets the vertical focus by
/// dragging it or with the slider. Opened from an artwork's menu with that artwork, or from
/// profile edit with [picker]. Pops the saved [ProfileBanner].
class ProfileBannerPage extends ConsumerStatefulWidget {
  /// The artwork to start with: the one being viewed, or the current banner.
  final BannerCandidate? initial;
  final int initialPosition;

  /// Upper end of `position` (`profile_banner_position_max`).
  final int positionMax;

  /// Offer the artwork picker (profile edit).
  final BannerPickerSource? picker;

  const ProfileBannerPage({
    super.key,
    this.initial,
    this.initialPosition = 50,
    this.positionMax = 100,
    this.picker,
  });

  @override
  ConsumerState<ProfileBannerPage> createState() => _ProfileBannerPageState();
}

class _ProfileBannerPageState extends ConsumerState<ProfileBannerPage>
    with SingleTickerProviderStateMixin {
  BannerCandidate? _candidate;
  late int _position;
  bool _saving = false;
  late final TabController _tabs;

  // The position when the current drag began; the drag is measured from there.
  int _dragStart = 50;
  double _dragDy = 0;

  @override
  void initState() {
    super.initState();
    _candidate = widget.initial;
    _position = widget.initialPosition.clamp(0, widget.positionMax);
    _tabs = TabController(length: _PickerTab.values.length, vsync: this)
      ..addListener(() {
        if (mounted) setState(() {});
      });
  }

  @override
  void dispose() {
    _tabs.dispose();
    super.dispose();
  }

  void _pick(Post p) {
    if (_saving || p.sqid == _candidate?.postSqid) return;
    setState(() {
      _candidate = BannerCandidate.fromPost(p);
      // The focus belongs to an artwork: going back to the starting one restores its own.
      _position = p.sqid == widget.initial?.postSqid
          ? widget.initialPosition.clamp(0, widget.positionMax)
          : widget.positionMax ~/ 2;
    });
  }

  Future<void> _save() async {
    final c = _candidate;
    if (c == null || _saving) return;
    final l10n = context.l10n;
    final messenger = ScaffoldMessenger.of(context);
    setState(() => _saving = true);
    try {
      final saved = await ref.read(profileApiProvider).setBanner(c.postSqid, _position);
      if (!mounted) return;
      Navigator.pop(
          context,
          saved ??
              ProfileBanner(
                postSqid: c.postSqid,
                artUrl: c.artUrl,
                width: c.width,
                height: c.height,
                frameCount: c.frameCount,
                position: _position,
              ));
    } on ClubError catch (e) {
      if (!mounted) return;
      setState(() => _saving = false);
      final text = e.isAuth
          ? l10n.sessionExpired
          : e.isRateLimited
              ? l10n.bannerRateLimited
              : e.describe(l10n.bannerSetFailed);
      messenger.showSnackBar(SnackBar(content: ClubMessageText(text)));
    } catch (_) {
      if (!mounted) return;
      setState(() => _saving = false);
      messenger.showSnackBar(SnackBar(content: Text(l10n.bannerSetFailed)));
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final picker = widget.picker;
    return Scaffold(
      appBar: AppBar(title: Text(l10n.bannerTitle)),
      body: Column(children: [
        _preview(context),
        Expanded(
          child: picker == null
              ? ListView(children: [if (_candidate != null) _focusControls(context)])
              : _pickerView(context, picker),
        ),
        SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
            child: SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                onPressed: (_candidate != null && !_saving) ? _save : null,
                icon: _saving
                    ? const SizedBox(
                        width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                    : const Icon(Icons.check),
                label: Text(l10n.bannerSave),
              ),
            ),
          ),
        ),
      ]),
    );
  }

  /// The banner as the profile header will crop it on this device: full width, the header's
  /// own height. Dragging it vertically moves the focus.
  Widget _preview(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final height = profileBannerHeight(isTabletish(context));
    final c = _candidate;
    if (c == null) {
      return Container(
        height: height,
        width: double.infinity,
        color: cs.surfaceContainerHighest,
        alignment: Alignment.center,
        padding: const EdgeInsets.symmetric(horizontal: 24),
        child: Text(context.l10n.bannerPickPrompt,
            textAlign: TextAlign.center, style: TextStyle(color: cs.onSurfaceVariant)),
      );
    }
    return LayoutBuilder(builder: (context, constraints) {
      final travel = bannerTravel(
          frameWidth: constraints.maxWidth,
          frameHeight: height,
          artWidth: c.width,
          artHeight: c.height);
      return GestureDetector(
        key: const ValueKey('banner-preview'),
        onVerticalDragStart: _saving
            ? null
            : (_) {
                _dragStart = _position;
                _dragDy = 0;
              },
        onVerticalDragUpdate: _saving
            ? null
            : (d) {
                _dragDy += d.delta.dy;
                final next = bannerPositionAfterDrag(
                    startPosition: _dragStart,
                    dy: _dragDy,
                    travel: travel,
                    max: widget.positionMax);
                if (next != _position) setState(() => _position = next);
              },
        child: SizedBox(
          height: height,
          width: double.infinity,
          child: ColoredBox(
            color: kArtworkBackdrop,
            child: BannerArt(
              url: c.artUrl,
              position: _position,
              width: c.width,
              height: c.height,
              frameCount: c.frameCount,
            ),
          ),
        ),
      );
    });
  }

  /// The Top–Bottom slider and the line explaining the crop.
  Widget _focusControls(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final l10n = context.l10n;
    final label = TextStyle(fontSize: 12, color: cs.onSurfaceVariant);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Text(l10n.bannerTop, style: label),
          Expanded(
            child: Slider(
              min: 0,
              max: widget.positionMax.toDouble(),
              divisions: widget.positionMax,
              value: _position.toDouble(),
              onChanged: _saving ? null : (v) => setState(() => _position = v.round()),
            ),
          ),
          Text(l10n.bannerBottom, style: label),
        ]),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4),
          child: Text(l10n.bannerHint, style: label),
        ),
      ]),
    );
  }

  Widget _pickerView(BuildContext context, BannerPickerSource picker) {
    final l10n = context.l10n;
    final tab = _PickerTab.values[_tabs.index];
    // Only the open tab's list is watched, so a list is fetched the first time it is shown.
    final (PagedState<Post>? state, PagedNotifier<Post>? notifier) = switch (tab) {
      _PickerTab.mine => (
          ref.watch(ownerFeedProvider(picker.userKey)),
          ref.read(ownerFeedProvider(picker.userKey).notifier)
        ),
      _PickerTab.reacted => (
          ref.watch(reactedFeedProvider(picker.sqid)),
          ref.read(reactedFeedProvider(picker.sqid).notifier)
        ),
      _PickerTab.highlights => (null, null),
    };
    final all = state?.items ?? picker.highlights;
    final items = [
      for (final p in all)
        if (bannerPickable(p, picker.userKey)) p
    ];
    final more = state != null && !state.atEnd && state.error == null;
    // Filtering can leave a page too short to scroll; fetch on until the list can.
    if (more && notifier != null && !state.loading && state.initialized && items.length < 12) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) notifier.loadMore();
      });
    }

    final List<Widget> list;
    if (state != null && !state.initialized) {
      list = [const SliverFillRemaining(hasScrollBody: false, child: _Busy())];
    } else if (state?.error != null && items.isEmpty) {
      list = [
        SliverFillRemaining(
          hasScrollBody: false,
          child: ClubErrorRetry(message: state!.error!, onRetry: notifier!.refresh),
        ),
      ];
    } else if (items.isEmpty && !more) {
      list = [
        SliverFillRemaining(
          hasScrollBody: false,
          child: ClubEmpty(message: l10n.bannerListEmpty),
        ),
      ];
    } else {
      list = [
        SliverPadding(
          padding: const EdgeInsets.all(4),
          sliver: SliverGrid.builder(
            gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                maxCrossAxisExtent: 132, mainAxisSpacing: 4, crossAxisSpacing: 4),
            itemCount: items.length,
            itemBuilder: (_, i) => _PickTile(
              key: ValueKey<String>(items[i].sqid),
              post: items[i],
              selected: items[i].sqid == _candidate?.postSqid,
              onTap: () => _pick(items[i]),
            ),
          ),
        ),
        if (more) const SliverToBoxAdapter(child: SizedBox(height: 56, child: _Busy())),
      ];
    }

    return NotificationListener<ScrollNotification>(
      onNotification: (n) {
        if (notifier != null &&
            n.metrics.axis == Axis.vertical &&
            n.metrics.pixels > n.metrics.maxScrollExtent - 600) {
          notifier.loadMore();
        }
        return false;
      },
      child: CustomScrollView(slivers: [
        if (_candidate != null) SliverToBoxAdapter(child: _focusControls(context)),
        SliverToBoxAdapter(
          child: Column(children: [
            TabBar(
              controller: _tabs,
              labelStyle: const TextStyle(fontSize: 13),
              labelPadding: const EdgeInsets.symmetric(horizontal: 2),
              tabs: [
                _tab(l10n.bannerTabMine),
                _tab(l10n.profileTabReacted),
                _tab(l10n.bannerTabHighlights),
              ],
            ),
            const Divider(height: 1),
          ]),
        ),
        ...list,
      ]),
    );
  }

  // Scales down a little before it would be cut (long words on a 320 px phone).
  Widget _tab(String label) => Tab(
      height: 40,
      child: FittedBox(fit: BoxFit.scaleDown, child: Text(label, softWrap: false)));
}

class _Busy extends StatelessWidget {
  const _Busy();

  @override
  Widget build(BuildContext context) => const Center(
      child: SizedBox(height: 22, width: 22, child: CircularProgressIndicator(strokeWidth: 2)));
}

/// One artwork in the picker: letterboxed in a square, outlined when it is the one previewed.
class _PickTile extends StatelessWidget {
  final Post post;
  final bool selected;
  final VoidCallback onTap;
  const _PickTile({super.key, required this.post, required this.selected, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Semantics(
      button: true,
      selected: selected,
      label: post.title,
      child: GestureDetector(
        onTap: onTap,
        child: Container(
          foregroundDecoration: BoxDecoration(
            borderRadius: BorderRadius.circular(4),
            border: selected ? Border.all(color: cs.primary, width: 3) : null,
          ),
          decoration:
              BoxDecoration(color: kArtworkBackdrop, borderRadius: BorderRadius.circular(4)),
          clipBehavior: Clip.antiAlias,
          child: ExcludeSemantics(
            child: PixelArtImage(
              url: post.artUrl,
              frameCount: post.frameCount,
              width: post.width,
              height: post.height,
            ),
          ),
        ),
      ),
    );
  }
}

/// Opens [ProfileBannerPage]; on a save, puts the new banner on the member's own profile if
/// that page is open somewhere below, and returns it.
Future<ProfileBanner?> openProfileBannerPage(
  BuildContext context,
  WidgetRef ref, {
  required String memberSqid,
  BannerCandidate? initial,
  int initialPosition = 50,
  int positionMax = 100,
  BannerPickerSource? picker,
}) async {
  final saved = await Navigator.push<ProfileBanner>(
      context,
      MaterialPageRoute(
          builder: (_) => ProfileBannerPage(
                initial: initial,
                initialPosition: initialPosition,
                positionMax: positionMax,
                picker: picker,
              )));
  if (saved != null && context.mounted) applyOwnBanner(ref, memberSqid, saved);
  return saved;
}

/// Shows [banner] (null = removed) on the member's own profile page when it is open. Never
/// creates the provider: an unopened profile reads its banner when it loads.
void applyOwnBanner(WidgetRef ref, String memberSqid, ProfileBanner? banner) {
  if (memberSqid.isEmpty || !ref.exists(profileProvider(memberSqid))) return;
  ref.read(profileProvider(memberSqid).notifier).setBanner(banner);
}
