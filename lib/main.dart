import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() => runApp(const SearchLauncherApp());

class SearchLauncherApp extends StatelessWidget {
  const SearchLauncherApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      title: 'Seekly',
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(
          seedColor: const Color(0xFF6750A4),
          brightness: Brightness.light,
        ),
        useMaterial3: true,
        scaffoldBackgroundColor: const Color(0xFFF4F4F4),
      ),
      themeMode: ThemeMode.light,
      home: const SearchHomePage(),
    );
  }
}

class SearchPlatform {
  const SearchPlatform({
    required this.name,
    required this.shortName,
    required this.color,
    required this.packageName,
    required this.buildDeepLink,
  });

  final String name;
  final String shortName;
  final Color color;
  final String packageName;
  final String Function(String keyword) buildDeepLink;
}

final platforms = <SearchPlatform>[
  SearchPlatform(
    name: '小红书',
    shortName: '红',
    color: const Color(0xFFFF2442),
    packageName: 'com.xingin.xhs',
    buildDeepLink: (q) =>
        'xhsdiscover://search/result?keyword=${Uri.encodeQueryComponent(q)}',
  ),
  SearchPlatform(
    name: 'B站',
    shortName: 'B',
    color: const Color(0xFF00A1D6),
    packageName: 'tv.danmaku.bili',
    buildDeepLink: (q) =>
        'bilibili://search?keyword=${Uri.encodeQueryComponent(q)}',
  ),
  SearchPlatform(
    name: '抖音',
    shortName: '抖',
    color: const Color(0xFF161823),
    packageName: 'com.ss.android.ugc.aweme',
    buildDeepLink: (q) =>
        'snssdk1128://search?keyword=${Uri.encodeQueryComponent(q)}',
  ),
  SearchPlatform(
    name: '微博',
    shortName: '微',
    color: const Color(0xFFE6162D),
    packageName: 'com.sina.weibo',
    buildDeepLink: (q) =>
        'sinaweibo://searchall?q=${Uri.encodeQueryComponent(q)}',
  ),
  SearchPlatform(
    name: '美团',
    shortName: '美',
    color: const Color(0xFFFFC300),
    packageName: 'com.sankuai.meituan',
    buildDeepLink: (q) =>
        'imeituan://www.meituan.com/search?q=${Uri.encodeQueryComponent(q)}',
  ),
  SearchPlatform(
    name: '淘宝',
    shortName: '淘',
    color: const Color(0xFFFF5000),
    packageName: 'com.taobao.taobao',
    buildDeepLink: (q) =>
        'taobao://s.taobao.com?q=${Uri.encodeQueryComponent(q)}',
  ),
  SearchPlatform(
    name: '京东',
    shortName: '京',
    color: const Color(0xFFE1251B),
    packageName: 'com.jingdong.app.mall',
    buildDeepLink: (q) {
      final escaped = q.replaceAll('"', r'\"');
      final params =
          '{"category":"jump","des":"productList","keyWord":"$escaped","from":"search"}';
      return 'openjd://virtual?params=${Uri.encodeQueryComponent(params)}';
    },
  ),
  SearchPlatform(
    name: '拼多多',
    shortName: '拼',
    color: const Color(0xFFE02E24),
    packageName: 'com.xunmeng.pinduoduo',
    buildDeepLink: (q) =>
        'pinduoduo://com.xunmeng.pinduoduo/search_result.html?search_key=${Uri.encodeQueryComponent(q)}',
  ),
];

class SearchHomePage extends StatefulWidget {
  const SearchHomePage({super.key});

  @override
  State<SearchHomePage> createState() => _SearchHomePageState();
}

class _SearchHomePageState extends State<SearchHomePage> {
  static const _appLauncher = MethodChannel('aggregate_search/app_launcher');
  static const _searchBarHeight = 50.0;
  static const _searchBarRadius = _searchBarHeight / 2;
  final _controller = TextEditingController();
  final _focusNode = FocusNode();
  String _keyword = '';
  List<String> _history = [];
  bool _opening = false;

  @override
  void initState() {
    super.initState();
    _loadHistory();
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
      await _appLauncher.invokeMethod<void>('showKeyboard');
    });
  }

  Future<void> _loadHistory() async {
    try {
      final preferences = await SharedPreferences.getInstance();
      final saved = preferences.getStringList('search_history') ?? [];
      if (mounted) setState(() => _history = saved);
    } catch (_) {
      // Search remains usable when local storage is temporarily unavailable.
    }
  }

  Future<void> _saveSearch(String keyword) async {
    final value = keyword.trim();
    if (value.isEmpty) return;
    final updated = [value, ..._history.where((item) => item != value)];
    if (updated.length > 20) updated.removeRange(20, updated.length);
    setState(() => _history = updated);
    try {
      final preferences = await SharedPreferences.getInstance();
      await preferences.setStringList('search_history', updated);
    } catch (_) {}
  }

  Future<void> _clearHistory() async {
    setState(() => _history = []);
    try {
      final preferences = await SharedPreferences.getInstance();
      await preferences.remove('search_history');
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
      status = await _appLauncher.invokeMethod<String>('openSearch', {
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

  void _showNotReady(String label) {
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text('$label功能即将上线')));
  }

  Future<void> _showHistory() async {
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (sheetContext) {
        return StatefulBuilder(
          builder: (context, setSheetState) {
            return Container(
              padding: const EdgeInsets.fromLTRB(24, 12, 24, 28),
              decoration: const BoxDecoration(
                color: Color(0xFFF8F8F8),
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
                          style: TextStyle(
                            fontSize: 20,
                            fontWeight: FontWeight.w800,
                          ),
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
            );
          },
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFF4F4F4),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 14, 24, 18),
          child: Column(
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Text(
                    'Seekly',
                    style: TextStyle(
                      color: Color(0xFF191919),
                      fontSize: 29,
                      fontWeight: FontWeight.w800,
                      letterSpacing: -1.1,
                    ),
                  ),
                  IconButton(
                    tooltip: '设置',
                    onPressed: () => _showNotReady('设置'),
                    icon: const Icon(Icons.settings_outlined, size: 29),
                    color: const Color(0xFF202020),
                  ),
                ],
              ),
              Expanded(
                child: AnimatedSwitcher(
                  duration: const Duration(milliseconds: 260),
                  child: _keyword.isEmpty
                      ? const _EmptyState()
                      : _PlatformGrid(keyword: _keyword, onSelected: _open),
                ),
              ),
              Container(
                height: _searchBarHeight,
                padding: const EdgeInsets.only(
                  left: _searchBarRadius,
                  right: 6,
                ),
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.62),
                  borderRadius: BorderRadius.circular(_searchBarRadius),
                  border: Border.all(
                    color: Colors.white.withValues(alpha: 0.88),
                  ),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.10),
                      blurRadius: 28,
                      offset: const Offset(0, 10),
                    ),
                  ],
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _controller,
                        focusNode: _focusNode,
                        autofocus: true,
                        maxLines: 1,
                        cursorHeight: 22,
                        cursorWidth: 1.5,
                        textInputAction: TextInputAction.search,
                        textAlignVertical: TextAlignVertical.center,
                        decoration: const InputDecoration(
                          isDense: true,
                          border: InputBorder.none,
                          contentPadding: EdgeInsets.zero,
                        ),
                        style: const TextStyle(
                          color: Color(0xFF1F1F1F),
                          fontSize: 19,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Container(
                      width: 38,
                      height: 38,
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: 0.60),
                        shape: BoxShape.circle,
                      ),
                      child: IconButton(
                        tooltip: _keyword.isEmpty ? '搜索历史' : '清空',
                        onPressed: _keyword.isEmpty
                            ? _showHistory
                            : _controller.clear,
                        icon: Icon(
                          _keyword.isEmpty
                              ? Icons.history_rounded
                              : Icons.close_rounded,
                          color: const Color(0xFF292929),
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

class _EmptyState extends StatelessWidget {
  const _EmptyState();

  @override
  Widget build(BuildContext context) {
    return Center(
      key: const ValueKey('empty'),
      child: const Text(
        '聚焦搜索，告别无用信息流',
        style: TextStyle(
          color: Color(0xFF575757),
          fontSize: 22,
          fontWeight: FontWeight.w700,
          letterSpacing: -0.4,
        ),
      ),
    );
  }
}

class _PlatformGrid extends StatelessWidget {
  const _PlatformGrid({required this.keyword, required this.onSelected});
  final String keyword;
  final ValueChanged<SearchPlatform> onSelected;

  @override
  Widget build(BuildContext context) {
    return Column(
      key: const ValueKey('platforms'),
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Text(
          '选择搜索平台',
          style: Theme.of(context).textTheme.titleLarge?.copyWith(
            color: const Color(0xFF202020),
            fontWeight: FontWeight.w800,
          ),
        ),
        const SizedBox(height: 6),
        Text(
          '搜索 “$keyword”',
          style: const TextStyle(color: Color(0xFF8B8B8B), fontSize: 15),
        ),
        const SizedBox(height: 28),
        GridView.builder(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: 4,
            mainAxisSpacing: 16,
            crossAxisSpacing: 12,
            childAspectRatio: 0.92,
          ),
          itemCount: platforms.length,
          itemBuilder: (context, index) {
            final platform = platforms[index];
            return InkWell(
              borderRadius: BorderRadius.circular(20),
              onTap: () => onSelected(platform),
              child: Ink(
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.45),
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(
                    color: Colors.white.withValues(alpha: 0.62),
                  ),
                ),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Container(
                      width: 54,
                      height: 54,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: platform.color,
                        shape: BoxShape.circle,
                      ),
                      child: Text(
                        platform.shortName,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 22,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      platform.name,
                      maxLines: 1,
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                  ],
                ),
              ),
            );
          },
        ),
      ],
    );
  }
}
