import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:makapix_club/l10n/l10n.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../models/link_detect.dart';

/// Open [url] in the external browser. Falls back to copying it to the
/// clipboard (with a snackbar) if no handler is available — keeps the
/// published rules/contact reachable even where `url_launcher` can't launch.
Future<void> openExternalUrl(BuildContext context, String url) async {
  if (url.isEmpty) return;
  // Capture the messenger before any await so we don't use context across gaps.
  final messenger = ScaffoldMessenger.of(context);
  final copied = context.l10n.linkCopied;
  final uri = Uri.tryParse(url);
  if (uri != null && await canLaunchUrl(uri)) {
    if (await launchUrl(uri, mode: LaunchMode.externalApplication)) return;
  }
  await _copyFallback(messenger, url, copied);
}

/// Open a `mailto:` composer for [email], falling back to clipboard.
Future<void> openEmail(BuildContext context, String email) async {
  if (email.isEmpty) return;
  final messenger = ScaffoldMessenger.of(context);
  final copied = context.l10n.emailCopied;
  final uri = Uri(scheme: 'mailto', path: email);
  if (await canLaunchUrl(uri)) {
    if (await launchUrl(uri)) return;
  }
  await _copyFallback(messenger, email, copied);
}

Future<void> _copyFallback(ScaffoldMessengerState messenger, String text, String message) async {
  await Clipboard.setData(ClipboardData(text: text));
  messenger.showSnackBar(SnackBar(content: Text(message)));
}

enum _LinkChoice { open, copy }

/// Ask before opening [url], a web link a member wrote in a description or a
/// comment. The dialog names the site the link really goes to and shows the
/// whole address, so a look-alike or a `trusted@other-site` address can be
/// seen for what it is before the browser opens. The reader may copy the
/// address instead.
///
/// Does nothing for anything that is not an `http(s)` address with a host.
Future<void> confirmOpenExternalUrl(BuildContext context, String url) async {
  final uri = parseWebLink(url);
  if (uri == null) return;
  // Capture before the await so we don't use context across the gap.
  final messenger = ScaffoldMessenger.of(context);
  final copied = context.l10n.linkCopiedShort;

  final choice = await showDialog<_LinkChoice>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(ctx.l10n.linkOpenTitle),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(ctx.l10n.linkOpenBody(uri.host)),
            const SizedBox(height: 12),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: Colors.white10,
                borderRadius: BorderRadius.circular(8),
              ),
              child: Text(
                url,
                maxLines: 8,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 12, color: Colors.white70),
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(ctx, _LinkChoice.copy),
            child: Text(ctx.l10n.linkOpenCopy)),
        TextButton(onPressed: () => Navigator.pop(ctx), child: Text(ctx.l10n.commonCancel)),
        FilledButton(
            onPressed: () => Navigator.pop(ctx, _LinkChoice.open),
            child: Text(ctx.l10n.linkOpenAction)),
      ],
    ),
  );

  switch (choice) {
    case null:
      return;
    case _LinkChoice.copy:
      await _copyFallback(messenger, url, copied);
    case _LinkChoice.open:
      if (!context.mounted) return;
      await openExternalUrl(context, url);
  }
}
