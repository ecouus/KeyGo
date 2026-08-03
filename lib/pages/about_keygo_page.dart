import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show MethodChannel;
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../services/update_service.dart';
import '../services/update_download_controller.dart';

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

  Future<void> _selectDownloadMode() async {
    final selected = await showDialog<UpdateDownloadMode>(
      context: context,
      builder: (context) => SimpleDialog(
        title: const Text('下载线路'),
        children: UpdateDownloadMode.values
            .map(
              (mode) => SimpleDialogOption(
                onPressed: () => Navigator.pop(context, mode),
                child: ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(mode.label),
                  subtitle: Text(switch (mode) {
                    UpdateDownloadMode.automatic =>
                      '测速 GitHub、gh-proxy.com 和 ghfast.top',
                    UpdateDownloadMode.direct => '仅使用 GitHub 官方下载地址',
                    UpdateDownloadMode.accelerated =>
                      '在 gh-proxy.com 和 ghfast.top 中测速选择',
                  }),
                  trailing: mode == _downloadMode
                      ? const Icon(LucideIcons.check, size: 20)
                      : null,
                ),
              ),
            )
            .toList(),
      ),
    );
    if (selected == null || !mounted) return;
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
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('当前已是最新版本')));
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

  Future<bool?> _showUpdateDialog(AppUpdateInfo update) => showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text('发现新版本 ${update.tagName}'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('${update.assetName} · ${_formatBytes(update.assetSize)}'),
            if (update.releaseNotes.isNotEmpty) ...[
              const SizedBox(height: 14),
              Text(update.releaseNotes),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: const Text('稍后'),
        ),
        FilledButton.icon(
          onPressed: () => Navigator.pop(context, true),
          icon: const Icon(LucideIcons.download, size: 18),
          label: const Text('下载并安装'),
        ),
      ],
    ),
  );

  void _showMessage(String message) {
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _openProject() async {
    try {
      await _channel.invokeMethod<bool>('openUri', {
        'uri': 'https://github.com/ecouus/KeyGo',
      });
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(title: const Text('关于 KeyGo')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 32),
        children: [
          Center(
            child: Column(
              children: [
                Container(
                  width: 76,
                  height: 76,
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(22),
                    border: Border.all(color: colors.outlineVariant),
                    boxShadow: [
                      BoxShadow(
                        color: colors.shadow.withValues(alpha: 0.08),
                        blurRadius: 10,
                        offset: const Offset(0, 3),
                      ),
                    ],
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: Image.asset(
                    Theme.of(context).brightness == Brightness.dark
                        ? 'assets/keygo-launcher-icon-dark.png'
                        : 'assets/keygo-launcher-icon-light.png',
                    fit: BoxFit.cover,
                  ),
                ),
                const SizedBox(height: 12),
                const Text(
                  'KeyGo',
                  style: TextStyle(fontSize: 24, fontWeight: FontWeight.w800),
                ),
                const SizedBox(height: 3),
                Text(
                  _currentVersion == null ? '正在读取版本…' : '版本 $_currentVersion',
                  style: TextStyle(color: colors.onSurfaceVariant),
                ),
              ],
            ),
          ),
          const SizedBox(height: 28),
          Card(
            margin: EdgeInsets.zero,
            color: colors.surface,
            surfaceTintColor: Colors.transparent,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(18),
              side: BorderSide(color: colors.outlineVariant),
            ),
            child: Column(
              children: [
                SwitchListTile(
                  secondary: const Icon(LucideIcons.refreshCw, size: 21),
                  title: const Text(
                    '启动时自动检查更新',
                    style: TextStyle(fontWeight: FontWeight.w700),
                  ),
                  subtitle: const Text('仅检查 GitHub Releases，不会自动安装'),
                  value: _autoCheck,
                  onChanged: _setAutoCheck,
                ),
                const Divider(height: 1),
                ListTile(
                  leading: const Icon(LucideIcons.gitBranch, size: 21),
                  title: const Text(
                    'GitHub 项目主页',
                    style: TextStyle(fontWeight: FontWeight.w700),
                  ),
                  trailing: const Icon(LucideIcons.externalLink, size: 18),
                  onTap: _openProject,
                ),
                const Divider(height: 1),
                ListTile(
                  leading: const Icon(LucideIcons.network, size: 21),
                  title: const Text(
                    '下载线路',
                    style: TextStyle(fontWeight: FontWeight.w700),
                  ),
                  subtitle: Text(_downloadMode.label),
                  trailing: const Icon(LucideIcons.chevronRight, size: 18),
                  onTap: _selectDownloadMode,
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          SizedBox(
            height: 48,
            child: FilledButton.icon(
              onPressed: _checking || _downloadController.downloading
                  ? null
                  : _checkForUpdate,
              icon: _checking
                  ? const SizedBox.square(
                      dimension: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(LucideIcons.refreshCw, size: 18),
              label: Text(_checking ? '正在检查' : '检查更新'),
            ),
          ),
          if (_downloadController.downloading) ...[
            if (_downloadController.status case final status?) ...[
              const SizedBox(height: 14),
              Text(
                status,
                textAlign: TextAlign.center,
                style: TextStyle(color: colors.onSurfaceVariant),
              ),
            ],
            const SizedBox(height: 12),
            LinearProgressIndicator(value: _downloadController.progress),
            if (_downloadController.progress case final progress?) ...[
              const SizedBox(height: 6),
              Text(
                '${(progress * 100).clamp(0, 100).toStringAsFixed(0)}%',
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.labelSmall,
              ),
            ],
          ],
        ],
      ),
    );
  }

  static String _formatBytes(int bytes) {
    if (bytes <= 0) return '大小未知';
    final megabytes = bytes / (1024 * 1024);
    return '${megabytes.toStringAsFixed(1)} MB';
  }
}
