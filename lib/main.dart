import 'dart:convert';
import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter_markdown/flutter_markdown.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shadcn_ui/shadcn_ui.dart' hide LucideIcons;

void main() => runApp(const SearchLauncherApp());

enum PlatformDisplayMode { compact, list }

enum AiWebMode { nativeWeb, backendSearch, modelOnly }

class AiSettings {
  const AiSettings({
    required this.enabled,
    required this.apiUrl,
    required this.model,
    required this.webMode,
    required this.systemPrompt,
  });

  static const defaults = AiSettings(
    enabled: false,
    apiUrl: 'https://api.openai.com/v1',
    model: '',
    webMode: AiWebMode.nativeWeb,
    systemPrompt: _defaultAiPrompt,
  );

  final bool enabled;
  final String apiUrl;
  final String model;
  final AiWebMode webMode;
  final String systemPrompt;

  AiSettings copyWith({
    bool? enabled,
    String? apiUrl,
    String? model,
    AiWebMode? webMode,
    String? systemPrompt,
  }) => AiSettings(
    enabled: enabled ?? this.enabled,
    apiUrl: apiUrl ?? this.apiUrl,
    model: model ?? this.model,
    webMode: webMode ?? this.webMode,
    systemPrompt: systemPrompt ?? this.systemPrompt,
  );
}

const _defaultAiPrompt = '''你是 KeyGo 的 AI 搜索助手。

先理解用户的真实意图，再给出简洁、清晰的结论。优先采用官方网站、原始文档和可信来源；不确定的信息必须明确说明，不要猜测。

如果当前模型或接口不具备联网能力，必须明确告诉用户“当前回答未进行实时网页搜索”。不要伪造来源、链接、引用或搜索过程。使用与用户相同的语言回答。''';

class AiSettingsStore {
  static const _keyName = 'ai_api_key';
  static const _enabledKey = 'ai_enabled';
  static const _urlKey = 'ai_api_url';
  static const _modelKey = 'ai_model';
  static const _webModeKey = 'ai_web_mode';
  static const _promptKey = 'ai_system_prompt';
  static const _secureStorage = FlutterSecureStorage();

  static Future<(AiSettings, String)> load() async {
    final prefs = await SharedPreferences.getInstance();
    final key = await _secureStorage.read(key: _keyName) ?? '';
    return (
      AiSettings(
        enabled: prefs.getBool(_enabledKey) ?? false,
        apiUrl: prefs.getString(_urlKey) ?? AiSettings.defaults.apiUrl,
        model: prefs.getString(_modelKey) ?? '',
        webMode: AiWebMode.nativeWeb,
        systemPrompt: prefs.getString(_promptKey) ?? _defaultAiPrompt,
      ),
      key,
    );
  }

  static Future<void> save(AiSettings settings, String apiKey) async {
    final prefs = await SharedPreferences.getInstance();
    await Future.wait([
      prefs.setBool(_enabledKey, settings.enabled),
      prefs.setString(_urlKey, settings.apiUrl),
      prefs.setString(_modelKey, settings.model),
      prefs.setString(_webModeKey, settings.webMode.name),
      prefs.setString(_promptKey, settings.systemPrompt),
      _secureStorage.write(key: _keyName, value: apiKey),
    ]);
  }

  static Future<void> deleteKey() => _secureStorage.delete(key: _keyName);
}

class AiClient {
  static String _endpoint(String apiUrl) {
    final normalized = apiUrl.trim().replaceFirst(RegExp(r'/+$'), '');
    if (normalized.endsWith('/chat/completions')) return normalized;
    return normalized.endsWith('/v1')
        ? '$normalized/chat/completions'
        : '$normalized/v1/chat/completions';
  }

  static String _modelsEndpoint(String apiUrl) {
    final normalized = apiUrl.trim().replaceFirst(RegExp(r'/+$'), '');
    final base = normalized.replaceFirst(RegExp(r'/chat/completions$'), '');
    return base.endsWith('/v1') ? '$base/models' : '$base/v1/models';
  }

  static String _serverError(http.Response response) {
    try {
      final payload = jsonDecode(response.body) as Map<String, dynamic>;
      final error = payload['error'];
      final message = error is Map<String, dynamic> ? error['message'] : null;
      if (message is String && message.trim().isNotEmpty) {
        return 'HTTP ${response.statusCode}：${message.trim()}';
      }
    } catch (_) {}
    return 'HTTP ${response.statusCode}';
  }

  static Future<List<String>> listModels(String apiUrl, String key) async {
    final response = await http
        .get(
          Uri.parse(_modelsEndpoint(apiUrl)),
          headers: {
            'Accept': 'application/json',
            'Authorization': 'Bearer $key',
          },
        )
        .timeout(const Duration(seconds: 20));
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw StateError(_serverError(response));
    }
    final payload = jsonDecode(response.body) as Map<String, dynamic>;
    final data = payload['data'] as List? ?? const [];
    return data
        .whereType<Map>()
        .map((item) => item['id'])
        .whereType<String>()
        .where((model) => model.trim().isNotEmpty)
        .toSet()
        .toList()
      ..sort();
  }

  static List<Map<String, String>> _messages(
    AiSettings settings,
    String question, {
    List<Map<String, String>> history = const [],
  }) {
    final now = DateTime.now().toIso8601String().split('T').first;
    final modeNote = switch (settings.webMode) {
      AiWebMode.nativeWeb => '联网状态：请求服务端的模型原生联网能力；若服务端未实际联网，必须如实说明。',
      AiWebMode.backendSearch => '联网状态：请求服务端自身提供的联网搜索能力；若未返回实时来源，必须如实说明。',
      AiWebMode.modelOnly => '联网状态：未启用实时网页搜索。',
    };
    return [
      {
        'role': 'system',
        'content': '${settings.systemPrompt}\n\n当前日期：$now\n$modeNote',
      },
      ...history,
      {'role': 'user', 'content': question},
    ];
  }

  static Future<void> test(AiSettings settings, String key) async {
    final response = await http
        .post(
          Uri.parse(_endpoint(settings.apiUrl)),
          headers: {
            'Content-Type': 'application/json',
            'Authorization': 'Bearer $key',
          },
          body: jsonEncode({
            'model': settings.model,
            'messages': _messages(settings, 'Reply with OK.'),
            'max_tokens': 8,
          }),
        )
        .timeout(const Duration(seconds: 20));
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw StateError(_serverError(response));
    }
  }

  static Stream<String> streamAnswer(
    AiSettings settings,
    String key,
    String question,
    List<Map<String, String>> history,
  ) async* {
    final client = http.Client();
    try {
      final request =
          http.Request('POST', Uri.parse(_endpoint(settings.apiUrl)))
            ..headers.addAll({
              'Content-Type': 'application/json',
              'Authorization': 'Bearer $key',
              'Accept': 'text/event-stream',
            })
            ..body = jsonEncode({
              'model': settings.model,
              'messages': _messages(settings, question, history: history),
              'stream': true,
            });
      final response = await client
          .send(request)
          .timeout(const Duration(seconds: 30));
      if (response.statusCode < 200 || response.statusCode >= 300) {
        final body = await response.stream.bytesToString();
        throw StateError(
          _serverError(http.Response(body, response.statusCode)),
        );
      }
      await for (final line
          in response.stream
              .transform(utf8.decoder)
              .transform(const LineSplitter())) {
        if (!line.startsWith('data:')) continue;
        final data = line.substring(5).trim();
        if (data == '[DONE]') break;
        try {
          final json = jsonDecode(data) as Map<String, dynamic>;
          final choices = json['choices'] as List?;
          final delta = choices?.isEmpty ?? true
              ? null
              : (choices!.first as Map<String, dynamic>)['delta']
                    as Map<String, dynamic>?;
          final content = delta?['content'];
          if (content is String && content.isNotEmpty) yield content;
        } catch (_) {
          // Ignore non-content SSE events without exposing configuration data.
        }
      }
    } finally {
      client.close();
    }
  }
}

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
  bool _aiMode = false;
  AiSettings _aiSettings = AiSettings.defaults;
  String _aiKey = '';
  String _aiAnswer = '';
  String? _aiError;
  bool _aiLoading = false;
  final List<Map<String, String>> _aiConversation = [];

  List<SearchPlatform> get _platforms =>
      _configuredPlatforms.where((platform) => platform.isEnabled).toList();

  @override
  void initState() {
    super.initState();
    _loadLocalData();
    _loadAiSettings();
    _requestFocusAndKeyboard();
    _controller.addListener(() {
      final value = _controller.text.trim();
      if (value != _keyword) setState(() => _keyword = value);
    });
  }

  Future<void> _loadAiSettings() async {
    final (settings, key) = await AiSettingsStore.load();
    if (mounted) {
      setState(() {
        _aiSettings = settings;
        _aiKey = key;
        if (!settings.enabled) {
          _aiMode = false;
          _aiAnswer = '';
          _aiError = null;
        }
      });
    }
  }

  Future<void> _runAiSearch() async {
    final question = _controller.text.trim();
    if (question.isEmpty || _aiLoading) return;
    if (!_aiSettings.enabled ||
        _aiSettings.model.trim().isEmpty ||
        _aiKey.isEmpty) {
      setState(() {
        _aiError = '请先在“设置 → AI 搜索”中启用并完成 API 配置。';
        _aiAnswer = '';
      });
      return;
    }
    await _saveSearch(question);
    if (!mounted) return;
    setState(() {
      _aiLoading = true;
      _aiAnswer = '';
      _aiError = null;
    });
    var completed = false;
    try {
      await for (final token in AiClient.streamAnswer(
        _aiSettings,
        _aiKey,
        question,
        List<Map<String, String>>.from(_aiConversation),
      )) {
        if (!mounted) return;
        setState(() => _aiAnswer += token);
      }
      completed = true;
    } catch (error) {
      if (mounted) setState(() => _aiError = 'AI 请求失败：$error');
    } finally {
      if (mounted) {
        setState(() {
          _aiLoading = false;
          if (completed && _aiAnswer.isNotEmpty) {
            _aiConversation.addAll([
              {'role': 'user', 'content': question},
              {'role': 'assistant', 'content': _aiAnswer},
            ]);
          }
        });
      }
    }
  }

  Future<void> _openAiSource() async {
    final markdownLink = RegExp(
      r'\[[^\]]+\]\((https?://[^\s)]+)',
    ).firstMatch(_aiAnswer);
    final plainLink = RegExp(r'https?://[^\s)\]，]+').firstMatch(_aiAnswer);
    final url = markdownLink?.group(1) ?? plainLink?.group(0);
    if (url == null) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('这条回答没有提供可打开的来源链接')));
      return;
    }
    await _openAiUrl(url);
  }

  Future<void> _openAiUrl(String url) async {
    try {
      final opened = await _channel.invokeMethod<bool>('openUri', {'uri': url});
      if (mounted && opened != true) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('无法打开此链接')));
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('打开链接失败')));
      }
    }
  }

  Future<void> _continueAiQuestion() async {
    _controller.clear();
    FocusScope.of(context).requestFocus(_focusNode);
    await Future<void>.delayed(const Duration(milliseconds: 160));
    if (!mounted) return;
    _focusNode.requestFocus();
    await SystemChannels.textInput.invokeMethod<void>('TextInput.show');
    await Future<void>.delayed(const Duration(milliseconds: 100));
    if (!mounted) return;
    await _channel.invokeMethod<void>('showKeyboard');
    if (mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('请输入追问内容，按键盘回车发送')));
    }
  }

  void _closeAiAnswer() => setState(() {
    _aiMode = false;
    _aiAnswer = '';
    _aiError = null;
    _aiConversation.clear();
  });

  void _startAiSearch() {
    if (_controller.text.trim().isEmpty) return;
    setState(() {
      _aiMode = true;
      _aiError = null;
      _aiAnswer = '';
      _aiConversation.clear();
    });
    _runAiSearch();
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
    await _loadAiSettings();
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
                        _aiMode
                            ? 'AI 搜索'
                            : _keyword.isEmpty
                            ? '专注于搜索'
                            : '搜索 “$_keyword”',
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
                child: _aiMode
                    ? _AiAnswerPanel(
                        answer: _aiAnswer,
                        error: _aiError,
                        isLoading: _aiLoading,
                        webMode: _aiSettings.webMode,
                        onContinue: _continueAiQuestion,
                        onCopy: () =>
                            Clipboard.setData(ClipboardData(text: _aiAnswer)),
                        onOpenSource: _openAiSource,
                        onOpenLink: _openAiUrl,
                        onClose: _closeAiAnswer,
                      )
                    : _keyword.isEmpty
                    ? const _EmptyState()
                    : _PlatformGrid(
                        keyword: _keyword,
                        platforms: _platforms,
                        displayMode: widget.displayMode,
                        onSelected: _open,
                        onAiSelected: _aiSettings.enabled
                            ? _startAiSearch
                            : null,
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
                        onSubmitted: (_) {
                          if (_aiMode) _runAiSearch();
                        },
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
                    const SizedBox(width: 6),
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

  Future<void> _openAiSettings() => Navigator.of(
    context,
  ).push(MaterialPageRoute(builder: (_) => const AiSettingsPage()));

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
            'AI',
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w600,
              color: Color(0xFF8A8A8F),
            ),
          ),
          const SizedBox(height: 8),
          _SettingsCard(
            child: _SettingsRow(
              icon: LucideIcons.sparkles,
              title: 'AI 搜索',
              subtitle: '配置 API、模型与联网方式',
              onTap: _openAiSettings,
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
    this.onAiSelected,
  });
  final String keyword;
  final List<SearchPlatform> platforms;
  final PlatformDisplayMode displayMode;
  final ValueChanged<SearchPlatform> onSelected;
  final VoidCallback? onAiSelected;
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
                            onAiSelected: onAiSelected,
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
                            itemCount:
                                platforms.length +
                                (onAiSelected == null ? 0 : 1),
                            itemBuilder: (_, index) {
                              if (onAiSelected != null && index == 0) {
                                return _AiGridChoice(onTap: onAiSelected!);
                              }
                              final platform =
                                  platforms[index -
                                      (onAiSelected == null ? 0 : 1)];
                              return _PlatformGridChoice(
                                platform: platform,
                                compact:
                                    displayMode == PlatformDisplayMode.compact,
                                onTap: () => onSelected(platform),
                              );
                            },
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

class _AiGridChoice extends StatelessWidget {
  const _AiGridChoice({required this.onTap});
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => InkWell(
    borderRadius: BorderRadius.circular(18),
    onTap: onTap,
    child: _GlassPanel(
      radius: 18,
      child: const Padding(
        padding: EdgeInsets.symmetric(horizontal: 4, vertical: 8),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(LucideIcons.sparkles, size: 34),
            SizedBox(height: 8),
            FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                'AI 回答',
                maxLines: 1,
                style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
              ),
            ),
          ],
        ),
      ),
    ),
  );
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
    this.onAiSelected,
  });
  final List<SearchPlatform> platforms;
  final String keyword;
  final ValueChanged<SearchPlatform> onSelected;
  final VoidCallback? onAiSelected;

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
        if (onAiSelected != null) ...[
          InkWell(
            onTap: onAiSelected,
            child: SizedBox(
              height: 56,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Row(
                  children: [
                    Container(
                      width: 34,
                      height: 34,
                      decoration: BoxDecoration(
                        color: Theme.of(
                          context,
                        ).colorScheme.surfaceContainerHighest,
                        shape: BoxShape.circle,
                      ),
                      child: const Icon(LucideIcons.sparkles, size: 17),
                    ),
                    const SizedBox(width: 13),
                    const Expanded(
                      child: Text(
                        '使用 AI 回答',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w800,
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
          Padding(
            padding: const EdgeInsets.only(left: 63, right: 16),
            child: Divider(
              height: 1,
              color: Theme.of(context).colorScheme.outlineVariant,
            ),
          ),
        ],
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

class AiSettingsPage extends StatefulWidget {
  const AiSettingsPage({super.key});

  @override
  State<AiSettingsPage> createState() => _AiSettingsPageState();
}

class _AiSettingsPageState extends State<AiSettingsPage> {
  AiSettings _settings = AiSettings.defaults;
  final _url = TextEditingController();
  final _key = TextEditingController();
  final _model = TextEditingController();
  final _prompt = TextEditingController();
  bool _loading = true;
  bool _testing = false;
  bool _loadingModels = false;
  bool _keyVisible = false;
  List<String> _availableModels = [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final (settings, key) = await AiSettingsStore.load();
    if (!mounted) return;
    setState(() {
      _settings = settings;
      _url.text = settings.apiUrl;
      _key.text = key;
      _model.text = settings.model;
      _prompt.text = settings.systemPrompt;
      _loading = false;
    });
  }

  AiSettings get _draft => _settings.copyWith(
    apiUrl: _url.text.trim(),
    model: _model.text.trim(),
    systemPrompt: _prompt.text.trim(),
  );

  Future<void> _save({bool close = false}) async {
    await AiSettingsStore.save(_draft, _key.text.trim());
    if (!mounted) return;
    if (close) {
      Navigator.pop(context);
      return;
    }
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(const SnackBar(content: Text('AI 配置已保存')));
  }

  Future<void> _deleteKey() async {
    await AiSettingsStore.deleteKey();
    _key.clear();
    if (mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('API Key 已从本机安全存储中删除')));
    }
  }

  Future<void> _test() async {
    final settings = _draft;
    if (settings.apiUrl.isEmpty ||
        settings.model.isEmpty ||
        _key.text.trim().isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('请填写 API URL、API Key 与模型名称')),
      );
      return;
    }
    setState(() => _testing = true);
    try {
      await AiClient.test(settings, _key.text.trim());
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('连接成功：接口与模型可用')));
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('连接失败：$error')));
      }
    } finally {
      if (mounted) setState(() => _testing = false);
    }
  }

  Future<void> _loadModels() async {
    if (_url.text.trim().isEmpty || _key.text.trim().isEmpty) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('请先填写 API URL 与 API Key')));
      return;
    }
    setState(() => _loadingModels = true);
    try {
      final models = await AiClient.listModels(
        _url.text.trim(),
        _key.text.trim(),
      );
      if (!mounted) return;
      setState(() => _availableModels = models);
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('已识别 ${models.length} 个可用模型')));
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('获取模型失败：$error')));
      }
    } finally {
      if (mounted) setState(() => _loadingModels = false);
    }
  }

  @override
  void dispose() {
    _url.dispose();
    _key.dispose();
    _model.dispose();
    _prompt.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: Theme.of(context).colorScheme.surface,
    appBar: AppBar(
      backgroundColor: Theme.of(context).colorScheme.surface,
      surfaceTintColor: Colors.transparent,
      title: const Text('AI 搜索', style: TextStyle(fontWeight: FontWeight.w800)),
    ),
    body: _loading
        ? const Center(child: CircularProgressIndicator())
        : ListView(
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 32),
            children: [
              _SettingsCard(
                child: SwitchListTile(
                  contentPadding: const EdgeInsets.symmetric(horizontal: 16),
                  value: _settings.enabled,
                  activeTrackColor: const Color(0xFF22C55E),
                  title: const Text(
                    '启用 AI 搜索',
                    style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
                  ),
                  subtitle: const Text(
                    '在首页搜索框中使用 AI 按钮',
                    style: TextStyle(fontSize: 12),
                  ),
                  onChanged: (value) => setState(
                    () => _settings = _settings.copyWith(enabled: value),
                  ),
                ),
              ),
              const SizedBox(height: 25),
              const Text(
                '接口配置',
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: Color(0xFF8A8A8F),
                ),
              ),
              const SizedBox(height: 8),
              _SettingsCard(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    children: [
                      const Align(
                        alignment: Alignment.centerLeft,
                        child: Text(
                          'API 类型',
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      const SizedBox(height: 8),
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 11,
                        ),
                        decoration: BoxDecoration(
                          color: Theme.of(
                            context,
                          ).colorScheme.surfaceContainerHighest,
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: const Text(
                          'OpenAI 兼容 · Chat Completions',
                          style: TextStyle(fontSize: 13),
                        ),
                      ),
                      const SizedBox(height: 14),
                      _AiField(
                        controller: _url,
                        label: 'API URL',
                        hint: 'https://api.openai.com/v1',
                        keyboardType: TextInputType.url,
                      ),
                      const SizedBox(height: 12),
                      _AiField(
                        controller: _key,
                        label: 'API Key',
                        hint: '仅保存在本机 Android Keystore',
                        obscure: !_keyVisible,
                        trailing: IconButton(
                          icon: Icon(
                            _keyVisible ? LucideIcons.eyeOff : LucideIcons.eye,
                            size: 18,
                          ),
                          onPressed: () =>
                              setState(() => _keyVisible = !_keyVisible),
                        ),
                      ),
                      const SizedBox(height: 12),
                      _AiField(
                        controller: _model,
                        label: '模型名称',
                        hint: '例如：gpt-4.1-mini',
                      ),
                      const SizedBox(height: 4),
                      Row(
                        children: [
                          TextButton.icon(
                            onPressed: _loadingModels ? null : _loadModels,
                            icon: _loadingModels
                                ? const SizedBox(
                                    width: 15,
                                    height: 15,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                    ),
                                  )
                                : const Icon(LucideIcons.refreshCw, size: 15),
                            label: Text(_loadingModels ? '正在识别…' : '获取可用模型'),
                          ),
                          if (_availableModels.isNotEmpty) ...[
                            const SizedBox(width: 4),
                            PopupMenuButton<String>(
                              tooltip: '选择模型',
                              onSelected: (model) =>
                                  setState(() => _model.text = model),
                              itemBuilder: (context) => _availableModels
                                  .map(
                                    (model) => PopupMenuItem(
                                      value: model,
                                      child: Text(model),
                                    ),
                                  )
                                  .toList(),
                              child: const Padding(
                                padding: EdgeInsets.symmetric(
                                  horizontal: 8,
                                  vertical: 8,
                                ),
                                child: Text(
                                  '快速选择',
                                  style: TextStyle(fontWeight: FontWeight.w700),
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                      const SizedBox(height: 8),
                      Align(
                        alignment: Alignment.centerRight,
                        child: TextButton(
                          onPressed: _deleteKey,
                          child: const Text('删除 Key'),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 25),
              const Text(
                '系统提示词',
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: Color(0xFF8A8A8F),
                ),
              ),
              const SizedBox(height: 8),
              _SettingsCard(
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: TextField(
                    controller: _prompt,
                    maxLines: 9,
                    minLines: 6,
                    decoration: const InputDecoration(
                      border: InputBorder.none,
                      isDense: true,
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 18),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: _testing ? null : _test,
                      child: Text(_testing ? '测试中…' : '测试连接'),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: FilledButton(
                      onPressed: () => _save(close: true),
                      child: const Text('保存配置'),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Text(
                'API Key 不会写入日志或 SharedPreferences；请求会直接发送到你配置的 API 服务。',
                style: TextStyle(
                  fontSize: 12,
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
  );
}

class _AiField extends StatelessWidget {
  const _AiField({
    required this.controller,
    required this.label,
    required this.hint,
    this.obscure = false,
    this.trailing,
    this.keyboardType,
  });
  final TextEditingController controller;
  final String label;
  final String hint;
  final bool obscure;
  final Widget? trailing;
  final TextInputType? keyboardType;

  @override
  Widget build(BuildContext context) => TextField(
    controller: controller,
    obscureText: obscure,
    keyboardType: keyboardType,
    decoration: InputDecoration(
      labelText: label,
      hintText: hint,
      suffixIcon: trailing,
    ),
  );
}

class _AiAnswerPanel extends StatelessWidget {
  const _AiAnswerPanel({
    required this.answer,
    required this.error,
    required this.isLoading,
    required this.webMode,
    required this.onContinue,
    required this.onCopy,
    required this.onOpenSource,
    required this.onOpenLink,
    required this.onClose,
  });
  final String answer;
  final String? error;
  final bool isLoading;
  final AiWebMode webMode;
  final VoidCallback onContinue;
  final VoidCallback onCopy;
  final VoidCallback onOpenSource;
  final ValueChanged<String> onOpenLink;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final status = switch (webMode) {
      AiWebMode.nativeWeb => '联网能力由 API 服务端决定',
      AiWebMode.backendSearch => '搜索能力由 API 服务端决定',
      AiWebMode.modelOnly => '本次回答未进行实时网页搜索',
    };
    if (answer.isEmpty && error == null && !isLoading) {
      return Center(
        child: Text(
          '输入问题后按搜索键开始 AI 搜索',
          style: TextStyle(
            color: Theme.of(context).colorScheme.onSurfaceVariant,
          ),
        ),
      );
    }
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(0, 24, 0, 18),
      child: _SettingsCard(
        child: Padding(
          padding: const EdgeInsets.all(18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Icon(LucideIcons.sparkles, size: 18),
                  const SizedBox(width: 8),
                  const Text(
                    'AI 回答',
                    style: TextStyle(fontWeight: FontWeight.w800),
                  ),
                  const Spacer(),
                  if (isLoading)
                    const SizedBox(
                      width: 14,
                      height: 14,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                  const SizedBox(width: 4),
                  IconButton(
                    tooltip: '关闭 AI 回答',
                    onPressed: onClose,
                    icon: const Icon(LucideIcons.x, size: 18),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Text(
                status,
                style: TextStyle(
                  fontSize: 12,
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
              const Divider(height: 24),
              if (error != null)
                Text(error!, style: const TextStyle(color: Color(0xFFD14343)))
              else
                answer.isEmpty
                    ? const Text('正在生成…', style: TextStyle(fontSize: 15))
                    : MarkdownBody(
                        data: answer,
                        onTapLink: (_, href, _) {
                          if (href != null) onOpenLink(href);
                        },
                        styleSheet:
                            MarkdownStyleSheet.fromTheme(
                              Theme.of(context),
                            ).copyWith(
                              p: const TextStyle(fontSize: 15, height: 1.6),
                              h1: const TextStyle(
                                fontSize: 23,
                                fontWeight: FontWeight.w800,
                              ),
                              h2: const TextStyle(
                                fontSize: 19,
                                fontWeight: FontWeight.w800,
                              ),
                              h3: const TextStyle(
                                fontSize: 17,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                      ),
              if (answer.isNotEmpty) ...[
                const SizedBox(height: 16),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    FilledButton.icon(
                      onPressed: onContinue,
                      icon: const Icon(LucideIcons.messageCircle, size: 16),
                      label: const Text('继续追问'),
                      style: FilledButton.styleFrom(
                        backgroundColor: const Color(0xFF2563EB),
                        foregroundColor: Colors.white,
                      ),
                    ),
                    FilledButton.icon(
                      onPressed: onCopy,
                      icon: const Icon(LucideIcons.copy, size: 16),
                      label: const Text('复制回答'),
                      style: FilledButton.styleFrom(
                        backgroundColor: const Color(0xFF2563EB),
                        foregroundColor: Colors.white,
                      ),
                    ),
                    FilledButton.icon(
                      onPressed: onOpenSource,
                      icon: const Icon(LucideIcons.externalLink, size: 16),
                      label: const Text('浏览来源'),
                      style: FilledButton.styleFrom(
                        backgroundColor: const Color(0xFF2563EB),
                        foregroundColor: Colors.white,
                      ),
                    ),
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
