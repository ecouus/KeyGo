import 'dart:async';

import 'package:flutter/services.dart' show MethodChannel;
import 'package:flutter/widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../ui/ui.dart';

import '../services/update_service.dart';
import '../services/update_download_controller.dart';
import '../widgets/keygo_wordmark.dart';

class AboutKeyGoPage extends StatefulWidget {
  const AboutKeyGoPage({super.key, this.updateService});

  final UpdateService? updateService;

  @override
  State<AboutKeyGoPage> createState() => _AboutKeyGoPageState();
}

class _AboutKeyGoPageState extends State<AboutKeyGoPage> {
  static const _channel = MethodChannel('aggregate_search/app_launcher');
  late final UpdateService _updateService;
  late final bool _ownsUpdateService;
  final _downloadController = UpdateDownloadController.instance;
  String? _currentVersion;
  bool _autoCheck = false;
  bool _checking = false;
  UpdateDownloadMode _downloadMode = UpdateDownloadMode.automatic;

  @override
  void initState() {
    super.initState();
    _ownsUpdateService = widget.updateService == null;
    _updateService = widget.updateService ?? UpdateService();
    _downloadController.addListener(_onDownloadChanged);
    _loadState();
  }

  void _onDownloadChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _downloadController.removeListener(_onDownloadChanged);
    if (_ownsUpdateService) _updateService.close();
    super.dispose();
  }

  Future<void> _loadState() async {
    final prefs = await SharedPreferences.getInstance();
    String version;
    try {
      version = await _updateService.currentVersion();
    } catch (_) {
      version = '未知';
    }
    if (!mounted) return;
    setState(() {
      _currentVersion = version;
      _autoCheck = prefs.getBool(UpdateService.autoCheckPreferenceKey) ?? false;
      _downloadMode = UpdateDownloadMode.fromPreference(
        prefs.getString(UpdateService.downloadModePreferenceKey),
      );
    });
  }

  Future<void> _setDownloadMode(UpdateDownloadMode selected) async {
    setState(() => _downloadMode = selected);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      UpdateService.downloadModePreferenceKey,
      selected.name,
    );
  }

  Future<void> _setAutoCheck(bool value) async {
    setState(() => _autoCheck = value);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(UpdateService.autoCheckPreferenceKey, value);
  }

  Future<void> _checkForUpdate() async {
    if (_checking || _downloadController.downloading) return;
    setState(() => _checking = true);
    try {
      final current = _currentVersion ?? await _updateService.currentVersion();
      final update = await _updateService.checkForUpdate(current);
      if (!mounted) return;
      if (update == null) {
        showToast(context, '当前已是最新版本', level: BannerLevel.success);
        return;
      }
      final startDownload = await _showUpdateDialog(update);
      if (startDownload == true) {
        unawaited(_downloadController.startDownload(update, _downloadMode));
      }
    } on UpdateException catch (error) {
      if (mounted) _showMessage(error.message);
    } catch (_) {
      if (mounted) _showMessage('检查失败，请确认网络后重试');
    } finally {
      if (mounted) setState(() => _checking = false);
    }
  }

  Future<bool?> _showUpdateDialog(AppUpdateInfo update) =>
      showFloatingDialog<bool>(
        context: context,
        child: Builder(
          builder: (context) => AlertDialog(
            title: '发现新版本 ${update.tagName}',
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: const Text('稍后'),
              ),
              TextButton(
                onPressed: () => Navigator.pop(context, true),
                child: const Text('下载并安装'),
              ),
            ],
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('${update.assetName} · ${_formatBytes(update.assetSize)}'),
                if (update.releaseNotes.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  Text(update.releaseNotes),
                ],
              ],
            ),
          ),
        ),
      );

  void _showMessage(String message) {
    showToast(context, message, level: BannerLevel.error);
  }

  Future<void> _openProject() async {
    try {
      await _channel.invokeMethod<bool>('openUri', {
        'uri': 'https://github.com/ecouus/KeyGo',
      });
    } catch (_) {}
  }

  Widget _buildHeader(BuildContext context) {
    final colors = context.colorScheme;
    final dark = colors.brightness == Brightness.dark;
    return Padding(
      padding: const EdgeInsets.only(top: 8, bottom: 4),
      child: Column(
        children: [
          Container(
            width: 76,
            height: 76,
            clipBehavior: Clip.antiAlias,
            decoration: ShapeDecoration(
              color: const Color(0xFFFFFFFF),
              shape: AppShape.xxl,
              shadows: dockShadows(colors),
            ),
            child: Image.asset(
              dark
                  ? 'assets/keygo-launcher-icon-dark.png'
                  : 'assets/keygo-launcher-icon-light.png',
              fit: BoxFit.cover,
            ),
          ),
          const SizedBox(height: 12),
          KeyGoWordmark(height: 17, color: colors.onSurface),
          const SizedBox(height: 8),
          Text(
            _currentVersion == null ? '正在读取版本…' : '版本 $_currentVersion',
            style: AppTextStyle.subheadline
                .of(context)
                .copyWith(color: colors.onSurfaceVariant),
          ),
        ],
      ),
    );
  }

  Widget _buildDownload(BuildContext context) {
    final colors = context.colorScheme;
    final caption = AppTextStyle.footnote
        .of(context)
        .copyWith(color: colors.onSurfaceVariant);
    return Padding(
      padding: const EdgeInsets.only(top: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 8,
        children: [
          if (_downloadController.status case final status?)
            Text(status, textAlign: TextAlign.center, style: caption),
          LinearProgressIndicator(value: _downloadController.progress),
          if (_downloadController.progress case final progress?)
            Text(
              '${(progress * 100).clamp(0, 100).toStringAsFixed(0)}%',
              textAlign: TextAlign.center,
              style: caption.toTabular,
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final busy = _checking || _downloadController.downloading;
    final sections = [
      _buildHeader(context),
      generateSection(
        title: '更新',
        footer: switch (_downloadMode) {
          UpdateDownloadMode.automatic =>
            '自动选择：测速 GitHub、gh-proxy.com 和 ghfast.top，选最快的线路。',
          UpdateDownloadMode.direct => '直连：仅使用 GitHub 官方下载地址。',
          UpdateDownloadMode.accelerated =>
            '加速：在 gh-proxy.com 和 ghfast.top 中测速选择。',
        },
        items: [
          ListItem.toggle(
            leading: const GlyphIcon(AppGlyphs.autoCheckUpdate),
            title: const Text('启动时自动检查更新'),
            subtitle: const Text('仅检查 GitHub Releases，不会自动安装'),
            value: _autoCheck,
            onChanged: _setAutoCheck,
          ),
          ListItem<UpdateDownloadMode>.options(
            leading: const GlyphIcon(AppGlyphs.speed),
            title: const Text('下载线路'),
            options: UpdateDownloadMode.values,
            value: _downloadMode,
            textBuilder: (mode) => mode.label,
            onChanged: _setDownloadMode,
          ),
          ListItem(
            leading: const GlyphIcon(AppGlyphs.refresh),
            title: Text(_checking ? '正在检查' : '检查更新'),
            trailing: _checking ? const ActivityIndicator(size: 20) : null,
            onTap: busy ? null : _checkForUpdate,
          ),
        ],
      ),
      if (_downloadController.downloading) _buildDownload(context),
      generateSection(
        title: '项目',
        footer: 'KeyGo 以 GPL-3.0 许可开源。',
        last: true,
        items: [
          ListItem(
            leading: const GlyphIcon(AppGlyphs.code),
            title: const Text('GitHub 项目主页'),
            subtitle: const Text('github.com/ecouus/KeyGo'),
            trailing: GlyphIcon(
              AppGlyphs.openExternal,
              size: 18,
              color: context.colorScheme.onSurfaceVariant,
            ),
            onTap: _openProject,
          ),
        ],
      ),
    ];
    return Scaffold(
      title: '关于 KeyGo',
      body: Builder(
        builder: (context) => PrismListView(
          itemCount: sections.length,
          itemBuilder: (_, index) => sections[index],
          padding: context.listInsets.page().copyWith(
            top: context.contentTopPadding,
            bottom: 20 + context.bottomInset,
          ),
        ),
      ),
    );
  }

  static String _formatBytes(int bytes) {
    if (bytes <= 0) return '大小未知';
    final megabytes = bytes / (1024 * 1024);
    return '${megabytes.toStringAsFixed(1)} MB';
  }
}
