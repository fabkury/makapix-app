import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:makapix_club/l10n/l10n.dart';

import 'package:makapix_club/ui/layout.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../edit/profile_edit.dart';
import '../models/club_error.dart';
import '../models/user_profile.dart';
import '../state/api_providers.dart';
import '../state/auth_controller.dart';
import '../state/publish_providers.dart';
import 'profile_banner_page.dart';
import 'widgets/banner_art.dart';
import 'widgets/code_point_limit.dart';
import 'widgets/common.dart';

/// Edit the signed-in user's own profile (`SPEC-CLUB.md` §14): banner (choose/move/remove,
/// applied immediately, when the server has profile banners), avatar
/// (upload/remove, applied immediately) plus tagline and bio (saved together
/// via one PATCH of only the changed fields). Handle change stays in
/// Settings → Account; website is not editable in the app yet.
class EditProfilePage extends ConsumerStatefulWidget {
  final UserProfile profile;
  const EditProfilePage({super.key, required this.profile});

  @override
  ConsumerState<EditProfilePage> createState() => _EditProfilePageState();
}

class _EditProfilePageState extends ConsumerState<EditProfilePage> {
  late final TextEditingController _tagline;
  late final TextEditingController _bio;

  // Last-saved values (the dirty baseline); null and '' are equivalent.
  late String? _baseTagline;
  late String? _baseBio;

  String? _avatarUrl;
  bool _avatarBusy = false;

  // The banner as last read or saved. Never kept beyond this page: the profile page reads
  // it again on return.
  ProfileBanner? _banner;
  bool _bannerBusy = false;
  bool _saving = false;

  static const _allowedExtensions = ['png', 'jpg', 'jpeg', 'gif', 'webp'];
  static const _maxAvatarBytes = 5 * 1024 * 1024;

  @override
  void initState() {
    super.initState();
    _tagline = TextEditingController(text: widget.profile.tagline ?? '');
    _bio = TextEditingController(text: widget.profile.bio ?? '');
    _baseTagline = widget.profile.tagline;
    _baseBio = widget.profile.bio;
    _avatarUrl = widget.profile.avatarUrl;
    _banner = widget.profile.banner;
  }

  @override
  void dispose() {
    _tagline.dispose();
    _bio.dispose();
    super.dispose();
  }

  void _toast(String m) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: ClubMessageText(m)));

  Map<String, String> get _patch => buildProfilePatchFrom(
      currentTagline: _baseTagline, currentBio: _baseBio, tagline: _tagline.text, bio: _bio.text);

  bool get _dirty => _patch.isNotEmpty;

  Future<void> _pickAvatar() async {
    final l10n = context.l10n;
    final res = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: _allowedExtensions,
      withData: true,
    );
    final file = res?.files.firstOrNull;
    if (file == null || file.bytes == null) return;
    if (file.bytes!.length > _maxAvatarBytes) {
      _toast(l10n.avatarTooLarge);
      return;
    }
    setState(() => _avatarBusy = true);
    try {
      final url = await ref
          .read(clubApiClientProvider)
          .uploadAvatar(widget.profile.userKey, file.bytes!, file.name);
      await ref.read(authControllerProvider.notifier).reloadMe();
      if (!mounted) return;
      setState(() {
        _avatarUrl = url ?? ref.read(authControllerProvider).me?.user.avatarUrl;
        _avatarBusy = false;
      });
      _toast(l10n.avatarUpdated);
    } on ClubError catch (e) {
      if (!mounted) return;
      setState(() => _avatarBusy = false);
      _toast(e.describe(l10n.avatarUploadFailed));
    } catch (_) {
      if (!mounted) return;
      setState(() => _avatarBusy = false);
      _toast(l10n.avatarUploadFailed);
    }
  }

  Future<void> _removeAvatar() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(ctx.l10n.avatarRemoveTitle),
        content: Text(ctx.l10n.avatarRemoveBody),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(ctx.l10n.commonCancel)),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(ctx.l10n.commonRemove)),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() => _avatarBusy = true);
    final l10n = context.l10n;
    try {
      await ref.read(clubApiClientProvider).deleteAvatar(widget.profile.userKey);
      await ref.read(authControllerProvider.notifier).reloadMe();
      if (!mounted) return;
      setState(() {
        _avatarUrl = null;
        _avatarBusy = false;
      });
      _toast(l10n.avatarRemoved);
    } on ClubError catch (e) {
      if (!mounted) return;
      setState(() => _avatarBusy = false);
      _toast(e.describe(l10n.avatarRemoveFailed));
    } catch (_) {
      if (!mounted) return;
      setState(() => _avatarBusy = false);
      _toast(l10n.avatarRemoveFailed);
    }
  }

  /// Opens the banner editor with the picker: choose another artwork, or move the current one.
  Future<void> _changeBanner(int positionMax) async {
    final l10n = context.l10n;
    final cur = _banner;
    final saved = await openProfileBannerPage(context, ref,
        memberSqid: widget.profile.sqid,
        initial: cur == null ? null : BannerCandidate.fromBanner(cur),
        initialPosition: cur?.position ?? positionMax ~/ 2,
        positionMax: positionMax,
        picker: BannerPickerSource(
            userKey: widget.profile.userKey,
            sqid: widget.profile.sqid));
    if (saved == null || !mounted) return;
    setState(() => _banner = saved);
    _toast(l10n.bannerUpdated);
  }

  /// `DELETE /user/me/banner`. No confirmation: nothing is lost, the artwork can be chosen
  /// again.
  Future<void> _removeBanner() async {
    final l10n = context.l10n;
    setState(() => _bannerBusy = true);
    try {
      await ref.read(profileApiProvider).removeBanner();
      if (!mounted) return;
      applyOwnBanner(ref, widget.profile.sqid, null);
      setState(() {
        _banner = null;
        _bannerBusy = false;
      });
      _toast(l10n.bannerRemoved);
    } on ClubError catch (e) {
      if (!mounted) return;
      setState(() => _bannerBusy = false);
      _toast(e.isAuth ? l10n.sessionExpired : e.describe(l10n.bannerRemoveFailed));
    } catch (_) {
      if (!mounted) return;
      setState(() => _bannerBusy = false);
      _toast(l10n.bannerRemoveFailed);
    }
  }

  /// The banner control: the current banner as a strip (tap to change it), then
  /// Change / Remove; with no banner, a single Add button.
  List<Widget> _bannerSection(BuildContext context, bool busy, int positionMax) {
    final l10n = context.l10n;
    final b = _banner;
    return [
      if (b != null)
        Semantics(
          button: true,
          label: l10n.bannerChange,
          child: GestureDetector(
            onTap: busy ? null : () => _changeBanner(positionMax),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: LayoutBuilder(
                builder: (context, box) => SizedBox(
                  // About 96, ending on a whole row of the artwork's pixels.
                  height: bannerStripHeight(
                      frameWidth: box.maxWidth,
                      targetHeight: 96,
                      artWidth: b.width,
                      artHeight: b.height,
                      dpr: MediaQuery.devicePixelRatioOf(context)),
                  child: Stack(fit: StackFit.expand, children: [
                    const ColoredBox(color: kArtworkBackdrop),
                    ExcludeSemantics(
                      child: BannerArt(
                        url: b.artUrl,
                        position: b.position,
                        width: b.width,
                        height: b.height,
                        frameCount: b.frameCount,
                      ),
                    ),
                    if (_bannerBusy) const Center(child: CircularProgressIndicator()),
                  ]),
                ),
              ),
            ),
          ),
        ),
      Wrap(alignment: WrapAlignment.center, children: [
        TextButton.icon(
          onPressed: busy ? null : () => _changeBanner(positionMax),
          icon: const Icon(Icons.panorama_outlined, size: 18),
          label: Text(b == null ? l10n.bannerAdd : l10n.bannerChange),
        ),
        if (b != null)
          TextButton.icon(
            onPressed: busy ? null : _removeBanner,
            icon: const Icon(Icons.delete_outline, size: 18),
            label: Text(l10n.bannerRemove),
          ),
      ]),
      const SizedBox(height: 12),
    ];
  }

  Future<void> _save() async {
    final l10n = context.l10n;
    final err =
        validateCodePointLength(_tagline.text, kTaglineMaxCodePoints, l10n.profileTagline) ??
            validateCodePointLength(_bio.text, kBioMaxCodePoints, l10n.profileBio);
    if (err != null) return _toast(err);
    final patch = _patch;
    if (patch.isEmpty) return;
    setState(() => _saving = true);
    try {
      final stored = await ref.read(clubApiClientProvider).updateProfile(widget.profile.userKey,
          tagline: patch['tagline'], bio: patch['bio']);
      if (!mounted) return;
      // Show what the server stored, not what was typed: it trims extra combining marks
      // (messages/0022-international-text/ §2.2).
      final tagline = stored.tagline ?? _tagline.text.trim();
      final bio = stored.bio ?? _bio.text.trim();
      setState(() {
        if (_tagline.text != tagline) _tagline.text = tagline;
        if (_bio.text != bio) _bio.text = bio;
        _baseTagline = tagline;
        _baseBio = bio;
        _saving = false;
      });
      _toast(l10n.commonSaved);
    } on ClubError catch (e) {
      if (!mounted) return;
      setState(() => _saving = false);
      _toast(e.describe(l10n.profileSaveFailed));
    } catch (_) {
      if (!mounted) return;
      setState(() => _saving = false);
      _toast(l10n.profileSaveFailed);
    }
  }

  Future<void> _confirmDiscard() async {
    final discard = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(ctx.l10n.commonDiscardTitle),
        content: Text(ctx.l10n.profileDiscardBody),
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
    final busy = _saving || _avatarBusy || _bannerBusy;
    final l10n = context.l10n;
    // Null while the config loads and on a server without profile banners: no control.
    final bannerMax = ref.watch(serverConfigProvider).valueOrNull?.profileBannerPositionMax;
    return PopScope(
      canPop: !_dirty,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _confirmDiscard();
      },
      child: Scaffold(
        appBar: AppBar(title: Text(l10n.profileEdit)),
        body: CenteredContent(
            child: ListView(
          padding: const EdgeInsets.all(20),
          children: [
            if (bannerMax != null && bannerMax > 0) ..._bannerSection(context, busy, bannerMax),
            Center(
              child: Stack(alignment: Alignment.center, children: [
                HandleAvatar(url: _avatarUrl, handle: widget.profile.handle, radius: 48),
                if (_avatarBusy) const CircularProgressIndicator(),
              ]),
            ),
            const SizedBox(height: 8),
            Wrap(alignment: WrapAlignment.center, children: [
              TextButton.icon(
                onPressed: busy ? null : _pickAvatar,
                icon: const Icon(Icons.photo_camera_outlined, size: 18),
                label: Text(l10n.avatarChange),
              ),
              if (_avatarUrl != null && _avatarUrl!.isNotEmpty)
                TextButton.icon(
                  onPressed: busy ? null : _removeAvatar,
                  icon: const Icon(Icons.delete_outline, size: 18),
                  label: Text(l10n.avatarRemove),
                ),
            ]),
            const SizedBox(height: 16),
            TextField(
              controller: _tagline,
              inputFormatters: const [CodePointLimitFormatter(kTaglineMaxCodePoints)],
              buildCounter: codePointCounter(_tagline, kTaglineMaxCodePoints),
              onChanged: (_) => setState(() {}),
              decoration: InputDecoration(
                labelText: l10n.profileTagline,
                hintText: l10n.profileTaglineHint,
                hintMaxLines: 2,
                border: const OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _bio,
              maxLines: 6,
              inputFormatters: const [CodePointLimitFormatter(kBioMaxCodePoints)],
              buildCounter: codePointCounter(_bio, kBioMaxCodePoints),
              onChanged: (_) => setState(() {}),
              decoration: InputDecoration(
                labelText: l10n.profileBio,
                border: const OutlineInputBorder(),
                alignLabelWithHint: true,
              ),
            ),
            const SizedBox(height: 16),
            FilledButton.icon(
              onPressed: (_dirty && !busy) ? _save : null,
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
