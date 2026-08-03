import 'dart:async';

import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

class AiChatMessage {
  const AiChatMessage({
    required this.role,
    required this.content,
    required this.createdAt,
    this.connectivity,
  });

  final String role;
  final String content;
  final DateTime createdAt;
  final String? connectivity;

  Map<String, dynamic> toJson() => {
    'role': role,
    'content': content,
    'createdAt': createdAt.toUtc().toIso8601String(),
    if (connectivity != null) 'connectivity': connectivity,
  };

  factory AiChatMessage.fromJson(Map<String, dynamic> json) {
    final role = json['role']?.toString();
    final content = json['content']?.toString();
    if ((role != 'user' && role != 'assistant') || content == null) {
      throw const FormatException('AI 消息格式无效');
    }
    return AiChatMessage(
      role: role!,
      content: content,
      createdAt:
          DateTime.tryParse(json['createdAt']?.toString() ?? '')?.toLocal() ??
          DateTime.now(),
      connectivity: json['connectivity']?.toString(),
    );
  }
}

class AiConversation {
  const AiConversation({
    required this.id,
    required this.title,
    required this.createdAt,
    required this.updatedAt,
    required this.messages,
  });

  final String id;
  final String title;
  final DateTime createdAt;
  final DateTime updatedAt;
  final List<AiChatMessage> messages;

  AiConversation copyWith({
    String? title,
    DateTime? updatedAt,
    List<AiChatMessage>? messages,
  }) => AiConversation(
    id: id,
    title: title ?? this.title,
    createdAt: createdAt,
    updatedAt: updatedAt ?? this.updatedAt,
    messages: messages ?? this.messages,
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'title': title,
    'createdAt': createdAt.toUtc().toIso8601String(),
    'updatedAt': updatedAt.toUtc().toIso8601String(),
    'messages': messages.map((message) => message.toJson()).toList(),
  };

  factory AiConversation.fromJson(Map<String, dynamic> json) {
    final id = json['id']?.toString().trim() ?? '';
    final rawMessages = json['messages'];
    if (id.isEmpty || rawMessages is! List) {
      throw const FormatException('AI 会话格式无效');
    }
    final createdAt =
        DateTime.tryParse(json['createdAt']?.toString() ?? '')?.toLocal() ??
        DateTime.now();
    final messages = rawMessages
        .whereType<Map>()
        .map((item) => AiChatMessage.fromJson(Map<String, dynamic>.from(item)))
        .toList();
    return AiConversation(
      id: id,
      title: json['title']?.toString().trim().isNotEmpty == true
          ? json['title'].toString().trim()
          : AiConversationStore.titleFrom(messages),
      createdAt: createdAt,
      updatedAt:
          DateTime.tryParse(json['updatedAt']?.toString() ?? '')?.toLocal() ??
          createdAt,
      messages: messages,
    );
  }
}

class AiConversationStore {
  AiConversationStore({DatabaseFactory? factory, this._databasePath})
    : _databaseFactory = factory,
      assert(_databasePath == null || _databasePath != '');

  static const maxConversations = 50;
  static const _databaseName = 'keygo_history.db';
  static const _databaseVersion = 1;

  final DatabaseFactory? _databaseFactory;
  final String? _databasePath;
  Database? _database;
  Future<Database>? _openingDatabase;
  Future<void>? _closingDatabase;
  var _activeLoads = 0;
  Completer<void>? _idleLoads;

  Future<Database> _open() {
    final existing = _database;
    if (existing != null) return Future.value(existing);
    return _openingDatabase ??= _openDatabase();
  }

  Future<Database> _openDatabase() async {
    final factory = _databaseFactory ?? databaseFactory;
    final path =
        _databasePath ??
        p.join(await factory.getDatabasesPath(), _databaseName);
    final database = await factory.openDatabase(
      path,
      options: OpenDatabaseOptions(
        version: _databaseVersion,
        onConfigure: (db) => db.execute('PRAGMA foreign_keys = ON'),
        onCreate: (db, _) async {
          await db.execute('''
CREATE TABLE ai_conversations (
  id TEXT PRIMARY KEY,
  title TEXT NOT NULL,
  created_at INTEGER NOT NULL,
  updated_at INTEGER NOT NULL
)
''');
          await db.execute('''
CREATE TABLE ai_messages (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  conversation_id TEXT NOT NULL,
  position INTEGER NOT NULL,
  role TEXT NOT NULL CHECK(role IN ('user', 'assistant')),
  content TEXT NOT NULL,
  created_at INTEGER NOT NULL,
  connectivity TEXT,
  FOREIGN KEY(conversation_id) REFERENCES ai_conversations(id) ON DELETE CASCADE,
  UNIQUE(conversation_id, position)
)
''');
          await db.execute(
            'CREATE INDEX ai_messages_conversation_idx '
            'ON ai_messages(conversation_id, position)',
          );
          await db.execute(
            'CREATE INDEX ai_conversations_updated_idx '
            'ON ai_conversations(updated_at DESC)',
          );
        },
      ),
    );
    _database = database;
    return database;
  }

  Future<List<AiConversation>> load() async {
    _activeLoads++;
    try {
      final database = await _open();
      final conversationRows = await database.query(
        'ai_conversations',
        orderBy: 'updated_at DESC',
        limit: maxConversations,
      );
      if (conversationRows.isEmpty) return [];
      final ids = conversationRows.map((row) => row['id'] as String).toList();
      final placeholders = List.filled(ids.length, '?').join(',');
      final messageRows = await database.rawQuery(
        'SELECT * FROM ai_messages WHERE conversation_id IN ($placeholders) '
        'ORDER BY conversation_id, position',
        ids,
      );
      final messagesByConversation = <String, List<AiChatMessage>>{};
      for (final row in messageRows) {
        messagesByConversation
            .putIfAbsent(row['conversation_id'] as String, () => [])
            .add(_messageFromRow(row));
      }
      return conversationRows
          .map(
            (row) => AiConversation(
              id: row['id'] as String,
              title: row['title'] as String,
              createdAt: _dateFromDatabase(row['created_at']),
              updatedAt: _dateFromDatabase(row['updated_at']),
              messages: messagesByConversation[row['id']] ?? const [],
            ),
          )
          .where((conversation) => conversation.messages.isNotEmpty)
          .toList();
    } finally {
      _activeLoads--;
      if (_activeLoads == 0) {
        _idleLoads?.complete();
        _idleLoads = null;
      }
    }
  }

  Future<void> save(List<AiConversation> conversations) async {
    final sorted = [...conversations]
      ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    final database = await _open();
    await database.transaction((transaction) async {
      await transaction.delete('ai_conversations');
      for (final conversation in sorted.take(maxConversations)) {
        await _insertConversation(transaction, conversation);
      }
    });
  }

  Future<List<AiConversation>> upsert(AiConversation conversation) async {
    final database = await _open();
    await database.transaction((transaction) async {
      await transaction.delete(
        'ai_conversations',
        where: 'id = ?',
        whereArgs: [conversation.id],
      );
      await _insertConversation(transaction, conversation);
      await transaction.rawDelete(
        '''
DELETE FROM ai_conversations
WHERE id NOT IN (
  SELECT id FROM ai_conversations ORDER BY updated_at DESC LIMIT ?
)
''',
        [maxConversations],
      );
    });
    return load();
  }

  Future<List<AiConversation>> delete(String id) async {
    await (await _open()).delete(
      'ai_conversations',
      where: 'id = ?',
      whereArgs: [id],
    );
    return load();
  }

  Future<List<AiConversation>> importJson(
    List<Map<String, dynamic>> source, {
    required bool replace,
  }) async {
    final incoming = source.map(AiConversation.fromJson).toList();
    if (replace) {
      await save(incoming);
      return load();
    }
    final existing = await load();
    final usedIds = existing.map((item) => item.id).toSet();
    final merged = [...existing];
    for (final conversation in incoming) {
      var candidate = conversation;
      if (usedIds.contains(candidate.id)) {
        candidate = AiConversation(
          id: '${candidate.id}-import-${DateTime.now().microsecondsSinceEpoch}',
          title: candidate.title,
          createdAt: candidate.createdAt,
          updatedAt: candidate.updatedAt,
          messages: candidate.messages,
        );
      }
      usedIds.add(candidate.id);
      merged.add(candidate);
    }
    await save(merged);
    return load();
  }

  static String titleFrom(List<AiChatMessage> messages) {
    final text = messages
        .where((message) => message.role == 'user')
        .map((message) => message.content.trim())
        .firstOrNull;
    if (text == null || text.isEmpty) return '新对话';
    return text.length > 28 ? '${text.substring(0, 28)}…' : text;
  }

  static Future<void> _insertConversation(
    DatabaseExecutor database,
    AiConversation conversation,
  ) async {
    await database.insert('ai_conversations', {
      'id': conversation.id,
      'title': conversation.title,
      'created_at': conversation.createdAt.toUtc().microsecondsSinceEpoch,
      'updated_at': conversation.updatedAt.toUtc().microsecondsSinceEpoch,
    });
    for (var index = 0; index < conversation.messages.length; index++) {
      final message = conversation.messages[index];
      await database.insert('ai_messages', {
        'conversation_id': conversation.id,
        'position': index,
        'role': message.role,
        'content': message.content,
        'created_at': message.createdAt.toUtc().microsecondsSinceEpoch,
        'connectivity': message.connectivity,
      });
    }
  }

  static AiChatMessage _messageFromRow(Map<String, Object?> row) =>
      AiChatMessage(
        role: row['role'] as String,
        content: row['content'] as String,
        createdAt: _dateFromDatabase(row['created_at']),
        connectivity: row['connectivity'] as String?,
      );

  static DateTime _dateFromDatabase(Object? value) =>
      DateTime.fromMicrosecondsSinceEpoch(value as int, isUtc: true).toLocal();

  Future<void> close() => _closingDatabase ??= _closeDatabase();

  Future<void> _closeDatabase() async {
    if (_activeLoads > 0) {
      await (_idleLoads ??= Completer<void>()).future;
    }
    final opening = _openingDatabase;
    if (opening != null) {
      try {
        await opening;
      } catch (_) {
        // 打开失败时没有数据库句柄需要释放。
      }
    }
    final database = _database;
    _database = null;
    _openingDatabase = null;
    await database?.close();
  }
}
