import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

/// How thoroughly an [AiTask] should search before producing its answer.
enum AiSearchDepth { quick, standard, deep }

/// The freshness window applied to an [AiTask]'s web search.
enum AiTimeRange { any, last24Hours, last7Days, last30Days }

/// The presentation the search agent should use for its final answer.
enum AiOutputFormat { answer, briefing, comparison, timeline, researchReport }

T _enumFromName<T extends Enum>(Iterable<T> values, Object? value, T fallback) {
  final name = value?.toString().trim();
  if (name == null || name.isEmpty) return fallback;
  return values.cast<T?>().firstWhere(
        (item) => item?.name == name,
        orElse: () => null,
      ) ??
      fallback;
}

int _minimumIndependentSources(Object? value) {
  final parsed = switch (value) {
    int value => value,
    num value => value.toInt(),
    String value => int.tryParse(value.trim()),
    _ => null,
  };
  // A single source is still a meaningful preset, but avoid corrupted local
  // values that could create an unbounded research run.
  return (parsed ?? 2).clamp(1, 10);
}

/// A reusable AI request preset shown in the task center.
class AiTask {
  const AiTask({
    required this.id,
    required this.name,
    required this.prompt,
    required this.model,
    required this.informationSources,
    this.searchDepth = AiSearchDepth.standard,
    this.timeRange = AiTimeRange.any,
    this.minimumIndependentSources = 2,
    this.outputFormat = AiOutputFormat.answer,
    this.useAihotMcp = false,
  });

  final String id;
  final String name;
  final String prompt;
  final String model;
  final List<String> informationSources;
  final AiSearchDepth searchDepth;
  final AiTimeRange timeRange;
  final int minimumIndependentSources;
  final AiOutputFormat outputFormat;
  final bool useAihotMcp;

  AiTask copyWith({
    String? id,
    String? name,
    String? prompt,
    String? model,
    List<String>? informationSources,
    AiSearchDepth? searchDepth,
    AiTimeRange? timeRange,
    int? minimumIndependentSources,
    AiOutputFormat? outputFormat,
    bool? useAihotMcp,
  }) => AiTask(
    id: id ?? this.id,
    name: name ?? this.name,
    prompt: prompt ?? this.prompt,
    model: model ?? this.model,
    informationSources: informationSources ?? this.informationSources,
    searchDepth: searchDepth ?? this.searchDepth,
    timeRange: timeRange ?? this.timeRange,
    minimumIndependentSources:
        minimumIndependentSources ?? this.minimumIndependentSources,
    outputFormat: outputFormat ?? this.outputFormat,
    useAihotMcp: useAihotMcp ?? this.useAihotMcp,
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'prompt': prompt,
    'model': model,
    'informationSources': informationSources,
    'searchDepth': searchDepth.name,
    'timeRange': timeRange.name,
    'minimumIndependentSources': _minimumIndependentSources(
      minimumIndependentSources,
    ),
    'outputFormat': outputFormat.name,
    'useAihotMcp': useAihotMcp,
  };

  factory AiTask.fromJson(Map<String, dynamic> json) {
    final id = json['id']?.toString().trim() ?? '';
    final name = json['name']?.toString().trim() ?? '';
    final prompt = json['prompt']?.toString().trim() ?? '';
    final model = json['model']?.toString().trim() ?? '';
    if (id.isEmpty || name.isEmpty || prompt.isEmpty || model.isEmpty) {
      throw const FormatException('任务格式无效');
    }
    return AiTask(
      id: id,
      name: name,
      prompt: prompt,
      model: model,
      informationSources: _normalizeSources(
        _decodeList(
          jsonEncode(json['informationSources']),
        ).map((value) => value.toString()),
      ),
      // All fields below are optional so presets saved before the search-agent
      // upgrade remain valid without a migration.
      searchDepth: _enumFromName(
        AiSearchDepth.values,
        json['searchDepth'],
        AiSearchDepth.standard,
      ),
      timeRange: _enumFromName(
        AiTimeRange.values,
        json['timeRange'],
        AiTimeRange.any,
      ),
      minimumIndependentSources: _minimumIndependentSources(
        json['minimumIndependentSources'],
      ),
      outputFormat: _enumFromName(
        AiOutputFormat.values,
        json['outputFormat'],
        AiOutputFormat.answer,
      ),
      useAihotMcp: json['useAihotMcp'] == true,
    );
  }
}

List<String> _normalizeSources(Iterable<String> sources) {
  final normalized = <String>[];
  final seen = <String>{};
  for (final source in sources) {
    final value = source.trim();
    if (_isHttpUrl(value) && seen.add(value)) normalized.add(value);
  }
  return normalized;
}

List<dynamic> _decodeList(String? raw) {
  if (raw == null || raw.isEmpty) return const [];
  try {
    final decoded = jsonDecode(raw);
    return decoded is List ? decoded : const [];
  } on FormatException {
    return const [];
  }
}

bool _isHttpUrl(String value) {
  final uri = Uri.tryParse(value);
  return uri != null &&
      (uri.scheme == 'https' || uri.scheme == 'http') &&
      uri.host.isNotEmpty;
}

/// Local persistence for global information sources and task-center presets.
/// API keys remain in [FlutterSecureStorage] through `AiSettingsStore`.
class AiAutomationStore {
  AiAutomationStore({Future<SharedPreferences> Function()? preferencesLoader})
    : _preferencesLoader = preferencesLoader ?? SharedPreferences.getInstance;

  static const informationSourcesKey = 'ai_information_sources';
  static const tasksKey = 'ai_task_center_tasks';
  static const taskExamplesSeededKey = 'ai_task_examples_seeded_v1';
  static const _legacyScheduledTasksKey = 'ai_scheduled_tasks';
  static bool _legacyCleanupDone = false;

  final Future<SharedPreferences> Function() _preferencesLoader;

  static List<AiTask> exampleTasks(String model) {
    final selectedModel = model.trim().isEmpty ? 'deepseek-chat' : model.trim();
    return [
      AiTask(
        id: 'example-daily-ai-briefing',
        name: '每日 AI 简报',
        prompt:
            '搜索并整理过去 24 小时全球 AI 领域最重要的新闻。聚焦模型发布、产品更新、研究突破、行业合作和政策变化；合并重复事件，说明事件时间和影响，为每条提供可打开的原始来源。',
        model: selectedModel,
        informationSources: const [],
        searchDepth: AiSearchDepth.deep,
        timeRange: AiTimeRange.last24Hours,
        minimumIndependentSources: 3,
        outputFormat: AiOutputFormat.briefing,
        useAihotMcp: true,
      ),
      AiTask(
        id: 'example-daily-stock-briefing',
        name: '每日股票简报',
        prompt:
            '搜索并整理过去 24 小时对全球股市有重要影响的信息。覆盖主要指数、宏观数据、央行动态、重要公司财报与公告、板块异动和当日风险；明确区分事实与观点，标注数据时间，附上可打开的权威来源。不构成投资建议。',
        model: selectedModel,
        informationSources: const [],
        searchDepth: AiSearchDepth.deep,
        timeRange: AiTimeRange.last24Hours,
        minimumIndependentSources: 3,
        outputFormat: AiOutputFormat.briefing,
      ),
    ];
  }

  /// Adds the two editable examples once. The marker is deliberately separate
  /// from the task list, so deleting an example does not make it reappear.
  Future<void> seedExampleTasks(String model) async {
    final preferences = await _preferencesLoader();
    if (preferences.getBool(taskExamplesSeededKey) == true) return;
    final tasks = await loadTasks();
    final ids = tasks.map((task) => task.id).toSet();
    tasks.addAll(exampleTasks(model).where((task) => ids.add(task.id)));
    await _saveTasks(tasks);
    await preferences.setBool(taskExamplesSeededKey, true);
  }

  Future<List<String>> loadInformationSources() async => _normalizeSources(
    _decodeList(
      (await _preferencesLoader()).getString(informationSourcesKey),
    ).map((value) => value.toString()),
  );

  Future<void> saveInformationSources(Iterable<String> sources) async {
    await (await _preferencesLoader()).setString(
      informationSourcesKey,
      jsonEncode(_normalizeSources(sources)),
    );
  }

  Future<List<AiTask>> loadTasks() async {
    final preferences = await _preferencesLoader();
    // The scheduler has been retired. Discard its stored definitions the first
    // time the task center is opened, so no background-task data is retained.
    if (!_legacyCleanupDone) {
      await preferences.remove(_legacyScheduledTasksKey);
      _legacyCleanupDone = true;
    }
    final tasks = <AiTask>[];
    final ids = <String>{};
    for (final item in _decodeList(preferences.getString(tasksKey))) {
      if (item is! Map) continue;
      try {
        final task = AiTask.fromJson(Map<String, dynamic>.from(item));
        if (ids.add(task.id)) tasks.add(task);
      } on FormatException {
        // Ignore malformed local data while keeping valid presets available.
      }
    }
    return tasks;
  }

  Future<void> upsertTask(AiTask task) async {
    final tasks = await loadTasks();
    final index = tasks.indexWhere((item) => item.id == task.id);
    if (index < 0) {
      tasks.add(task);
    } else {
      tasks[index] = task;
    }
    await _saveTasks(tasks);
  }

  Future<void> deleteTask(String id) async {
    final tasks = await loadTasks();
    await _saveTasks(tasks.where((task) => task.id != id));
  }

  Future<void> _saveTasks(Iterable<AiTask> tasks) async {
    final unique = <AiTask>[];
    final ids = <String>{};
    for (final task in tasks) {
      if (task.id.trim().isEmpty ||
          task.name.trim().isEmpty ||
          task.prompt.trim().isEmpty ||
          task.model.trim().isEmpty) {
        continue;
      }
      if (ids.add(task.id)) unique.add(task);
    }
    await (await _preferencesLoader()).setString(
      tasksKey,
      jsonEncode(unique.map((task) => task.toJson()).toList()),
    );
  }
}
