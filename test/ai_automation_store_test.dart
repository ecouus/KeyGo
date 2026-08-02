import 'dart:convert';

import 'package:aggregate_search/services/ai_automation_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  AiAutomationStore store() => AiAutomationStore();

  const task = AiTask(
    id: 'ai-brief',
    name: 'AI 界简报',
    prompt: '总结昨天的 AI 行业重要新闻',
    model: 'deepseek-chat',
    informationSources: ['https://example.com/ai'],
    searchDepth: AiSearchDepth.deep,
    timeRange: AiTimeRange.last24Hours,
    minimumIndependentSources: 3,
    outputFormat: AiOutputFormat.briefing,
    useAihotMcp: true,
  );

  test('信息源仅保存唯一的 HTTP(S) 链接', () async {
    final repository = store();
    await repository.saveInformationSources([
      ' https://example.com/news ',
      'https://example.com/news',
      'ftp://example.com/file',
      'not a url',
    ]);

    expect(await repository.loadInformationSources(), [
      'https://example.com/news',
    ]);
  });

  test('任务中心可持久化、更新和删除独立配置', () async {
    final repository = store();
    await repository.upsertTask(task);
    await repository.upsertTask(task.copyWith(model: 'deepseek-reasoner'));

    final saved = await repository.loadTasks();
    expect(saved, hasLength(1));
    expect(saved.single.model, 'deepseek-reasoner');
    expect(saved.single.informationSources, ['https://example.com/ai']);
    expect(saved.single.searchDepth, AiSearchDepth.deep);
    expect(saved.single.timeRange, AiTimeRange.last24Hours);
    expect(saved.single.minimumIndependentSources, 3);
    expect(saved.single.outputFormat, AiOutputFormat.briefing);
    expect(saved.single.useAihotMcp, isTrue);

    await repository.deleteTask(task.id);
    expect(await repository.loadTasks(), isEmpty);
  });

  test('首次使用会加入两个可编辑的简报示例', () async {
    final repository = store();
    await repository.seedExampleTasks('custom-model');

    final examples = await repository.loadTasks();
    expect(
      examples.map((item) => item.name),
      containsAll(['每日 AI 简报', '每日股票简报']),
    );
    expect(examples.every((item) => item.model == 'custom-model'), isTrue);
    expect(
      examples.every((item) => item.timeRange == AiTimeRange.last24Hours),
      isTrue,
    );
  });

  test('用户删除示例后不会再自动恢复', () async {
    final repository = store();
    await repository.seedExampleTasks('deepseek-chat');
    await repository.deleteTask('example-daily-ai-briefing');
    await repository.seedExampleTasks('deepseek-chat');

    final tasks = await repository.loadTasks();
    expect(
      tasks.where((item) => item.id == 'example-daily-ai-briefing'),
      isEmpty,
    );
    expect(
      tasks.where((item) => item.id == 'example-daily-stock-briefing'),
      hasLength(1),
    );
  });

  test('损坏数据和重复任务不会阻塞有效任务加载', () async {
    SharedPreferences.setMockInitialValues({
      AiAutomationStore.tasksKey: jsonEncode([
        task.toJson(),
        task.toJson(),
        {'id': 'bad', 'name': 'bad'},
      ]),
      'ai_scheduled_tasks': '[]',
    });

    final tasks = await store().loadTasks();
    expect(tasks, hasLength(1));
    expect(tasks.single.id, task.id);
    expect(tasks.single.prompt, task.prompt);
  });

  test('旧版任务会使用搜索 Agent 预设的默认值', () async {
    SharedPreferences.setMockInitialValues({
      AiAutomationStore.tasksKey: jsonEncode([
        {
          'id': 'legacy',
          'name': '旧任务',
          'prompt': '查一下最新消息',
          'model': 'deepseek-chat',
          'informationSources': ['https://example.com'],
        },
      ]),
    });

    final legacyTask = (await store().loadTasks()).single;
    expect(legacyTask.searchDepth, AiSearchDepth.standard);
    expect(legacyTask.timeRange, AiTimeRange.any);
    expect(legacyTask.minimumIndependentSources, 2);
    expect(legacyTask.outputFormat, AiOutputFormat.answer);
    expect(legacyTask.useAihotMcp, isFalse);
  });

  test('任务搜索 Agent 预设会往返保存，并规整无效值', () async {
    final repository = store();
    await repository.upsertTask(
      task.copyWith(
        searchDepth: AiSearchDepth.quick,
        timeRange: AiTimeRange.last7Days,
        minimumIndependentSources: 0,
        outputFormat: AiOutputFormat.timeline,
      ),
    );

    final saved = (await repository.loadTasks()).single;
    expect(saved.searchDepth, AiSearchDepth.quick);
    expect(saved.timeRange, AiTimeRange.last7Days);
    expect(saved.minimumIndependentSources, 1);
    expect(saved.outputFormat, AiOutputFormat.timeline);

    SharedPreferences.setMockInitialValues({
      AiAutomationStore.tasksKey: jsonEncode([
        {
          ...task.toJson(),
          'searchDepth': 'unknown',
          'timeRange': 'unknown',
          'minimumIndependentSources': 99,
          'outputFormat': 'unknown',
        },
      ]),
    });
    final recovered = (await store().loadTasks()).single;
    expect(recovered.searchDepth, AiSearchDepth.standard);
    expect(recovered.timeRange, AiTimeRange.any);
    expect(recovered.minimumIndependentSources, 10);
    expect(recovered.outputFormat, AiOutputFormat.answer);
  });
}
