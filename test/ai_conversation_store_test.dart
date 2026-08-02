import 'package:aggregate_search/services/ai_conversation_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  sqfliteFfiInit();
  AiConversationStore store() => AiConversationStore(
    factory: databaseFactoryFfi,
    databasePath: inMemoryDatabasePath,
  );

  AiConversation conversation(String id, String question) {
    final time = DateTime.utc(2026, 8, 3);
    return AiConversation(
      id: id,
      title: question,
      createdAt: time,
      updatedAt: time,
      messages: [
        AiChatMessage(role: 'user', content: question, createdAt: time),
        AiChatMessage(role: 'assistant', content: '回答', createdAt: time),
      ],
    );
  }

  test('会话可持久化、更新和单个删除', () async {
    final repository = store();
    await repository.upsert(conversation('one', '第一个问题'));
    await repository.upsert(conversation('two', '第二个问题'));
    expect(await repository.load(), hasLength(2));

    await repository.delete('one');
    final remaining = await repository.load();
    expect(remaining.single.id, 'two');
    await repository.close();
  });

  test('导入合并时保留 ID 冲突的两个会话', () async {
    final repository = store();
    final original = conversation('same', '原会话');
    await repository.save([original]);
    await repository.importJson([
      conversation('same', '导入会话').toJson(),
    ], replace: false);

    final result = await repository.load();
    expect(result, hasLength(2));
    expect(result.map((item) => item.id).toSet(), hasLength(2));
    await repository.close();
  });
}
