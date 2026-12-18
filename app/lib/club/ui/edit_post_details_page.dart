import 'package:flutter/material.dart';
import 'package:makapix_club/l10n/l10n.dart';

import 'package:makapix_club/ui/layout.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/club_error.dart';
import '../models/hashtag_input.dart';
import '../models/mention_markup.dart';
import '../models/post.dart';
import '../state/api_providers.dart';
import '../state/feed_providers.dart';
import '../state/pmd_providers.dart';
import '../state/post_providers.dart';
import '../state/publish_providers.dart';
import '../state/stats_providers.dart';
import 'widgets/code_point_limit.dart';
import 'widgets/common.dart';
import 'widgets/hashtag_preview.dart';
import 'widgets/mention_field.dart';

/// Owner-only metadata editor for an existing post (`PATCH /post/{id}`):
/// title, description, and the artist-controlled hashtags. Moderator-owned
/// tags are shown read-only and never submitted — the server re-merges them
/// regardless of what the artist sends (server repo docs/mod-hashtags D10).
class EditPostDetailsPage extends ConsumerStatefulWidget {
  final Post post;
  const EditPostDetailsPage({super.key, required this.post});

  @override
  ConsumerState<EditPostDetailsPage> createState() => _EditPostDetailsPageState();
}

class _EditPostDetailsPageState extends ConsumerState<EditPostDetailsPage> {
  late final TextEditingController _title;
  late final TextEditingController _description;
  late final TextEditingController _hashtags;

  /// Holds the mentions already in the description, so saving without touching
  /// the handles keeps them. Without the seeding this edit would write back the
  /// plain text and silently strip every mention (D18).
  late final MentionComposer _mentions;
  final FocusNode _descriptionFocus = FocusNode();

  // Dirty baseline (the artist-controlled tag list, normalized).
  late final String _baseTitle;
  late final String _baseDescription;
  late final List<String> _baseTags;
  late final bool _baseRemixable;

  late bool _remixable;
  bool _saving = false;

  int get _maxMentions =>
      ref.read(serverConfigProvider).valueOrNull?.maxMentionsPerText ??
      kMaxMentionsPerText;

  /// ND licenses can't be Remixable (server rule L5) — the toggle locks off.
  bool get _ndLicense =>
      widget.post.license?.identifier.toUpperCase().contains('-ND') ?? false;

  @override
  void initState() {
    super.initState();
    final p = widget.post;
    _baseTitle = p.title;
    _baseDescription = p.description ?? '';
    // Only artist-controlled tags are editable; mod-owned ones stay chips.
    // Normalized by the shared rule, so a tag cached from before the server's repair
    // (`video game`) does not make the untouched page read as dirty.
    _baseTags = normalizeHashtags(p.hashtags.where((t) => !p.isModTag(t)));
    _baseRemixable = p.remixable;
    _remixable = p.remixable;
    _title = TextEditingController(text: _baseTitle);
    _description = TextEditingController(text: _baseDescription);
    _hashtags = TextEditingController(text: _baseTags.join(', '));
    _mentions = MentionComposer(controller: _description);
    // Seeds the picks from what the server sent; also rewrites the field to the
    // plain rendering, which for a description equals what was already there.
    _mentions.seedFromMarkup(p.descriptionMarkup, p.mentions);
  }

  @override
  void dispose() {
    _mentions.dispose();
    _descriptionFocus.dispose();
    _title.dispose();
    _description.dispose();
    _hashtags.dispose();
    super.dispose();
  }

  void _toast(String m) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: ClubMessageText(m)));

  bool get _dirty {
    if (_title.text.trim() != _baseTitle) return true;
    if (_description.text != _baseDescription) return true;
    if (_remixable != _baseRemixable) return true;
    final tags = parseHashtags(_hashtags.text);
    if (tags.length != _baseTags.length) return true;
    for (var i = 0; i < tags.length; i++) {
      if (tags[i] != _baseTags[i]) return true;
    }
    return false;
  }

  Future<void> _save() async {
    final title = _title.text.trim();
    if (title.isEmpty) return _toast(context.l10n.editDetailsEmptyTitle);
    final saveFailed = context.l10n.commonSaveChangesFailed;
    setState(() => _saving = true);
    try {
      await ref.read(postApiProvider).update(
            widget.post.id,
            title: title,
            description: _mentions.serialized(maxMentions: _maxMentions),
            hashtags: parseHashtags(_hashtags.text),
            remixable: _remixable == _baseRemixable ? null : _remixable,
          );
      if (!mounted) return;
      // The detail page refetches; feeds/PMD re-list so titles stay in step.
      ref.invalidate(postDetailProvider(widget.post.sqid));
      ref.invalidate(feedProvider);
      ref.invalidate(ownerFeedProvider);
      ref.invalidate(hashtagFeedProvider);
      ref.invalidate(pmdListProvider);
      ref.invalidate(dashboardArtworksProvider);
      Navigator.of(context).pop(true);
    } on ClubError catch (e) {
      if (!mounted) return;
      setState(() => _saving = false);
      _toast(e.describe(saveFailed));
    } catch (_) {
      if (!mounted) return;
      setState(() => _saving = false);
      _toast(saveFailed);
    }
  }

  Future<void> _confirmDiscard() async {
    final discard = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(ctx.l10n.commonDiscardTitle),
        content: Text(ctx.l10n.editDetailsDiscardBody),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false), child: Text(ctx.l10n.commonKeepEditing)),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true), child: Text(ctx.l10n.commonDiscard)),
        ],
      ),
    );
    if (discard == true && mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final modTags = widget.post.modHashtags;
    final l10n = context.l10n;
    return PopScope(
      canPop: !_dirty,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _confirmDiscard();
      },
      child: Scaffold(
        appBar: AppBar(title: Text(l10n.editDetailsTitle)),
        body: CenteredContent(
            child: ListView(
          padding: const EdgeInsets.all(20),
          children: [
            TextField(
              controller: _title,
              inputFormatters: const [CodePointLimitFormatter(kPostTitleMaxCodePoints)],
              buildCounter: codePointCounter(_title, kPostTitleMaxCodePoints),
              onChanged: (_) => setState(() {}),
              decoration: InputDecoration(
                labelText: l10n.postTitleLabel,
                border: const OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 12),
            MentionField(
              composer: _mentions,
              focusNode: _descriptionFocus,
              postId: widget.post.id,
              enabled: ref.watch(serverConfigProvider).valueOrNull?.mentionsEnabled ?? false,
              maxMentions: _maxMentions,
              child: TextField(
                controller: _description,
                focusNode: _descriptionFocus,
                maxLines: 6,
                inputFormatters: const [CodePointLimitFormatter(kPostDescriptionMaxCodePoints)],
                buildCounter: codePointCounter(_description, kPostDescriptionMaxCodePoints),
                onChanged: (_) => setState(() {}),
                decoration: InputDecoration(
                  labelText: l10n.postDescriptionLabel,
                  border: const OutlineInputBorder(),
                  alignLabelWithHint: true,
                ),
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _hashtags,
              onChanged: (_) => setState(() {}),
              decoration: InputDecoration(
                labelText: l10n.postHashtagsLabel,
                hintText: l10n.postHashtagsHint,
                helperText: l10n.postHashtagsHelper,
                helperMaxLines: 2,
                border: const OutlineInputBorder(),
              ),
            ),
            HashtagPreview(controller: _hashtags),
            if (modTags.isNotEmpty) ...[
              const SizedBox(height: 12),
              Wrap(spacing: 6, runSpacing: 6, children: [
                for (final t in modTags)
                  Chip(
                    avatar: const Icon(Icons.shield, size: 14),
                    label: Text('#$t'),
                    visualDensity: VisualDensity.compact,
                  ),
              ]),
              const SizedBox(height: 4),
              Text(l10n.editDetailsModTags,
                  style: const TextStyle(fontSize: 12, color: Colors.white54)),
            ],
            const SizedBox(height: 4),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(l10n.publishAllowRemixes),
              subtitle: Text(
                _ndLicense ? l10n.publishNdNoRemixes : l10n.editDetailsAllowRemixesBody,
                style: const TextStyle(fontSize: 12),
              ),
              value: !_ndLicense && _remixable,
              onChanged:
                  (_saving || _ndLicense) ? null : (v) => setState(() => _remixable = v),
            ),
            const SizedBox(height: 12),
            FilledButton.icon(
              onPressed: (_dirty && !_saving) ? _save : null,
              icon: _saving
                  ? const SizedBox(
                      width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                  : const Icon(Icons.check),
              label: Text(l10n.commonSave),
            ),
          ],
        )),
      ),
    );
  }
}
