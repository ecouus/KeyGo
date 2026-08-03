import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'update_service.dart';

class UpdateDownloadController extends ChangeNotifier {
  UpdateDownloadController({UpdateService? service})
    : _service = service ?? UpdateService();

  static final instance = UpdateDownloadController();

  final UpdateService _service;
  bool downloading = false;
  double? progress;
  String? status;
  String? route;
  AppUpdateInfo? update;
  File? downloadedApk;

  Future<void> startDownload(
    AppUpdateInfo nextUpdate,
    UpdateDownloadMode mode,
  ) async {
    if (downloading) return;
    update = nextUpdate;
    downloadedApk = null;
    downloading = true;
    progress = 0;
    route = null;
    status = '正在准备下载 ${nextUpdate.assetName}';
    notifyListeners();
    try {
      final apk = await _service.downloadApk(
        nextUpdate,
        mode: mode,
        onStatus: (value) {
          status = value;
          final match = RegExp(
            r'(?:已选择|测速结果：|正在通过)\s*([^下]+?)(?:\s+下载|$)',
          ).firstMatch(value);
          if (match != null) route = match.group(1)?.trim();
          notifyListeners();
        },
        onProgress: (value) {
          progress = value;
          notifyListeners();
        },
      );
      downloadedApk = apk;
      status = '下载完成，正在打开系统安装器…';
      downloading = false;
      progress = null;
      notifyListeners();
      await installDownloadedApk();
    } on UpdateException catch (error) {
      status = error.message;
      downloading = false;
      progress = null;
      notifyListeners();
    } catch (_) {
      status = '下载失败，请稍后重试';
      downloading = false;
      progress = null;
      notifyListeners();
    }
  }

  Future<void> installDownloadedApk() async {
    final apk = downloadedApk;
    if (apk == null) return;
    try {
      final result = await _service.installApk(apk);
      status = switch (result) {
        InstallApkResult.opened => '已打开系统安装器，请确认安装',
        InstallApkResult.permissionRequired => '请允许 KeyGo 安装未知应用，返回后可重新安装',
        InstallApkResult.failed => '无法打开系统安装器',
      };
    } on PlatformException {
      status = '无法打开系统安装器';
    }
    notifyListeners();
  }
}
