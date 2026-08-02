import 'package:aggregate_search/main.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('首页展示搜索输入框', (tester) async {
    await tester.pumpWidget(const SearchLauncherApp());
    await tester.pump(const Duration(milliseconds: 400));

    expect(find.text('KeyGo'), findsOneWidget);
    expect(find.text('聚焦搜索，告别无用信息流'), findsOneWidget);
    expect(find.text('全部'), findsOneWidget);
  });

  test('搜索配置可以完整序列化和恢复', () {
    const platform = SearchPlatform(
      name: '测试平台',
      shortName: '测',
      color: Color(0xFF123456),
      packageName: 'com.example.search',
      deepLinkTemplate: 'example://search?q={keyword}',
      fallbackDeepLinkTemplates: ['https://example.com/search?q={keyword}'],
    );
    const profile = SearchProfile(
      id: 'test',
      name: '测试配置',
      platforms: [platform],
    );

    final restored = SearchProfile.fromJson(profile.toJson());

    expect(restored.id, 'test');
    expect(restored.name, '测试配置');
    expect(restored.platforms.single.packageName, 'com.example.search');
    expect(
      restored.platforms.single.buildDeepLink('你好'),
      'example://search?q=%E4%BD%A0%E5%A5%BD',
    );
    expect(restored.platforms.single.buildDeepLinks('你好'), [
      'example://search?q=%E4%BD%A0%E5%A5%BD',
      'https://example.com/search?q=%E4%BD%A0%E5%A5%BD',
    ]);
  });
}
