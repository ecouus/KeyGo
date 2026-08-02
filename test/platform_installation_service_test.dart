import 'package:aggregate_search/platform_installation_service.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('test/platform_installation');
  const service = PlatformInstallationService(channel: channel);

  tearDown(
    () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null),
  );

  test('查询安装状态时传递包名', () async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          expect(call.method, 'isPackageInstalled');
          return (call.arguments as Map)['packageName'] ==
              'com.example.installed';
        });
    expect(await service.isInstalled('com.example.installed'), isTrue);
    expect(await service.isInstalled('com.example.missing'), isFalse);
    expect(await service.isInstalled('  '), isFalse);
  });

  test('批量查询会去重并容错', () async {
    var calls = 0;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          calls++;
          final package = (call.arguments as Map)['packageName'];
          if (package == 'broken') throw PlatformException(code: 'failed');
          return true;
        });
    final result = await service.installationStatus(['ok', 'ok', 'broken', '']);
    expect(result, {'ok': true, 'broken': false});
    expect(calls, 2);
  });
}
