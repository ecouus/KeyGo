import 'dart:convert';
import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shadcn_ui/shadcn_ui.dart' hide LucideIcons;

void main() => runApp(const SearchLauncherApp());

enum PlatformDisplayMode { compact, list }

class SearchLauncherApp extends StatefulWidget {
  const SearchLauncherApp({super.key});

  @override
  State<SearchLauncherApp> createState() => _SearchLauncherAppState();
}

class _SearchLauncherAppState extends State<SearchLauncherApp> {
  ThemeMode _themeMode = ThemeMode.system;
  PlatformDisplayMode _displayMode = PlatformDisplayMode.list;

  @override
  void initState() {
    super.initState();
    _loadTheme();
  }

  Future<void> _loadTheme() async {
    final prefs = await SharedPreferences.getInstance();
    final value = prefs.getString('theme_mode');
    final mode = switch (value) {
      'light' => ThemeMode.light,
      'dark' => ThemeMode.dark,
      _ => ThemeMode.system,
    };
    final displayMode = switch (prefs.getString('platform_display_mode')) {
      'compact' => PlatformDisplayMode.compact,
      'list' => PlatformDisplayMode.list,
      _ => PlatformDisplayMode.list,
    };
    if (mounted) {
      setState(() {
        _themeMode = mode;
        _displayMode = displayMode;
      });
    }
  }

  Future<void> _setTheme(ThemeMode mode) async {
    setState(() => _themeMode = mode);
    await (await SharedPreferences.getInstance()).setString(
      'theme_mode',
      switch (mode) {
        ThemeMode.light => 'light',
        ThemeMode.dark => 'dark',
        _ => 'system',
      },
    );
  }

  Future<void> _setDisplayMode(PlatformDisplayMode mode) async {
    setState(() => _displayMode = mode);
    await (await SharedPreferences.getInstance()).setString(
      'platform_display_mode',
      mode.name,
    );
  }

  @override
  Widget build(BuildContext context) => MaterialApp(
    debugShowCheckedModeBanner: false,
    title: 'KeyGo',
    themeMode: _themeMode,
    theme: ThemeData(
      useMaterial3: true,
      colorScheme:
          ColorScheme.fromSeed(
            seedColor: Colors.black,
            brightness: Brightness.light,
          ).copyWith(
            surface: Colors.white,
            surfaceContainerHighest: const Color(0xFFF2F2F2),
            outlineVariant: const Color(0xFFE9E9E9),
            onSurface: const Color(0xFF1D1D1F),
            onSurfaceVariant: const Color(0xFF777777),
          ),
      scaffoldBackgroundColor: Colors.white,
      canvasColor: Colors.white,
      dialogTheme: const DialogThemeData(backgroundColor: Colors.white),
      bottomSheetTheme: const BottomSheetThemeData(
        backgroundColor: Colors.white,
        surfaceTintColor: Colors.transparent,
      ),
      appBarTheme: const AppBarTheme(
        backgroundColor: Colors.white,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        titleTextStyle: TextStyle(
          color: Color(0xFF18181A),
          fontSize: 21,
          fontWeight: FontWeight.w800,
          letterSpacing: -0.4,
        ),
      ),
    ),
    darkTheme: ThemeData(
      useMaterial3: true,
      colorScheme:
          ColorScheme.fromSeed(
            seedColor: const Color(0xFFB8A6FF),
            brightness: Brightness.dark,
          ).copyWith(
            surface: const Color(0xFF161618),
            surfaceContainerHighest: const Color(0xFF29292D),
            outlineVariant: const Color(0xFF3A3A40),
            onSurface: const Color(0xFFF5F5F6),
            onSurfaceVariant: const Color(0xFFB7B7BE),
          ),
      scaffoldBackgroundColor: const Color(0xFF141414),
      canvasColor: const Color(0xFF141414),
      dialogTheme: const DialogThemeData(backgroundColor: Color(0xFF1B1B1E)),
      bottomSheetTheme: const BottomSheetThemeData(
        backgroundColor: Color(0xFF1B1B1E),
        surfaceTintColor: Colors.transparent,
      ),
      appBarTheme: const AppBarTheme(
        backgroundColor: Color(0xFF141414),
        surfaceTintColor: Colors.transparent,
      ),
    ),
    builder: (context, child) => ShadTheme(
      data: ShadThemeData(
        brightness: switch (_themeMode) {
          ThemeMode.dark => Brightness.dark,
          ThemeMode.light => Brightness.light,
          ThemeMode.system => MediaQuery.platformBrightnessOf(context),
        },
      ),
      child: child!,
    ),
    home: SearchHomePage(
      themeMode: _themeMode,
      displayMode: _displayMode,
      onThemeChanged: _setTheme,
      onDisplayModeChanged: _setDisplayMode,
    ),
  );
}

class SearchPlatform {
  const SearchPlatform({
    required this.name,
    required this.shortName,
    required this.color,
    required this.packageName,
    required this.deepLinkTemplate,
    this.isBuiltIn = true,
    this.isEnabled = true,
  });

  final String name;
  final String shortName;
  final Color color;
  final String packageName;
  final String deepLinkTemplate;
  final bool isBuiltIn;
  final bool isEnabled;

  SearchPlatform copyWith({bool? isEnabled}) => SearchPlatform(
    name: name,
    shortName: shortName,
    color: color,
    packageName: packageName,
    deepLinkTemplate: deepLinkTemplate,
    isBuiltIn: isBuiltIn,
    isEnabled: isEnabled ?? this.isEnabled,
  );

  String buildDeepLink(String keyword) => deepLinkTemplate.replaceAll(
    '{keyword}',
    Uri.encodeQueryComponent(keyword),
  );

  Map<String, dynamic> toJson() => {
    'name': name,
    'shortName': shortName,
    'color': color.toARGB32(),
    'packageName': packageName,
    'deepLinkTemplate': deepLinkTemplate,
    'isEnabled': isEnabled,
  };

  factory SearchPlatform.fromJson(Map<String, dynamic> json) => SearchPlatform(
    name: json['name'] as String,
    shortName: json['shortName'] as String? ?? (json['name'] as String)[0],
    color: Color(json['color'] as int? ?? 0xFF555555),
    packageName: json['packageName'] as String,
    deepLinkTemplate: json['deepLinkTemplate'] as String,
    isBuiltIn: false,
    isEnabled: json['isEnabled'] as bool? ?? true,
  );
}

const _defaultPlatforms = <SearchPlatform>[
  SearchPlatform(
    name: '小红书',
    shortName: '红',
    color: Color(0xFFFF2442),
    packageName: 'com.xingin.xhs',
    deepLinkTemplate: 'xhsdiscover://search/result?keyword={keyword}',
  ),
  SearchPlatform(
    name: 'B站',
    shortName: 'B',
    color: Color(0xFF00A1D6),
    packageName: 'tv.danmaku.bili',
    deepLinkTemplate: 'bilibili://search?keyword={keyword}',
  ),
  SearchPlatform(
    name: '抖音',
    shortName: '抖',
    color: Color(0xFF161823),
    packageName: 'com.ss.android.ugc.aweme',
    deepLinkTemplate: 'snssdk1128://search?keyword={keyword}',
  ),
  SearchPlatform(
    name: '微博',
    shortName: '微',
    color: Color(0xFFE6162D),
    packageName: 'com.sina.weibo',
    deepLinkTemplate: 'sinaweibo://searchall?q={keyword}',
  ),
  SearchPlatform(
    name: '美团',
    shortName: '美',
    color: Color(0xFFFFC300),
    packageName: 'com.sankuai.meituan',
    deepLinkTemplate: 'imeituan://www.meituan.com/search?q={keyword}',
  ),
  SearchPlatform(
    name: '淘宝',
    shortName: '淘',
    color: Color(0xFFFF5000),
    packageName: 'com.taobao.taobao',
    deepLinkTemplate: 'taobao://s.taobao.com?q={keyword}',
  ),
  SearchPlatform(
    name: '京东',
    shortName: '京',
    color: Color(0xFFE1251B),
    packageName: 'com.jingdong.app.mall',
    deepLinkTemplate:
        'openjd://virtual?params=%7B%22category%22%3A%22jump%22%2C%22des%22%3A%22productList%22%2C%22keyWord%22%3A%22{keyword}%22%2C%22from%22%3A%22search%22%7D',
  ),
  SearchPlatform(
    name: '拼多多',
    shortName: '拼',
    color: Color(0xFFE02E24),
    packageName: 'com.xunmeng.pinduoduo',
    deepLinkTemplate:
        'pinduoduo://com.xunmeng.pinduoduo/search_result.html?search_key={keyword}',
  ),
  SearchPlatform(
    name: 'ChatGPT',
    shortName: 'G',
    color: Color(0xFF111111),
    packageName: 'com.openai.chatgpt',
    deepLinkTemplate: 'chatgpt://new-chat?prompt={keyword}',
    isEnabled: false,
  ),
];

class SearchHomePage extends StatefulWidget {
  const SearchHomePage({
    super.key,
    required this.themeMode,
    required this.displayMode,
    required this.onThemeChanged,
    required this.onDisplayModeChanged,
  });
  final ThemeMode themeMode;
  final PlatformDisplayMode displayMode;
  final ValueChanged<ThemeMode> onThemeChanged;
  final ValueChanged<PlatformDisplayMode> onDisplayModeChanged;
  @override
  State<SearchHomePage> createState() => _SearchHomePageState();
}

class _SearchHomePageState extends State<SearchHomePage> {
  static const _channel = MethodChannel('aggregate_search/app_launcher');
  final _controller = TextEditingController();
  final _focusNode = FocusNode();
  String _keyword = '';
  List<String> _history = [];
  List<SearchPlatform> _configuredPlatforms = [..._defaultPlatforms];
  bool _opening = false;

  List<SearchPlatform> get _platforms =>
      _configuredPlatforms.where((platform) => platform.isEnabled).toList();

  @override
  void initState() {
    super.initState();
    _loadLocalData();
    _requestFocusAndKeyboard();
    _controller.addListener(() {
      final value = _controller.text.trim();
      if (value != _keyword) setState(() => _keyword = value);
    });
  }

  @override
  void dispose() {
    _controller.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  void _requestFocusAndKeyboard() {
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      await Future<void>.delayed(const Duration(milliseconds: 350));
      if (!mounted) return;
      _focusNode.requestFocus();
      await SystemChannels.textInput.invokeMethod<void>('TextInput.show');
      await _channel.invokeMethod<void>('showKeyboard');
    });
  }

  Future<void> _loadLocalData() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString('search_platforms');
      final legacyRaw = prefs.getString('custom_platforms');
      final configured = raw == null
          ? <SearchPlatform>[]
          : (jsonDecode(raw) as List)
                .map(
                  (item) =>
                      SearchPlatform.fromJson(item as Map<String, dynamic>),
                )
                .toList();
      final loadedPlatforms = raw != null
          ? configured
          : legacyRaw == null
          ? [..._defaultPlatforms]
          : [
              ..._defaultPlatforms,
              ...(jsonDecode(legacyRaw) as List).map(
                (item) => SearchPlatform.fromJson(item as Map<String, dynamic>),
              ),
            ];
      final chatGpt = loadedPlatforms
          .where((platform) => platform.packageName == 'com.openai.chatgpt')
          .firstOrNull;
      final platforms = [
        ...loadedPlatforms.where(
          (platform) => platform.packageName != 'com.openai.chatgpt',
        ),
        chatGpt ?? _defaultPlatforms.last,
      ];
      if (mounted) {
        setState(() {
          _history = prefs.getStringList('search_history') ?? [];
          _configuredPlatforms = platforms;
        });
      }
    } catch (_) {}
  }

  Future<void> _persistPlatforms() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      'search_platforms',
      jsonEncode(_configuredPlatforms.map((e) => e.toJson()).toList()),
    );
    await prefs.remove('custom_platforms');
  }

  Future<void> _saveSearch(String keyword) async {
    if (keyword.isEmpty) return;
    final updated = [keyword, ..._history.where((item) => item != keyword)];
    if (updated.length > 20) updated.removeRange(20, updated.length);
    setState(() => _history = updated);
    try {
      await (await SharedPreferences.getInstance()).setStringList(
        'search_history',
        updated,
      );
    } catch (_) {}
  }

  Future<void> _clearHistory() async {
    setState(() => _history = []);
    try {
      await (await SharedPreferences.getInstance()).remove('search_history');
    } catch (_) {}
  }

  void _useHistory(String keyword) {
    _controller.value = TextEditingValue(
      text: keyword,
      selection: TextSelection.collapsed(offset: keyword.length),
    );
    _requestFocusAndKeyboard();
  }

  Future<void> _open(SearchPlatform platform) async {
    if (_keyword.isEmpty || _opening) return;
    await _saveSearch(_keyword);
    if (!mounted) return;
    FocusScope.of(context).unfocus();
    setState(() => _opening = true);
    String? status;
    try {
      status = await _channel.invokeMethod<String>('openSearch', {
        'packageName': platform.packageName,
        'deepLink': platform.buildDeepLink(_keyword),
      });
    } on PlatformException {
      status = 'error';
    }
    if (!mounted) return;
    setState(() => _opening = false);
    final message = switch (status) {
      'home' => '${platform.name}当前版本不支持直接搜索，已打开首页',
      'notInstalled' => '请先安装${platform.name}',
      'error' => '暂时无法打开${platform.name}',
      _ => null,
    };
    if (message != null) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(message)));
    }
  }

  Future<void> _showHistory() => showModalBottomSheet<void>(
    context: context,
    backgroundColor: Colors.transparent,
    builder: (sheetContext) => StatefulBuilder(
      builder: (context, setSheetState) => Container(
        padding: const EdgeInsets.fromLTRB(24, 12, 24, 28),
        decoration: BoxDecoration(
          color: Theme.of(context).colorScheme.surface,
          borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
        ),
        child: SafeArea(
          top: false,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 38,
                height: 4,
                decoration: BoxDecoration(
                  color: const Color(0xFFD1D1D1),
                  borderRadius: BorderRadius.circular(4),
                ),
              ),
              const SizedBox(height: 18),
              Row(
                children: [
                  const Text(
                    '搜索记录',
                    style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800),
                  ),
                  const Spacer(),
                  if (_history.isNotEmpty)
                    TextButton(
                      onPressed: () async {
                        await _clearHistory();
                        setSheetState(() {});
                      },
                      child: const Text('清空'),
                    ),
                ],
              ),
              const SizedBox(height: 6),
              if (_history.isEmpty)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 34),
                  child: Text(
                    '还没有搜索记录',
                    style: TextStyle(color: Color(0xFF858585)),
                  ),
                )
              else
                Flexible(
                  child: ListView.separated(
                    shrinkWrap: true,
                    itemCount: _history.length,
                    separatorBuilder: (_, _) => const Divider(height: 1),
                    itemBuilder: (_, index) {
                      final keyword = _history[index];
                      return ListTile(
                        contentPadding: EdgeInsets.zero,
                        leading: const Icon(
                          Icons.history_rounded,
                          color: Color(0xFF777777),
                        ),
                        title: Text(keyword),
                        onTap: () {
                          Navigator.pop(sheetContext);
                          _useHistory(keyword);
                        },
                      );
                    },
                  ),
                ),
            ],
          ),
        ),
      ),
    ),
  );

  Future<void> _openSettings() async {
    final updated = await Navigator.of(context).push<List<SearchPlatform>>(
      MaterialPageRoute(
        builder: (_) => SettingsPage(
          platforms: _configuredPlatforms,
          themeMode: widget.themeMode,
          displayMode: widget.displayMode,
          onThemeChanged: widget.onThemeChanged,
          onDisplayModeChanged: widget.onDisplayModeChanged,
        ),
      ),
    );
    if (updated != null && mounted) {
      setState(() => _configuredPlatforms = updated);
      await _persistPlatforms();
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Scaffold(
      backgroundColor: colors.surface,
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 16),
          child: Column(
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'KeyGo',
                        style: TextStyle(
                          color: colors.onSurface,
                          fontSize: 24,
                          fontWeight: FontWeight.w800,
                          letterSpacing: -0.9,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        _keyword.isEmpty ? '专注于搜索' : '搜索 “$_keyword”',
                        style: TextStyle(
                          fontSize: 12,
                          color: colors.onSurfaceVariant,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ],
                  ),
                  Container(
                    width: 38,
                    height: 38,
                    decoration: BoxDecoration(
                      color: colors.surfaceContainerHighest,
                      shape: BoxShape.circle,
                    ),
                    child: IconButton(
                      tooltip: '设置',
                      onPressed: _openSettings,
                      icon: const Icon(LucideIcons.settings, size: 20),
                      color: colors.onSurface,
                    ),
                  ),
                ],
              ),
              Expanded(
                child: _keyword.isEmpty
                    ? const _EmptyState()
                    : _PlatformGrid(
                        keyword: _keyword,
                        platforms: _platforms,
                        displayMode: widget.displayMode,
                        onSelected: _open,
                      ),
              ),
              Container(
                height: 56,
                padding: const EdgeInsets.only(right: 6),
                decoration: BoxDecoration(
                  color: colors.surface,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: colors.outlineVariant),
                  boxShadow: const [
                    BoxShadow(
                      color: Color(0x12000000),
                      blurRadius: 18,
                      offset: Offset(0, 6),
                    ),
                  ],
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: ShadInput(
                        controller: _controller,
                        focusNode: _focusNode,
                        autofocus: true,
                        maxLines: 1,
                        cursorHeight: 22,
                        cursorWidth: 1.5,
                        textInputAction: TextInputAction.search,
                        decoration: ShadDecoration.none,
                        padding: const EdgeInsets.symmetric(horizontal: 16),
                        inputPadding: EdgeInsets.zero,
                        leading: Icon(
                          LucideIcons.search,
                          size: 19,
                          color: colors.onSurfaceVariant,
                        ),
                        gap: 10,
                        alignment: Alignment.centerLeft,
                        style: TextStyle(
                          color: colors.onSurface,
                          fontSize: 19,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Container(
                      width: 42,
                      height: 42,
                      decoration: BoxDecoration(
                        color: colors.surfaceContainerHighest,
                        shape: BoxShape.circle,
                      ),
                      child: IconButton(
                        tooltip: _keyword.isEmpty ? '搜索历史' : '清空',
                        onPressed: _keyword.isEmpty
                            ? _showHistory
                            : _controller.clear,
                        icon: Icon(
                          _keyword.isEmpty
                              ? LucideIcons.history
                              : LucideIcons.x,
                          color: colors.onSurface,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class SettingsPage extends StatefulWidget {
  const SettingsPage({
    super.key,
    required this.platforms,
    required this.themeMode,
    required this.displayMode,
    required this.onThemeChanged,
    required this.onDisplayModeChanged,
  });
  final List<SearchPlatform> platforms;
  final ThemeMode themeMode;
  final PlatformDisplayMode displayMode;
  final ValueChanged<ThemeMode> onThemeChanged;
  final ValueChanged<PlatformDisplayMode> onDisplayModeChanged;
  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  static const _channel = MethodChannel('aggregate_search/app_launcher');
  late List<SearchPlatform> _platforms = [...widget.platforms];
  late ThemeMode _selectedTheme = widget.themeMode;
  late PlatformDisplayMode _selectedDisplayMode = widget.displayMode;

  void _setTheme(ThemeMode mode) {
    setState(() => _selectedTheme = mode);
    widget.onThemeChanged(mode);
  }

  Future<void> _openSearchConfig() async {
    final result = await Navigator.of(context).push<List<SearchPlatform>>(
      MaterialPageRoute(
        builder: (_) => SearchConfigurationPage(platforms: _platforms),
      ),
    );
    if (result != null) setState(() => _platforms = result);
  }

  Future<void> _selectDisplayMode() async {
    final selected = await showModalBottomSheet<PlatformDisplayMode>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (_) => _DisplayModeSheet(selected: _selectedDisplayMode),
    );
    if (selected != null) {
      setState(() => _selectedDisplayMode = selected);
      widget.onDisplayModeChanged(selected);
    }
  }

  Future<void> _openExternal(String uri) async {
    try {
      final opened = await _channel.invokeMethod<bool>('openUri', {'uri': uri});
      if (opened != true && mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('没有找到可打开此链接的应用')));
      }
    } on PlatformException {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('打开失败，请稍后重试')));
      }
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: false,
    onPopInvokedWithResult: (didPop, _) {
      if (!didPop) {
        Navigator.of(context).removeRoute(ModalRoute.of(context)!, _platforms);
      }
    },
    child: Scaffold(
      backgroundColor: Theme.of(context).colorScheme.surface,
      appBar: AppBar(
        backgroundColor: Theme.of(context).colorScheme.surface,
        surfaceTintColor: Colors.transparent,
        titleSpacing: 0,
        title: const Text('设置', style: TextStyle(fontWeight: FontWeight.w800)),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 32),
        children: [
          const Text(
            '外观',
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w600,
              color: Color(0xFF8A8A8F),
            ),
          ),
          const SizedBox(height: 8),
          _SettingsCard(
            child: Padding(
              padding: const EdgeInsets.all(10),
              child: Row(
                children: [
                  _ThemeChoice(
                    icon: LucideIcons.monitor,
                    label: '系统',
                    selected: _selectedTheme == ThemeMode.system,
                    onTap: () => _setTheme(ThemeMode.system),
                  ),
                  const SizedBox(width: 8),
                  _ThemeChoice(
                    icon: LucideIcons.sun,
                    label: '浅色',
                    selected: _selectedTheme == ThemeMode.light,
                    onTap: () => _setTheme(ThemeMode.light),
                  ),
                  const SizedBox(width: 8),
                  _ThemeChoice(
                    icon: LucideIcons.moon,
                    label: '深色',
                    selected: _selectedTheme == ThemeMode.dark,
                    onTap: () => _setTheme(ThemeMode.dark),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 25),
          const Text(
            '搜索',
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w600,
              color: Color(0xFF8A8A8F),
            ),
          ),
          const SizedBox(height: 8),
          _SettingsCard(
            child: Column(
              children: [
                _SettingsRow(
                  icon: LucideIcons.layoutGrid,
                  title: '平台展示方式',
                  subtitle: _selectedDisplayMode.label,
                  onTap: _selectDisplayMode,
                ),
                const Padding(
                  padding: EdgeInsets.only(left: 68, right: 18),
                  child: Divider(height: 1, color: Color(0xFFF0F0F0)),
                ),
                _SettingsRow(
                  icon: LucideIcons.listFilter,
                  title: '搜索配置',
                  subtitle: '已配置 ${_platforms.length} 个平台',
                  onTap: _openSearchConfig,
                ),
              ],
            ),
          ),
          const SizedBox(height: 25),
          const Text(
            '其他',
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w600,
              color: Color(0xFF8A8A8F),
            ),
          ),
          const SizedBox(height: 8),
          _SettingsCard(
            child: Column(
              children: [
                _SettingsRow(
                  icon: LucideIcons.info,
                  title: '关于 KeyGo',
                  subtitle: '查看 GitHub 项目主页',
                  onTap: () => _openExternal('https://github.com/ecouus/KeyGo'),
                ),
                const Padding(
                  padding: EdgeInsets.only(left: 68, right: 18),
                  child: Divider(height: 1, color: Color(0xFFF0F0F0)),
                ),
                _SettingsRow(
                  icon: LucideIcons.mail,
                  title: '联系作者',
                  subtitle: '9929091@gmail.com',
                  onTap: () => _openExternal(
                    'mailto:9929091@gmail.com?subject=KeyGo%20Feedback',
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    ),
  );
}

class SearchConfigurationPage extends StatefulWidget {
  const SearchConfigurationPage({super.key, required this.platforms});
  final List<SearchPlatform> platforms;
  @override
  State<SearchConfigurationPage> createState() =>
      _SearchConfigurationPageState();
}

class _SearchConfigurationPageState extends State<SearchConfigurationPage> {
  late final List<SearchPlatform> _platforms = [...widget.platforms];

  Future<void> _addOrEdit({SearchPlatform? platform, int? index}) async {
    final item = await showModalBottomSheet<SearchPlatform>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => _AddPlatformSheet(platform: platform),
    );
    if (item == null) return;
    setState(() {
      if (index == null) {
        _platforms.add(item);
      } else {
        _platforms[index] = item;
      }
    });
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: Theme.of(context).colorScheme.surface,
    appBar: AppBar(
      backgroundColor: Theme.of(context).colorScheme.surface,
      surfaceTintColor: Colors.transparent,
      title: const Text('搜索配置', style: TextStyle(fontWeight: FontWeight.w800)),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, _platforms),
          child: const Text('完成'),
        ),
      ],
    ),
    body: ReorderableListView.builder(
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 28),
      itemCount: _platforms.length,
      buildDefaultDragHandles: false,
      onReorderItem: (oldIndex, newIndex) => setState(() {
        final item = _platforms.removeAt(oldIndex);
        _platforms.insert(newIndex, item);
      }),
      footer: Padding(
        padding: const EdgeInsets.only(top: 10),
        child: InkWell(
          borderRadius: BorderRadius.circular(18),
          onTap: _addOrEdit,
          child: Container(
            height: 68,
            decoration: BoxDecoration(
              color: Theme.of(context).colorScheme.surface,
              borderRadius: BorderRadius.circular(18),
              border: Border.all(
                color: Theme.of(context).colorScheme.outlineVariant,
              ),
            ),
            child: Row(
              children: [
                const SizedBox(width: 20),
                Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    color: Theme.of(
                      context,
                    ).colorScheme.surfaceContainerHighest,
                    shape: BoxShape.circle,
                  ),
                  child: Icon(
                    LucideIcons.plus,
                    size: 21,
                    color: Theme.of(context).colorScheme.onSurface,
                  ),
                ),
                const SizedBox(width: 14),
                Text(
                  '添加平台',
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                    color: Theme.of(context).colorScheme.onSurface,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
      itemBuilder: (context, index) {
        final platform = _platforms[index];
        return Card(
          key: ValueKey('${platform.packageName}-$index'),
          elevation: 0,
          color: Theme.of(context).colorScheme.surface,
          surfaceTintColor: Colors.transparent,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(18),
            side: BorderSide(
              color: Theme.of(context).colorScheme.outlineVariant,
            ),
          ),
          child: _PlatformTile(
            platform: platform,
            reorderIndex: index,
            onEnabledChanged: (isEnabled) => setState(
              () => _platforms[index] = platform.copyWith(isEnabled: isEnabled),
            ),
            editAction: () => _addOrEdit(platform: platform, index: index),
            deleteAction: () => setState(() => _platforms.removeAt(index)),
          ),
        );
      },
    ),
  );
}

class _ThemeChoice extends StatelessWidget {
  const _ThemeChoice({
    required this.icon,
    required this.label,
    required this.selected,
    required this.onTap,
  });
  final IconData icon;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Expanded(
    child: InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        height: 42,
        decoration: BoxDecoration(
          color: selected
              ? Theme.of(context).colorScheme.onSurface
              : Theme.of(context).colorScheme.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(12),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              icon,
              size: 16,
              color: selected
                  ? Theme.of(context).colorScheme.surface
                  : Theme.of(context).colorScheme.onSurfaceVariant,
            ),
            const SizedBox(width: 6),
            Text(
              label,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: selected
                    ? Theme.of(context).colorScheme.surface
                    : Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

class _SettingsCard extends StatelessWidget {
  const _SettingsCard({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      color: Theme.of(context).colorScheme.surface,
      borderRadius: BorderRadius.circular(16),
      border: Border.all(color: Theme.of(context).colorScheme.outlineVariant),
    ),
    child: child,
  );
}

class _SettingsRow extends StatelessWidget {
  const _SettingsRow({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });
  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => ListTile(
    minVerticalPadding: 11,
    contentPadding: const EdgeInsets.symmetric(horizontal: 16),
    leading: Container(
      width: 38,
      height: 38,
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surfaceContainerHighest,
        shape: BoxShape.circle,
      ),
      child: Icon(
        icon,
        size: 20,
        color: Theme.of(context).colorScheme.onSurface,
      ),
    ),
    title: Text(
      title,
      style: TextStyle(
        fontSize: 15,
        fontWeight: FontWeight.w700,
        color: Theme.of(context).colorScheme.onSurface,
      ),
    ),
    subtitle: Text(
      subtitle,
      style: TextStyle(
        fontSize: 12,
        color: Theme.of(context).colorScheme.onSurfaceVariant,
      ),
    ),
    trailing: Icon(
      LucideIcons.chevronRight,
      color: Theme.of(context).colorScheme.onSurfaceVariant,
      size: 19,
    ),
    onTap: onTap,
  );
}

extension on PlatformDisplayMode {
  String get label => switch (this) {
    PlatformDisplayMode.compact => '紧凑网格',
    PlatformDisplayMode.list => '动作列表（默认）',
  };
}

class _DisplayModeSheet extends StatelessWidget {
  const _DisplayModeSheet({required this.selected});
  final PlatformDisplayMode selected;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.fromLTRB(24, 12, 24, 30),
    decoration: BoxDecoration(
      color: Theme.of(context).colorScheme.surface,
      borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
    ),
    child: SafeArea(
      top: false,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Center(
            child: Container(
              width: 38,
              height: 4,
              decoration: BoxDecoration(
                color: Theme.of(context).colorScheme.outlineVariant,
                borderRadius: BorderRadius.circular(4),
              ),
            ),
          ),
          const SizedBox(height: 22),
          const Text(
            '平台展示方式',
            style: TextStyle(fontSize: 21, fontWeight: FontWeight.w800),
          ),
          const SizedBox(height: 6),
          Text(
            '选择输入关键词后平台的呈现方式',
            style: TextStyle(
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 18),
          Row(
            children: PlatformDisplayMode.values
                .map(
                  (mode) => Expanded(
                    child: Padding(
                      padding: EdgeInsets.only(
                        right: mode == PlatformDisplayMode.list ? 0 : 10,
                      ),
                      child: _ModePreview(
                        mode: mode,
                        selected: selected == mode,
                      ),
                    ),
                  ),
                )
                .toList(),
          ),
        ],
      ),
    ),
  );
}

class _ModePreview extends StatelessWidget {
  const _ModePreview({required this.mode, required this.selected});
  final PlatformDisplayMode mode;
  final bool selected;
  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return InkWell(
      borderRadius: BorderRadius.circular(18),
      onTap: () => Navigator.pop(context, mode),
      child: Container(
        height: 142,
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: colors.surfaceContainerHighest.withValues(alpha: .45),
          borderRadius: BorderRadius.circular(18),
          border: Border.all(
            color: selected ? colors.onSurface : colors.outlineVariant,
            width: selected ? 3 : 1,
          ),
        ),
        child: Column(
          children: [
            Expanded(child: _ModeSketch(mode: mode)),
            const SizedBox(height: 8),
            Text(
              mode == PlatformDisplayMode.compact ? '紧凑' : '列表',
              style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
              maxLines: 1,
            ),
          ],
        ),
      ),
    );
  }
}

class _ModeSketch extends StatelessWidget {
  const _ModeSketch({required this.mode});
  final PlatformDisplayMode mode;
  @override
  Widget build(BuildContext context) {
    final color = Theme.of(context).colorScheme.outlineVariant;
    if (mode == PlatformDisplayMode.list) {
      return Column(
        children: List.generate(
          3,
          (_) => Padding(
            padding: const EdgeInsets.only(bottom: 5),
            child: Container(
              height: 18,
              decoration: BoxDecoration(
                color: color,
                borderRadius: BorderRadius.circular(7),
              ),
            ),
          ),
        ),
      );
    }
    return GridView.builder(
      physics: const NeverScrollableScrollPhysics(),
      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 3,
        crossAxisSpacing: 4,
        mainAxisSpacing: 4,
      ),
      itemCount: 6,
      itemBuilder: (_, _) => Container(
        decoration: BoxDecoration(
          color: color,
          borderRadius: BorderRadius.circular(6),
        ),
      ),
    );
  }
}

class _AddPlatformSheet extends StatefulWidget {
  const _AddPlatformSheet({this.platform});
  final SearchPlatform? platform;
  @override
  State<_AddPlatformSheet> createState() => _AddPlatformSheetState();
}

class _AddPlatformSheetState extends State<_AddPlatformSheet> {
  late final _name = TextEditingController(text: widget.platform?.name ?? '');
  late final _package = TextEditingController(
    text: widget.platform?.packageName ?? '',
  );
  late final _link = TextEditingController(
    text: widget.platform?.deepLinkTemplate ?? '',
  );
  @override
  void dispose() {
    _name.dispose();
    _package.dispose();
    _link.dispose();
    super.dispose();
  }

  void _save() {
    final name = _name.text.trim();
    final package = _package.text.trim();
    final link = _link.text.trim();
    if (name.isEmpty || package.isEmpty || !link.contains('{keyword}')) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('请填写名称、包名，以及包含 {keyword} 的链接模板')),
      );
      return;
    }
    Navigator.pop(
      context,
      SearchPlatform(
        name: name,
        shortName: name[0],
        color: const Color(0xFF5B5B5B),
        packageName: package,
        deepLinkTemplate: link,
        isBuiltIn: false,
        isEnabled: widget.platform?.isEnabled ?? true,
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
    child: Container(
      padding: const EdgeInsets.fromLTRB(24, 14, 24, 28),
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surface,
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Center(
              child: Container(
                width: 38,
                height: 4,
                decoration: BoxDecoration(
                  color: const Color(0xFFD1D1D1),
                  borderRadius: BorderRadius.circular(4),
                ),
              ),
            ),
            const SizedBox(height: 20),
            Text(
              widget.platform == null ? '添加搜索平台' : '编辑搜索平台',
              style: TextStyle(fontSize: 21, fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 6),
            const Text(
              '图标将自动使用手机中已安装 App 的图标。',
              style: TextStyle(color: Color(0xFF777777)),
            ),
            const SizedBox(height: 18),
            TextField(
              controller: _name,
              decoration: const InputDecoration(labelText: 'App 名称，例如：高德地图'),
            ),
            TextField(
              controller: _package,
              decoration: const InputDecoration(
                labelText: 'Android 包名，例如：com.autonavi.minimap',
              ),
            ),
            TextField(
              controller: _link,
              keyboardType: TextInputType.url,
              decoration: const InputDecoration(
                labelText: '搜索链接模板',
                helperText: '用 {keyword} 代表用户输入的搜索词',
              ),
            ),
            const SizedBox(height: 20),
            SizedBox(
              width: double.infinity,
              child: FilledButton(onPressed: _save, child: const Text('添加平台')),
            ),
          ],
        ),
      ),
    ),
  );
}

class _EmptyState extends StatelessWidget {
  const _EmptyState();
  @override
  Widget build(BuildContext context) => Center(
    key: const ValueKey('empty'),
    child: Text(
      '聚焦搜索，告别无用信息流',
      style: TextStyle(
        color: Theme.of(context).colorScheme.onSurfaceVariant,
        fontSize: 22,
        fontWeight: FontWeight.w700,
        letterSpacing: -0.4,
      ),
    ),
  );
}

class _PlatformGrid extends StatelessWidget {
  const _PlatformGrid({
    required this.keyword,
    required this.platforms,
    required this.displayMode,
    required this.onSelected,
  });
  final String keyword;
  final List<SearchPlatform> platforms;
  final PlatformDisplayMode displayMode;
  final ValueChanged<SearchPlatform> onSelected;
  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return SizedBox.expand(
      child: LayoutBuilder(
        builder: (context, constraints) => SingleChildScrollView(
          key: const ValueKey('platforms-scroll'),
          physics: const BouncingScrollPhysics(),
          padding: EdgeInsets.fromLTRB(
            0,
            displayMode == PlatformDisplayMode.list ? 62 : 20,
            0,
            20,
          ),
          child: Transform.translate(
            offset: Offset(
              0,
              displayMode == PlatformDisplayMode.list ? -38 : 0,
            ),
            child: ConstrainedBox(
              constraints: BoxConstraints(
                minHeight: constraints.maxHeight - 40,
              ),
              child: Column(
                key: const ValueKey('platforms'),
                mainAxisAlignment: displayMode == PlatformDisplayMode.list
                    ? MainAxisAlignment.start
                    : MainAxisAlignment.center,
                children: [
                  if (displayMode != PlatformDisplayMode.list) ...[
                    Text(
                      '选择搜索平台',
                      style: Theme.of(context).textTheme.titleLarge?.copyWith(
                        color: colors.onSurface,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      '搜索 “$keyword”',
                      style: TextStyle(
                        color: colors.onSurfaceVariant,
                        fontSize: 15,
                      ),
                    ),
                  ],
                  SizedBox(
                    height: displayMode == PlatformDisplayMode.list ? 20 : 28,
                  ),
                  MediaQuery.withNoTextScaling(
                    child: displayMode == PlatformDisplayMode.list
                        ? _ActionListPanel(
                            platforms: platforms,
                            keyword: keyword,
                            onSelected: onSelected,
                          )
                        : GridView.builder(
                            shrinkWrap: true,
                            physics: const NeverScrollableScrollPhysics(),
                            gridDelegate:
                                SliverGridDelegateWithFixedCrossAxisCount(
                                  crossAxisCount: 5,
                                  mainAxisSpacing: 10,
                                  crossAxisSpacing: 8,
                                  childAspectRatio: .78,
                                ),
                            itemCount: platforms.length,
                            itemBuilder: (_, index) => _PlatformGridChoice(
                              platform: platforms[index],
                              compact:
                                  displayMode == PlatformDisplayMode.compact,
                              onTap: () => onSelected(platforms[index]),
                            ),
                          ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _PlatformGridChoice extends StatelessWidget {
  const _PlatformGridChoice({
    required this.platform,
    required this.compact,
    required this.onTap,
  });
  final SearchPlatform platform;
  final bool compact;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) {
    return InkWell(
      borderRadius: BorderRadius.circular(compact ? 18 : 20),
      onTap: onTap,
      child: _GlassPanel(
        radius: compact ? 18 : 20,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 8),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              _AppIcon(platform: platform, size: compact ? 42 : 48),
              const SizedBox(height: 6),
              SizedBox(
                height: 18,
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    platform.name,
                    maxLines: 1,
                    softWrap: false,
                    style: const TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _GlassPanel extends StatelessWidget {
  const _GlassPanel({required this.radius, required this.child});
  final double radius;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: (isDark ? Colors.black : Colors.white).withValues(
              alpha: isDark ? .22 : .32,
            ),
            borderRadius: BorderRadius.circular(radius),
            border: Border.all(
              color: Colors.white.withValues(alpha: isDark ? .16 : .72),
            ),
          ),
          child: child,
        ),
      ),
    );
  }
}

class _ActionListPanel extends StatelessWidget {
  const _ActionListPanel({
    required this.platforms,
    required this.keyword,
    required this.onSelected,
  });
  final List<SearchPlatform> platforms;
  final String keyword;
  final ValueChanged<SearchPlatform> onSelected;

  @override
  Widget build(BuildContext context) => Container(
    clipBehavior: Clip.antiAlias,
    decoration: BoxDecoration(
      color: Theme.of(context).colorScheme.surface,
      borderRadius: BorderRadius.circular(18),
      border: Border.all(color: Theme.of(context).colorScheme.outlineVariant),
    ),
    child: Column(
      children: [
        for (var index = 0; index < platforms.length; index++) ...[
          InkWell(
            onTap: () => onSelected(platforms[index]),
            child: SizedBox(
              height: 56,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Row(
                  children: [
                    _AppIcon(platform: platforms[index], size: 34),
                    const SizedBox(width: 13),
                    Expanded(
                      child: RichText(
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        text: TextSpan(
                          style: TextStyle(
                            color: Theme.of(context).colorScheme.onSurface,
                            fontSize: 14,
                          ),
                          children: [
                            const TextSpan(text: '用 '),
                            TextSpan(
                              text: platforms[index].name,
                              style: const TextStyle(
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                            const TextSpan(text: ' 搜索“'),
                            TextSpan(
                              text: keyword,
                              style: const TextStyle(
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                            const TextSpan(text: '”'),
                          ],
                        ),
                      ),
                    ),
                    Icon(
                      LucideIcons.chevronRight,
                      size: 17,
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                  ],
                ),
              ),
            ),
          ),
          if (index != platforms.length - 1)
            Padding(
              padding: EdgeInsets.only(left: 63, right: 16),
              child: Divider(
                height: 1,
                color: Theme.of(context).colorScheme.outlineVariant,
              ),
            ),
        ],
      ],
    ),
  );
}

class _PlatformTile extends StatelessWidget {
  const _PlatformTile({
    required this.platform,
    this.deleteAction,
    this.editAction,
    this.reorderIndex,
    this.onEnabledChanged,
  });
  final SearchPlatform platform;
  final VoidCallback? deleteAction;
  final VoidCallback? editAction;
  final int? reorderIndex;
  final ValueChanged<bool>? onEnabledChanged;
  @override
  Widget build(BuildContext context) => ListTile(
    contentPadding: const EdgeInsets.only(left: 18, right: 8),
    leading: _AppIcon(platform: platform, size: 42),
    title: Text(
      platform.name,
      maxLines: 1,
      softWrap: false,
      overflow: TextOverflow.ellipsis,
      style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
    ),
    onTap: editAction,
    trailing: deleteAction == null
        ? const Icon(Icons.lock_outline, size: 18, color: Color(0xFF999999))
        : Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (onEnabledChanged != null)
                SizedBox(
                  width: 42,
                  child: Transform.scale(
                    scale: .72,
                    child: Switch(
                      value: platform.isEnabled,
                      activeThumbColor: const Color(0xFFFFFFFF),
                      activeTrackColor: const Color(0xFF22C55E),
                      onChanged: onEnabledChanged,
                    ),
                  ),
                ),
              if (reorderIndex != null)
                ReorderableDragStartListener(
                  index: reorderIndex!,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 3),
                    child: Icon(
                      LucideIcons.gripVertical,
                      size: 20,
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
              PopupMenuButton<String>(
                tooltip: '更多操作',
                onSelected: (value) {
                  if (value == 'edit') editAction?.call();
                  if (value == 'delete') deleteAction?.call();
                },
                itemBuilder: (_) => const [
                  PopupMenuItem(value: 'edit', child: Text('编辑平台')),
                  PopupMenuItem(value: 'delete', child: Text('删除平台')),
                ],
                icon: const Icon(Icons.more_horiz_rounded),
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints.tightFor(
                  width: 36,
                  height: 36,
                ),
              ),
            ],
          ),
  );
}

class _AppIcon extends StatefulWidget {
  const _AppIcon({required this.platform, required this.size});
  final SearchPlatform platform;
  final double size;
  @override
  State<_AppIcon> createState() => _AppIconState();
}

class _AppIconState extends State<_AppIcon> {
  static const _channel = MethodChannel('aggregate_search/app_launcher');
  Uint8List? _bytes;
  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(covariant _AppIcon oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.platform.packageName != widget.platform.packageName) _load();
  }

  Future<void> _load() async {
    try {
      final data = await _channel.invokeListMethod<int>('getAppIcon', {
        'packageName': widget.platform.packageName,
      });
      if (mounted && data != null) {
        setState(() => _bytes = Uint8List.fromList(data));
      }
    } catch (_) {}
  }

  Widget _fallbackIcon() => Center(
    child: Text(
      widget.platform.shortName,
      style: TextStyle(
        color: Colors.white,
        fontSize: widget.size * .4,
        fontWeight: FontWeight.w800,
      ),
    ),
  );

  @override
  Widget build(BuildContext context) => Container(
    width: widget.size,
    height: widget.size,
    clipBehavior: Clip.antiAlias,
    decoration: BoxDecoration(
      color: Colors.white,
      shape: BoxShape.circle,
      border: Border.all(color: Colors.black.withValues(alpha: 0.06)),
    ),
    child: _bytes == null
        ? DecoratedBox(
            decoration: BoxDecoration(
              color: widget.platform.color,
              shape: BoxShape.circle,
            ),
            child: _fallbackIcon(),
          )
        : Padding(
            padding: EdgeInsets.all(widget.size * .10),
            child: Image.memory(
              _bytes!,
              fit: BoxFit.contain,
              errorBuilder: (_, _, _) => DecoratedBox(
                decoration: BoxDecoration(
                  color: widget.platform.color,
                  shape: BoxShape.circle,
                ),
                child: _fallbackIcon(),
              ),
            ),
          ),
  );
}
