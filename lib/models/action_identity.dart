import 'dart:convert';

/// Generates persistent IDs for search actions without depending on display
/// names. The same routing definition always produces the same built-in ID.
abstract final class ActionIdentity {
  static final RegExp _validId = RegExp(r'^[a-z][a-z0-9._-]{2,95}$');

  static bool isValid(String? value) =>
      value != null && _validId.hasMatch(value);

  static String stableId(Map<String, dynamic> action, {bool builtIn = true}) {
    final identity = <String, dynamic>{
      'packageName': action['packageName'] ?? '',
      'deepLinkTemplate': action['deepLinkTemplate'] ?? '',
      'fallbackDeepLinkTemplates':
          action['fallbackDeepLinkTemplates'] ?? const <dynamic>[],
      'targetActivity': action['targetActivity'],
      'intentAction': action['intentAction'] ?? 'android.intent.action.VIEW',
      'mimeType': action['mimeType'],
      'intentExtras': action['intentExtras'] ?? const <String, dynamic>{},
    };
    final canonical = jsonEncode(_canonicalize(identity));
    final first = _fnv1a64(canonical, 0xcbf29ce484222325);
    final second = _fnv1a64(canonical, 0x84222325cbf29ce4);
    return '${builtIn ? 'builtin' : 'action'}.${_hex(first)}${_hex(second)}';
  }

  /// Adds IDs to legacy action maps and repairs invalid/duplicate IDs.
  /// Existing valid IDs are retained, so upgrading does not break references.
  static List<Map<String, dynamic>> migrateLegacyActions(
    Iterable<Map<String, dynamic>> actions,
  ) {
    final used = <String>{};
    return actions
        .map((source) {
          final action = Map<String, dynamic>.from(source);
          final existing = action['id']?.toString();
          final base = isValid(existing)
              ? existing!
              : stableId(action, builtIn: action['isBuiltIn'] == true);
          action['id'] = _unique(base, used);
          used.add(action['id'] as String);
          return action;
        })
        .toList(growable: false);
  }

  static String _unique(String base, Set<String> used) {
    if (!used.contains(base)) return base;
    var suffix = 2;
    while (used.contains('$base-$suffix')) {
      suffix++;
    }
    return '$base-$suffix';
  }

  static dynamic _canonicalize(dynamic value) {
    if (value is Map) {
      final keys = value.keys.map((key) => key.toString()).toList()..sort();
      return <String, dynamic>{
        for (final key in keys) key: _canonicalize(value[key]),
      };
    }
    if (value is Iterable) return value.map(_canonicalize).toList();
    return value;
  }

  static int _fnv1a64(String input, int seed) {
    var hash = seed;
    for (final byte in utf8.encode(input)) {
      hash ^= byte;
      hash = (hash * 0x100000001b3) & 0xffffffffffffffff;
    }
    return hash;
  }

  static String _hex(int value) =>
      value.toUnsigned(64).toRadixString(16).padLeft(16, '0');
}
