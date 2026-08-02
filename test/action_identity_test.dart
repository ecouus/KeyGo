import 'package:aggregate_search/models/action_identity.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const route = <String, dynamic>{
    'name': '可修改的名称',
    'packageName': 'com.example.app',
    'deepLinkTemplate': 'example://search?q={keyword}',
    'intentExtras': {'source': 'KeyGo', 'text': '{keyword}'},
  };

  test('stable ID 不受展示名称与 JSON map 顺序影响', () {
    final reordered = <String, dynamic>{
      'intentExtras': {'text': '{keyword}', 'source': 'KeyGo'},
      'deepLinkTemplate': 'example://search?q={keyword}',
      'packageName': 'com.example.app',
      'name': '用户改过名称',
    };
    expect(ActionIdentity.stableId(route), ActionIdentity.stableId(reordered));
    expect(ActionIdentity.isValid(ActionIdentity.stableId(route)), isTrue);
  });

  test('路由语义变化会生成不同 ID', () {
    expect(
      ActionIdentity.stableId(route),
      isNot(ActionIdentity.stableId({...route, 'intentAction': 'SEND'})),
    );
  });

  test('旧数据获得 ID，合法旧 ID 保留，重复 ID 被修复', () {
    final migrated = ActionIdentity.migrateLegacyActions([
      route,
      {...route, 'id': 'custom.saved'},
      {...route, 'id': 'custom.saved'},
      {...route, 'id': 'invalid id'},
    ]);
    expect(migrated[1]['id'], 'custom.saved');
    expect(migrated[2]['id'], 'custom.saved-2');
    expect(migrated.map((item) => item['id']).toSet(), hasLength(4));
    expect(route.containsKey('id'), isFalse, reason: '不得修改调用者原 map');
  });
}
