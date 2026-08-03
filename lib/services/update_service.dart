import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class AppUpdateInfo {
  const AppUpdateInfo({
    required this.tagName,
    required this.version,
    required this.releaseName,
    required this.releaseNotes,
    required this.releaseUrl,
    required this.assetName,
    required this.downloadUrl,
    required this.assetSize,
    required this.publishedAt,
    required this.sha256Digest,
  });

  final String tagName;
  final String version;
  final String releaseName;
  final String releaseNotes;
  final String releaseUrl;
  final String assetName;
  final String downloadUrl;
  final int assetSize;
  final DateTime? publishedAt;
  final String? sha256Digest;

  bool isNewerThan(String currentVersion) =>
      UpdateService.compareVersions(version, currentVersion) > 0;
}

class UpdateService {
  UpdateService({http.Client? client}) : _client = client ?? http.Client();

  static const autoCheckPreferenceKey = 'auto_check_app_updates';
  static const downloadModePreferenceKey = 'app_update_download_mode';
  static const releasesUrl = 'https://github.com/ecouus/KeyGo/releases';
  static const latestReleaseApi =
      'https://api.github.com/repos/ecouus/KeyGo/releases/latest';
  static const _channel = MethodChannel('aggregate_search/app_launcher');
  static const _maxApkBytes = 200 * 1024 * 1024;
  static const _probeBytes = 256 * 1024;
  static const _probeTimeout = Duration(seconds: 4);
  static const _routeCacheDuration = Duration(hours: 6);
  static const _routeCacheSourceKey = 'app_update_route_cache_source';
  static const _routeCacheTimeKey = 'app_update_route_cache_time';
  static const _sources = <UpdateDownloadSource>[
    UpdateDownloadSource('GitHub 直连', ''),
    UpdateDownloadSource('gh-proxy.com', 'https://gh-proxy.com/'),
    UpdateDownloadSource('ghfast.top', 'https://ghfast.top/'),
  ];

  final http.Client _client;

  Future<String> currentVersion() async =>
      await _channel.invokeMethod<String>('getAppVersion') ?? '0.0.0';

  Future<AppUpdateInfo?> checkForUpdate(String currentVersion) async {
    final response = await _client
        .get(
          Uri.parse(latestReleaseApi),
          headers: const {
            'Accept': 'application/vnd.github+json',
            'X-GitHub-Api-Version': '2022-11-28',
            'User-Agent': 'KeyGo-Android',
          },
        )
        .timeout(const Duration(seconds: 20));
    if (response.statusCode == 404) {
      throw const UpdateException('GitHub 暂未发布可下载版本');
    }
    if (response.statusCode != 200) {
      throw UpdateException('GitHub 返回 ${response.statusCode}，请稍后重试');
    }
    final decoded = jsonDecode(response.body);
    if (decoded is! Map<String, dynamic>) {
      throw const UpdateException('GitHub 更新信息格式无效');
    }
    final release = parseRelease(decoded);
    return release.isNewerThan(currentVersion) ? release : null;
  }

  static AppUpdateInfo parseRelease(Map<String, dynamic> json) {
    final tagName = (json['tag_name'] as String? ?? '').trim();
    final version = tagName.replaceFirst(RegExp(r'^[vV]'), '');
    if (_versionParts(version) == null) {
      throw const UpdateException('GitHub Release 版本号格式无效');
    }
    final assets = (json['assets'] as List<dynamic>? ?? const [])
        .whereType<Map<String, dynamic>>()
        .where((asset) {
          final name = (asset['name'] as String? ?? '').toLowerCase();
          return name.endsWith('.apk');
        })
        .toList();
    if (assets.isEmpty) {
      throw const UpdateException('最新 Release 没有 APK 文件');
    }
    final preferred = assets.where((asset) {
      final name = (asset['name'] as String? ?? '').toLowerCase();
      return name.contains('arm64-v8a') || name.contains('arm64');
    });
    final asset = preferred.isNotEmpty ? preferred.first : assets.first;
    final assetName = (asset['name'] as String? ?? '').trim();
    final downloadUrl = (asset['browser_download_url'] as String? ?? '').trim();
    final uri = Uri.tryParse(downloadUrl);
    if (assetName.isEmpty ||
        uri == null ||
        uri.scheme != 'https' ||
        uri.host.toLowerCase() != 'github.com') {
      throw const UpdateException('APK 下载地址不安全或无效');
    }
    final digestValue = (asset['digest'] as String? ?? '').trim().toLowerCase();
    final digestMatch = RegExp(
      r'^sha256:([a-f0-9]{64})$',
    ).firstMatch(digestValue);
    return AppUpdateInfo(
      tagName: tagName,
      version: version,
      releaseName: (json['name'] as String? ?? tagName).trim(),
      releaseNotes: (json['body'] as String? ?? '').trim(),
      releaseUrl: (json['html_url'] as String? ?? releasesUrl).trim(),
      assetName: assetName,
      downloadUrl: downloadUrl,
      assetSize: asset['size'] is int ? asset['size'] as int : 0,
      publishedAt: DateTime.tryParse(
        (json['published_at'] as String? ?? '').trim(),
      ),
      sha256Digest: digestMatch?.group(1),
    );
  }

  Future<File> downloadApk(
    AppUpdateInfo update, {
    UpdateDownloadMode mode = UpdateDownloadMode.automatic,
    void Function(double progress)? onProgress,
    void Function(String status)? onStatus,
  }) async {
    final sources = await _rankSources(update, mode, onStatus: onStatus);
    Object? lastError;
    for (final source in sources) {
      try {
        onStatus?.call('正在通过 ${source.name} 下载 ${update.assetName}');
        return await _downloadFrom(update, source, onProgress: onProgress);
      } catch (error) {
        lastError = error;
        onProgress?.call(0);
      }
    }
    if (lastError is UpdateException) throw lastError;
    throw const UpdateException('所有下载线路均不可用，请稍后重试');
  }

  Future<List<UpdateDownloadSource>> _rankSources(
    AppUpdateInfo update,
    UpdateDownloadMode mode, {
    void Function(String status)? onStatus,
  }) async {
    final candidates = switch (mode) {
      UpdateDownloadMode.direct => [_sources.first],
      UpdateDownloadMode.accelerated => _sources.skip(1).toList(),
      UpdateDownloadMode.automatic => _sources.toList(),
    };
    if (candidates.length == 1) return candidates;
    final cached = await _cachedSource(candidates);
    if (cached != null) {
      onStatus?.call('使用上次测速结果：${cached.name}');
      return [cached, ...candidates.where((source) => source != cached)];
    }
    onStatus?.call('正在测速 GitHub 与下载加速线路…');
    final results = await Future.wait(
      candidates.map((source) => _probe(update.downloadUrl, source)),
    );
    results.sort(
      (left, right) => right.bytesPerSecond.compareTo(left.bytesPerSecond),
    );
    final available = results.where((result) => result.bytesPerSecond > 0);
    if (available.isEmpty) {
      throw const UpdateException('下载线路测速失败，请检查网络后重试');
    }
    final ranked = available.map((result) => result.source).toList();
    if (mode == UpdateDownloadMode.automatic) {
      final direct = results.where((result) => result.source.isDirect).first;
      final fastest = results.first;
      const slowDirect = 300 * 1024;
      if (direct.bytesPerSecond > 0 &&
          direct.bytesPerSecond >= slowDirect &&
          fastest.bytesPerSecond < direct.bytesPerSecond * 1.5) {
        ranked.removeWhere((source) => source.isDirect);
        ranked.insert(0, _sources.first);
      }
    }
    await _cacheSource(ranked.first);
    onStatus?.call('测速完成，已选择 ${ranked.first.name}');
    return ranked;
  }

  Future<UpdateDownloadSource?> _cachedSource(
    List<UpdateDownloadSource> candidates,
  ) async {
    final prefs = await SharedPreferences.getInstance();
    final cachedAt = prefs.getInt(_routeCacheTimeKey);
    final cachedName = prefs.getString(_routeCacheSourceKey);
    if (cachedAt == null || cachedName == null) return null;
    final age = DateTime.now().difference(
      DateTime.fromMillisecondsSinceEpoch(cachedAt),
    );
    if (age.isNegative || age > _routeCacheDuration) return null;
    return candidates.cast<UpdateDownloadSource?>().firstWhere(
      (source) => source?.name == cachedName,
      orElse: () => null,
    );
  }

  Future<void> _cacheSource(UpdateDownloadSource source) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_routeCacheSourceKey, source.name);
    await prefs.setInt(
      _routeCacheTimeKey,
      DateTime.now().millisecondsSinceEpoch,
    );
  }

  Future<_ProbeResult> _probe(
    String directUrl,
    UpdateDownloadSource source,
  ) async {
    final stopwatch = Stopwatch()..start();
    try {
      final request = http.Request('GET', source.uriFor(directUrl));
      request.headers.addAll({
        'User-Agent': 'KeyGo-Android',
        'Range': 'bytes=0-${_probeBytes - 1}',
      });
      final response = await _client.send(request).timeout(_probeTimeout);
      if (response.statusCode != 200 && response.statusCode != 206) {
        return _ProbeResult(source, 0);
      }
      var received = 0;
      await for (final chunk in response.stream.timeout(_probeTimeout)) {
        received += chunk.length;
        if (received >= _probeBytes || stopwatch.elapsed >= _probeTimeout) {
          break;
        }
      }
      final seconds = stopwatch.elapsedMicroseconds / 1000000;
      return _ProbeResult(source, seconds > 0 ? received / seconds : 0);
    } catch (_) {
      return _ProbeResult(source, 0);
    }
  }

  Future<File> _downloadFrom(
    AppUpdateInfo update,
    UpdateDownloadSource source, {
    void Function(double progress)? onProgress,
  }) async {
    final request = http.Request('GET', source.uriFor(update.downloadUrl));
    request.headers['User-Agent'] = 'KeyGo-Android';
    final response = await _client.send(request).timeout(_probeTimeout);
    if (response.statusCode != 200) {
      throw UpdateException('${source.name} 下载失败：HTTP ${response.statusCode}');
    }
    final expectedBytes = response.contentLength ?? update.assetSize;
    if (expectedBytes > _maxApkBytes) {
      throw const UpdateException('APK 文件异常：超过 200 MB');
    }
    final temporaryDirectory = await getTemporaryDirectory();
    final updateDirectory = Directory(
      '${temporaryDirectory.path}${Platform.pathSeparator}updates',
    );
    await updateDirectory.create(recursive: true);
    final safeName = update.assetName.replaceAll(
      RegExp(r'[^A-Za-z0-9._-]'),
      '_',
    );
    final target = File(
      '${updateDirectory.path}${Platform.pathSeparator}$safeName',
    );
    IOSink? sink;
    try {
      sink = target.openWrite();
      var downloaded = 0;
      await for (final chunk in response.stream.timeout(
        const Duration(seconds: 15),
      )) {
        downloaded += chunk.length;
        if (downloaded > _maxApkBytes) {
          throw const UpdateException('APK 文件异常：超过 200 MB');
        }
        sink.add(chunk);
        if (expectedBytes > 0) onProgress?.call(downloaded / expectedBytes);
      }
      await sink.flush();
      await sink.close();
      sink = null;
      if (downloaded == 0 ||
          (expectedBytes > 0 && downloaded != expectedBytes)) {
        throw const UpdateException('APK 下载不完整，请重试');
      }
      final expectedDigest = update.sha256Digest;
      if (expectedDigest != null) {
        final actualDigest = (await sha256.bind(target.openRead()).first)
            .toString();
        if (actualDigest != expectedDigest) {
          throw const UpdateException('APK 安全校验失败，文件已删除');
        }
      }
      onProgress?.call(1);
      return target;
    } catch (_) {
      await sink?.close();
      if (await target.exists()) await target.delete();
      rethrow;
    }
  }

  Future<InstallApkResult> installApk(File apk) async {
    final value = await _channel.invokeMethod<String>('installApk', {
      'path': apk.path,
    });
    return switch (value) {
      'opened' => InstallApkResult.opened,
      'permissionRequired' => InstallApkResult.permissionRequired,
      _ => InstallApkResult.failed,
    };
  }

  void close() => _client.close();

  static int compareVersions(String left, String right) {
    final leftParts = _versionParts(left) ?? const [0, 0, 0];
    final rightParts = _versionParts(right) ?? const [0, 0, 0];
    for (var index = 0; index < 3; index++) {
      final comparison = leftParts[index].compareTo(rightParts[index]);
      if (comparison != 0) return comparison;
    }
    return 0;
  }

  static List<int>? _versionParts(String value) {
    final match = RegExp(
      r'^[vV]?(\d+)\.(\d+)\.(\d+)(?:[-+].*)?$',
    ).firstMatch(value.trim());
    if (match == null) return null;
    return [
      int.parse(match.group(1)!),
      int.parse(match.group(2)!),
      int.parse(match.group(3)!),
    ];
  }
}

enum UpdateDownloadMode {
  automatic('自动选择'),
  direct('GitHub 直连'),
  accelerated('国内加速');

  const UpdateDownloadMode(this.label);
  final String label;

  static UpdateDownloadMode fromPreference(String? value) =>
      values.firstWhere((mode) => mode.name == value, orElse: () => automatic);
}

class UpdateDownloadSource {
  const UpdateDownloadSource(this.name, this.prefix);
  final String name;
  final String prefix;

  bool get isDirect => prefix.isEmpty;
  Uri uriFor(String githubUrl) => Uri.parse('$prefix$githubUrl');
}

class _ProbeResult {
  const _ProbeResult(this.source, this.bytesPerSecond);
  final UpdateDownloadSource source;
  final double bytesPerSecond;
}

enum InstallApkResult { opened, permissionRequired, failed }

class UpdateException implements Exception {
  const UpdateException(this.message);
  final String message;

  @override
  String toString() => message;
}
