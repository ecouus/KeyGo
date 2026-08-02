/// A reusable, UI-independent catalog of Android actions that can be added to
/// a KeyGo search profile.
enum PlatformTemplateCategory {
  social('social', '社交与内容'),
  shopping('shopping', '购物'),
  local('local', '本地生活'),
  travel('travel', '地图与出行'),
  knowledge('knowledge', '知识与工具'),
  ai('ai', 'AI 助手'),
  music('music', '音乐');

  const PlatformTemplateCategory(this.id, this.label);
  final String id;
  final String label;
}

class PlatformActionTemplate {
  const PlatformActionTemplate({
    required this.id,
    required this.appName,
    required this.actionName,
    required this.shortName,
    required this.colorValue,
    required this.packageName,
    required this.deepLinkTemplate,
    required this.category,
    this.description = '',
    this.searchTerms = const [],
    this.fallbackDeepLinkTemplates = const [],
    this.targetActivity,
    this.intentExtras = const {},
    this.intentAction = 'android.intent.action.VIEW',
    this.mimeType,
    this.fallbackPolicy = 'home',
    this.defaultEnabled = false,
  });

  /// Stable identifier; unlike display names it is safe to persist.
  final String id;
  final String appName;
  final String actionName;
  final String shortName;
  final int colorValue;
  final String packageName;
  final String deepLinkTemplate;
  final PlatformTemplateCategory category;
  final String description;
  final List<String> searchTerms;
  final List<String> fallbackDeepLinkTemplates;
  final String? targetActivity;
  final Map<String, String> intentExtras;
  final String intentAction;
  final String? mimeType;
  final String fallbackPolicy;
  final bool defaultEnabled;

  String get displayName =>
      actionName.isEmpty ? appName : '$appName·$actionName';

  /// JSON shape accepted by `SearchPlatform.fromJson` without importing the
  /// app's UI/model module and creating a circular dependency.
  Map<String, dynamic> toSearchPlatformJson({bool? isEnabled}) => {
    'id': id,
    'name': displayName,
    'shortName': shortName,
    'color': colorValue,
    'packageName': packageName,
    'deepLinkTemplate': deepLinkTemplate,
    'fallbackDeepLinkTemplates': fallbackDeepLinkTemplates,
    'targetActivity': targetActivity,
    'intentExtras': intentExtras,
    'intentAction': intentAction,
    'mimeType': mimeType,
    'fallbackPolicy': fallbackPolicy,
    'isBuiltIn': false,
    'isEnabled': isEnabled ?? defaultEnabled,
  };
}

class PlatformCatalog {
  const PlatformCatalog([this.templates = builtInPlatformTemplates]);

  final List<PlatformActionTemplate> templates;

  List<PlatformActionTemplate> search(
    String query, {
    PlatformTemplateCategory? category,
  }) {
    final needle = query.trim().toLowerCase();
    return templates
        .where((template) {
          if (category != null && template.category != category) return false;
          if (needle.isEmpty) return true;
          return <String>[
            template.appName,
            template.actionName,
            template.packageName,
            template.description,
            ...template.searchTerms,
          ].any((value) => value.toLowerCase().contains(needle));
        })
        .toList(growable: false);
  }

  List<PlatformActionTemplate> actionsForPackage(String packageName) =>
      templates
          .where((template) => template.packageName == packageName)
          .toList(growable: false);

  PlatformActionTemplate? findById(String id) {
    for (final template in templates) {
      if (template.id == id) return template;
    }
    return null;
  }
}

const builtInPlatformTemplates = <PlatformActionTemplate>[
  PlatformActionTemplate(
    id: 'xiaohongshu_search_v1',
    appName: '小红书',
    actionName: '搜索笔记',
    shortName: '红',
    colorValue: 0xFFFF2442,
    packageName: 'com.xingin.xhs',
    deepLinkTemplate: 'xhsdiscover://search/result?keyword={keyword}',
    category: PlatformTemplateCategory.social,
    searchTerms: ['xhs', '红书'],
  ),
  PlatformActionTemplate(
    id: 'bilibili_search_v1',
    appName: 'B站',
    actionName: '综合搜索',
    shortName: 'B',
    colorValue: 0xFF00A1D6,
    packageName: 'tv.danmaku.bili',
    deepLinkTemplate: 'bilibili://search?keyword={keyword}',
    category: PlatformTemplateCategory.social,
    searchTerms: ['bilibili', '哔哩哔哩'],
  ),
  PlatformActionTemplate(
    id: 'douyin_search_v1',
    appName: '抖音',
    actionName: '搜索视频',
    shortName: '抖',
    colorValue: 0xFF161823,
    packageName: 'com.ss.android.ugc.aweme',
    deepLinkTemplate: 'snssdk1128://search?keyword={keyword}',
    category: PlatformTemplateCategory.social,
  ),
  PlatformActionTemplate(
    id: 'weibo_search_v1',
    appName: '微博',
    actionName: '综合搜索',
    shortName: '微',
    colorValue: 0xFFE6162D,
    packageName: 'com.sina.weibo',
    deepLinkTemplate: 'sinaweibo://searchall?q={keyword}',
    category: PlatformTemplateCategory.social,
  ),
  PlatformActionTemplate(
    id: 'meituan_search_v1',
    appName: '美团',
    actionName: '搜索商家',
    shortName: '美',
    colorValue: 0xFFFFC300,
    packageName: 'com.sankuai.meituan',
    deepLinkTemplate: 'imeituan://www.meituan.com/search?q={keyword}',
    category: PlatformTemplateCategory.local,
  ),
  PlatformActionTemplate(
    id: 'taobao_search_v1',
    appName: '淘宝',
    actionName: '搜索商品',
    shortName: '淘',
    colorValue: 0xFFFF5000,
    packageName: 'com.taobao.taobao',
    deepLinkTemplate: 'http://s.taobao.com/search?q={keyword}',
    fallbackDeepLinkTemplates: ['taobao://s.taobao.com?q={keyword}'],
    targetActivity: 'com.taobao.browser.BrowserActivity',
    category: PlatformTemplateCategory.shopping,
  ),
  PlatformActionTemplate(
    id: 'jd_search_v1',
    appName: '京东',
    actionName: '搜索商品',
    shortName: '京',
    colorValue: 0xFFE1251B,
    packageName: 'com.jingdong.app.mall',
    deepLinkTemplate:
        'openjd://virtual?params=%7B%22category%22%3A%22jump%22%2C%22des%22%3A%22productList%22%2C%22keyWord%22%3A%22{keyword}%22%2C%22from%22%3A%22search%22%7D',
    category: PlatformTemplateCategory.shopping,
  ),
  PlatformActionTemplate(
    id: 'pdd_search_v1',
    appName: '拼多多',
    actionName: '搜索商品',
    shortName: '拼',
    colorValue: 0xFFE02E24,
    packageName: 'com.xunmeng.pinduoduo',
    deepLinkTemplate:
        'pinduoduo://com.xunmeng.pinduoduo/search_result.html?search_key={keyword}',
    category: PlatformTemplateCategory.shopping,
  ),
  PlatformActionTemplate(
    id: 'amap_poi_search_v1',
    appName: '高德地图',
    actionName: '搜索地点',
    shortName: '高',
    colorValue: 0xFF1677FF,
    packageName: 'com.autonavi.minimap',
    deepLinkTemplate:
        'androidamap://poi?sourceApplication=KeyGo&keywords={keyword}&dev=0',
    fallbackDeepLinkTemplates: [
      'https://uri.amap.com/search?keyword={keyword}&view=list&src=keygo&callnative=1',
    ],
    category: PlatformTemplateCategory.travel,
    searchTerms: ['amap', '地图', '地点'],
  ),
  PlatformActionTemplate(
    id: 'amap_navigation_v1',
    appName: '高德地图',
    actionName: '导航到目的地',
    shortName: '导',
    colorValue: 0xFF1677FF,
    packageName: 'com.autonavi.minimap',
    deepLinkTemplate:
        'androidamap://keywordNavi?sourceApplication=KeyGo&keyword={keyword}&style=2',
    category: PlatformTemplateCategory.travel,
    description: '将关键词作为目的地开始导航',
    searchTerms: ['导航', 'navigation'],
  ),
  PlatformActionTemplate(
    id: 'dianping_search_v1',
    appName: '大众点评',
    actionName: '搜索商家',
    shortName: '点',
    colorValue: 0xFFFF6633,
    packageName: 'com.dianping.v1',
    deepLinkTemplate: 'dianping://shoplist?keyword={keyword}',
    targetActivity: 'com.sankuai.meituan.router.ArbiterLoadingActivity',
    category: PlatformTemplateCategory.local,
  ),
  PlatformActionTemplate(
    id: 'zhihu_search_v1',
    appName: '知乎',
    actionName: '搜索内容',
    shortName: '知',
    colorValue: 0xFF056DE8,
    packageName: 'com.zhihu.android',
    deepLinkTemplate: 'zhihu://search?q={keyword}',
    fallbackDeepLinkTemplates: ['https://www.zhihu.com/search?q={keyword}'],
    category: PlatformTemplateCategory.knowledge,
  ),
  PlatformActionTemplate(
    id: 'xianyu_search_v1',
    appName: '闲鱼',
    actionName: '搜索商品',
    shortName: '闲',
    colorValue: 0xFFFFD900,
    packageName: 'com.taobao.idlefish',
    deepLinkTemplate:
        'fleamarket://idle_search?flutter=true&flutter_animated=false&initSubPageTag=searchResult&searchReqFromPage=keygo&keyword={keyword}',
    fallbackDeepLinkTemplates: [
      'https://s.2.taobao.com/list/list.htm?q={keyword}',
    ],
    category: PlatformTemplateCategory.shopping,
  ),
  PlatformActionTemplate(
    id: 'baidu_search_v1',
    appName: '百度',
    actionName: '网页搜索',
    shortName: '百',
    colorValue: 0xFF2932E1,
    packageName: 'com.baidu.searchbox',
    deepLinkTemplate: 'baiduboxapp://search?word={keyword}',
    fallbackDeepLinkTemplates: [
      'baiduboxapp://search?query={keyword}',
      'https://m.baidu.com/s?word={keyword}',
    ],
    category: PlatformTemplateCategory.knowledge,
  ),
  PlatformActionTemplate(
    id: 'douban_search_v1',
    appName: '豆瓣',
    actionName: '综合搜索',
    shortName: '豆',
    colorValue: 0xFF2E963D,
    packageName: 'com.douban.frodo',
    deepLinkTemplate: 'douban://douban.com/search/result?t=all&q={keyword}',
    fallbackDeepLinkTemplates: ['https://m.douban.com/search/?query={keyword}'],
    category: PlatformTemplateCategory.social,
  ),
  PlatformActionTemplate(
    id: 'ctrip_search_v1',
    appName: '携程',
    actionName: '搜索旅行',
    shortName: '携',
    colorValue: 0xFF1677D2,
    packageName: 'ctrip.android.view',
    deepLinkTemplate:
        'ctrip://wireless/search_inquire?jumpHome=0&usewendao=0&sourcefrom=keygo&keyword={keyword}',
    fallbackDeepLinkTemplates: [
      'ctrip://wireless/rn_search/main.js?CRNModuleName=CtripApp&CRNType=1&sourceFrom=keygo&keyword={keyword}',
    ],
    category: PlatformTemplateCategory.travel,
  ),
  PlatformActionTemplate(
    id: 'netease_music_search_v1',
    appName: '网易云音乐',
    actionName: '搜索音乐',
    shortName: '云',
    colorValue: 0xFFE60026,
    packageName: 'com.netease.cloudmusic',
    deepLinkTemplate: 'orpheus://search?keyword={keyword}',
    fallbackDeepLinkTemplates: [
      'https://music.163.com/#/search/m/?s={keyword}',
    ],
    category: PlatformTemplateCategory.music,
  ),
  PlatformActionTemplate(
    id: 'doubao_send_v1',
    appName: '豆包',
    actionName: '发送问题',
    shortName: '豆',
    colorValue: 0xFF5B5FEF,
    packageName: 'com.larus.nova',
    deepLinkTemplate: 'doubao://search?query={keyword}',
    fallbackDeepLinkTemplates: ['https://www.doubao.com/search?q={keyword}'],
    targetActivity: 'com.larus.home.impl.OuterShareDeliverActivity',
    intentAction: 'android.intent.action.SEND',
    mimeType: 'text/plain',
    intentExtras: {'android.intent.extra.TEXT': '{keyword}'},
    category: PlatformTemplateCategory.ai,
  ),
  PlatformActionTemplate(
    id: 'eleme_search_v1',
    appName: '淘宝闪购',
    actionName: '搜索外卖',
    shortName: '饿',
    colorValue: 0xFF00A0E9,
    packageName: 'me.ele',
    deepLinkTemplate: 'eleme://search?keyword={keyword}',
    fallbackDeepLinkTemplates: ['https://h5.ele.me/search/?keyword={keyword}'],
    category: PlatformTemplateCategory.local,
  ),
  PlatformActionTemplate(
    id: 'chatgpt_new_chat_v1',
    appName: 'ChatGPT',
    actionName: '新建对话',
    shortName: 'G',
    colorValue: 0xFF111111,
    packageName: 'com.openai.chatgpt',
    deepLinkTemplate: 'chatgpt://new-chat?prompt={keyword}',
    targetActivity: 'com.openai.chatgpt.MainActivity',
    intentAction: 'android.intent.action.PROCESS_TEXT',
    mimeType: 'text/plain',
    intentExtras: {'android.intent.extra.PROCESS_TEXT': '{keyword}'},
    category: PlatformTemplateCategory.ai,
    searchTerms: ['openai', 'gpt'],
  ),
];
