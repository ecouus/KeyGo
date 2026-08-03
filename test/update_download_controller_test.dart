import 'dart:async';
import 'dart:io';

import 'package:aggregate_search/services/update_download_controller.dart';
import 'package:aggregate_search/services/update_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('移除页面监听后下载仍会完成并尝试安装', () async {
    final service = _FakeUpdateService();
    final controller = UpdateDownloadController(service: service);
    var notifications = 0;
    void listener() => notifications++;
    controller.addListener(listener);

    final task = controller.startDownload(
      _update,
      UpdateDownloadMode.automatic,
    );
    await Future<void>.delayed(Duration.zero);
    expect(controller.downloading, isTrue);
    controller.removeListener(listener);
    final notificationsBeforeLeavingPage = notifications;

    service.finishDownload();
    await task;

    expect(notifications, notificationsBeforeLeavingPage);
    expect(controller.downloading, isFalse);
    expect(controller.downloadedApk?.path, '/tmp/keygo-controller-test.apk');
    expect(service.installCalls, 1);
  });
}

const _update = AppUpdateInfo(
  tagName: 'v2.2.0',
  version: '2.2.0',
  releaseName: 'KeyGo v2.2.0',
  releaseNotes: '测试更新',
  releaseUrl: 'https://github.com/ecouus/KeyGo/releases/tag/v2.2.0',
  assetName: 'KeyGo-v2.2.0-arm64-v8a.apk',
  downloadUrl:
      'https://github.com/ecouus/KeyGo/releases/download/v2.2.0/KeyGo-v2.2.0-arm64-v8a.apk',
  assetSize: 1024,
  publishedAt: null,
  sha256Digest: null,
);

class _FakeUpdateService extends UpdateService {
  final _downloadCompleter = Completer<File>();
  int installCalls = 0;

  void finishDownload() {
    _downloadCompleter.complete(File('/tmp/keygo-controller-test.apk'));
  }

  @override
  Future<File> downloadApk(
    AppUpdateInfo update, {
    UpdateDownloadMode mode = UpdateDownloadMode.automatic,
    void Function(double progress)? onProgress,
    void Function(String status)? onStatus,
  }) {
    onStatus?.call('正在通过测试线路下载 ${update.assetName}');
    onProgress?.call(0.5);
    return _downloadCompleter.future;
  }

  @override
  Future<InstallApkResult> installApk(File apk) async {
    installCalls++;
    return InstallApkResult.opened;
  }
}
