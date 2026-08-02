import 'dart:convert';
import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shadcn_ui/shadcn_ui.dart' hide LucideIcons;

void main() => runApp(const SearchLauncherApp());

enum PlatformDisplayMode { compact, list }

class AiSettings {
  const AiSettings({
    required this.enabled,
    required this.apiUrl,
    required this.model,
    required this.systemPrompt,
  });

  static const defaults = AiSettings(
    enabled: false,
    apiUrl: 'https://api.openai.com/v1',
    model: '',
    systemPrompt: _defaultAiPrompt,
  );

  final bool enabled;
  final String apiUrl;
  final String model;
  final String systemPrompt;

  AiSettings copyWith({
    bool? enabled,
    String? apiUrl,
    String? model,
    String? systemPrompt,
  }) => AiSettings(
    enabled: enabled ?? this.enabled,
    apiUrl: apiUrl ?? this.apiUrl,
    model: model ?? this.model,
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
      prefs.setString(_promptKey, settings.systemPrompt),
      _secureStorage.write(key: _keyName, value: apiKey),
    ]);
  }

  static Future<void> deleteKey() => _secureStorage.delete(key: _keyName);
}

class AiClient {
  static String _responsesEndpoint(String apiUrl) {
    final normalized = apiUrl.trim().replaceFirst(RegExp(r'/+$'), '');
    final base = normalized.replaceFirst(
      RegExp(r'/(chat/completions|responses)$'),
      '',
    );
    return base.endsWith('/v1') ? '$base/responses' : '$base/v1/responses';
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

  static Future<void> test(AiSettings settings, String key) async {
    final response = await http
        .post(
          Uri.parse(_responsesEndpoint(settings.apiUrl)),
          headers: {
            'Content-Type': 'application/json',
            'Authorization': 'Bearer $key',
          },
          body: jsonEncode({
            'model': settings.model,
            'instructions': settings.systemPrompt,
            'input': '搜索 OpenAI 官方网站并只回复 OK。',
            'tools': [
              {'type': 'web_search'},
            ],
            'tool_choice': 'required',
            'max_output_tokens': 32,
          }),
        )
        .timeout(const Duration(seconds: 30));
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw StateError(
        '${_serverError(response)}；该接口或模型可能不支持 Responses API web_search',
      );
    }
  }
}

class AiRequestCancelled implements Exception {
  const AiRequestCancelled();
}

class AiRequest {
  final http.Client _client = http.Client();
  bool _cancelled = false;

  void cancel() {
    if (_cancelled) return;
    _cancelled = true;
    _client.close();
  }

  Stream<String> streamAnswer(
    AiSettings settings,
    String key,
    String question,
    List<Map<String, String>> history,
  ) async* {
    final now = DateTime.now().toIso8601String().split('T').first;
    final request =
        http.Request(
            'POST',
            Uri.parse(AiClient._responsesEndpoint(settings.apiUrl)),
          )
          ..headers.addAll({
            'Content-Type': 'application/json',
            'Authorization': 'Bearer $key',
            'Accept': 'text/event-stream',
          })
          ..body = jsonEncode({
            'model': settings.model,
            'instructions':
                '${settings.systemPrompt}\n\n当前日期：$now\n必须使用网页搜索并提供真实来源。',
            'input': [
              ...history,
              {'role': 'user', 'content': question},
            ],
            'tools': [
              {'type': 'web_search'},
            ],
            'tool_choice': 'required',
            'include': ['web_search_call.action.sources'],
            'stream': true,
          });

    try {
      final response = await _client
          .send(request)
          .timeout(const Duration(seconds: 30));
      if (response.statusCode < 200 || response.statusCode >= 300) {
        final body = await response.stream.bytesToString();
        throw StateError(
          '${AiClient._serverError(http.Response(body, response.statusCode))}；该接口或模型可能不支持 Responses API web_search',
        );
      }
      final sources = <String, String>{};
      await for (final line
          in response.stream
              .transform(utf8.decoder)
              .transform(const LineSplitter())) {
        if (_cancelled) throw const AiRequestCancelled();
        if (!line.startsWith('data:')) continue;
        final data = line.substring(5).trim();
        if (data == '[DONE]') break;
        try {
          final event = jsonDecode(data) as Map<String, dynamic>;
          if (event['type'] == 'response.output_text.delta') {
            final delta = event['delta'];
            if (delta is String && delta.isNotEmpty) yield delta;
          }
          if (event['type'] == 'response.completed') {
            _collectSources(event['response'], sources);
          }
        } catch (_) {
          // Ignore non-text SSE events without exposing configuration data.
        }
      }
      if (sources.isNotEmpty) {
        yield '\n\n### 来源\n${sources.entries.map((item) => '- [${_escapeTitle(item.value)}](${item.key})').join('\n')}';
      }
    } on AiRequestCancelled {
      rethrow;
    } catch (_) {
      if (_cancelled) throw const AiRequestCancelled();
      rethrow;
    } finally {
      _client.close();
    }
  }

  static String _escapeTitle(String title) =>
      title.replaceAll('[', '［').replaceAll(']', '］').replaceAll('\n', ' ');

  static void _collectSources(dynamic value, Map<String, String> sources) {
    if (value is List) {
      for (final item in value) {
        _collectSources(item, sources);
      }
      return;
    }
    if (value is! Map) return;
    final url = value['url'];
    if (url is String && Uri.tryParse(url)?.hasScheme == true) {
      final title = value['title'];
      sources[url] = title is String && title.trim().isNotEmpty
          ? title.trim()
          : Uri.parse(url).host;
    }
    for (final child in value.values) {
      _collectSources(child, sources);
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
            primary: Colors.black,
            onPrimary: Colors.white,
            primaryContainer: const Color(0xFFEDEDED),
            onPrimaryContainer: const Color(0xFF111111),
            secondary: const Color(0xFF555555),
            onSecondary: Colors.white,
            secondaryContainer: const Color(0xFFF2F2F2),
            onSecondaryContainer: const Color(0xFF1D1D1F),
            surface: Colors.white,
            surfaceContainerHighest: const Color(0xFFF2F2F2),
            outlineVariant: const Color(0xFFE9E9E9),
            onSurface: const Color(0xFF1D1D1F),
            onSurfaceVariant: const Color(0xFF777777),
          ),
      scaffoldBackgroundColor: Colors.white,
      canvasColor: Colors.white,
      dialogTheme: DialogThemeData(
        backgroundColor: Colors.white,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
      ),
      popupMenuTheme: PopupMenuThemeData(
        color: Colors.white,
        surfaceTintColor: Colors.transparent,
        elevation: 10,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
        textStyle: const TextStyle(
          color: Color(0xFF1D1D1F),
          fontSize: 14,
          fontWeight: FontWeight.w600,
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: Colors.black,
          foregroundColor: Colors.white,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
          ),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          foregroundColor: Colors.black,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: Colors.black,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
          ),
        ),
      ),
      progressIndicatorTheme: const ProgressIndicatorThemeData(
        color: Colors.black,
      ),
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
            seedColor: Colors.black,
            brightness: Brightness.dark,
          ).copyWith(
            primary: Colors.white,
            onPrimary: Colors.black,
            primaryContainer: const Color(0xFF343438),
            onPrimaryContainer: Colors.white,
            secondary: const Color(0xFFB7B7BE),
            onSecondary: Colors.black,
            secondaryContainer: const Color(0xFF29292D),
            onSecondaryContainer: const Color(0xFFF5F5F6),
            surface: const Color(0xFF161618),
            surfaceContainerHighest: const Color(0xFF29292D),
            outlineVariant: const Color(0xFF3A3A40),
            onSurface: const Color(0xFFF5F5F6),
            onSurfaceVariant: const Color(0xFFB7B7BE),
          ),
      scaffoldBackgroundColor: const Color(0xFF141414),
      canvasColor: const Color(0xFF141414),
      dialogTheme: DialogThemeData(
        backgroundColor: const Color(0xFF1B1B1E),
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
      ),
      popupMenuTheme: PopupMenuThemeData(
        color: const Color(0xFF202023),
        surfaceTintColor: Colors.transparent,
        elevation: 10,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
        textStyle: const TextStyle(
          color: Color(0xFFF5F5F6),
          fontSize: 14,
          fontWeight: FontWeight.w600,
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: Colors.white,
          foregroundColor: Colors.black,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
          ),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          foregroundColor: Colors.white,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: Colors.white,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
          ),
        ),
      ),
      progressIndicatorTheme: const ProgressIndicatorThemeData(
        color: Colors.white,
      ),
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
    this.fallbackDeepLinkTemplates = const [],
    this.targetActivity,
    this.intentExtras = const {},
    this.intentAction = 'android.intent.action.VIEW',
    this.mimeType,
    this.fallbackPolicy = 'home',
    this.isBuiltIn = true,
    this.isEnabled = true,
  });

  final String name;
  final String shortName;
  final Color color;
  final String packageName;
  final String deepLinkTemplate;
  final List<String> fallbackDeepLinkTemplates;

  /// Optional fully-qualified Android Activity used by the action router.
  final String? targetActivity;

  /// Extra values sent with the Intent. Supports the `{keyword}` placeholder.
  final Map<String, String> intentExtras;
  final String intentAction;
  final String? mimeType;

  /// What to do after all routes fail. Currently `home` is the safe default.
  final String fallbackPolicy;
  final bool isBuiltIn;
  final bool isEnabled;

  SearchPlatform copyWith({bool? isEnabled}) => SearchPlatform(
    name: name,
    shortName: shortName,
    color: color,
    packageName: packageName,
    deepLinkTemplate: deepLinkTemplate,
    fallbackDeepLinkTemplates: fallbackDeepLinkTemplates,
    targetActivity: targetActivity,
    intentExtras: intentExtras,
    intentAction: intentAction,
    mimeType: mimeType,
    fallbackPolicy: fallbackPolicy,
    isBuiltIn: isBuiltIn,
    isEnabled: isEnabled ?? this.isEnabled,
  );

  String buildDeepLink(String keyword) => deepLinkTemplate.replaceAll(
    '{keyword}',
    Uri.encodeQueryComponent(keyword),
  );

  List<String> buildDeepLinks(String keyword) =>
      [deepLinkTemplate, ...fallbackDeepLinkTemplates]
          .map(
            (template) => template.replaceAll(
              '{keyword}',
              Uri.encodeQueryComponent(keyword),
            ),
          )
          .toList();

  Map<String, String> buildIntentExtras(String keyword) => intentExtras.map(
    (key, value) => MapEntry(
      key,
      value.replaceAll('{keyword}', Uri.encodeQueryComponent(keyword)),
    ),
  );

  Map<String, dynamic> toJson() => {
    'name': name,
    'shortName': shortName,
    'color': color.toARGB32(),
    'packageName': packageName,
    'deepLinkTemplate': deepLinkTemplate,
    'fallbackDeepLinkTemplates': fallbackDeepLinkTemplates,
    'targetActivity': targetActivity,
    'intentExtras': intentExtras,
    'intentAction': intentAction,
    'mimeType': mimeType,
    'fallbackPolicy': fallbackPolicy,
    'isBuiltIn': isBuiltIn,
    'isEnabled': isEnabled,
  };

  factory SearchPlatform.fromJson(Map<String, dynamic> json) => SearchPlatform(
    name: json['name'] as String,
    shortName: json['shortName'] as String? ?? (json['name'] as String)[0],
    color: Color(json['color'] as int? ?? 0xFF555555),
    packageName: json['packageName'] as String,
    deepLinkTemplate: json['deepLinkTemplate'] as String,
    fallbackDeepLinkTemplates:
        (json['fallbackDeepLinkTemplates'] as List?)?.cast<String>() ??
        const [],
    targetActivity: json['targetActivity'] as String?,
    intentExtras:
        (json['intentExtras'] as Map?)?.map(
          (key, value) => MapEntry(key.toString(), value.toString()),
        ) ??
        const {},
    intentAction:
        json['intentAction'] as String? ?? 'android.intent.action.VIEW',
    mimeType: json['mimeType'] as String?,
    fallbackPolicy: json['fallbackPolicy'] as String? ?? 'home',
    isBuiltIn: json['isBuiltIn'] as bool? ?? false,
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
    // The /search path is important: the taobao:// variant is handled by
    // BrowserActivity, while this HTTP App Link is routed through Taobao's
    // native search flow when package-targeted.
    deepLinkTemplate: 'http://s.taobao.com/search?q={keyword}',
    fallbackDeepLinkTemplates: ['taobao://s.taobao.com?q={keyword}'],
    targetActivity: 'com.taobao.browser.BrowserActivity',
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
    name: '高德地图',
    shortName: '高',
    color: Color(0xFF1677FF),
    packageName: 'com.autonavi.minimap',
    deepLinkTemplate:
        'androidamap://poi?sourceApplication=KeyGo&keywords={keyword}&dev=0',
    fallbackDeepLinkTemplates: [
      'https://uri.amap.com/search?keyword={keyword}&view=list&src=keygo&callnative=1',
    ],
    isEnabled: false,
  ),
  SearchPlatform(
    name: '大众点评',
    shortName: '点',
    color: Color(0xFFFF6633),
    packageName: 'com.dianping.v1',
    deepLinkTemplate: 'dianping://shoplist?keyword={keyword}',
    targetActivity: 'com.sankuai.meituan.router.ArbiterLoadingActivity',
    isEnabled: true,
  ),
  SearchPlatform(
    name: '知乎',
    shortName: '知',
    color: Color(0xFF056DE8),
    packageName: 'com.zhihu.android',
    deepLinkTemplate: 'zhihu://search?q={keyword}',
    fallbackDeepLinkTemplates: ['https://www.zhihu.com/search?q={keyword}'],
    isEnabled: false,
  ),
  SearchPlatform(
    name: '闲鱼',
    shortName: '闲',
    color: Color(0xFFFFD900),
    packageName: 'com.taobao.idlefish',
    deepLinkTemplate:
        'fleamarket://idle_search?flutter=true&flutter_animated=false&initSubPageTag=searchResult&searchReqFromPage=keygo&keyword={keyword}',
    fallbackDeepLinkTemplates: [
      'https://s.2.taobao.com/list/list.htm?q={keyword}',
    ],
    isEnabled: true,
  ),
  SearchPlatform(
    name: '快手',
    shortName: '快',
    color: Color(0xFFFF5000),
    packageName: 'com.smile.gifmaker',
    deepLinkTemplate: 'kwai://search?keyword={keyword}',
    isEnabled: false,
  ),
  SearchPlatform(
    name: '百度',
    shortName: '百',
    color: Color(0xFF2932E1),
    packageName: 'com.baidu.searchbox',
    deepLinkTemplate: 'baiduboxapp://search?word={keyword}',
    fallbackDeepLinkTemplates: [
      'baiduboxapp://search?query={keyword}',
      'https://m.baidu.com/s?word={keyword}',
    ],
    isEnabled: false,
  ),
  SearchPlatform(
    name: '豆瓣',
    shortName: '豆',
    color: Color(0xFF2E963D),
    packageName: 'com.douban.frodo',
    deepLinkTemplate: 'douban://douban.com/search/result?t=all&q={keyword}',
    fallbackDeepLinkTemplates: ['https://m.douban.com/search/?query={keyword}'],
    isEnabled: false,
  ),
  SearchPlatform(
    name: '什么值得买',
    shortName: '值',
    color: Color(0xFFE62828),
    packageName: 'com.smzdm.client.android',
    deepLinkTemplate: 'smzdm://search?keyword={keyword}',
    fallbackDeepLinkTemplates: ['https://search.smzdm.com/?c=home&s={keyword}'],
    isEnabled: false,
  ),
  SearchPlatform(
    name: '携程',
    shortName: '携',
    color: Color(0xFF1677D2),
    packageName: 'ctrip.android.view',
    deepLinkTemplate:
        'ctrip://wireless/search_inquire?jumpHome=0&usewendao=0&sourcefrom=keygo&keyword={keyword}',
    fallbackDeepLinkTemplates: [
      'ctrip://wireless/rn_search/main.js?CRNModuleName=CtripApp&CRNType=1&sourceFrom=keygo&keyword={keyword}',
    ],
    isEnabled: false,
  ),
  SearchPlatform(
    name: '网易云音乐',
    shortName: '云',
    color: Color(0xFFE60026),
    packageName: 'com.netease.cloudmusic',
    deepLinkTemplate: 'orpheus://search?keyword={keyword}',
    fallbackDeepLinkTemplates: [
      'https://music.163.com/#/search/m/?s={keyword}',
    ],
    isEnabled: false,
  ),
  SearchPlatform(
    name: '豆包',
    shortName: '豆',
    color: Color(0xFF5B5FEF),
    packageName: 'com.larus.nova',
    deepLinkTemplate: 'doubao://search?query={keyword}',
    fallbackDeepLinkTemplates: ['https://www.doubao.com/search?q={keyword}'],
    targetActivity: 'com.larus.home.impl.OuterShareDeliverActivity',
    intentAction: 'android.intent.action.SEND',
    mimeType: 'text/plain',
    intentExtras: {'android.intent.extra.TEXT': '{keyword}'},
  ),
  SearchPlatform(
    name: '淘宝闪购',
    shortName: '饿',
    color: Color(0xFF00A0E9),
    packageName: 'me.ele',
    deepLinkTemplate: 'eleme://search?keyword={keyword}',
    fallbackDeepLinkTemplates: ['https://h5.ele.me/search/?keyword={keyword}'],
  ),
  SearchPlatform(
    name: 'ChatGPT',
    shortName: 'G',
    color: Color(0xFF111111),
    packageName: 'com.openai.chatgpt',
    deepLinkTemplate: 'chatgpt://new-chat?prompt={keyword}',
    targetActivity: 'com.openai.chatgpt.MainActivity',
    intentAction: 'android.intent.action.PROCESS_TEXT',
    mimeType: 'text/plain',
    intentExtras: {'android.intent.extra.PROCESS_TEXT': '{keyword}'},
    isEnabled: false,
  ),
];

const _preferredPlatformOrder = [
  '小红书',
  '抖音',
  'B站',
  '微博',
  '美团',
  '淘宝闪购',
  '大众点评',
  '京东',
  '淘宝',
  '拼多多',
  '闲鱼',
  '高德地图',
  '携程',
];

List<SearchPlatform> _sortPlatforms(List<SearchPlatform> platforms) {
  final ranks = {
    for (var index = 0; index < _preferredPlatformOrder.length; index++)
      _preferredPlatformOrder[index]: index,
  };
  final indexed = platforms.indexed.toList();
  indexed.sort((a, b) {
    final rankA = ranks[a.$2.name] ?? _preferredPlatformOrder.length;
    final rankB = ranks[b.$2.name] ?? _preferredPlatformOrder.length;
    return rankA == rankB ? a.$1.compareTo(b.$1) : rankA.compareTo(rankB);
  });
  return indexed.map((entry) => entry.$2).toList();
}

const _additionalBuiltInPackages = <String>{
  'com.openai.chatgpt',
  'com.taobao.taobao',
  'com.autonavi.minimap',
  'com.dianping.v1',
  'com.zhihu.android',
  'com.taobao.idlefish',
  'com.smile.gifmaker',
  'com.baidu.searchbox',
  'com.douban.frodo',
  'com.smzdm.client.android',
  'ctrip.android.view',
  'com.netease.cloudmusic',
  'com.sankuai.meituan',
  'com.larus.nova',
  'me.ele',
};
const _platformCatalogVersion = 12;

class SearchProfile {
  const SearchProfile({
    required this.id,
    required this.name,
    required this.platforms,
  });

  final String id;
  final String name;
  final List<SearchPlatform> platforms;

  SearchProfile copyWith({String? name, List<SearchPlatform>? platforms}) =>
      SearchProfile(
        id: id,
        name: name ?? this.name,
        platforms: platforms ?? this.platforms,
      );

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'platforms': platforms.map((item) => item.toJson()).toList(),
  };

  factory SearchProfile.fromJson(Map<String, dynamic> json) => SearchProfile(
    id: json['id'] as String,
    name: json['name'] as String,
    platforms: (json['platforms'] as List)
        .map((item) => SearchPlatform.fromJson(item as Map<String, dynamic>))
        .toList(),
  );
}

class SearchProfilesResult {
  const SearchProfilesResult({
    required this.profiles,
    required this.activeProfileId,
  });
  final List<SearchProfile> profiles;
  final String activeProfileId;
}

List<SearchProfile> _initialProfiles(List<SearchPlatform> platforms) {
  List<SearchPlatform> matching(Set<String> packages) =>
      platforms.where((item) => packages.contains(item.packageName)).toList();

  return [
    SearchProfile(id: 'all', name: '全部', platforms: _sortPlatforms(platforms)),
    SearchProfile(
      id: 'content',
      name: '内容',
      platforms: matching({
        'com.xingin.xhs',
        'tv.danmaku.bili',
        'com.ss.android.ugc.aweme',
        'com.sina.weibo',
        'com.zhihu.android',
        'com.smile.gifmaker',
        'com.baidu.searchbox',
        'com.douban.frodo',
        'com.netease.cloudmusic',
      }),
    ),
    SearchProfile(
      id: 'shopping',
      name: '购物',
      platforms: matching({
        'com.taobao.taobao',
        'com.jingdong.app.mall',
        'com.xunmeng.pinduoduo',
        'com.taobao.idlefish',
        'com.smzdm.client.android',
      }),
    ),
    SearchProfile(
      id: 'local',
      name: '本地生活',
      platforms: matching({
        'com.sankuai.meituan',
        'com.autonavi.minimap',
        'com.dianping.v1',
        'ctrip.android.view',
      }),
    ),
  ];
}

SearchProfile _mergeAdditionalBuiltIns(SearchProfile profile) {
  final allowedPackages = switch (profile.id) {
    'all' => _additionalBuiltInPackages,
    'content' => const {
      'com.zhihu.android',
      'com.smile.gifmaker',
      'com.baidu.searchbox',
      'com.douban.frodo',
      'com.netease.cloudmusic',
      'com.larus.nova',
    },
    'shopping' => const {
      'com.taobao.taobao',
      'com.taobao.idlefish',
      'com.smzdm.client.android',
    },
    'local' => const {
      'com.autonavi.minimap',
      'com.dianping.v1',
      'ctrip.android.view',
      'me.ele',
    },
    _ => const <String>{},
  };
  if (allowedPackages.isEmpty) return profile;

  String platformKey(SearchPlatform platform) =>
      '${platform.packageName}|${platform.deepLinkTemplate}';

  bool isRemovedBuiltIn(SearchPlatform platform) =>
      platform.isBuiltIn &&
      platform.packageName == 'com.sankuai.meituan' &&
      platform.name == '美团外卖';

  final refreshedPlatforms = profile.platforms
      .where((platform) {
        return !isRemovedBuiltIn(platform);
      })
      .map((platform) {
        if (!allowedPackages.contains(platform.packageName)) return platform;
        // Match the exact route first. For built-in routes that have been
        // corrected (notably Taobao), also match by package + display name so an
        // older saved route is upgraded in place instead of leaving a duplicate.
        final currentDefault =
            _defaultPlatforms
                .where((item) => platformKey(item) == platformKey(platform))
                .firstOrNull ??
            _defaultPlatforms
                .where(
                  (item) =>
                      item.packageName == platform.packageName &&
                      (item.name == platform.name ||
                          (platform.packageName == 'me.ele' &&
                              platform.name == '饿了么')),
                )
                .firstOrNull;
        return currentDefault?.copyWith(isEnabled: platform.isEnabled) ??
            platform;
      })
      .toList();
  final orderedPlatforms = _sortPlatforms(refreshedPlatforms);
  final existingPackages = orderedPlatforms.map(platformKey).toSet();
  final additions = _defaultPlatforms.where(
    (platform) =>
        allowedPackages.contains(platform.packageName) &&
        !existingPackages.contains(platformKey(platform)),
  );
  if (additions.isEmpty) {
    return profile.copyWith(platforms: orderedPlatforms);
  }

  final chatGpt = orderedPlatforms
      .where((platform) => platform.packageName == 'com.openai.chatgpt')
      .toList();
  return profile.copyWith(
    platforms: _sortPlatforms([
      ...orderedPlatforms.where(
        (platform) => platform.packageName != 'com.openai.chatgpt',
      ),
      ...additions,
      ...chatGpt,
    ]),
  );
}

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
  List<SearchProfile> _profiles = _initialProfiles(_defaultPlatforms);
  String _activeProfileId = 'all';
  bool _opening = false;
  bool _aiMode = false;
  AiSettings _aiSettings = AiSettings.defaults;
  String _aiKey = '';
  String _aiAnswer = '';
  String? _aiError;
  bool _aiLoading = false;
  AiRequest? _aiRequest;
  final List<Map<String, String>> _aiConversation = [];

  SearchProfile get _activeProfile => _profiles.firstWhere(
    (profile) => profile.id == _activeProfileId,
    orElse: () => _profiles.first,
  );

  List<SearchPlatform> get _platforms =>
      _activeProfile.platforms.where((platform) => platform.isEnabled).toList();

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
    _controller.clear();
    var completed = false;
    final request = AiRequest();
    _aiRequest = request;
    try {
      await for (final token in request.streamAnswer(
        _aiSettings,
        _aiKey,
        question,
        List<Map<String, String>>.from(_aiConversation),
      )) {
        if (!mounted || _aiRequest != request) return;
        setState(() => _aiAnswer += token);
      }
      completed = true;
    } on AiRequestCancelled {
      // The user explicitly stopped or closed this request.
    } catch (error) {
      if (mounted && _aiRequest == request) {
        setState(() => _aiError = 'AI 请求失败：$error');
      }
    } finally {
      if (mounted && _aiRequest == request) {
        setState(() {
          _aiLoading = false;
          _aiRequest = null;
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

  void _stopAiRequest() {
    _aiRequest?.cancel();
    _aiRequest = null;
    if (mounted) setState(() => _aiLoading = false);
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

  void _closeAiAnswer() {
    _stopAiRequest();
    setState(() {
      _aiMode = false;
      _aiAnswer = '';
      _aiError = null;
      _aiConversation.clear();
    });
  }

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
    _aiRequest?.cancel();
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
      final profilesRaw = prefs.getString('search_profiles_v1');
      final needsCatalogMigration =
          (prefs.getInt('platform_catalog_version') ?? 0) <
          _platformCatalogVersion;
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
      final catalogPlatforms = loadedPlatforms.where((platform) {
        return !(platform.isBuiltIn &&
            platform.packageName == 'com.sankuai.meituan' &&
            platform.name == '美团外卖');
      }).toList();
      final migratedPlatforms = needsCatalogMigration
          ? catalogPlatforms.map((platform) {
              final builtIn = _defaultPlatforms
                  .where(
                    (item) =>
                        item.packageName == platform.packageName &&
                        (item.name == platform.name ||
                            (platform.packageName == 'me.ele' &&
                                platform.name == '饿了么')),
                  )
                  .firstOrNull;
              return builtIn?.copyWith(isEnabled: platform.isEnabled) ??
                  platform;
            }).toList()
          : catalogPlatforms;
      final chatGpt = migratedPlatforms
          .where((platform) => platform.packageName == 'com.openai.chatgpt')
          .firstOrNull;
      final platforms = [
        ...migratedPlatforms.where(
          (platform) => platform.packageName != 'com.openai.chatgpt',
        ),
        chatGpt ?? _defaultPlatforms.last,
      ];
      final decodedProfiles =
          (profilesRaw == null
                  ? _initialProfiles(platforms)
                  : (jsonDecode(profilesRaw) as List)
                        .map(
                          (item) => SearchProfile.fromJson(
                            item as Map<String, dynamic>,
                          ),
                        )
                        .toList())
              .map(
                (profile) => needsCatalogMigration
                    ? _mergeAdditionalBuiltIns(profile)
                    : profile,
              )
              .where((profile) => profile.platforms.isNotEmpty)
              .toList();
      final profiles = decodedProfiles.isEmpty
          ? _initialProfiles(platforms)
          : decodedProfiles;
      final savedActive = prefs.getString('active_search_profile');
      final active = profiles.any((profile) => profile.id == savedActive)
          ? savedActive!
          : profiles.first.id;
      if (needsCatalogMigration) {
        await prefs.setString(
          'search_profiles_v1',
          jsonEncode(profiles.map((profile) => profile.toJson()).toList()),
        );
        await prefs.setInt('platform_catalog_version', _platformCatalogVersion);
      }
      if (mounted) {
        setState(() {
          _history = prefs.getStringList('search_history') ?? [];
          _profiles = profiles;
          _activeProfileId = active;
        });
      }
    } catch (_) {}
  }

  Future<void> _persistProfiles() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      'search_profiles_v1',
      jsonEncode(_profiles.map((profile) => profile.toJson()).toList()),
    );
    await prefs.setString('active_search_profile', _activeProfileId);
    await prefs.remove('search_platforms');
    await prefs.remove('custom_platforms');
  }

  Future<void> _selectProfile(String profileId) async {
    if (!_profiles.any((profile) => profile.id == profileId)) return;
    setState(() => _activeProfileId = profileId);
    await _persistProfiles();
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
        'deepLinks': platform.buildDeepLinks(_keyword),
        'targetActivity': platform.targetActivity,
        'intentExtras': platform.buildIntentExtras(_keyword),
        'intentAction': platform.intentAction,
        'mimeType': platform.mimeType,
        'fallbackPolicy': platform.fallbackPolicy,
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
    FocusScope.of(context).unfocus();
    await SystemChannels.textInput.invokeMethod<void>('TextInput.hide');
    if (!mounted) return;
    final updated = await Navigator.of(context).push<SearchProfilesResult>(
      MaterialPageRoute(
        builder: (_) => SettingsPage(
          profiles: _profiles,
          activeProfileId: _activeProfileId,
          themeMode: widget.themeMode,
          displayMode: widget.displayMode,
          onThemeChanged: widget.onThemeChanged,
          onDisplayModeChanged: widget.onDisplayModeChanged,
        ),
      ),
    );
    if (updated != null && mounted) {
      setState(() {
        _profiles = updated.profiles;
        _activeProfileId = updated.activeProfileId;
      });
      await _persistProfiles();
    }
    await _loadAiSettings();
    _requestFocusAndKeyboard();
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
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      PopupMenuButton<String>(
                        tooltip: '切换搜索配置',
                        onSelected: _selectProfile,
                        itemBuilder: (_) => _profiles
                            .map(
                              (profile) => PopupMenuItem(
                                value: profile.id,
                                child: Row(
                                  children: [
                                    if (profile.id == _activeProfileId)
                                      const Padding(
                                        padding: EdgeInsets.only(right: 8),
                                        child: Icon(
                                          LucideIcons.check,
                                          size: 16,
                                        ),
                                      ),
                                    Text(profile.name),
                                  ],
                                ),
                              ),
                            )
                            .toList(),
                        child: Container(
                          height: 38,
                          constraints: const BoxConstraints(maxWidth: 96),
                          padding: const EdgeInsets.symmetric(horizontal: 12),
                          decoration: BoxDecoration(
                            color: colors.surfaceContainerHighest,
                            borderRadius: BorderRadius.circular(19),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Flexible(
                                child: Text(
                                  _activeProfile.name,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 4),
                              const Icon(LucideIcons.chevronDown, size: 14),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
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
                ],
              ),
              Expanded(
                child: _aiMode
                    ? _AiAnswerPanel(
                        answer: _aiAnswer,
                        error: _aiError,
                        isLoading: _aiLoading,
                        onCopy: () =>
                            Clipboard.setData(ClipboardData(text: _aiAnswer)),
                        onOpenLink: _openAiUrl,
                        onClose: _closeAiAnswer,
                        onStop: _stopAiRequest,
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
    required this.profiles,
    required this.activeProfileId,
    required this.themeMode,
    required this.displayMode,
    required this.onThemeChanged,
    required this.onDisplayModeChanged,
  });
  final List<SearchProfile> profiles;
  final String activeProfileId;
  final ThemeMode themeMode;
  final PlatformDisplayMode displayMode;
  final ValueChanged<ThemeMode> onThemeChanged;
  final ValueChanged<PlatformDisplayMode> onDisplayModeChanged;
  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  static const _channel = MethodChannel('aggregate_search/app_launcher');
  late List<SearchProfile> _profiles = [...widget.profiles];
  late String _activeProfileId = widget.activeProfileId;
  late ThemeMode _selectedTheme = widget.themeMode;
  late PlatformDisplayMode _selectedDisplayMode = widget.displayMode;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _hideKeyboard());
  }

  Future<void> _hideKeyboard() async {
    FocusManager.instance.primaryFocus?.unfocus();
    await SystemChannels.textInput.invokeMethod<void>('TextInput.hide');
  }

  void _setTheme(ThemeMode mode) {
    setState(() => _selectedTheme = mode);
    widget.onThemeChanged(mode);
  }

  Future<void> _openSearchConfig() async {
    await _hideKeyboard();
    if (!mounted) return;
    final result = await Navigator.of(context).push<SearchProfilesResult>(
      MaterialPageRoute(
        builder: (_) => SearchConfigurationPage(
          profiles: _profiles,
          activeProfileId: _activeProfileId,
        ),
      ),
    );
    if (result != null) {
      setState(() {
        _profiles = result.profiles;
        _activeProfileId = result.activeProfileId;
      });
    }
    await _hideKeyboard();
  }

  Future<void> _openAiSettings() async {
    await _hideKeyboard();
    if (!mounted) return;
    await Navigator.of(
      context,
    ).push(MaterialPageRoute(builder: (_) => const AiSettingsPage()));
    await _hideKeyboard();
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
        Navigator.of(context).removeRoute(
          ModalRoute.of(context)!,
          SearchProfilesResult(
            profiles: _profiles,
            activeProfileId: _activeProfileId,
          ),
        );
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
                  subtitle:
                      '${_profiles.length} 套 · ${_profiles.firstWhere((item) => item.id == _activeProfileId).name}',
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
              subtitle: '配置 API 与模型',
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
  const SearchConfigurationPage({
    super.key,
    required this.profiles,
    required this.activeProfileId,
  });
  final List<SearchProfile> profiles;
  final String activeProfileId;
  @override
  State<SearchConfigurationPage> createState() =>
      _SearchConfigurationPageState();
}

class _SearchConfigurationPageState extends State<SearchConfigurationPage> {
  static const _channel = MethodChannel('aggregate_search/app_launcher');
  late final List<SearchProfile> _profiles = [...widget.profiles];
  late String _activeProfileId = widget.activeProfileId;

  SearchProfile get _activeProfile => _profiles.firstWhere(
    (profile) => profile.id == _activeProfileId,
    orElse: () => _profiles.first,
  );

  List<SearchPlatform> get _platforms => _activeProfile.platforms;

  void _finish() => Navigator.pop(
    context,
    SearchProfilesResult(
      profiles: _profiles,
      activeProfileId: _activeProfileId,
    ),
  );

  Future<String?> _askProfileName({String initial = ''}) async {
    final controller = TextEditingController(text: initial);
    final name = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(initial.isEmpty ? '新增搜索配置' : '重命名搜索配置'),
        content: TextField(
          controller: controller,
          autofocus: true,
          maxLength: 12,
          decoration: const InputDecoration(hintText: '例如：学习、旅行'),
          onSubmitted: (value) {
            if (value.trim().isNotEmpty) Navigator.pop(context, value.trim());
          },
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () {
              final value = controller.text.trim();
              if (value.isNotEmpty) Navigator.pop(context, value);
            },
            child: const Text('保存'),
          ),
        ],
      ),
    );
    controller.dispose();
    return name;
  }

  Future<void> _addProfile() async {
    final name = await _askProfileName();
    if (name == null || !mounted) return;
    final profile = SearchProfile(
      id: 'profile_${DateTime.now().microsecondsSinceEpoch}',
      name: name,
      platforms: [..._activeProfile.platforms],
    );
    setState(() {
      _profiles.add(profile);
      _activeProfileId = profile.id;
    });
  }

  Future<void> _renameProfile() async {
    final name = await _askProfileName(initial: _activeProfile.name);
    if (name == null || !mounted) return;
    final index = _profiles.indexWhere((item) => item.id == _activeProfileId);
    setState(() => _profiles[index] = _profiles[index].copyWith(name: name));
  }

  Future<void> _deleteProfile() async {
    if (_profiles.length == 1) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('至少需要保留一套搜索配置')));
      return;
    }
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('删除“${_activeProfile.name}”？'),
        content: const Text('其中的平台顺序和开关状态也会一起删除。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            style: FilledButton.styleFrom(
              backgroundColor: const Color(0xFFD14343),
              foregroundColor: Colors.white,
            ),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() {
      _profiles.removeWhere((item) => item.id == _activeProfileId);
      _activeProfileId = _profiles.first.id;
    });
  }

  Future<void> _diagnose(SearchPlatform platform) async {
    Map<dynamic, dynamic>? result;
    try {
      result = await _channel
          .invokeMapMethod<dynamic, dynamic>('diagnoseSearch', {
            'packageName': platform.packageName,
            'deepLinks': platform.buildDeepLinks('KeyGo测试'),
            'targetActivity': platform.targetActivity,
            'intentExtras': platform.buildIntentExtras('KeyGo测试'),
            'intentAction': platform.intentAction,
            'mimeType': platform.mimeType,
          });
    } catch (_) {}
    if (!mounted) return;
    final status = result?['status'];
    final (title, message, icon) = switch (status) {
      'ready' => (
        '跳转正常',
        '${platform.name}已安装，并且当前搜索链接可被应用接收。',
        LucideIcons.circleCheck,
      ),
      'homeOnly' => (
        '仅能打开首页',
        '${platform.name}已安装，但当前搜索链接没有匹配页面，建议更新 URL Scheme。',
        LucideIcons.triangleAlert,
      ),
      'notInstalled' => (
        '应用未安装',
        '设备上没有检测到${platform.name}。',
        LucideIcons.circleX,
      ),
      _ => ('诊断失败', '暂时无法读取${platform.name}的跳转状态。', LucideIcons.circleAlert),
    };
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        icon: Icon(icon),
        title: Text(title),
        content: Text(message),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('知道了'),
          ),
        ],
      ),
    );
  }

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
      leading: BackButton(onPressed: _finish),
      title: const Text('搜索配置', style: TextStyle(fontWeight: FontWeight.w800)),
      actions: [
        PopupMenuButton<String>(
          tooltip: '配置操作',
          onSelected: (value) {
            if (value == 'rename') _renameProfile();
            if (value == 'delete') _deleteProfile();
          },
          itemBuilder: (_) => const [
            PopupMenuItem(value: 'rename', child: Text('重命名当前配置')),
            PopupMenuItem(
              value: 'delete',
              child: Text('删除当前配置', style: TextStyle(color: Color(0xFFD14343))),
            ),
          ],
        ),
        TextButton(onPressed: _finish, child: const Text('完成')),
      ],
    ),
    body: Column(
      children: [
        SizedBox(
          height: 54,
          child: ListView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 6),
            children: [
              for (final profile in _profiles) ...[
                ChoiceChip(
                  label: Text(profile.name),
                  selected: profile.id == _activeProfileId,
                  selectedColor: Theme.of(context).colorScheme.onSurface,
                  backgroundColor: Theme.of(context).colorScheme.surface,
                  checkmarkColor: Theme.of(context).colorScheme.surface,
                  side: BorderSide(
                    color: profile.id == _activeProfileId
                        ? Theme.of(context).colorScheme.onSurface
                        : Theme.of(context).colorScheme.outlineVariant,
                  ),
                  shape: const StadiumBorder(),
                  labelStyle: TextStyle(
                    color: profile.id == _activeProfileId
                        ? Theme.of(context).colorScheme.surface
                        : Theme.of(context).colorScheme.onSurfaceVariant,
                    fontWeight: FontWeight.w700,
                  ),
                  onSelected: (_) =>
                      setState(() => _activeProfileId = profile.id),
                ),
                const SizedBox(width: 8),
              ],
              ActionChip(
                avatar: const Icon(LucideIcons.plus, size: 16),
                label: const Text('新增'),
                backgroundColor: Theme.of(context).colorScheme.surface,
                side: BorderSide(
                  color: Theme.of(context).colorScheme.outlineVariant,
                ),
                shape: const StadiumBorder(),
                onPressed: _addProfile,
              ),
            ],
          ),
        ),
        Expanded(
          child: ReorderableListView.builder(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 28),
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
                  child: const Row(
                    children: [
                      SizedBox(width: 20),
                      CircleAvatar(
                        radius: 20,
                        child: Icon(LucideIcons.plus, size: 21),
                      ),
                      SizedBox(width: 14),
                      Text(
                        '添加平台',
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            itemBuilder: (context, index) {
              final platform = _platforms[index];
              return RepaintBoundary(
                key: ValueKey(
                  '$_activeProfileId-${platform.packageName}-$index',
                ),
                child: Card(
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
                      () => _platforms[index] = platform.copyWith(
                        isEnabled: isEnabled,
                      ),
                    ),
                    editAction: () =>
                        _addOrEdit(platform: platform, index: index),
                    deleteAction: () =>
                        setState(() => _platforms.removeAt(index)),
                    diagnoseAction: () => _diagnose(platform),
                  ),
                ),
              );
            },
          ),
        ),
      ],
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
  late final _activity = TextEditingController(
    text: widget.platform?.targetActivity ?? '',
  );
  late final _extras = TextEditingController(
    text:
        widget.platform?.intentExtras.entries
            .map((entry) => '${entry.key}=${entry.value}')
            .join('\n') ??
        '',
  );
  @override
  void dispose() {
    _name.dispose();
    _package.dispose();
    _link.dispose();
    _activity.dispose();
    _extras.dispose();
    super.dispose();
  }

  void _save() {
    final name = _name.text.trim();
    final package = _package.text.trim();
    final link = _link.text.trim();
    final activity = _activity.text.trim();
    final extras = <String, String>{};
    for (final line in _extras.text.split('\n')) {
      final separator = line.indexOf('=');
      if (separator > 0) {
        extras[line.substring(0, separator).trim()] = line
            .substring(separator + 1)
            .trim();
      }
    }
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
        targetActivity: activity.isEmpty ? null : activity,
        intentExtras: extras,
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
            TextField(
              controller: _activity,
              decoration: const InputDecoration(
                labelText: '目标 Activity（可选）',
                helperText: '例如：com.example.app.SearchActivity',
              ),
            ),
            TextField(
              controller: _extras,
              minLines: 1,
              maxLines: 3,
              decoration: const InputDecoration(
                labelText: 'Intent Extras（可选）',
                helperText: '每行一个 key=value，支持 {keyword}',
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
    this.diagnoseAction,
  });
  final SearchPlatform platform;
  final VoidCallback? deleteAction;
  final VoidCallback? editAction;
  final int? reorderIndex;
  final ValueChanged<bool>? onEnabledChanged;
  final VoidCallback? diagnoseAction;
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
                  if (value == 'diagnose') diagnoseAction?.call();
                  if (value == 'edit') editAction?.call();
                  if (value == 'delete') deleteAction?.call();
                },
                itemBuilder: (_) => const [
                  PopupMenuItem(value: 'diagnose', child: Text('诊断跳转')),
                  PopupMenuItem(value: 'edit', child: Text('编辑平台')),
                  PopupMenuItem(
                    value: 'delete',
                    child: Text(
                      '删除平台',
                      style: TextStyle(color: Color(0xFFD14343)),
                    ),
                  ),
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
  static final Map<String, Uint8List> _iconCache = {};
  static final Map<String, Future<Uint8List?>> _iconLoads = {};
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
      final packageName = widget.platform.packageName;
      final cached = _iconCache[packageName];
      if (cached != null) {
        if (mounted) setState(() => _bytes = cached);
        return;
      }
      final bytes = await (_iconLoads[packageName] ??= _fetchIcon(packageName));
      if (bytes != null) _iconCache[packageName] = bytes;
      if (mounted && bytes != null) setState(() => _bytes = bytes);
    } catch (_) {}
  }

  static Future<Uint8List?> _fetchIcon(String packageName) async {
    final data = await _channel.invokeListMethod<int>('getAppIcon', {
      'packageName': packageName,
    });
    return data == null ? null : Uint8List.fromList(data);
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
              cacheWidth: 96,
              gaplessPlayback: true,
              filterQuality: FilterQuality.low,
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
                          'OpenAI 兼容 · Responses + Web Search',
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
    required this.onCopy,
    required this.onOpenLink,
    required this.onClose,
    required this.onStop,
  });
  final String answer;
  final String? error;
  final bool isLoading;
  final VoidCallback onCopy;
  final ValueChanged<String> onOpenLink;
  final VoidCallback onClose;
  final VoidCallback onStop;

  @override
  Widget build(BuildContext context) {
    const status = '实时网页搜索 · 来源由接口返回';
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
                    TextButton.icon(
                      onPressed: onStop,
                      icon: const Icon(LucideIcons.square, size: 14),
                      label: const Text('停止'),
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
                              a: const TextStyle(
                                color: Color(0xFF2563EB),
                                decoration: TextDecoration.underline,
                              ),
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
                      onPressed: onCopy,
                      icon: const Icon(LucideIcons.copy, size: 16),
                      label: const Text('复制回答'),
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
