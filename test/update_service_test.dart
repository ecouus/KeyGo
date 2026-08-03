import 'package:aggregate_search/services/update_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('语义版本比较忽略 v 前缀和构建信息', () {
    expect(
      UpdateService.compareVersions('v2.1.2', '2.1.1+6126'),
      greaterThan(0),
    );
    expect(UpdateService.compareVersions('2.1.1', 'v2.1.1'), 0);
    expect(UpdateService.compareVersions('2.0.9', '2.1.0'), lessThan(0));
  });

  test('GitHub Release 优先选择 arm64 APK', () {
    final release = UpdateService.parseRelease({
      'tag_name': 'v2.2.0',
      'name': 'KeyGo 2.2.0',
      'body': '更新说明',
      'html_url': 'https://github.com/ecouus/KeyGo/releases/tag/v2.2.0',
      'published_at': '2026-08-03T10:00:00Z',
      'assets': [
        {
          'name': 'KeyGo-v2.2.0-x86_64.apk',
          'browser_download_url':
              'https://github.com/ecouus/KeyGo/releases/download/v2.2.0/KeyGo-v2.2.0-x86_64.apk',
          'size': 12,
        },
        {
          'name': 'KeyGo-v2.2.0-arm64-v8a.apk',
          'browser_download_url':
              'https://github.com/ecouus/KeyGo/releases/download/v2.2.0/KeyGo-v2.2.0-arm64-v8a.apk',
          'size': 34,
          'digest':
              'sha256:0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef',
        },
      ],
    });

    expect(release.version, '2.2.0');
    expect(release.assetName, 'KeyGo-v2.2.0-arm64-v8a.apk');
    expect(release.assetSize, 34);
    expect(
      release.sha256Digest,
      '0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef',
    );
    expect(release.isNewerThan('2.1.1'), isTrue);
  });

  test('三条下载线路生成预期地址', () {
    const direct =
        'https://github.com/ecouus/KeyGo/releases/download/v2.2.0/keygo.apk';
    expect(
      const UpdateDownloadSource('GitHub', '').uriFor(direct).toString(),
      direct,
    );
    expect(
      const UpdateDownloadSource(
        'proxy',
        'https://gh-proxy.com/',
      ).uriFor(direct).toString(),
      'https://gh-proxy.com/$direct',
    );
    expect(
      const UpdateDownloadSource(
        'fast',
        'https://ghfast.top/',
      ).uriFor(direct).toString(),
      'https://ghfast.top/$direct',
    );
  });

  test('拒绝非 GitHub 下载地址', () {
    expect(
      () => UpdateService.parseRelease({
        'tag_name': 'v2.2.0',
        'assets': [
          {
            'name': 'KeyGo-v2.2.0-arm64-v8a.apk',
            'browser_download_url': 'https://example.com/keygo.apk',
            'size': 34,
          },
        ],
      }),
      throwsA(isA<UpdateException>()),
    );
  });
}
