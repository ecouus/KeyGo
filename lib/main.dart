import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shadcn_ui/shadcn_ui.dart' hide LucideIcons;

import 'models/action_identity.dart';
import 'platform_catalog.dart';
import 'platform_installation_service.dart';
import 'services/ai_fallback_policy.dart';
import 'services/ai_conversation_store.dart';
import 'services/config_backup_service.dart';

void main() => runApp(const SearchLauncherApp());

enum PlatformDisplayMode { compact, list }

class AiSettings {
  const AiSettings({
    required this.enabled,
    required this.apiUrl,
    required this.model,
    required this.systemPrompt,
    required this.connectivityMode,
  });

  static const defaults = AiSettings(
    enabled: false,
    apiUrl: 'https://api.openai.com/v1',
    model: '',
    systemPrompt: _defaultAiPrompt,
    connectivityMode: AiConnectivityMode.webRequired,
  );

  final bool enabled;
  final String apiUrl;
  final String model;
  final String systemPrompt;
  final AiConnectivityMode connectivityMode;

  AiSettings copyWith({
    bool? enabled,
    String? apiUrl,
    String? model,
    String? systemPrompt,
    AiConnectivityMode? connectivityMode,
  }) => AiSettings(
    enabled: enabled ?? this.enabled,
    apiUrl: apiUrl ?? this.apiUrl,
    model: model ?? this.model,
    systemPrompt: systemPrompt ?? this.systemPrompt,
    connectivityMode: connectivityMode ?? this.connectivityMode,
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
  static const _connectivityKey = 'ai_connectivity_mode';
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
        connectivityMode: prefs.getString(_connectivityKey) == 'webPreferred'
            ? AiConnectivityMode.webPreferred
            : AiConnectivityMode.webRequired,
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
      prefs.setString(_connectivityKey, settings.connectivityMode.name),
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

  /// Measures the time from sending a streaming request to its first text delta.
  /// This intentionally does not use web search, so the result only reflects the
  /// model and API's response latency.
  static Future<Duration> measureFirstTokenLatency(
    String apiUrl,
    String key,
    String model, {
    http.Client? client,
  }) async {
    final requestClient = client ?? http.Client();
    final ownsClient = client == null;
    final stopwatch = Stopwatch()..start();
    try {
      final request =
          http.Request('POST', Uri.parse(_responsesEndpoint(apiUrl)))
            ..headers.addAll({
              'Content-Type': 'application/json',
              'Authorization': 'Bearer $key',
              'Accept': 'text/event-stream',
            })
            ..body = jsonEncode({
              'model': model,
              'input': '只回复 OK。',
              'stream': true,
              'max_output_tokens': 8,
            });
      final response = await requestClient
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
              .transform(const LineSplitter())
              .timeout(const Duration(seconds: 30))) {
        if (!line.startsWith('data:')) continue;
        final data = line.substring(5).trim();
        if (data == '[DONE]') break;
        try {
          final event = jsonDecode(data) as Map<String, dynamic>;
          final delta = event['type'] == 'response.output_text.delta'
              ? event['delta']
              : null;
          if (delta is String && delta.isNotEmpty) return stopwatch.elapsed;
        } catch (_) {
          // Ignore non-text SSE events.
        }
      }
      throw StateError('未收到文本输出');
    } finally {
      if (ownsClient) requestClient.close();
    }
  }
}

class AiRequestCancelled implements Exception {
  const AiRequestCancelled();
}

class AiRequest {
  final http.Client _client = http.Client();
  bool _cancelled = false;
  AiAnswerConnectivity answerConnectivity = AiAnswerConnectivity.webSearched;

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
    http.Request buildRequest({required bool useWebSearch}) {
      final payload = <String, dynamic>{
        'model': settings.model,
        'instructions': useWebSearch
            ? '${settings.systemPrompt}\n\n当前日期：$now\n必须使用网页搜索并提供真实来源。'
            : '${settings.systemPrompt}\n\n当前日期：$now\n当前接口明确不支持网页搜索。本次回答不得声称已联网，不得伪造来源或时效信息。',
        'input': [
          ...history,
          {'role': 'user', 'content': question},
        ],
        'stream': true,
        if (useWebSearch) ...{
          'tools': [
            {'type': 'web_search'},
          ],
          'tool_choice': 'required',
          'include': ['web_search_call.action.sources'],
        },
      };
      return http.Request(
          'POST',
          Uri.parse(AiClient._responsesEndpoint(settings.apiUrl)),
        )
        ..headers.addAll({
          'Content-Type': 'application/json',
          'Authorization': 'Bearer $key',
          'Accept': 'text/event-stream',
        })
        ..body = jsonEncode(payload);
    }

    try {
      var response = await _client
          .send(buildRequest(useWebSearch: true))
          .timeout(const Duration(seconds: 30));
      if (response.statusCode < 200 || response.statusCode >= 300) {
        final body = await response.stream.bytesToString();
        final failure = AiFallbackPolicy.classifyHttpFailure(
          response.statusCode,
          body,
        );
        if (!AiFallbackPolicy.mayRetryWithoutWeb(
          mode: settings.connectivityMode,
          failure: failure,
        )) {
          throw StateError(
            '${AiClient._serverError(http.Response(body, response.statusCode))}；该接口或模型可能不支持 Responses API web_search',
          );
        }
        answerConnectivity = AiAnswerConnectivity.notWebSearched;
        response = await _client
            .send(buildRequest(useWebSearch: false))
            .timeout(const Duration(seconds: 30));
        if (response.statusCode < 200 || response.statusCode >= 300) {
          final fallbackBody = await response.stream.bytesToString();
          throw StateError(
            AiClient._serverError(
              http.Response(fallbackBody, response.statusCode),
            ),
          );
        }
      }
      final sources = <String, String>{};
      final lines = StreamIterator(
        response.stream.transform(utf8.decoder).transform(const LineSplitter()),
      );
      var receivedText = false;
      final firstTextStopwatch = Stopwatch()..start();
      try {
        while (true) {
          final wait = receivedText
              ? const Duration(seconds: 30)
              : const Duration(seconds: 45) - firstTextStopwatch.elapsed;
          if (wait <= Duration.zero) {
            throw TimeoutException('等待首段文字输出超时，请稍后重试');
          }
          final hasNext = await lines.moveNext().timeout(
            wait,
            onTimeout: () => throw TimeoutException(
              receivedText ? 'AI 输出长时间未继续，请稍后重试' : '等待首段文字输出超时，请稍后重试',
            ),
          );
          if (!hasNext) break;
          final line = lines.current;
          if (_cancelled) throw const AiRequestCancelled();
          if (!line.startsWith('data:')) continue;
          final data = line.substring(5).trim();
          if (data == '[DONE]') break;
          try {
            final event = jsonDecode(data) as Map<String, dynamic>;
            if (event['type'] == 'response.output_text.delta') {
              final delta = event['delta'];
              if (delta is String && delta.isNotEmpty) {
                receivedText = true;
                yield delta;
              }
            }
            if (event['type'] == 'response.completed') {
              _collectSources(event['response'], sources);
            }
          } catch (_) {
            // Ignore non-text SSE events without exposing configuration data.
          }
        }
      } finally {
        await lines.cancel();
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
    this.id,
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

  final String? id;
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
    id: id,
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
      value
          .replaceAll('{encodedKeyword}', Uri.encodeQueryComponent(keyword))
          .replaceAll('{keyword}', keyword),
    ),
  );

  Map<String, dynamic> get _identityJson => {
    'packageName': packageName,
    'deepLinkTemplate': deepLinkTemplate,
    'fallbackDeepLinkTemplates': fallbackDeepLinkTemplates,
    'targetActivity': targetActivity,
    'intentExtras': intentExtras,
    'intentAction': intentAction,
    'mimeType': mimeType,
  };

  String get stableId => ActionIdentity.isValid(id)
      ? id!
      : ActionIdentity.stableId(_identityJson, builtIn: isBuiltIn);

  Map<String, dynamic> toJson() => {
    'id': stableId,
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
    id: json['id'] as String?,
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
  static const _installationService = PlatformInstallationService();
  static final _conversationStore = AiConversationStore();
  final _controller = TextEditingController();
  final _focusNode = FocusNode();
  String _keyword = '';
  List<String> _history = [];
  bool _privateSearch = false;
  bool _installedOnly = false;
  Map<String, bool> _installationStatus = const {};
  List<SearchProfile> _profiles = _initialProfiles(_defaultPlatforms);
  String _activeProfileId = 'all';
  bool _opening = false;
  bool _aiMode = false;
  AiSettings _aiSettings = AiSettings.defaults;
  String _aiKey = '';
  String _aiAnswer = '';
  String? _aiError;
  bool _aiLoading = false;
  AiAnswerConnectivity _aiConnectivity = AiAnswerConnectivity.webSearched;
  AiRequest? _aiRequest;
  List<AiConversation> _aiConversations = [];
  AiConversation? _activeAiConversation;

  SearchProfile get _activeProfile => _profiles.firstWhere(
    (profile) => profile.id == _activeProfileId,
    orElse: () => _profiles.first,
  );

  List<SearchPlatform> get _platforms => _activeProfile.platforms
      .where(
        (platform) =>
            platform.isEnabled &&
            (!_installedOnly ||
                _installationStatus[platform.packageName] == true),
      )
      .toList();

  @override
  void initState() {
    super.initState();
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'sharedText') {
        _receiveSharedText(call.arguments as String?);
      }
    });
    _loadLocalData();
    _loadAiSettings();
    _loadAiConversations();
    _loadInitialSharedText();
    _requestFocusAndKeyboard();
    _controller.addListener(() {
      final value = _controller.text.trim();
      if (value != _keyword) setState(() => _keyword = value);
    });
  }

  Future<void> _loadInitialSharedText() async {
    try {
      final text = await _channel.invokeMethod<String>('getInitialSharedText');
      _receiveSharedText(text);
    } catch (_) {}
  }

  void _receiveSharedText(String? text) {
    final value = text?.trim() ?? '';
    if (value.isEmpty || !mounted) return;
    _stopAiRequest();
    _controller.value = TextEditingValue(
      text: value,
      selection: TextSelection.collapsed(offset: value.length),
    );
    setState(() {
      _aiMode = false;
      _aiAnswer = '';
      _aiError = null;
      _aiConnectivity = AiAnswerConnectivity.webSearched;
      _activeAiConversation = null;
    });
    _requestFocusAndKeyboard();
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
          _activeAiConversation = null;
        }
      });
    }
  }

  Future<void> _loadAiConversations() async {
    final conversations = await _conversationStore.load();
    if (mounted) setState(() => _aiConversations = conversations);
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
    final previousMessages = List<AiChatMessage>.from(
      _activeAiConversation?.messages ?? const [],
    );
    final now = DateTime.now();
    final conversation =
        _activeAiConversation ??
        AiConversation(
          id: 'chat-${now.microsecondsSinceEpoch}',
          title: question.length > 28
              ? '${question.substring(0, 28)}…'
              : question,
          createdAt: now,
          updatedAt: now,
          messages: const [],
        );
    final withQuestion = conversation.copyWith(
      updatedAt: now,
      messages: [
        ...conversation.messages,
        AiChatMessage(role: 'user', content: question, createdAt: now),
      ],
    );
    setState(() {
      _activeAiConversation = withQuestion;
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
        previousMessages
            .map(
              (message) => {'role': message.role, 'content': message.content},
            )
            .toList(),
      )) {
        if (!mounted || _aiRequest != request) return;
        setState(() {
          _aiAnswer += token;
          _aiConnectivity = request.answerConnectivity;
        });
      }
      completed = true;
      if (mounted && _aiRequest == request) {
        setState(() => _aiConnectivity = request.answerConnectivity);
      }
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
            final active = _activeAiConversation;
            if (active != null) {
              final completedAnswer = _aiAnswer;
              _activeAiConversation = active.copyWith(
                updatedAt: DateTime.now(),
                messages: [
                  ...active.messages,
                  AiChatMessage(
                    role: 'assistant',
                    content: completedAnswer,
                    createdAt: DateTime.now(),
                    connectivity: _aiConnectivity.name,
                  ),
                ],
              );
              _aiAnswer = '';
            }
          }
        });
        await _persistActiveAiConversation();
      }
    }
  }

  Future<void> _persistActiveAiConversation() async {
    final conversation = _activeAiConversation;
    if (_privateSearch ||
        conversation == null ||
        conversation.messages.isEmpty) {
      return;
    }
    final conversations = await _conversationStore.upsert(conversation);
    if (mounted) setState(() => _aiConversations = conversations);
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
      _activeAiConversation = null;
    });
  }

  void _startAiSearch() {
    if (_controller.text.trim().isEmpty) return;
    setState(() {
      _aiMode = true;
      _aiError = null;
      _aiAnswer = '';
      _activeAiConversation = null;
    });
    _runAiSearch();
  }

  void _newAiConversation() {
    _stopAiRequest();
    _controller.clear();
    setState(() {
      _aiMode = true;
      _aiAnswer = '';
      _aiError = null;
      _activeAiConversation = null;
    });
    _requestFocusAndKeyboard();
  }

  void _restoreAiConversation(AiConversation conversation) {
    _stopAiRequest();
    _controller.clear();
    setState(() {
      _aiMode = true;
      _aiAnswer = '';
      _aiError = null;
      _activeAiConversation = conversation;
      final assistant = conversation.messages
          .where((message) => message.role == 'assistant')
          .lastOrNull;
      _aiConnectivity =
          assistant?.connectivity == AiAnswerConnectivity.notWebSearched.name
          ? AiAnswerConnectivity.notWebSearched
          : AiAnswerConnectivity.webSearched;
    });
  }

  Future<void> _deleteAiConversation(String id) async {
    final conversations = await _conversationStore.delete(id);
    if (!mounted) return;
    setState(() {
      _aiConversations = conversations;
      if (_activeAiConversation?.id == id) {
        _activeAiConversation = null;
        _aiAnswer = '';
      }
    });
  }

  @override
  void dispose() {
    _aiRequest?.cancel();
    _channel.setMethodCallHandler(null);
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
      final needsActionIdMigration = profiles.any(
        (profile) => profile.platforms.any(
          (platform) => !ActionIdentity.isValid(platform.id),
        ),
      );
      final savedActive = prefs.getString('active_search_profile');
      final active = profiles.any((profile) => profile.id == savedActive)
          ? savedActive!
          : profiles.first.id;
      if (needsCatalogMigration || needsActionIdMigration) {
        await prefs.setString(
          'search_profiles_v1',
          jsonEncode(profiles.map((profile) => profile.toJson()).toList()),
        );
        if (needsCatalogMigration) {
          await prefs.setInt(
            'platform_catalog_version',
            _platformCatalogVersion,
          );
        }
      }
      if (mounted) {
        setState(() {
          _history = prefs.getStringList('search_history') ?? [];
          _privateSearch = prefs.getBool('private_search') ?? false;
          _installedOnly = prefs.getBool('installed_only') ?? false;
          _profiles = profiles;
          _activeProfileId = active;
        });
        await _refreshInstallationStatus();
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
    await _refreshInstallationStatus();
  }

  Future<void> _refreshInstallationStatus() async {
    final statuses = await _installationService.installationStatus(
      _profiles.expand(
        (profile) => profile.platforms.map((platform) => platform.packageName),
      ),
    );
    if (mounted) setState(() => _installationStatus = statuses);
  }

  Future<void> _setInstalledOnly(bool value) async {
    setState(() => _installedOnly = value);
    await (await SharedPreferences.getInstance()).setBool(
      'installed_only',
      value,
    );
    if (value) await _refreshInstallationStatus();
  }

  Future<void> _saveSearch(String keyword) async {
    if (keyword.isEmpty || _privateSearch) return;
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

  Future<void> _removeHistory(String keyword) async {
    final updated = _history.where((item) => item != keyword).toList();
    setState(() => _history = updated);
    await (await SharedPreferences.getInstance()).setStringList(
      'search_history',
      updated,
    );
  }

  Future<void> _setPrivateSearch(bool value) async {
    setState(() => _privateSearch = value);
    await (await SharedPreferences.getInstance()).setBool(
      'private_search',
      value,
    );
  }

  void _useHistory(String keyword) {
    _controller.value = TextEditingValue(
      text: keyword,
      selection: TextSelection.collapsed(offset: keyword.length),
    );
    _requestFocusAndKeyboard();
  }

  String _conversationTime(DateTime time) {
    final local = time.toLocal();
    String two(int value) => value.toString().padLeft(2, '0');
    return '${local.month}月${local.day}日 ${two(local.hour)}:${two(local.minute)}';
  }

  Future<void> _showAiConversationHistory() => showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Theme.of(context).colorScheme.surface,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
    ),
    clipBehavior: Clip.antiAlias,
    builder: (sheetContext) => StatefulBuilder(
      builder: (context, setSheetState) => Container(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * .78,
        ),
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
        child: SafeArea(
          top: false,
          child: Column(
            children: [
              Container(
                width: 38,
                height: 4,
                decoration: BoxDecoration(
                  color: Theme.of(context).colorScheme.outlineVariant,
                  borderRadius: BorderRadius.circular(4),
                ),
              ),
              const SizedBox(height: 18),
              Row(
                children: [
                  const Text(
                    'AI 历史对话',
                    style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800),
                  ),
                  const Spacer(),
                  TextButton.icon(
                    onPressed: () {
                      Navigator.pop(sheetContext);
                      _newAiConversation();
                    },
                    icon: const Icon(LucideIcons.plus, size: 16),
                    label: const Text('新对话'),
                  ),
                ],
              ),
              const Divider(height: 18),
              if (_aiConversations.isEmpty)
                const Expanded(
                  child: Center(
                    child: Text(
                      '还没有 AI 历史对话',
                      style: TextStyle(color: Color(0xFF858585)),
                    ),
                  ),
                )
              else
                Expanded(
                  child: ListView.separated(
                    itemCount: _aiConversations.length,
                    separatorBuilder: (_, _) => const Divider(height: 1),
                    itemBuilder: (_, index) {
                      final conversation = _aiConversations[index];
                      final turns = conversation.messages
                          .where((message) => message.role == 'user')
                          .length;
                      return ListTile(
                        contentPadding: const EdgeInsets.only(left: 4),
                        leading: const CircleAvatar(
                          child: Icon(LucideIcons.sparkles, size: 17),
                        ),
                        title: Text(
                          conversation.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                        subtitle: Text(
                          '${_conversationTime(conversation.updatedAt)} · $turns 轮',
                        ),
                        trailing: IconButton(
                          tooltip: '删除这个对话',
                          onPressed: () async {
                            await _deleteAiConversation(conversation.id);
                            setSheetState(() {});
                          },
                          icon: const Icon(LucideIcons.trash2, size: 18),
                        ),
                        onTap: () {
                          Navigator.pop(sheetContext);
                          _restoreAiConversation(conversation);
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
    if (status == 'notInstalled') {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('请先安装${platform.name}'),
          action: SnackBarAction(
            label: '去安装',
            onPressed: () =>
                _openAiUrl('market://details?id=${platform.packageName}'),
          ),
        ),
      );
      return;
    }
    final message = switch (status) {
      'home' => '${platform.name}当前版本不支持直接搜索，已打开首页',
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
    backgroundColor: Theme.of(context).colorScheme.surface,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
    ),
    clipBehavior: Clip.antiAlias,
    builder: (sheetContext) => StatefulBuilder(
      builder: (context, setSheetState) => Container(
        padding: const EdgeInsets.fromLTRB(24, 12, 24, 28),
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
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                value: _privateSearch,
                title: const Text(
                  '隐私模式',
                  style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
                ),
                subtitle: const Text('开启后新搜索和 AI 对话不写入记录'),
                onChanged: (value) async {
                  await _setPrivateSearch(value);
                  setSheetState(() {});
                },
              ),
              const Divider(height: 1),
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
                        trailing: IconButton(
                          tooltip: '删除这条记录',
                          icon: const Icon(LucideIcons.x, size: 17),
                          onPressed: () async {
                            await _removeHistory(keyword);
                            setSheetState(() {});
                          },
                        ),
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
          installedOnly: _installedOnly,
          onThemeChanged: widget.onThemeChanged,
          onDisplayModeChanged: widget.onDisplayModeChanged,
          onInstalledOnlyChanged: _setInstalledOnly,
        ),
      ),
    );
    if (updated != null && mounted) {
      setState(() {
        _profiles = updated.profiles;
        _activeProfileId = updated.activeProfileId;
      });
      await _persistProfiles();
      await _refreshInstallationStatus();
    }
    await _loadAiSettings();
    await _loadAiConversations();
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
                      if (_aiSettings.enabled) ...[
                        Container(
                          width: 38,
                          height: 38,
                          decoration: BoxDecoration(
                            color: colors.surfaceContainerHighest,
                            shape: BoxShape.circle,
                          ),
                          child: IconButton(
                            tooltip: 'AI 历史对话',
                            onPressed: _showAiConversationHistory,
                            icon: const Icon(LucideIcons.history, size: 19),
                            color: colors.onSurface,
                          ),
                        ),
                        const SizedBox(width: 8),
                      ],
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
                    ? _AiConversationPanel(
                        messages: _activeAiConversation?.messages ?? const [],
                        streamingAnswer: _aiAnswer,
                        error: _aiError,
                        isLoading: _aiLoading,
                        connectivity: _aiConnectivity,
                        onCopy: (answer) =>
                            Clipboard.setData(ClipboardData(text: answer)),
                        onOpenLink: _openAiUrl,
                        onHistory: _showAiConversationHistory,
                        onNewConversation: _newAiConversation,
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
                      child: Semantics(
                        label: _aiMode ? '向 AI 提问' : '搜索关键词',
                        textField: true,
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
                    ),
                    const SizedBox(width: 6),
                    Builder(
                      builder: (context) {
                        final showAiSend = _aiMode && _keyword.isNotEmpty;
                        final showHistory = _keyword.isEmpty;
                        if (showHistory) {
                          return SizedBox(
                            width: 42,
                            height: 42,
                            child: IconButton(
                              tooltip: _aiMode ? 'AI 历史对话' : '搜索历史',
                              onPressed: _aiMode
                                  ? _showAiConversationHistory
                                  : _showHistory,
                              icon: Icon(
                                LucideIcons.history,
                                size: 19,
                                color: colors.onSurfaceVariant,
                              ),
                            ),
                          );
                        }
                        return Container(
                          width: showAiSend ? 36 : 42,
                          height: showAiSend ? 36 : 42,
                          decoration: BoxDecoration(
                            color: showAiSend
                                ? const Color(0xFF2563EB)
                                : colors.surfaceContainerHighest,
                            shape: BoxShape.circle,
                          ),
                          child: IconButton(
                            tooltip: showAiSend
                                ? (_aiLoading ? '正在生成，点击停止' : '发送问题')
                                : '清空',
                            onPressed: showAiSend
                                ? (_aiLoading ? _stopAiRequest : _runAiSearch)
                                : _controller.clear,
                            icon: Icon(
                              showAiSend
                                  ? (_aiLoading
                                        ? LucideIcons.square
                                        : LucideIcons.arrowUp)
                                  : LucideIcons.x,
                              size: showAiSend ? 17 : null,
                              color: showAiSend
                                  ? Colors.white
                                  : colors.onSurface,
                            ),
                          ),
                        );
                      },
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
    required this.installedOnly,
    required this.onThemeChanged,
    required this.onDisplayModeChanged,
    required this.onInstalledOnlyChanged,
  });
  final List<SearchProfile> profiles;
  final String activeProfileId;
  final ThemeMode themeMode;
  final PlatformDisplayMode displayMode;
  final bool installedOnly;
  final ValueChanged<ThemeMode> onThemeChanged;
  final ValueChanged<PlatformDisplayMode> onDisplayModeChanged;
  final ValueChanged<bool> onInstalledOnlyChanged;
  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  static const _channel = MethodChannel('aggregate_search/app_launcher');
  static final _conversationStore = AiConversationStore();
  late List<SearchProfile> _profiles = [...widget.profiles];
  late String _activeProfileId = widget.activeProfileId;
  late ThemeMode _selectedTheme = widget.themeMode;
  late PlatformDisplayMode _selectedDisplayMode = widget.displayMode;
  late bool _installedOnly = widget.installedOnly;
  String? _versionName;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _hideKeyboard());
    _loadVersion();
  }

  Future<void> _loadVersion() async {
    try {
      final version = await _channel.invokeMethod<String>('getAppVersion');
      if (mounted && version != null && version.isNotEmpty) {
        setState(() => _versionName = version);
      }
    } catch (_) {}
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

  Future<void> _exportBackup() async {
    var includeAiConversations = true;
    final shouldExport = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: const Text('导出备份'),
          content: CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            value: includeAiConversations,
            title: const Text('包含 AI 历史对话'),
            subtitle: const Text('可能包含你在对话中输入的个人信息'),
            onChanged: (value) =>
                setDialogState(() => includeAiConversations = value ?? false),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialogContext, true),
              child: const Text('继续导出'),
            ),
          ],
        ),
      ),
    );
    if (shouldExport != true || !mounted) return;
    final prefs = await SharedPreferences.getInstance();
    final (ai, _) = await AiSettingsStore.load();
    final conversations = includeAiConversations
        ? await _conversationStore.load()
        : const <AiConversation>[];
    final backup = ConfigBackupService.encode(
      ConfigBackupPayload(
        profiles: _profiles.map((item) => item.toJson()).toList(),
        activeProfileId: _activeProfileId,
        history: prefs.getStringList('search_history') ?? const [],
        aiSettings: {
          'enabled': ai.enabled,
          'apiUrl': ai.apiUrl,
          'model': ai.model,
          'systemPrompt': ai.systemPrompt,
          'webSearchMode': ai.connectivityMode.name,
        },
        aiConversations: includeAiConversations
            ? conversations.map((item) => item.toJson()).toList()
            : null,
      ),
    );
    final directory = await getTemporaryDirectory();
    final date = DateTime.now().toIso8601String().split('T').first;
    final file = File('${directory.path}/KeyGo-backup-$date.json');
    await file.writeAsString(backup, flush: true);
    await SharePlus.instance.share(
      ShareParams(
        subject: 'KeyGo 搜索配置备份',
        text: 'KeyGo 配置备份（不包含 API Key）',
        files: [XFile(file.path, mimeType: 'application/json')],
      ),
    );
  }

  Future<void> _importBackup() async {
    try {
      final source = await _channel.invokeMethod<String>('pickBackupFile');
      if (source == null || !mounted) return;
      final incoming = ConfigBackupService.decode(source);
      if (!mounted) return;
      final mode = await showDialog<BackupImportMode>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('导入方式'),
          content: Text('备份中包含 ${incoming.profiles.length} 套搜索配置。'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('取消'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(context, BackupImportMode.merge),
              child: const Text('合并导入'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, BackupImportMode.replace),
              child: const Text('覆盖导入'),
            ),
          ],
        ),
      );
      if (mode == null || !mounted) return;
      final imported = ConfigBackupService.import(
        incoming: incoming,
        mode: mode,
        existingProfiles: _profiles.map((item) => item.toJson()).toList(),
      );
      final profiles = imported.profiles
          .map((item) => SearchProfile.fromJson(item))
          .toList();
      final prefs = await SharedPreferences.getInstance();
      if (imported.history != null) {
        await prefs.setStringList('search_history', imported.history!);
      }
      if (imported.aiSettings case final ai?) {
        final (current, key) = await AiSettingsStore.load();
        await AiSettingsStore.save(
          current.copyWith(
            enabled: ai['enabled'] as bool?,
            apiUrl: ai['apiUrl'] as String?,
            model: ai['model'] as String?,
            systemPrompt: ai['systemPrompt'] as String?,
            connectivityMode: ai['webSearchMode'] == 'webPreferred'
                ? AiConnectivityMode.webPreferred
                : AiConnectivityMode.webRequired,
          ),
          key,
        );
      }
      if (imported.aiConversations case final conversations?) {
        await _conversationStore.importJson(
          conversations,
          replace: mode == BackupImportMode.replace,
        );
      }
      if (!mounted) return;
      setState(() {
        _profiles = profiles;
        _activeProfileId = imported.activeProfileId;
      });
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('备份已导入，返回首页后生效')));
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('无法恢复备份：$error')));
      }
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
                const Padding(
                  padding: EdgeInsets.only(left: 68, right: 18),
                  child: Divider(height: 1, color: Color(0xFFF0F0F0)),
                ),
                SwitchListTile(
                  contentPadding: const EdgeInsets.only(left: 20, right: 12),
                  secondary: const CircleAvatar(
                    child: Icon(LucideIcons.smartphone, size: 19),
                  ),
                  value: _installedOnly,
                  title: const Text(
                    '仅显示已安装平台',
                    style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
                  ),
                  subtitle: const Text('首页隐藏当前手机中未安装的 App'),
                  onChanged: (value) {
                    setState(() => _installedOnly = value);
                    widget.onInstalledOnlyChanged(value);
                  },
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
            '数据',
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
                  icon: LucideIcons.copy,
                  title: '导出并分享备份',
                  subtitle: 'JSON 文件 · 可选分享到文件管理器',
                  onTap: _exportBackup,
                ),
                const Padding(
                  padding: EdgeInsets.only(left: 68, right: 18),
                  child: Divider(height: 1, color: Color(0xFFF0F0F0)),
                ),
                _SettingsRow(
                  icon: LucideIcons.clipboardPaste,
                  title: '从文件导入备份',
                  subtitle: '支持覆盖或合并搜索配置',
                  onTap: _importBackup,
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
          const SizedBox(height: 28),
          if (_versionName case final version?)
            Center(
              child: Text(
                '版本 $version',
                style: TextStyle(
                  fontSize: 11,
                  color: Theme.of(
                    context,
                  ).colorScheme.onSurfaceVariant.withValues(alpha: .62),
                ),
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

  Future<void> _showAddPlatformOptions() async {
    final choice = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (context) => SafeArea(
        child: Container(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
          decoration: BoxDecoration(
            color: Theme.of(context).colorScheme.surface,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const ListTile(
                title: Text(
                  '添加搜索动作',
                  style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800),
                ),
                subtitle: Text('从已验证模板快速添加，或手动配置 Intent'),
              ),
              ListTile(
                leading: const CircleAvatar(
                  child: Icon(LucideIcons.library, size: 19),
                ),
                title: const Text('从平台模板库添加'),
                subtitle: const Text('20 个动作 · 支持搜索、分类和安装状态'),
                onTap: () => Navigator.pop(context, 'templates'),
              ),
              ListTile(
                leading: const CircleAvatar(
                  child: Icon(LucideIcons.slidersHorizontal, size: 19),
                ),
                title: const Text('高级自定义'),
                subtitle: const Text('手动填写 URL、Activity、Action 和 Extras'),
                onTap: () => Navigator.pop(context, 'advanced'),
              ),
            ],
          ),
        ),
      ),
    );
    if (!mounted || choice == null) return;
    if (choice == 'advanced') {
      await _addOrEdit();
      return;
    }
    final template = await Navigator.of(context).push<PlatformActionTemplate>(
      MaterialPageRoute(
        builder: (_) => PlatformTemplateLibraryPage(
          existingActionIds: {
            ..._platforms.map((item) => item.stableId),
            for (final template in builtInPlatformTemplates)
              if (_platforms.any(
                (item) =>
                    item.packageName == template.packageName &&
                    item.deepLinkTemplate == template.deepLinkTemplate,
              ))
                template.id,
          },
        ),
      ),
    );
    if (template == null || !mounted) return;
    final platform = SearchPlatform.fromJson(
      template.toSearchPlatformJson(isEnabled: true),
    );
    setState(() => _platforms.add(platform));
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
                onTap: _showAddPlatformOptions,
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
  Widget build(BuildContext context) => Material(
    color: Theme.of(context).colorScheme.surface,
    clipBehavior: Clip.antiAlias,
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(16),
      side: BorderSide(color: Theme.of(context).colorScheme.outlineVariant),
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

class PlatformTemplateLibraryPage extends StatefulWidget {
  const PlatformTemplateLibraryPage({
    super.key,
    required this.existingActionIds,
  });

  final Set<String> existingActionIds;

  @override
  State<PlatformTemplateLibraryPage> createState() =>
      _PlatformTemplateLibraryPageState();
}

class _PlatformTemplateLibraryPageState
    extends State<PlatformTemplateLibraryPage> {
  static const _catalog = PlatformCatalog();
  static const _installationService = PlatformInstallationService();
  final _search = TextEditingController();
  PlatformTemplateCategory? _category;
  Map<String, bool> _installed = const {};
  bool _installedOnly = false;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _search.addListener(() => setState(() {}));
    _loadInstallationStatus();
  }

  Future<void> _loadInstallationStatus() async {
    final installed = await _installationService.installationStatus(
      builtInPlatformTemplates.map((item) => item.packageName),
    );
    if (mounted) {
      setState(() {
        _installed = installed;
        _loading = false;
      });
    }
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final templates = _catalog
        .search(_search.text, category: _category)
        .where(
          (item) => !_installedOnly || _installed[item.packageName] == true,
        )
        .toList();
    return Scaffold(
      backgroundColor: Theme.of(context).colorScheme.surface,
      appBar: AppBar(
        title: const Text('平台模板库'),
        actions: [
          IconButton(
            tooltip: '刷新安装状态',
            onPressed: _loading ? null : _loadInstallationStatus,
            icon: const Icon(LucideIcons.refreshCw, size: 19),
          ),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 10),
            child: TextField(
              controller: _search,
              decoration: const InputDecoration(
                hintText: '搜索 App、动作或包名',
                prefixIcon: Icon(LucideIcons.search, size: 19),
              ),
            ),
          ),
          SizedBox(
            height: 44,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 20),
              children: [
                ChoiceChip(
                  label: const Text('全部'),
                  selected: _category == null,
                  onSelected: (_) => setState(() => _category = null),
                ),
                const SizedBox(width: 7),
                for (final category in PlatformTemplateCategory.values) ...[
                  ChoiceChip(
                    label: Text(category.label),
                    selected: _category == category,
                    onSelected: (_) => setState(() => _category = category),
                  ),
                  const SizedBox(width: 7),
                ],
              ],
            ),
          ),
          SwitchListTile(
            dense: true,
            contentPadding: const EdgeInsets.symmetric(horizontal: 20),
            value: _installedOnly,
            title: const Text('只看已安装 App 的模板'),
            subtitle: Text(
              _loading ? '正在读取安装状态…' : '共 ${templates.length} 个可用动作',
            ),
            onChanged: _loading
                ? null
                : (value) => setState(() => _installedOnly = value),
          ),
          Expanded(
            child: templates.isEmpty
                ? const Center(child: Text('没有匹配的平台动作'))
                : ListView.separated(
                    padding: const EdgeInsets.fromLTRB(20, 6, 20, 28),
                    itemCount: templates.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 8),
                    itemBuilder: (context, index) {
                      final template = templates[index];
                      final installed =
                          _installed[template.packageName] == true;
                      final added = widget.existingActionIds.contains(
                        template.id,
                      );
                      return _SettingsCard(
                        child: ListTile(
                          contentPadding: const EdgeInsets.fromLTRB(
                            14,
                            7,
                            10,
                            7,
                          ),
                          leading: CircleAvatar(
                            backgroundColor: Color(template.colorValue),
                            foregroundColor: Colors.white,
                            child: Text(
                              template.shortName,
                              style: const TextStyle(
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ),
                          title: Text(
                            template.displayName,
                            style: const TextStyle(fontWeight: FontWeight.w700),
                          ),
                          subtitle: Text(
                            '${template.category.label} · ${installed ? '已安装' : '未安装'}${template.description.isEmpty ? '' : '\n${template.description}'}',
                          ),
                          isThreeLine: template.description.isNotEmpty,
                          trailing: FilledButton.tonal(
                            onPressed: added
                                ? null
                                : () => Navigator.pop(context, template),
                            child: Text(added ? '已添加' : '添加'),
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
  late final _fallbackLinks = TextEditingController(
    text: widget.platform?.fallbackDeepLinkTemplates.join('\n') ?? '',
  );
  late final _activity = TextEditingController(
    text: widget.platform?.targetActivity ?? '',
  );
  late final _action = TextEditingController(
    text: widget.platform?.intentAction ?? 'android.intent.action.VIEW',
  );
  late final _mimeType = TextEditingController(
    text: widget.platform?.mimeType ?? '',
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
    _fallbackLinks.dispose();
    _activity.dispose();
    _action.dispose();
    _mimeType.dispose();
    _extras.dispose();
    super.dispose();
  }

  void _save() {
    final name = _name.text.trim();
    final package = _package.text.trim();
    final link = _link.text.trim();
    final activity = _activity.text.trim();
    final fallbackLinks = _fallbackLinks.text
        .split('\n')
        .map((item) => item.trim())
        .where((item) => item.isNotEmpty)
        .toList();
    final action = _action.text.trim();
    final mimeType = _mimeType.text.trim();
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
        id: widget.platform?.id,
        name: name,
        shortName: widget.platform?.shortName ?? name[0],
        color: widget.platform?.color ?? const Color(0xFF5B5B5B),
        packageName: package,
        deepLinkTemplate: link,
        fallbackDeepLinkTemplates: fallbackLinks,
        targetActivity: activity.isEmpty ? null : activity,
        intentExtras: extras,
        intentAction: action.isEmpty ? 'android.intent.action.VIEW' : action,
        mimeType: mimeType.isEmpty ? null : mimeType,
        fallbackPolicy: widget.platform?.fallbackPolicy ?? 'home',
        isBuiltIn: widget.platform?.isBuiltIn ?? false,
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
        child: SingleChildScrollView(
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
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
              ExpansionTile(
                tilePadding: EdgeInsets.zero,
                childrenPadding: EdgeInsets.zero,
                title: const Text('高级 Intent 配置'),
                subtitle: const Text('备用路由、Activity、Action、MIME 和 Extras'),
                children: [
                  TextField(
                    controller: _fallbackLinks,
                    minLines: 1,
                    maxLines: 3,
                    decoration: const InputDecoration(
                      labelText: '备用搜索链接',
                      helperText: '每行一个，支持 {keyword}',
                    ),
                  ),
                  TextField(
                    controller: _activity,
                    decoration: const InputDecoration(
                      labelText: '目标 Activity（可选）',
                    ),
                  ),
                  TextField(
                    controller: _action,
                    decoration: const InputDecoration(
                      labelText: 'Intent Action',
                    ),
                  ),
                  TextField(
                    controller: _mimeType,
                    decoration: const InputDecoration(
                      labelText: 'MIME Type（可选）',
                      hintText: 'text/plain',
                    ),
                  ),
                  TextField(
                    controller: _extras,
                    minLines: 1,
                    maxLines: 3,
                    decoration: const InputDecoration(
                      labelText: 'Intent Extras（可选）',
                      helperText:
                          '每行 key=value；{keyword} 保留原文，{encodedKeyword} 会编码',
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 20),
              SizedBox(
                width: double.infinity,
                child: FilledButton(
                  onPressed: _save,
                  child: Text(widget.platform == null ? '添加平台' : '保存修改'),
                ),
              ),
            ],
          ),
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
                constraints: const BoxConstraints(minWidth: 144, maxWidth: 240),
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
  static const _maxCachedIcons = 64;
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
    if (oldWidget.platform.packageName != widget.platform.packageName) {
      _bytes = null;
      _load();
    }
  }

  Future<void> _load() async {
    try {
      final packageName = widget.platform.packageName;
      final cached = _iconCache[packageName];
      if (cached != null) {
        _cacheIcon(packageName, cached);
        if (mounted && widget.platform.packageName == packageName) {
          setState(() => _bytes = cached);
        }
        return;
      }
      final bytes = await (_iconLoads[packageName] ??= _IconLoadQueue.schedule(
        () => _fetchIcon(packageName),
      ));
      if (bytes != null) _cacheIcon(packageName, bytes);
      if (mounted &&
          bytes != null &&
          widget.platform.packageName == packageName) {
        setState(() => _bytes = bytes);
      }
    } catch (_) {}
  }

  static void _cacheIcon(String packageName, Uint8List bytes) {
    // Re-insert hits so the insertion-ordered map acts as a small LRU cache.
    _iconCache.remove(packageName);
    _iconCache[packageName] = bytes;
    while (_iconCache.length > _maxCachedIcons) {
      _iconCache.remove(_iconCache.keys.first);
    }
  }

  static Future<Uint8List?> _fetchIcon(String packageName) async {
    try {
      return await _channel.invokeMethod<Uint8List>('getAppIcon', {
        'packageName': packageName,
      });
    } finally {
      _iconLoads.remove(packageName);
    }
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

class _IconLoadQueue {
  static const _maxConcurrentLoads = 2;
  static final Queue<_QueuedIconLoad> _pending = Queue<_QueuedIconLoad>();
  static int _activeLoads = 0;

  static Future<Uint8List?> schedule(Future<Uint8List?> Function() task) {
    final completer = Completer<Uint8List?>();
    _pending.add(_QueuedIconLoad(task, completer));
    _drain();
    return completer.future;
  }

  static void _drain() {
    while (_activeLoads < _maxConcurrentLoads && _pending.isNotEmpty) {
      final queued = _pending.removeFirst();
      _activeLoads++;
      Future<Uint8List?>.sync(queued.task)
          .then(
            queued.completer.complete,
            onError: queued.completer.completeError,
          )
          .whenComplete(() {
            _activeLoads--;
            _drain();
          });
    }
  }
}

class _QueuedIconLoad {
  const _QueuedIconLoad(this.task, this.completer);

  final Future<Uint8List?> Function() task;
  final Completer<Uint8List?> completer;
}

class AiSettingsPage extends StatefulWidget {
  const AiSettingsPage({super.key});

  @override
  State<AiSettingsPage> createState() => _AiSettingsPageState();
}

class _AiSettingsPageState extends State<AiSettingsPage> {
  static const _maxConcurrentFirstTokenTests = 3;

  AiSettings _settings = AiSettings.defaults;
  final _url = TextEditingController();
  final _key = TextEditingController();
  final _model = TextEditingController();
  final _prompt = TextEditingController();
  bool _loading = true;
  bool _showFirstTokenSpeeds = false;
  bool _testingFirstTokenSpeeds = false;
  bool _keyVisible = false;
  bool _suspendAutoSave = false;
  List<String> _availableModels = [];
  Map<String, String> _firstTokenSpeeds = {};
  final Set<String> _modelsBeingTested = {};
  final Set<http.Client> _firstTokenTestClients = {};
  int _firstTokenTestsCompleted = 0;
  int _firstTokenTestsTotal = 0;
  int _firstTokenTestSession = 0;
  Timer? _autoSaveTimer;
  Future<void> _saveChain = Future.value();

  @override
  void initState() {
    super.initState();
    _url.addListener(_scheduleAutoSave);
    _key.addListener(_scheduleAutoSave);
    _model.addListener(_scheduleAutoSave);
    _prompt.addListener(_scheduleAutoSave);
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

  void _scheduleAutoSave() {
    if (_loading || _suspendAutoSave) return;
    _autoSaveTimer?.cancel();
    _autoSaveTimer = Timer(const Duration(milliseconds: 500), _saveDraft);
  }

  void _saveDraft() {
    final draft = _draft;
    final key = _key.text.trim();
    _saveChain = _saveChain
        .catchError((_) {})
        .then((_) => AiSettingsStore.save(draft, key));
  }

  void _updateSettings(AiSettings settings) {
    setState(() => _settings = settings);
    _scheduleAutoSave();
  }

  Future<void> _deleteKey() async {
    _autoSaveTimer?.cancel();
    _suspendAutoSave = true;
    _key.clear();
    _suspendAutoSave = false;
    _saveChain = _saveChain
        .catchError((_) {})
        .then((_) => AiSettingsStore.deleteKey());
    await _saveChain;
    if (mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('API Key 已从本机安全存储中删除')));
    }
  }

  Future<bool> _loadModels() async {
    if (_url.text.trim().isEmpty || _key.text.trim().isEmpty) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('请先填写 API URL 与 API Key')));
      return false;
    }
    try {
      final models = await AiClient.listModels(
        _url.text.trim(),
        _key.text.trim(),
      );
      if (!mounted) return false;
      setState(() => _availableModels = models);
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('已识别 ${models.length} 个可用模型')));
      return models.isNotEmpty;
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('获取模型失败：$error')));
      }
    }
    return false;
  }

  Future<void> _setFirstTokenSpeedTesting(bool value) async {
    if (!value) {
      _cancelFirstTokenSpeedTests();
      return;
    }
    setState(() {
      _showFirstTokenSpeeds = true;
      _testingFirstTokenSpeeds = true;
      _firstTokenSpeeds = {};
      _firstTokenTestsCompleted = 0;
      _firstTokenTestsTotal = 0;
    });
    final session = ++_firstTokenTestSession;
    if (_availableModels.isEmpty && !await _loadModels()) {
      if (mounted && session == _firstTokenTestSession) {
        setState(() {
          _showFirstTokenSpeeds = false;
          _testingFirstTokenSpeeds = false;
        });
      }
      return;
    }
    if (!mounted || session != _firstTokenTestSession) return;
    // Keep this run tied to one immutable configuration and model list.
    final apiUrl = _url.text.trim();
    final key = _key.text.trim();
    final models = List<String>.from(_availableModels);
    setState(() => _firstTokenTestsTotal = models.length);
    Future<void> testModel(String model) async {
      final client = http.Client();
      _firstTokenTestClients.add(client);
      if (mounted && session == _firstTokenTestSession) {
        setState(() => _modelsBeingTested.add(model));
      }
      try {
        final elapsed = await AiClient.measureFirstTokenLatency(
          apiUrl,
          key,
          model,
          client: client,
        );
        if (!mounted || session != _firstTokenTestSession) return;
        setState(
          () => _firstTokenSpeeds[model] = '${elapsed.inMilliseconds} ms',
        );
      } catch (_) {
        if (!mounted || session != _firstTokenTestSession) return;
        setState(() => _firstTokenSpeeds[model] = '不可用');
      } finally {
        _firstTokenTestClients.remove(client);
        client.close();
        if (mounted && session == _firstTokenTestSession) {
          setState(() {
            _modelsBeingTested.remove(model);
            _firstTokenTestsCompleted++;
          });
        }
      }
    }

    for (
      var start = 0;
      start < models.length;
      start += _maxConcurrentFirstTokenTests
    ) {
      final batch = models.skip(start).take(_maxConcurrentFirstTokenTests);
      await Future.wait(batch.map(testModel));
      if (!mounted || session != _firstTokenTestSession) return;
    }
    if (mounted && session == _firstTokenTestSession) {
      setState(() => _testingFirstTokenSpeeds = false);
    }
  }

  void _cancelFirstTokenSpeedTests() {
    _abortFirstTokenSpeedTests();
    if (mounted) {
      setState(() {
        _showFirstTokenSpeeds = false;
        _testingFirstTokenSpeeds = false;
        _modelsBeingTested.clear();
        _firstTokenTestsCompleted = 0;
        _firstTokenTestsTotal = 0;
      });
    }
  }

  void _abortFirstTokenSpeedTests() {
    _firstTokenTestSession++;
    for (final client in _firstTokenTestClients) {
      client.close();
    }
    _firstTokenTestClients.clear();
  }

  @override
  void dispose() {
    _abortFirstTokenSpeedTests();
    _autoSaveTimer?.cancel();
    _url.removeListener(_scheduleAutoSave);
    _key.removeListener(_scheduleAutoSave);
    _model.removeListener(_scheduleAutoSave);
    _prompt.removeListener(_scheduleAutoSave);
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
                  onChanged: (value) =>
                      _updateSettings(_settings.copyWith(enabled: value)),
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
                      DropdownButtonFormField<AiConnectivityMode>(
                        initialValue: _settings.connectivityMode,
                        decoration: const InputDecoration(labelText: '联网策略'),
                        items: const [
                          DropdownMenuItem(
                            value: AiConnectivityMode.webRequired,
                            child: Text('必须联网（不支持则报错）'),
                          ),
                          DropdownMenuItem(
                            value: AiConnectivityMode.webPreferred,
                            child: Text('联网优先（明确不支持时降级）'),
                          ),
                        ],
                        onChanged: _testingFirstTokenSpeeds
                            ? null
                            : (value) {
                                if (value != null) {
                                  _updateSettings(
                                    _settings.copyWith(connectivityMode: value),
                                  );
                                }
                              },
                      ),
                      const SizedBox(height: 14),
                      _AiField(
                        controller: _url,
                        label: 'API URL',
                        hint: 'https://api.openai.com/v1',
                        keyboardType: TextInputType.url,
                        enabled: !_testingFirstTokenSpeeds,
                      ),
                      const SizedBox(height: 12),
                      _AiField(
                        controller: _key,
                        label: 'API Key',
                        hint: '仅保存在本机 Android Keystore',
                        obscure: !_keyVisible,
                        enabled: !_testingFirstTokenSpeeds,
                        trailing: IconButton(
                          icon: Icon(
                            _keyVisible ? LucideIcons.eyeOff : LucideIcons.eye,
                            size: 18,
                          ),
                          onPressed: _testingFirstTokenSpeeds
                              ? null
                              : () =>
                                    setState(() => _keyVisible = !_keyVisible),
                        ),
                      ),
                      const SizedBox(height: 12),
                      _AiField(
                        controller: _model,
                        label: '模型名称',
                        hint: '例如：gpt-4.1-mini',
                        enabled: !_testingFirstTokenSpeeds,
                        trailing: _availableModels.isEmpty
                            ? null
                            : PopupMenuButton<String>(
                                tooltip: '从已获取模型中选择',
                                constraints: const BoxConstraints(
                                  maxHeight: 360,
                                  minWidth: 240,
                                ),
                                enabled: !_testingFirstTokenSpeeds,
                                onSelected: (model) =>
                                    setState(() => _model.text = model),
                                itemBuilder: (context) => _availableModels
                                    .map(
                                      (model) => PopupMenuItem(
                                        value: model,
                                        child: Text(
                                          model,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                      ),
                                    )
                                    .toList(),
                                icon: const Icon(
                                  LucideIcons.chevronDown,
                                  size: 18,
                                ),
                              ),
                      ),
                      const SizedBox(height: 4),
                      Row(
                        children: [
                          TextButton(
                            onPressed: _testingFirstTokenSpeeds
                                ? null
                                : _loadModels,
                            child: const Text('获取可用模型'),
                          ),
                          const Spacer(),
                          TextButton(
                            onPressed: _testingFirstTokenSpeeds
                                ? _cancelFirstTokenSpeedTests
                                : () => _setFirstTokenSpeedTesting(true),
                            child: Text(
                              _testingFirstTokenSpeeds ? '取消测试' : '测试连接',
                            ),
                          ),
                        ],
                      ),
                      if (_availableModels.isNotEmpty && _showFirstTokenSpeeds)
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              _testingFirstTokenSpeeds
                                  ? '正在测试 $_firstTokenTestsCompleted / $_firstTokenTestsTotal${_modelsBeingTested.isEmpty ? '' : ' · ${_modelsBeingTested.join('、')}'}'
                                  : '测试完成 $_firstTokenTestsCompleted / $_firstTokenTestsTotal',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 12,
                                color: Theme.of(
                                  context,
                                ).colorScheme.onSurfaceVariant,
                              ),
                            ),
                            const SizedBox(height: 6),
                            ConstrainedBox(
                              constraints: const BoxConstraints(maxHeight: 220),
                              child: ListView.builder(
                                shrinkWrap: true,
                                itemCount: _availableModels.length,
                                itemBuilder: (context, index) {
                                  final model = _availableModels[index];
                                  final isTesting = _modelsBeingTested.contains(
                                    model,
                                  );
                                  return Padding(
                                    padding: const EdgeInsets.only(bottom: 6),
                                    child: Row(
                                      children: [
                                        Expanded(
                                          child: Text(
                                            model,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: const TextStyle(
                                              fontSize: 12,
                                            ),
                                          ),
                                        ),
                                        const SizedBox(width: 12),
                                        if (isTesting)
                                          const SizedBox(
                                            width: 12,
                                            height: 12,
                                            child: CircularProgressIndicator(
                                              strokeWidth: 1.5,
                                            ),
                                          )
                                        else
                                          Text(
                                            _firstTokenSpeeds[model] ?? '等待中',
                                            style: TextStyle(
                                              fontSize: 12,
                                              color: Theme.of(
                                                context,
                                              ).colorScheme.onSurfaceVariant,
                                            ),
                                          ),
                                      ],
                                    ),
                                  );
                                },
                              ),
                            ),
                          ],
                        ),
                      const SizedBox(height: 8),
                      Align(
                        alignment: Alignment.centerRight,
                        child: TextButton(
                          onPressed: _testingFirstTokenSpeeds
                              ? null
                              : _deleteKey,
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
    this.enabled = true,
  });
  final TextEditingController controller;
  final String label;
  final String hint;
  final bool obscure;
  final Widget? trailing;
  final TextInputType? keyboardType;
  final bool enabled;

  @override
  Widget build(BuildContext context) => TextField(
    controller: controller,
    obscureText: obscure,
    keyboardType: keyboardType,
    enabled: enabled,
    decoration: InputDecoration(
      labelText: label,
      hintText: hint,
      suffixIcon: trailing,
    ),
  );
}

class _AiConversationPanel extends StatefulWidget {
  const _AiConversationPanel({
    required this.messages,
    required this.streamingAnswer,
    required this.error,
    required this.isLoading,
    required this.connectivity,
    required this.onCopy,
    required this.onOpenLink,
    required this.onHistory,
    required this.onNewConversation,
    required this.onClose,
    required this.onStop,
  });
  final List<AiChatMessage> messages;
  final String streamingAnswer;
  final String? error;
  final bool isLoading;
  final AiAnswerConnectivity connectivity;
  final ValueChanged<String> onCopy;
  final ValueChanged<String> onOpenLink;
  final VoidCallback onHistory;
  final VoidCallback onNewConversation;
  final VoidCallback onClose;
  final VoidCallback onStop;

  @override
  State<_AiConversationPanel> createState() => _AiConversationPanelState();
}

class _AiConversationPanelState extends State<_AiConversationPanel> {
  final _scrollController = ScrollController();

  @override
  void initState() {
    super.initState();
    _scrollToBottom();
  }

  @override
  void didUpdateWidget(covariant _AiConversationPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    final wasNearBottom =
        !_scrollController.hasClients ||
        _scrollController.position.maxScrollExtent -
                _scrollController.position.pixels <
            160;
    if (wasNearBottom &&
        (oldWidget.messages.length != widget.messages.length ||
            oldWidget.streamingAnswer != widget.streamingAnswer)) {
      _scrollToBottom();
    }
  }

  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scrollController.hasClients) return;
      _scrollController.animateTo(
        _scrollController.position.maxScrollExtent,
        duration: const Duration(milliseconds: 180),
        curve: Curves.easeOut,
      );
    });
  }

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final showLiveAnswer =
        widget.isLoading ||
        widget.streamingAnswer.isNotEmpty ||
        widget.error != null;
    final isEmpty = widget.messages.isEmpty && !showLiveAnswer;
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Row(
            children: [
              const Icon(LucideIcons.sparkles, size: 18),
              const SizedBox(width: 8),
              const Text(
                'AI 对话',
                style: TextStyle(fontWeight: FontWeight.w800),
              ),
              const Spacer(),
              IconButton(
                tooltip: 'AI 历史对话',
                onPressed: widget.onHistory,
                icon: const Icon(LucideIcons.history, size: 18),
              ),
              IconButton(
                tooltip: '新对话',
                onPressed: widget.onNewConversation,
                icon: const Icon(LucideIcons.plus, size: 19),
              ),
              if (widget.isLoading)
                IconButton(
                  tooltip: '停止生成',
                  onPressed: widget.onStop,
                  icon: const Icon(LucideIcons.square, size: 17),
                ),
              IconButton(
                tooltip: '关闭 AI 对话',
                onPressed: widget.onClose,
                icon: const Icon(LucideIcons.x, size: 18),
              ),
            ],
          ),
        ),
        const Divider(height: 1),
        Expanded(
          child: isEmpty
              ? Center(
                  child: Text(
                    '在下方输入问题开始对话',
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                  ),
                )
              : ListView.builder(
                  controller: _scrollController,
                  padding: const EdgeInsets.fromLTRB(0, 18, 0, 20),
                  itemCount: widget.messages.length + (showLiveAnswer ? 1 : 0),
                  itemBuilder: (context, index) {
                    if (index < widget.messages.length) {
                      final message = widget.messages[index];
                      return Padding(
                        padding: const EdgeInsets.only(bottom: 14),
                        child: message.role == 'user'
                            ? _AiQuestionBubble(message: message)
                            : _AiAssistantCard(
                                message: message,
                                onCopy: () => widget.onCopy(message.content),
                                onOpenLink: widget.onOpenLink,
                              ),
                      );
                    }
                    return _AiAssistantCard(
                      message: AiChatMessage(
                        role: 'assistant',
                        content: widget.streamingAnswer,
                        createdAt: DateTime.now(),
                        connectivity: widget.connectivity.name,
                      ),
                      error: widget.error,
                      isLoading: widget.isLoading,
                      onCopy: widget.streamingAnswer.isEmpty
                          ? null
                          : () => widget.onCopy(widget.streamingAnswer),
                      onOpenLink: widget.onOpenLink,
                    );
                  },
                ),
        ),
      ],
    );
  }
}

class _AiQuestionBubble extends StatelessWidget {
  const _AiQuestionBubble({required this.message});

  final AiChatMessage message;

  @override
  Widget build(BuildContext context) => Align(
    alignment: Alignment.centerRight,
    child: Container(
      constraints: BoxConstraints(
        maxWidth: MediaQuery.sizeOf(context).width * .78,
      ),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.onSurface,
        borderRadius: BorderRadius.circular(
          18,
        ).copyWith(bottomRight: const Radius.circular(5)),
      ),
      child: SelectionArea(
        child: Text(
          message.content,
          style: TextStyle(
            color: Theme.of(context).colorScheme.surface,
            fontSize: 15,
            height: 1.45,
          ),
        ),
      ),
    ),
  );
}

class _AiAssistantCard extends StatelessWidget {
  const _AiAssistantCard({
    required this.message,
    required this.onOpenLink,
    this.error,
    this.isLoading = false,
    this.onCopy,
  });

  final AiChatMessage message;
  final String? error;
  final bool isLoading;
  final VoidCallback? onCopy;
  final ValueChanged<String> onOpenLink;

  @override
  Widget build(BuildContext context) {
    final status =
        message.connectivity == AiAnswerConnectivity.notWebSearched.name
        ? '本次未联网 · 请核对时效性信息'
        : '已联网搜索 · 来源由接口返回';
    return _SettingsCard(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(LucideIcons.sparkles, size: 17),
                const SizedBox(width: 7),
                const Text('AI', style: TextStyle(fontWeight: FontWeight.w800)),
                const Spacer(),
                if (onCopy != null)
                  IconButton(
                    tooltip: '复制回答',
                    onPressed: onCopy,
                    icon: const Icon(LucideIcons.copy, size: 17),
                  ),
              ],
            ),
            if (!isLoading)
              Text(
                status,
                style: TextStyle(
                  fontSize: 11,
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
            const Divider(height: 20),
            if (error != null)
              Text(error!, style: const TextStyle(color: Color(0xFFD14343)))
            else ...[
              if (isLoading) const _AiGenerationStatus(),
              if (isLoading && message.content.isNotEmpty)
                const SizedBox(height: 12),
              if (message.content.isNotEmpty)
                MarkdownBody(
                  data: message.content,
                  onTapLink: (_, href, _) {
                    if (href != null) onOpenLink(href);
                  },
                  styleSheet: MarkdownStyleSheet.fromTheme(Theme.of(context))
                      .copyWith(
                        p: const TextStyle(fontSize: 15, height: 1.6),
                        a: const TextStyle(
                          color: Color(0xFF2563EB),
                          decoration: TextDecoration.underline,
                        ),
                      ),
                ),
            ],
          ],
        ),
      ),
    );
  }
}

class _AiGenerationStatus extends StatefulWidget {
  const _AiGenerationStatus();

  @override
  State<_AiGenerationStatus> createState() => _AiGenerationStatusState();
}

class _AiGenerationStatusState extends State<_AiGenerationStatus> {
  static const _messages = [
    '正在生成',
    '正在整理内容',
    '正在组织回复',
    '正在准备答案',
    '正在继续处理',
    '请稍候，正在继续处理',
    '快了快了，答案正在路上了',
  ];

  late final Timer _messageTimer;
  var _messageIndex = 0;

  @override
  void initState() {
    super.initState();
    _messageTimer = Timer.periodic(const Duration(seconds: 5), (_) {
      if (mounted) {
        setState(() => _messageIndex = (_messageIndex + 1) % _messages.length);
      }
    });
  }

  @override
  void dispose() {
    _messageTimer.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final color = Theme.of(context).colorScheme.onSurfaceVariant;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        SizedBox(
          width: 16,
          height: 16,
          child: CircularProgressIndicator(strokeWidth: 2, color: color),
        ),
        const SizedBox(width: 8),
        AnimatedSwitcher(
          duration: const Duration(milliseconds: 240),
          switchInCurve: Curves.easeOut,
          switchOutCurve: Curves.easeIn,
          transitionBuilder: (child, animation) =>
              FadeTransition(opacity: animation, child: child),
          child: Text(
            _messages[_messageIndex],
            key: ValueKey(_messageIndex),
            style: TextStyle(fontSize: 15, color: color),
          ),
        ),
      ],
    );
  }
}
