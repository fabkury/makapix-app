import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart' show DateFormat;
import 'package:makapix_club/l10n/l10n.dart';
import 'package:makapix_club/ui/layout.dart';

import '../models/mod_dashboard.dart';
import '../state/moderation_providers.dart';
import 'artwork_detail_page.dart';
import 'pending_approval_page.dart' show ModChip, ModTone, modSourceLabel;
import 'profile_page.dart';
import 'user_management_page.dart';
import 'widgets/common.dart';
import 'widgets/mod_charts.dart';
import 'widgets/stats_widgets.dart' show kReactionsColor;

/// The moderator activity log (`GET /admin/pulse`): everything members and guests do,
/// newest first, hidden and deleted content included and marked. The website calls it
/// Pulse; the app has a public page of that name, so here it is Activity.

IconData activityIcon(ModActivityType? t) => switch (t) {
      ModActivityType.post => Icons.image_outlined,
      ModActivityType.comment => Icons.mode_comment_outlined,
      ModActivityType.reaction => Icons.favorite_border,
      ModActivityType.commentLike => Icons.thumb_up_alt_outlined,
      ModActivityType.player => Icons.tv_outlined,
      ModActivityType.profile => Icons.person_add_alt,
      null => Icons.bolt_outlined,
    };

Color activityColor(ModActivityType? t) => switch (t) {
      ModActivityType.post => kPostsColor,
      ModActivityType.comment => kCommentsColor,
      ModActivityType.reaction => kReactionsColor,
      ModActivityType.commentLike => kActiveColor,
      ModActivityType.player => const Color(0xFFE76624),
      ModActivityType.profile => kSignupsColor,
      null => Colors.white60,
    };

String activityTypeLabel(AppLocalizations l10n, ModActivityType t) => switch (t) {
      ModActivityType.post => l10n.actTypeArtworks,
      ModActivityType.comment => l10n.statComments,
      ModActivityType.reaction => l10n.statReactions,
      ModActivityType.commentLike => l10n.actTypeLikes,
      ModActivityType.player => l10n.pulseFilterPlayers,
      ModActivityType.profile => l10n.actTypeMembers,
    };

String activityVerb(AppLocalizations l10n, ModActivityItem e) => switch (e.kind) {
      ModActivityType.post => l10n.actVerbPost,
      ModActivityType.comment => e.isReply ? l10n.actVerbReply : l10n.actVerbComment,
      ModActivityType.reaction =>
        e.emoji == null ? l10n.actVerbReactionPlain : l10n.actVerbReaction(e.emoji!),
      ModActivityType.commentLike => l10n.actVerbLike,
      ModActivityType.player => l10n.actVerbPlayer,
      ModActivityType.profile => l10n.actVerbProfile,
      null => e.type,
    };

String activityActor(AppLocalizations l10n, ModActivityItem e) =>
    e.actorHandle != null ? '@${e.actorHandle}' : l10n.actGuest(e.anonymousId ?? '?');

(String, ModTone) _flag(AppLocalizations l10n, String flag) => switch (flag) {
      'hidden_by_mod' => (l10n.modChipHidden, ModTone.alert),
      'hidden_by_user' => (l10n.actFlagHiddenUser, ModTone.neutral),
      'deleted_by_user' || 'deleted_by_owner' => (l10n.actFlagDeletedUser, ModTone.neutral),
      'deleted_by_mod' => (l10n.actFlagDeletedMod, ModTone.alert),
      'non_conformant' => (l10n.actFlagNonConformant, ModTone.caution),
      'deactivated' => (l10n.actFlagDeactivated, ModTone.neutral),
      'banned' => (l10n.pendingChipBanned, ModTone.alert),
      _ => (flag, ModTone.neutral),
    };

/// How the loaded events split by kind, for a [ModMixBar].
List<MixPart> activityMix(AppLocalizations l10n, List<ModActivityItem> items) => [
      for (final t in ModActivityType.values)
        MixPart(activityTypeLabel(l10n, t), items.where((e) => e.kind == t).length,
            activityColor(t)),
    ];

class ModActivityTab extends ConsumerStatefulWidget {
  const ModActivityTab({super.key});

  @override
  ConsumerState<ModActivityTab> createState() => _ModActivityTabState();
}

class _ModActivityTabState extends ConsumerState<ModActivityTab> {
  final _sc = ScrollController();

  @override
  void initState() {
    super.initState();
    _sc.addListener(() {
      if (_sc.position.pixels > _sc.position.maxScrollExtent - 600) {
        ref.read(modActivityProvider.notifier).loadMore();
      }
    });
  }

  @override
  void dispose() {
    _sc.dispose();
    super.dispose();
  }

  void _setFilter(ModActivityFilter f) {
    ref.read(modActivityFilterProvider.notifier).state = f;
    if (_sc.hasClients) _sc.jumpTo(0);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final filter = ref.watch(modActivityFilterProvider);
    final state = ref.watch(modActivityProvider);
    final notifier = ref.read(modActivityProvider.notifier);
    final canFilter = ref.watch(modDashboardCapsProvider).contains(kModCapPulseFilters);
    final items = state.items;

    // Rows and the day headers between them.
    final rows = <Object>[];
    String? day;
    for (final e in items) {
      final t = e.createdAt?.toLocal();
      final d = t == null ? '' : DateFormat.MMMEd(l10n.localeName).format(t);
      if (d != day) {
        rows.add(d);
        day = d;
      }
      rows.add(e);
    }

    final Widget list;
    if (!state.initialized && state.loading) {
      list = const Center(child: CircularProgressIndicator());
    } else if (state.error != null && items.isEmpty) {
      list = ClubErrorRetry(message: state.error!, onRetry: notifier.refresh);
    } else {
      list = RefreshIndicator(
        onRefresh: notifier.refresh,
        child: ListView.builder(
          controller: _sc,
          physics: const AlwaysScrollableScrollPhysics(),
          padding: EdgeInsets.only(bottom: 16 + MediaQuery.paddingOf(context).bottom),
          itemCount: rows.length + 2,
          itemBuilder: (context, i) {
            if (i == 0) {
              if (items.isEmpty) {
                return SizedBox(
                    height: 280,
                    child: ClubEmpty(message: l10n.actEmpty, icon: Icons.bolt_outlined));
              }
              return Padding(
                padding: const EdgeInsets.fromLTRB(14, 4, 14, 6),
                child: ModMixBar(activityMix(l10n, items)),
              );
            }
            if (i == rows.length + 1) {
              return state.atEnd || items.isEmpty
                  ? const SizedBox.shrink()
                  : const Padding(
                      padding: EdgeInsets.all(16),
                      child: Center(
                          child: SizedBox(
                              width: 22,
                              height: 22,
                              child: CircularProgressIndicator(strokeWidth: 2))),
                    );
            }
            final row = rows[i - 1];
            if (row is String) {
              return Padding(
                padding: const EdgeInsets.fromLTRB(14, 12, 14, 4),
                child: Semantics(
                  header: true,
                  child: Text(row,
                      style: const TextStyle(
                          fontSize: 12, fontWeight: FontWeight.w600, color: Colors.white60)),
                ),
              );
            }
            final e = row as ModActivityItem;
            return ModActivityRow(
              key: ValueKey(e.key),
              item: e,
              onTap: () => showActivityActions(context, e,
                  onFilter: canFilter && !filter.byActor ? _setFilter : null, filter: filter),
            );
          },
        ),
      );
    }

    return CenteredContent(
      child: Column(children: [
        SizedBox(
          height: MediaQuery.textScalerOf(context).scale(16) + 40,
          child: ListView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            children: [
              if (filter.byActor)
                _chip(InputChip(
                  avatar: const Icon(Icons.person_search_outlined, size: 18),
                  label: Text('@${filter.actorHandle ?? ''}'),
                  onDeleted: () => _setFilter(filter.withoutActor()),
                )),
              for (final t in ModActivityType.values)
                _chip(FilterChip(
                  key: ValueKey('activity-type-${t.name}'),
                  avatar: filter.types.contains(t)
                      ? null
                      : Icon(activityIcon(t), size: 16, color: activityColor(t)),
                  label: Text(activityTypeLabel(l10n, t)),
                  selected: filter.types.contains(t),
                  onSelected: (on) => _setFilter(filter.copyWith(
                      types: on ? {...filter.types, t} : ({...filter.types}..remove(t)))),
                )),
              if (!filter.byActor)
                _chip(FilterChip(
                  label: Text(l10n.actGuests),
                  selected: filter.includeGuests,
                  onSelected: (on) => _setFilter(filter.copyWith(includeGuests: on)),
                )),
              if (canFilter)
                _chip(FilterChip(
                  label: Text(l10n.actFlagged),
                  selected: filter.flaggedOnly,
                  onSelected: (on) => _setFilter(filter.copyWith(flaggedOnly: on)),
                )),
            ],
          ),
        ),
        Expanded(child: list),
      ]),
    );
  }

  Widget _chip(Widget chip) => Padding(
        padding: const EdgeInsetsDirectional.only(end: 8),
        child: Center(child: chip),
      );
}

/// One event: who, what, on what, and how the content stands now.
class ModActivityRow extends StatelessWidget {
  final ModActivityItem item;
  final VoidCallback? onTap;

  /// The Overview's short list leaves out the comment text and the marks.
  final bool compact;
  const ModActivityRow({super.key, required this.item, this.onTap, this.compact = false});

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final e = item;
    final kind = e.kind;
    final color = activityColor(kind);
    final time = e.createdAt?.toLocal();
    final subject = kind == ModActivityType.player
        ? [e.playerName ?? l10n.actUnnamedPlayer, if (e.playerModel != null) '(${e.playerModel})']
            .join(' ')
        : e.postTitle;
    final source = kind == ModActivityType.post
        ? modSourceLabel(l10n, method: e.creationMethod, channel: e.uploadChannel)
        : null;
    final young = e.actorSince != null &&
        DateTime.now().toUtc().difference(e.actorSince!.toUtc()) < const Duration(days: 7);
    final marks = [
      for (final f in e.flags) ModChip(_flag(l10n, f).$1, tone: _flag(l10n, f).$2),
      if (young) ModChip(l10n.pendingChipNewAccount, tone: ModTone.caution),
      if (source != null) ModChip(source),
    ];
    const muted = TextStyle(fontSize: 12.5, color: Colors.white60);
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Container(
            width: 34,
            height: 34,
            alignment: Alignment.center,
            decoration:
                BoxDecoration(color: color.withValues(alpha: 0.16), shape: BoxShape.circle),
            child: kind == ModActivityType.reaction && e.emoji != null
                ? Text(e.emoji!, style: const TextStyle(fontSize: 16))
                : Icon(activityIcon(kind), size: 18, color: color),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                Flexible(
                  child: Text(activityActor(l10n, e),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                          fontWeight: FontWeight.w600,
                          color: e.isGuest ? Colors.white70 : null)),
                ),
                const SizedBox(width: 8),
                if (time != null)
                  Text(DateFormat.Hm(l10n.localeName).format(time), style: muted),
              ]),
              Text(activityVerb(l10n, e), style: muted),
              if (subject != null && subject.isNotEmpty)
                Text(subject, maxLines: 1, overflow: TextOverflow.ellipsis),
              if (!compact && e.commentPreview != null)
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: Text('“${e.commentPreview}”',
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 13, color: Colors.white70)),
                ),
              if (!compact && marks.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Wrap(spacing: 6, runSpacing: 6, children: marks),
                ),
            ]),
          ),
          if (e.postArtUrl != null) ...[
            const SizedBox(width: 10),
            ClipRRect(
              borderRadius: BorderRadius.circular(6),
              child: Container(
                width: 46,
                height: 46,
                color: Colors.black,
                child: PixelArtImage(url: e.postArtUrl!),
              ),
            ),
          ],
        ]),
      ),
    );
  }
}

/// What can be done from an event: open what it is about, and narrow the log to its actor.
void showActivityActions(
  BuildContext context,
  ModActivityItem e, {
  required ModActivityFilter filter,
  ValueChanged<ModActivityFilter>? onFilter,
}) {
  final l10n = context.l10n;
  void go(Widget page) {
    Navigator.pop(context);
    Navigator.push(context, MaterialPageRoute(builder: (_) => page));
  }

  final sqid = e.actorSqid, handle = e.actorHandle;
  showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    builder: (_) => SafeArea(
      child: ListView(shrinkWrap: true, children: [
        if (e.postSqid != null)
          ListTile(
            leading: const Icon(Icons.image_outlined),
            title: Text(l10n.reviewOpenArtwork),
            onTap: () => go(ArtworkDetailPage(sqid: e.postSqid!)),
          ),
        if (sqid != null) ...[
          ListTile(
            leading: const Icon(Icons.person_outline),
            title: Text(l10n.reviewOpenProfile),
            onTap: () => go(ProfilePage(sqid: sqid)),
          ),
          if (handle != null)
            ListTile(
              leading: const Icon(Icons.admin_panel_settings_outlined),
              title: Text(l10n.profileMenuManage),
              onTap: () => go(UserManagementPage(sqid: sqid, handle: handle)),
            ),
        ],
        if (onFilter != null && sqid != null && handle != null)
          ListTile(
            leading: const Icon(Icons.person_search_outlined),
            title: Text(l10n.actOnlyMember(handle)),
            onTap: () {
              Navigator.pop(context);
              onFilter(filter.withMember(sqid, handle));
            },
          ),
      ]),
    ),
  );
}
