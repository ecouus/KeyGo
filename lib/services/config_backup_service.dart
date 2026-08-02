import 'dart:convert';

enum BackupImportMode { replace, merge }

/// Platform-neutral file picker/storage boundary. A Flutter implementation can
/// use file_selector (recommended) or share_plus without coupling the schema to
/// either package.
abstract interface class ConfigBackupFileGateway {
  Future<void> saveJson({required String suggestedName, required String data});
  Future<String?> openJson();
}

class ConfigBackupPayload {
  const ConfigBackupPayload({
    required this.profiles,
    required this.activeProfileId,
    this.history,
    this.aiSettings,
    this.aiConversations,
  });

  static const schemaVersion = 3;
  final List<Map<String, dynamic>> profiles;
  final String activeProfileId;
  final List<String>? history;

  /// Only non-secret settings are accepted. API credentials are deliberately
  /// neither modeled nor serialized.
  final Map<String, dynamic>? aiSettings;
  final List<Map<String, dynamic>>? aiConversations;
}

class ConfigImportResult {
  const ConfigImportResult({
    required this.profiles,
    required this.activeProfileId,
    this.history,
    this.aiSettings,
    this.aiConversations,
    this.rewrittenProfileIds = const {},
  });

  final List<Map<String, dynamic>> profiles;
  final String activeProfileId;
  final List<String>? history;
  final Map<String, dynamic>? aiSettings;
  final List<Map<String, dynamic>>? aiConversations;
  final Map<String, String> rewrittenProfileIds;
}

abstract final class ConfigBackupService {
  static const maxBytes = 5 * 1024 * 1024;
  static const _aiAllowlist = {
    'enabled',
    'apiUrl',
    'model',
    'systemPrompt',
    'webSearchMode',
  };

  static String encode(ConfigBackupPayload payload, {DateTime? exportedAt}) {
    _validateProfiles(payload.profiles);
    final ai = _sanitizeAiSettings(payload.aiSettings);
    final conversations = _sanitizeAiConversations(payload.aiConversations);
    return const JsonEncoder.withIndent('  ').convert({
      'app': 'KeyGo',
      'schemaVersion': ConfigBackupPayload.schemaVersion,
      'exportedAt': (exportedAt ?? DateTime.now()).toUtc().toIso8601String(),
      'activeProfileId': payload.activeProfileId,
      'profiles': payload.profiles,
      if (payload.history != null) 'history': payload.history,
      ...?ai == null ? null : {'aiSettings': ai},
      ...?conversations == null ? null : {'aiConversations': conversations},
    });
  }

  static ConfigBackupPayload decode(String source) {
    if (utf8.encode(source).length > maxBytes) {
      throw const FormatException('备份内容超过 1 MB 限制');
    }
    final decoded = jsonDecode(source);
    if (decoded is! Map<String, dynamic> || decoded['app'] != 'KeyGo') {
      throw const FormatException('不是 KeyGo 备份文件');
    }
    final version = decoded['schemaVersion'];
    if (version != ConfigBackupPayload.schemaVersion) {
      throw const FormatException('不支持的 KeyGo 备份版本');
    }
    final rawProfiles = decoded['profiles'];
    if (rawProfiles is! List) throw const FormatException('备份缺少搜索配置');
    final profiles = rawProfiles
        .map((value) {
          if (value is! Map) throw const FormatException('搜索配置格式无效');
          return Map<String, dynamic>.from(value);
        })
        .toList(growable: false);
    _validateProfiles(profiles);
    final ids = profiles.map((item) => item['id'] as String).toSet();
    final requested = decoded['activeProfileId']?.toString();
    final history = decoded['history'];
    if (history != null && history is! List) {
      throw const FormatException('搜索历史格式无效');
    }
    return ConfigBackupPayload(
      profiles: profiles,
      activeProfileId: ids.contains(requested)
          ? requested!
          : profiles.first['id'] as String,
      history: history
          ?.map<String>((value) => value.toString())
          .toList(growable: false),
      aiSettings: _sanitizeAiSettings(
        decoded['aiSettings'] is Map
            ? Map<String, dynamic>.from(decoded['aiSettings'] as Map)
            : null,
      ),
      aiConversations: _sanitizeAiConversations(
        decoded['aiConversations'] is List
            ? (decoded['aiConversations'] as List)
                  .whereType<Map>()
                  .map((item) => Map<String, dynamic>.from(item))
                  .toList()
            : null,
      ),
    );
  }

  static ConfigImportResult import({
    required ConfigBackupPayload incoming,
    required BackupImportMode mode,
    List<Map<String, dynamic>> existingProfiles = const [],
  }) {
    if (mode == BackupImportMode.replace) {
      return ConfigImportResult(
        profiles: incoming.profiles.map(Map<String, dynamic>.from).toList(),
        activeProfileId: incoming.activeProfileId,
        history: incoming.history,
        aiSettings: incoming.aiSettings,
        aiConversations: incoming.aiConversations,
      );
    }
    _validateProfiles(existingProfiles, allowEmpty: true);
    final merged = existingProfiles.map(Map<String, dynamic>.from).toList();
    final used = merged.map((item) => item['id'] as String).toSet();
    final rewritten = <String, String>{};
    for (final source in incoming.profiles) {
      final profile = Map<String, dynamic>.from(source);
      final oldId = profile['id'] as String;
      var newId = oldId;
      var suffix = 2;
      while (used.contains(newId)) {
        newId = '$oldId-$suffix';
        suffix++;
      }
      profile['id'] = newId;
      used.add(newId);
      merged.add(profile);
      if (newId != oldId) rewritten[oldId] = newId;
    }
    return ConfigImportResult(
      profiles: merged,
      activeProfileId:
          rewritten[incoming.activeProfileId] ?? incoming.activeProfileId,
      history: incoming.history,
      aiSettings: incoming.aiSettings,
      aiConversations: incoming.aiConversations,
      rewrittenProfileIds: rewritten,
    );
  }

  static Map<String, dynamic>? _sanitizeAiSettings(
    Map<String, dynamic>? source,
  ) {
    if (source == null) return null;
    return {
      for (final entry in source.entries)
        if (_aiAllowlist.contains(entry.key)) entry.key: entry.value,
    };
  }

  static List<Map<String, dynamic>>? _sanitizeAiConversations(
    List<Map<String, dynamic>>? source,
  ) {
    if (source == null) return null;
    return source.take(100).map((conversation) {
      final id = conversation['id']?.toString().trim() ?? '';
      final messages = conversation['messages'];
      if (id.isEmpty || messages is! List) {
        throw const FormatException('AI 历史对话格式无效');
      }
      final sanitizedMessages = messages.take(200).map((message) {
        if (message is! Map) {
          throw const FormatException('AI 历史消息格式无效');
        }
        final role = message['role']?.toString();
        final content = message['content']?.toString();
        if ((role != 'user' && role != 'assistant') || content == null) {
          throw const FormatException('AI 历史消息格式无效');
        }
        return <String, dynamic>{
          'role': role,
          'content': content,
          if (message['createdAt'] != null)
            'createdAt': message['createdAt'].toString(),
          if (message['connectivity'] != null)
            'connectivity': message['connectivity'].toString(),
        };
      }).toList();
      return <String, dynamic>{
        'id': id,
        'title': conversation['title']?.toString() ?? '新对话',
        if (conversation['createdAt'] != null)
          'createdAt': conversation['createdAt'].toString(),
        if (conversation['updatedAt'] != null)
          'updatedAt': conversation['updatedAt'].toString(),
        'messages': sanitizedMessages,
      };
    }).toList();
  }

  static void _validateProfiles(
    List<Map<String, dynamic>> profiles, {
    bool allowEmpty = false,
  }) {
    if (!allowEmpty && profiles.isEmpty) {
      throw const FormatException('备份中没有搜索配置');
    }
    final ids = <String>{};
    for (final profile in profiles) {
      final id = profile['id'];
      final name = profile['name'];
      final platforms = profile['platforms'];
      if (id is! String ||
          id.trim().isEmpty ||
          name is! String ||
          name.trim().isEmpty ||
          platforms is! List ||
          platforms.isEmpty) {
        throw const FormatException('搜索配置内容无效');
      }
      if (!ids.add(id)) throw const FormatException('搜索配置 ID 重复');
    }
  }
}
