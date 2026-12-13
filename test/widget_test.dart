import 'package:aggregate_search/main.dart';
import 'package:aggregate_search/services/ai_conversation_store.dart';
import 'package:aggregate_search/ui/ui.dart';
import 'package:aggregate_search/widgets/keygo_wordmark.dart';
import 'package:flutter/widgets.dart' show Scrollable, SizedBox;
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'helpers/test_app.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  Future<void> disposeTestApp(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 1));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await tester.pump(const Duration(seconds: 11));
  }

  test('问候和简单算术不触发联网搜索', () {
    expect(shouldUseWebSearch('你好'), isFalse);
    expect(shouldUseWebSearch('Hello!'), isFalse);
    expect(shouldUseWebSearch('1 + 1 ='), isFalse);
    expect(shouldUseWebSearch('今天的 AI 新闻'), isTrue);
  });

  testWidgets('首页展示搜索输入框', (tester) async {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    usePhoneSize(tester);
    await tester.pumpWidget(const SearchLauncherApp());
    addTearDown(() => disposeTestApp(tester));
    await tester.pump(const Duration(milliseconds: 400));

    expect(find.byType(KeyGoWordmark), findsOneWidget);
    expect(find.text('聚焦搜索，告别无用信息流'), findsOneWidget);
    expect(find.text('搜索关键词'), findsOneWidget);
    expect(find.byTooltip('切换平台配置'), findsOneWidget);
    expect(find.byTooltip('设置'), findsOneWidget);
  });

  testWidgets('任务编辑和删除弹窗取消时不会触发生命周期异常', (tester) async {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    usePhoneSize(tester);
    await tester.pumpWidget(testApp(const AiTaskCenterPage()));
    await tester.pump();

    expect(find.byType(ActivityIndicator), findsOneWidget);
    expect(find.text('还没有任务'), findsNothing);
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('编辑任务').first);
    await tester.pumpAndSettle();
    expect(find.text('编辑任务'), findsWidgets);
    await tester.tap(find.byType(TextField).first);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('关闭').last);
    await tester.pumpAndSettle();
    expect(find.text('任务中心'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.longPress(find.text('每日 AI 简报'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('删除任务'));
    await tester.pumpAndSettle();
    expect(find.text('确定要删除“每日 AI 简报”吗？删除后无法撤销。'), findsOneWidget);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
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

  test('高级动作字段可以完整序列化和恢复', () {
    const platform = SearchPlatform(
      name: '高级动作',
      shortName: '高',
      color: Color(0xFFABCDEF),
      packageName: 'com.example.advanced',
      deepLinkTemplate: 'advanced://search?q={keyword}',
      fallbackDeepLinkTemplates: [
        'advanced://fallback?q={keyword}',
        'https://example.com/search?q={keyword}',
      ],
      targetActivity: 'com.example.advanced.SearchActivity',
      intentExtras: {
        'android.intent.extra.TEXT': '{keyword}',
        'source': 'KeyGo',
      },
      intentAction: 'android.intent.action.SEND',
      mimeType: 'text/plain',
      fallbackPolicy: 'none',
      isBuiltIn: false,
      isEnabled: false,
    );

    final restored = SearchPlatform.fromJson(platform.toJson());

    expect(restored.name, platform.name);
    expect(restored.shortName, platform.shortName);
    expect(restored.color.toARGB32(), platform.color.toARGB32());
    expect(restored.packageName, platform.packageName);
    expect(restored.deepLinkTemplate, platform.deepLinkTemplate);
    expect(
      restored.fallbackDeepLinkTemplates,
      platform.fallbackDeepLinkTemplates,
    );
    expect(restored.targetActivity, platform.targetActivity);
    expect(restored.intentExtras, platform.intentExtras);
    expect(restored.intentAction, platform.intentAction);
    expect(restored.mimeType, platform.mimeType);
    expect(restored.fallbackPolicy, platform.fallbackPolicy);
    expect(restored.isBuiltIn, isFalse);
    expect(restored.isEnabled, isFalse);
  });

  test('同一包名下的多个动作在配置往返后保持独立', () {
    const packageName = 'com.example.multi';
    const profile = SearchProfile(
      id: 'multi-action',
      name: '同包多动作',
      platforms: [
        SearchPlatform(
          name: '应用内搜索',
          shortName: '搜',
          color: Color(0xFF112233),
          packageName: packageName,
          deepLinkTemplate: 'multi://search?q={keyword}',
        ),
        SearchPlatform(
          name: '发送文字',
          shortName: '发',
          color: Color(0xFF445566),
          packageName: packageName,
          deepLinkTemplate: 'multi://compose',
          intentAction: 'android.intent.action.SEND',
          mimeType: 'text/plain',
          intentExtras: {'android.intent.extra.TEXT': '{keyword}'},
        ),
      ],
    );

    final restored = SearchProfile.fromJson(profile.toJson());

    expect(restored.platforms, hasLength(2));
    expect(
      restored.platforms.map((platform) => platform.packageName),
      everyElement(packageName),
    );
    expect(restored.platforms.map((platform) => platform.name), [
      '应用内搜索',
      '发送文字',
    ]);
    expect(restored.platforms.first.intentAction, 'android.intent.action.VIEW');
    expect(restored.platforms.last.intentAction, 'android.intent.action.SEND');
  });

  test('Intent Extras 中的中文关键词保持原文', () {
    const platform = SearchPlatform(
      name: '发送文字',
      shortName: '发',
      color: Color(0xFF778899),
      packageName: 'com.example.send',
      deepLinkTemplate: 'send://compose',
      intentAction: 'android.intent.action.SEND',
      mimeType: 'text/plain',
      intentExtras: {
        'android.intent.extra.TEXT': '请搜索：{keyword}',
        'fixed': 'KeyGo',
      },
    );

    expect(platform.buildIntentExtras('附近好吃的'), {
      'android.intent.extra.TEXT': '请搜索：附近好吃的',
      'fixed': 'KeyGo',
    });
  });

  test('旧版平台 JSON 缺少高级字段时使用兼容默认值', () {
    final restored = SearchPlatform.fromJson({
      'name': '旧平台',
      'packageName': 'com.example.legacy',
      'deepLinkTemplate': 'legacy://search?q={keyword}',
    });

    expect(restored.shortName, '旧');
    expect(restored.color.toARGB32(), 0xFF555555);
    expect(restored.fallbackDeepLinkTemplates, isEmpty);
    expect(restored.targetActivity, isNull);
    expect(restored.intentExtras, isEmpty);
    expect(restored.intentAction, 'android.intent.action.VIEW');
    expect(restored.mimeType, isNull);
    expect(restored.fallbackPolicy, 'home');
    expect(restored.isBuiltIn, isFalse);
    expect(restored.isEnabled, isTrue);
  });

  test('搜索动作会生成可持久化的稳定 ID', () {
    const platform = SearchPlatform(
      name: '测试平台',
      shortName: '测',
      color: Color(0xFF123456),
      packageName: 'com.example.search',
      deepLinkTemplate: 'example://search?q={keyword}',
    );
    expect(platform.toJson()['id'], startsWith('builtin.'));
    expect(
      SearchPlatform.fromJson(platform.toJson()).stableId,
      platform.stableId,
    );
  });

  testWidgets('平台模板库展示分类、安装筛选和动作', (tester) async {
    const channel = MethodChannel('aggregate_search/app_launcher');
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      channel,
      (call) async => call.method == 'isPackageInstalled',
    );
    usePhoneSize(tester);
    await tester.pumpWidget(
      testApp(const PlatformTemplateLibraryPage(existingActionIds: {})),
    );
    await tester.pumpAndSettle();

    expect(find.text('平台模板库'), findsOneWidget);
    expect(find.text('只看已安装 App 的模板'), findsOneWidget);
    expect(find.text('社交与内容'), findsOneWidget);
    expect(find.text('小红书·搜索笔记'), findsOneWidget);

    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      channel,
      null,
    );
  });

  testWidgets('1.3 倍字体下模板库无布局溢出', (tester) async {
    const channel = MethodChannel('aggregate_search/app_launcher');
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      channel,
      (_) async => true,
    );
    usePhoneSize(tester);
    tester.platformDispatcher.textScaleFactorTestValue = 1.3;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpWidget(
      testApp(const PlatformTemplateLibraryPage(existingActionIds: {})),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      channel,
      null,
    );
  });

  testWidgets('平台长按菜单文字完整且不再包含诊断', (tester) async {
    const profile = SearchProfile(
      id: 'menu-test',
      name: '默认配置',
      platforms: [
        SearchPlatform(
          name: '测试平台',
          shortName: '测',
          color: Color(0xFF123456),
          packageName: 'com.example.menu',
          deepLinkTemplate: 'example://search?q={keyword}',
        ),
      ],
    );
    usePhoneSize(tester);
    tester.platformDispatcher.textScaleFactorTestValue = 1.3;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpWidget(
      testApp(
        const SearchConfigurationPage(
          profiles: [profile],
          activeProfileId: 'menu-test',
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.longPress(find.text('测试平台'));
    await tester.pumpAndSettle();

    expect(find.text('编辑平台'), findsOneWidget);
    expect(find.text('删除平台'), findsOneWidget);
    expect(find.textContaining('诊断'), findsNothing);
    expect(tester.getSize(find.text('编辑平台')).width, greaterThan(50));
    expect(tester.takeException(), isNull);
  });

  testWidgets('AI 配置保留模型获取并移除底部操作栏', (tester) async {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    usePhoneSize(tester);
    await tester.pumpWidget(testApp(const AiSettingsPage()));
    await tester.pumpAndSettle();

    expect(find.text('测试连接'), findsOneWidget);
    expect(find.text('获取可用模型'), findsOneWidget);
    expect(find.text('保存配置'), findsNothing);
    expect(find.text('删除 Key'), findsNothing);
    expect(find.byType(Switch), findsOneWidget);

    await tester.drag(find.byType(Scrollable).first, const Offset(0, -500));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('AI 配置在编辑后自动保存', (tester) async {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    usePhoneSize(tester);
    await tester.pumpWidget(testApp(const AiSettingsPage()));
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField).at(2), 'gpt-auto-save');
    await tester.pump(const Duration(milliseconds: 600));

    final (settings, _) = await AiSettingsStore.load();
    expect(settings.model, 'gpt-auto-save');
  });

  testWidgets('清空 API Key 会从安全存储中删除', (tester) async {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({'ai_api_key': 'old-key'});
    usePhoneSize(tester);
    await tester.pumpWidget(testApp(const AiSettingsPage()));
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField).at(1), '');
    await tester.pump(const Duration(milliseconds: 600));

    final (_, key) = await AiSettingsStore.load();
    expect(key, isEmpty);
  });

  testWidgets('设置页底部显示当前版本号', (tester) async {
    const channel = MethodChannel('aggregate_search/app_launcher');
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      channel,
      (call) async => call.method == 'getAppVersion' ? '0.0.23' : null,
    );
    const profile = SearchProfile(id: 'default', name: '全部', platforms: []);
    usePhoneSize(tester);
    await tester.pumpWidget(
      testApp(
        SettingsPage(
          profiles: const [profile],
          activeProfileId: 'default',
          themeMode: ThemeMode.system,
          displayMode: PlatformDisplayMode.list,
          onThemeChanged: (_) {},
          onDisplayModeChanged: (_) {},
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('仅显示已安装平台'), findsNothing);
    expect(find.text('平台配置'), findsOneWidget);
    expect(find.text('导出并分享备份'), findsNothing);
    expect(find.text('从文件导入备份'), findsNothing);
    expect(find.text('导出备份'), findsNothing);
    await tester.tap(find.text('备份与恢复'));
    await tester.pumpAndSettle();
    expect(find.text('导出备份'), findsOneWidget);
    expect(find.text('导入备份'), findsOneWidget);
    await tester.tap(find.byTooltip('返回'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('版本 0.0.23'),
      500,
      scrollable: find.byType(Scrollable).last,
    );

    expect(find.text('版本 0.0.23'), findsOneWidget);
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      channel,
      null,
    );
  });

  testWidgets('AI 历史对话可查看并单个删除', (tester) async {
    final time = DateTime.utc(2026, 8, 3);
    final conversation = AiConversation(
      id: 'history-test',
      title: '我的历史问题',
      createdAt: time,
      updatedAt: time,
      messages: [
        AiChatMessage(role: 'user', content: '第一轮问题', createdAt: time),
        AiChatMessage(role: 'assistant', content: '第一轮回答', createdAt: time),
        AiChatMessage(role: 'user', content: '第二轮问题', createdAt: time),
        AiChatMessage(role: 'assistant', content: '第二轮回答', createdAt: time),
      ],
    );
    SharedPreferences.setMockInitialValues({
      'ai_enabled': true,
      'ai_model': 'test-model',
    });
    FlutterSecureStorage.setMockInitialValues({'ai_api_key': 'test-key'});
    const channel = MethodChannel('aggregate_search/app_launcher');
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      channel,
      (call) async => switch (call.method) {
        'isPackageInstalled' => true,
        'getAppVersion' => 'test',
        _ => null,
      },
    );

    usePhoneSize(tester);
    await tester.pumpWidget(
      SearchLauncherApp(initialAiConversations: [conversation]),
    );
    addTearDown(() => disposeTestApp(tester));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('历史记录'));
    await tester.pumpAndSettle();
    expect(find.text('搜索记录'), findsWidgets);
    expect(find.text('AI 对话'), findsOneWidget);
    await tester.tap(find.text('AI 对话'));
    await tester.pumpAndSettle();
    expect(find.text('最近对话'), findsOneWidget);
    expect(find.text('我的历史问题'), findsOneWidget);

    await tester.tap(find.text('我的历史问题'));
    await tester.pumpAndSettle();
    expect(find.text('第一轮问题'), findsOneWidget);
    expect(find.text('第一轮回答'), findsOneWidget);
    expect(find.text('第二轮问题'), findsOneWidget);
    expect(find.text('第二轮回答'), findsOneWidget);
    await tester.tap(find.byTooltip('历史记录').last);
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('删除这个对话'));
    await tester.pumpAndSettle();
    expect(find.text('删除对话'), findsOneWidget);
    expect(find.text('确定删除“我的历史问题”吗？删除后无法恢复。'), findsOneWidget);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(find.text('我的历史问题'), findsOneWidget);

    await tester.tap(find.byTooltip('删除这个对话'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('删除').last);
    await tester.pumpAndSettle();
    expect(find.text('还没有 AI 历史对话'), findsOneWidget);
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      channel,
      null,
    );
  });

  testWidgets('搜索记录和 AI 对话在同一历史面板内平滑切换', (tester) async {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    const channel = MethodChannel('aggregate_search/app_launcher');
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      channel,
      (call) async => switch (call.method) {
        'isPackageInstalled' => true,
        'getAppVersion' => 'test',
        _ => null,
      },
    );

    usePhoneSize(tester);
    await tester.pumpWidget(const SearchLauncherApp());
    addTearDown(() => disposeTestApp(tester));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('历史记录'));
    await tester.pumpAndSettle();
    final sheetElement = tester.element(find.text('历史记录'));
    expect(find.text('隐私模式'), findsOneWidget);

    await tester.tap(find.text('AI 对话'));
    await tester.pumpAndSettle();
    expect(find.text('还没有 AI 历史对话'), findsOneWidget);
    expect(tester.element(find.text('历史记录')), same(sheetElement));

    await tester.tap(find.text('搜索记录').first);
    await tester.pumpAndSettle();
    expect(find.text('隐私模式'), findsOneWidget);
    expect(tester.element(find.text('历史记录')), same(sheetElement));
    expect(tester.takeException(), isNull);

    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      channel,
      null,
    );
  });
}
