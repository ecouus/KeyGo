import 'package:aggregate_search/platform_catalog.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const catalog = PlatformCatalog();

  test('模板 ID 唯一且可稳定查找', () {
    final ids = builtInPlatformTemplates.map((item) => item.id).toSet();
    expect(ids, hasLength(builtInPlatformTemplates.length));
    expect(
      catalog.findById('chatgpt_new_chat_v1')?.packageName,
      'com.openai.chatgpt',
    );
  });

  test('支持分类和别名搜索', () {
    expect(catalog.search('openai').single.appName, 'ChatGPT');
    expect(
      catalog
          .search('', category: PlatformTemplateCategory.ai)
          .map((item) => item.appName),
      containsAll(['ChatGPT', '豆包']),
    );
    expect(
      catalog.search('淘宝', category: PlatformTemplateCategory.ai),
      isEmpty,
    );
  });

  test('同一 App 可以提供多个动作', () {
    final actions = catalog.actionsForPackage('com.autonavi.minimap');
    expect(actions, hasLength(2));
    expect(
      actions.map((item) => item.id),
      containsAll(['amap_poi_search_v1', 'amap_navigation_v1']),
    );
  });

  test('可转换为 SearchPlatform 兼容 JSON', () {
    final json = catalog
        .findById('doubao_send_v1')!
        .toSearchPlatformJson(isEnabled: true);
    expect(json['name'], '豆包·发送问题');
    expect(json['intentAction'], 'android.intent.action.SEND');
    expect(json['intentExtras'], {'android.intent.extra.TEXT': '{keyword}'});
    expect(json['isBuiltIn'], false);
    expect(json['isEnabled'], true);
  });
}
