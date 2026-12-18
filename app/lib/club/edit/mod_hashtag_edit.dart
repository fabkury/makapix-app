import 'package:makapix_club/l10n/l10n.dart';

import '../config/monitored_hashtags.dart';
import '../models/hashtag_input.dart';

/// Working state for the "Edit moderator hashtags" sheet. Pure Dart (no
/// Flutter imports) so the add/remove/toggle/cap/diff rules are unit-testable
/// without widgets.
class ModHashtagEdit {
  /// Per-tag length bound on the mod endpoint (contract §4 / server D16).
  static const int maxTagLength = 64;

  final List<String> _original;
  final List<String> _tags;
  final int cap;

  ModHashtagEdit({required List<String> initial, required this.cap})
      : _original = normalizeHashtags(initial),
        _tags = normalizeHashtags(initial);

  /// Current working list, insertion-ordered.
  List<String> get tags => List.unmodifiable(_tags);

  /// Why the last [add] was rejected (null after a successful add).
  String? lastRejection;

  /// Parse [raw] by the shared hashtag rule and add what it holds: one tag, or several when
  /// the moderator typed or pasted `nsfw #violence`. All or nothing: returns false (with
  /// [lastRejection] set) and adds nothing for empty input, an over-length tag, input whose
  /// tags are all in the set already, or tags that would push the set past the cap. Tags
  /// already in the set are otherwise skipped silently beside new ones.
  bool add(String raw) {
    final parsed = parseHashtags(raw);
    if (parsed.isEmpty) {
      lastRejection = appL10n.modTagsEnter;
      return false;
    }
    // Code points, as the server counts (Python `len`): an emoji is 1, not 2.
    if (parsed.any((t) => t.runes.length > maxTagLength)) {
      lastRejection = appL10n.modTagsTooLong(maxTagLength);
      return false;
    }
    final fresh = parsed.where((t) => !_tags.contains(t)).toList();
    if (fresh.isEmpty) {
      lastRejection = appL10n.modTagsDuplicate(parsed.first);
      return false;
    }
    if (_tags.length + fresh.length > cap) {
      lastRejection = appL10n.modTagsCap(cap);
      return false;
    }
    _tags.addAll(fresh);
    lastRejection = null;
    return true;
  }

  void remove(String tag) => _tags.remove(tag);

  /// For the monitored quick-pick chips: remove if present, otherwise route
  /// through the guarded [add] so a chip cannot push the set past the cap.
  /// Returns whether the tag is in the set afterwards.
  bool toggle(String tag) {
    if (_tags.contains(tag)) {
      _tags.remove(tag);
      return false;
    }
    return add(tag);
  }

  bool contains(String tag) => _tags.contains(tag);

  /// Set-based diff vs the original, matching the server's semantics: a mere
  /// reorder is NOT a change (the PUT would return 200 without audit noise,
  /// so Save stays disabled).
  bool get changed {
    final a = _tags.toSet();
    final b = _original.toSet();
    return a.length != b.length || !a.containsAll(b);
  }

  /// Monitored tags that were in the original mod set but are missing from
  /// the working set — saving would remove them from the post entirely and
  /// re-expose it to non-opted-in users. Drives the confirmation dialog.
  List<String> get removedMonitored => _original
      .where((t) => kMonitoredHashtagTags.contains(t) && !_tags.contains(t))
      .toList();

  bool get removesMonitored => removedMonitored.isNotEmpty;
}
