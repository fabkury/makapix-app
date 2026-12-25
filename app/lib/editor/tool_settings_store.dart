// Remembered tool settings (ADR 0068): the editor keeps every tool option across restarts, in
// one JSON object under one preference key. This file is the reading half that must never
// throw: the stored text is untrusted (an older or newer build wrote it, or it is damaged), so
// every value is checked against what the editor accepts today and anything else falls back.
import 'dart:convert';

/// The preference key of the one JSON object.
const kToolSettingsPref = 'editor.toolSettings_v1';

/// The text to store for [settings].
String encodeToolSettings(Map<String, Object?> settings) => jsonEncode(settings);

/// Fail-soft access to a stored settings object. Every getter takes the value to keep when the
/// key is missing, has the wrong type, or is out of range.
class ToolSettingsReader {
  ToolSettingsReader(Map<String, Object?> values) : _m = values;

  /// Reads stored text; anything that is not a JSON object reads as empty.
  factory ToolSettingsReader.parse(String? raw) {
    if (raw == null || raw.isEmpty) return ToolSettingsReader(const {});
    try {
      final v = jsonDecode(raw);
      if (v is Map) {
        return ToolSettingsReader({
          for (final e in v.entries)
            if (e.key is String) e.key as String: e.value,
        });
      }
    } catch (_) {/* damaged text reads as empty */}
    return ToolSettingsReader(const {});
  }

  final Map<String, Object?> _m;

  bool get isEmpty => _m.isEmpty;

  bool boolean(String key, bool fallback) {
    final v = _m[key];
    return v is bool ? v : fallback;
  }

  /// An integer clamped to [min]..[max]. A stored double with no fraction counts (JSON makes
  /// no difference between `3` and `3.0`).
  int integer(String key, int fallback, int min, int max) {
    final v = _m[key];
    if (v is int) return v.clamp(min, max);
    if (v is double && v.isFinite && v == v.roundToDouble()) return v.round().clamp(min, max);
    return fallback;
  }

  double number(String key, double fallback, double min, double max) {
    final v = _m[key];
    if (v is num && v.isFinite) return v.toDouble().clamp(min, max);
    return fallback;
  }

  /// A string the caller checks for itself (a color's hex text). Null when the key is missing
  /// or not a string.
  String? text(String key) {
    final v = _m[key];
    return v is String ? v : null;
  }

  /// A string that must be one of [allowed].
  String oneOf(String key, String fallback, Iterable<String> allowed) {
    final v = _m[key];
    return v is String && allowed.contains(v) ? v : fallback;
  }

  /// A `{name: int}` object: entries whose name fails [keyOk] or whose value is not an integer
  /// are dropped, the rest clamped. Null when the key is missing or not an object.
  Map<String, int>? intMap(String key, bool Function(String) keyOk, int min, int max) {
    final v = _m[key];
    if (v is! Map) return null;
    final out = <String, int>{};
    for (final e in v.entries) {
      final k = e.key, x = e.value;
      if (k is! String || !keyOk(k)) continue;
      if (x is int) {
        out[k] = x.clamp(min, max);
      } else if (x is double && x.isFinite && x == x.roundToDouble()) {
        out[k] = x.round().clamp(min, max);
      }
    }
    return out;
  }

  /// A list of names, kept where [ok] accepts them. Null when the key is missing or not a list.
  Set<String>? stringSet(String key, bool Function(String) ok) {
    final v = _m[key];
    if (v is! List) return null;
    return {
      for (final x in v)
        if (x is String && ok(x)) x,
    };
  }
}
