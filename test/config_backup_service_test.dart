import 'dart:convert';

import 'package:aggregate_search/services/config_backup_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final profile = <String, dynamic>{
    'id': 'all',
    'name': '全部',
    'platforms': [
      {
        'id': 'builtin.example',
        'name': '测试',
        'packageName': 'com.example',
        'deepLinkTemplate': 'example://search?q={keyword}',
      },
    ],
  };

  test('完整往返可选历史与非密钥 AI 设置', () {
    final encoded = ConfigBackupService.encode(
      ConfigBackupPayload(
        profiles: [profile],
        activeProfileId: 'all',
        history: const ['你好'],
        aiSettings: const {
          'enabled': true,
          'apiUrl': 'https://api.example/v1',
          'model': 'model-a',
          'systemPrompt': 'prompt',
          'apiKey': '绝不能导出',
          'accessToken': '也不能导出',
        },
        aiConversations: const [
          {
            'id': 'chat-1',
            'title': '测试对话',
            'createdAt': '2026-08-02T00:00:00.000Z',
            'updatedAt': '2026-08-02T00:01:00.000Z',
            'messages': [
              {
                'role': 'user',
                'content': '问题',
                'createdAt': '2026-08-02T00:00:00.000Z',
              },
              {
                'role': 'assistant',
                'content': '回答',
                'connectivity': 'webSearched',
              },
            ],
          },
        ],
      ),
      exportedAt: DateTime.utc(2026, 8, 2),
    );
    expect(encoded, isNot(contains('绝不能导出')));
    expect(encoded, isNot(contains('accessToken')));
    final decoded = ConfigBackupService.decode(encoded);
    expect(decoded.history, ['你好']);
    expect(decoded.aiSettings?['model'], 'model-a');
    expect(decoded.aiSettings?.containsKey('apiKey'), isFalse);
    expect(decoded.aiConversations?.single['title'], '测试对话');
    expect(
      decoded.aiConversations?.single['messages'],
      isA<List<dynamic>>().having((items) => items.length, 'length', 2),
    );
  });

  test('不选择 AI 历史时备份不包含对话字段', () {
    final encoded = ConfigBackupService.encode(
      ConfigBackupPayload(profiles: [profile], activeProfileId: 'all'),
    );
    expect(encoded, isNot(contains('aiConversations')));
  });

  test('merge 遇到配置 ID 冲突时重写并更新 active ID', () {
    final result = ConfigBackupService.import(
      incoming: ConfigBackupPayload(
        profiles: [profile],
        activeProfileId: 'all',
      ),
      mode: BackupImportMode.merge,
      existingProfiles: [
        {...profile, 'name': '现有配置'},
        {...profile, 'id': 'all-2'},
      ],
    );
    expect(result.profiles.map((item) => item['id']), [
      'all',
      'all-2',
      'all-3',
    ]);
    expect(result.activeProfileId, 'all-3');
    expect(result.rewrittenProfileIds, {'all': 'all-3'});
  });

  test('replace 不混入已有配置', () {
    final result = ConfigBackupService.import(
      incoming: ConfigBackupPayload(
        profiles: [profile],
        activeProfileId: 'all',
      ),
      mode: BackupImportMode.replace,
      existingProfiles: [
        {...profile, 'id': 'old'},
      ],
    );
    expect(result.profiles, hasLength(1));
    expect(result.profiles.single['id'], 'all');
  });

  test('拒绝旧版、空配置、重复 ID 与未来版本', () {
    expect(
      () => ConfigBackupService.decode(
        '{"app":"KeyGo","schemaVersion":2,"profiles":[]}',
      ),
      throwsFormatException,
    );
    expect(
      () => ConfigBackupService.decode(
        jsonEncode({
          'app': 'KeyGo',
          'schemaVersion': 3,
          'profiles': [profile, profile],
        }),
      ),
      throwsFormatException,
    );
    expect(
      () => ConfigBackupService.decode(
        '{"app":"KeyGo","schemaVersion":99,"profiles":[]}',
      ),
      throwsFormatException,
    );
  });

  test('超出 5 MB 的备份会说明正确的限制', () {
    expect(
      () =>
          ConfigBackupService.decode('x' * (ConfigBackupService.maxBytes + 1)),
      throwsA(
        isA<FormatException>().having(
          (error) => error.message,
          'message',
          '备份内容超过 5 MB 限制',
        ),
      ),
    );
  });
}
