import 'package:flutter/material.dart';

/// The small red pill with a count of unread notifications: on the Club's bell, and on the
/// editor's menu button and its "Exit to Club" rows (ADR 0071). Draws nothing for zero.
class UnreadBadge extends StatelessWidget {
  final int count;

  /// What a screen reader says instead of the bare number.
  final String? semanticsLabel;
  const UnreadBadge({super.key, required this.count, this.semanticsLabel});

  @override
  Widget build(BuildContext context) {
    if (count <= 0) return const SizedBox.shrink();
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
      decoration: BoxDecoration(color: Colors.redAccent, borderRadius: BorderRadius.circular(8)),
      constraints: const BoxConstraints(minWidth: 15),
      child: Text(count > 99 ? '99+' : '$count',
          semanticsLabel: semanticsLabel,
          textAlign: TextAlign.center,
          style: const TextStyle(fontSize: 9, fontWeight: FontWeight.bold, color: Colors.white)),
    );
  }
}
