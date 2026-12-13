import 'dart:convert';

import 'package:aggregate_search/pages/about_keygo_page.dart';
import 'package:aggregate_search/services/update_service.dart';
import 'package:aggregate_search/ui/ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'helpers/test_app.dart';

void main() {
  testWidgets('关于页展示版本并保存自动检查开关', (tester) async {
    SharedPreferences.setMockInitialValues({});
    const channel = MethodChannel('aggregate_search/app_launcher');
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      channel,
      (call) async => call.method == 'getAppVersion' ? '2.1.1' : true,
    );

    usePhoneSize(tester);
    await tester.pumpWidget(testApp(const AboutKeyGoPage()));
    await tester.pumpAndSettle();

    expect(find.text('版本 2.1.1'), findsOneWidget);
    expect(find.text('检查更新'), findsOneWidget);
    expect(find.text('启动时自动检查更新'), findsOneWidget);
    expect(find.text('下载线路'), findsOneWidget);
    expect(find.text('自动选择'), findsOneWidget);

    await tester.tap(find.byType(Switch));
    await tester.pump();
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getBool(UpdateService.autoCheckPreferenceKey), isTrue);

    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      channel,
      null,
    );
  });

  testWidgets('检查到新版本时弹窗而不是在页面下方展示', (tester) async {
    SharedPreferences.setMockInitialValues({});
    const channel = MethodChannel('aggregate_search/app_launcher');
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      channel,
      (call) async => call.method == 'getAppVersion' ? '2.1.1' : true,
    );
    final service = UpdateService(
      client: MockClient(
        (_) async => http.Response.bytes(
          utf8.encode(
            jsonEncode({
              'tag_name': 'v2.2.0',
              'name': 'KeyGo v2.2.0',
              'body': '测试更新说明',
              'assets': [
                {
                  'name': 'KeyGo-v2.2.0-arm64-v8a.apk',
                  'browser_download_url':
                      'https://github.com/ecouus/KeyGo/releases/download/v2.2.0/KeyGo-v2.2.0-arm64-v8a.apk',
                  'size': 1024,
                },
              ],
            }),
          ),
          200,
          headers: const {'content-type': 'application/json; charset=utf-8'},
        ),
      ),
    );
    expect(await service.checkForUpdate('2.1.1'), isNotNull);

    usePhoneSize(tester);
    await tester.pumpWidget(testApp(AboutKeyGoPage(updateService: service)));
    await tester.pumpAndSettle();
    await tester.tap(find.text('检查更新'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));

    expect(find.text('发现新版本 v2.2.0'), findsOneWidget);
    expect(find.text('测试更新说明'), findsOneWidget);
    expect(find.text('下载并安装'), findsOneWidget);
    expect(find.text('下载并安装 arm64 APK'), findsNothing);

    service.close();
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      channel,
      null,
    );
  });
}
