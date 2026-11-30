import 'package:flutter/material.dart';

import '../../models/hashtag_input.dart';

/// The hashtags a field's text holds, drawn live as chips under the field: the member sees
/// what will be registered whatever separators they typed (server thread
/// `messages/0010-hashtag-input/`). Read-only; draws nothing while the field holds no hashtag.
class HashtagPreview extends StatelessWidget {
  final TextEditingController controller;
  const HashtagPreview({super.key, required this.controller});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<TextEditingValue>(
      valueListenable: controller,
      builder: (context, value, _) {
        final tags = parseHashtags(value.text);
        if (tags.isEmpty) return const SizedBox.shrink();
        final scheme = Theme.of(context).colorScheme;
        return Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Wrap(spacing: 6, runSpacing: 6, children: [
            for (final t in tags)
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: scheme.primary.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Text('#$t', style: TextStyle(fontSize: 12, color: scheme.primary)),
              ),
          ]),
        );
      },
    );
  }
}
