/// The provider-independent orchestration layer for a research-style search.
///
/// Network providers belong behind [SearchExecutor]. This keeps planning,
/// evidence ranking and stopping rules deterministic and testable in Flutter.
library;

import 'dart:async';
import 'dart:math' as math;

enum SearchSourceKind {
  userPreferred,
  official,
  academic,
  reputableMedia,
  community,
  unknown,
}

extension SearchSourceKindScore on SearchSourceKind {
  /// Baseline trust. It is deliberately not a truth score.
  double get quality => switch (this) {
    SearchSourceKind.userPreferred => 1,
    SearchSourceKind.official => .95,
    SearchSourceKind.academic => .9,
    SearchSourceKind.reputableMedia => .75,
    SearchSourceKind.community => .45,
    SearchSourceKind.unknown => .55,
  };
}

enum EvidenceStance { supports, contradicts, neutral }

enum EvidenceSufficiency { insufficient, partial, sufficient, conflicting }

class SearchSource {
  const SearchSource({
    required this.url,
    required this.title,
    this.kind = SearchSourceKind.unknown,
    this.publishedAt,
  });

  final String url;
  final String title;
  final SearchSourceKind kind;
  final DateTime? publishedAt;

  String get domain => Uri.tryParse(url)?.host.toLowerCase() ?? '';
}

/// A quote or page excerpt that can support one part of an answer.
class SearchEvidence {
  const SearchEvidence({
    required this.id,
    required this.queryId,
    required this.source,
    required this.excerpt,
    required this.relevance,
    this.claimKey,
    this.stance = EvidenceStance.neutral,
    this.retrievedAt,
  }) : assert(relevance >= 0 && relevance <= 1);

  final String id;
  final String queryId;
  final SearchSource source;
  final String excerpt;
  final double relevance;

  /// Same keys represent statements that should be cross-checked together.
  final String? claimKey;
  final EvidenceStance stance;
  final DateTime? retrievedAt;
}

class RankedEvidence {
  const RankedEvidence({
    required this.evidence,
    required this.score,
    required this.sourceQuality,
    required this.freshness,
    required this.corroboration,
  });

  final SearchEvidence evidence;
  final double score;
  final double sourceQuality;
  final double freshness;
  final double corroboration;
}

class SearchQuery {
  const SearchQuery({required this.id, required this.text, this.goal = ''});

  final String id;
  final String text;
  final String goal;
}

class SearchPlan {
  const SearchPlan({
    required this.question,
    required this.queries,
    this.round = 1,
  }) : assert(round > 0);

  final String question;
  final List<SearchQuery> queries;
  final int round;
}

class SearchPlanningRequest {
  const SearchPlanningRequest({
    required this.question,
    required this.round,
    required this.previousEvidence,
    required this.preferredDomains,
  });

  final String question;
  final int round;
  final List<SearchEvidence> previousEvidence;
  final List<String> preferredDomains;
}

/// Let an LLM turn a question and observed evidence into focused sub-queries.
abstract interface class SearchPlanner {
  Future<SearchPlan> createPlan(SearchPlanningRequest request);
}

/// Lets a search, crawling or tool-calling implementation fetch evidence.
abstract interface class SearchExecutor {
  Future<List<SearchEvidence>> search(SearchQuery query);
}

class SearchSufficiencyReport {
  const SearchSufficiencyReport({
    required this.status,
    required this.coveredQueries,
    required this.totalQueries,
    required this.independentDomains,
    required this.reason,
  });

  final EvidenceSufficiency status;
  final int coveredQueries;
  final int totalQueries;
  final int independentDomains;
  final String reason;
}

/// Scores evidence and explicitly reports when the agent needs another round.
abstract final class EvidenceEvaluator {
  static List<RankedEvidence> rank(
    Iterable<SearchEvidence> evidence, {
    DateTime? now,
  }) {
    final all = evidence.toList(growable: false);
    final evaluationTime = now ?? DateTime.now();
    final claims = <String, Set<String>>{};
    for (final item in all) {
      final key = item.claimKey;
      final domain = item.source.domain;
      if (key != null && key.isNotEmpty && domain.isNotEmpty) {
        claims.putIfAbsent(key, () => <String>{}).add(domain);
      }
    }
    final ranked = all.map((item) {
      final sourceQuality = item.source.kind.quality;
      final freshness = _freshness(item.source.publishedAt, evaluationTime);
      final sourceCount = claims[item.claimKey]?.length ?? 1;
      final corroboration = math.min(1, (sourceCount - 1) / 2).toDouble();
      final score =
          (item.relevance * .45) +
          (sourceQuality * .25) +
          (freshness * .15) +
          (corroboration * .15);
      return RankedEvidence(
        evidence: item,
        score: score,
        sourceQuality: sourceQuality,
        freshness: freshness,
        corroboration: corroboration,
      );
    }).toList()..sort((left, right) => right.score.compareTo(left.score));
    return ranked;
  }

  static SearchSufficiencyReport assess(
    SearchPlan plan,
    Iterable<SearchEvidence> evidence, {
    DateTime? now,
  }) {
    final ranked = rank(evidence, now: now);
    final usable = ranked.where((item) => item.score >= .55).toList();
    final covered = usable.map((item) => item.evidence.queryId).toSet();
    final domains = usable
        .map((item) => item.evidence.source.domain)
        .where((domain) => domain.isNotEmpty)
        .toSet();
    final hasConflict = _hasConflict(usable.map((item) => item.evidence));
    if (hasConflict) {
      return SearchSufficiencyReport(
        status: EvidenceSufficiency.conflicting,
        coveredQueries: covered.length,
        totalQueries: plan.queries.length,
        independentDomains: domains.length,
        reason: '可靠来源对同一结论存在冲突，需要在答案中披露。',
      );
    }
    if (usable.isEmpty) {
      return SearchSufficiencyReport(
        status: EvidenceSufficiency.insufficient,
        coveredQueries: 0,
        totalQueries: plan.queries.length,
        independentDomains: 0,
        reason: '尚未找到足够相关且可引用的证据。',
      );
    }
    final fullyCovered =
        plan.queries.isNotEmpty &&
        plan.queries.every((query) => covered.contains(query.id));
    if (fullyCovered && domains.length >= 2) {
      return SearchSufficiencyReport(
        status: EvidenceSufficiency.sufficient,
        coveredQueries: covered.length,
        totalQueries: plan.queries.length,
        independentDomains: domains.length,
        reason: '所有搜索方向均有证据，并由多个独立域名交叉支撑。',
      );
    }
    return SearchSufficiencyReport(
      status: EvidenceSufficiency.partial,
      coveredQueries: covered.length,
      totalQueries: plan.queries.length,
      independentDomains: domains.length,
      reason: '已有部分证据，但仍缺少搜索方向覆盖或独立来源验证。',
    );
  }

  static double _freshness(DateTime? publishedAt, DateTime now) {
    if (publishedAt == null) return .45;
    final age = now.difference(publishedAt).inDays;
    if (age <= 1) return 1;
    if (age <= 7) return .9;
    if (age <= 30) return .75;
    if (age <= 180) return .55;
    return .3;
  }

  static bool _hasConflict(Iterable<SearchEvidence> evidence) {
    final stancesByClaim = <String, Set<EvidenceStance>>{};
    for (final item in evidence) {
      final key = item.claimKey;
      if (key == null || key.isEmpty || item.stance == EvidenceStance.neutral) {
        continue;
      }
      stancesByClaim
          .putIfAbsent(key, () => <EvidenceStance>{})
          .add(item.stance);
    }
    return stancesByClaim.values.any(
      (stances) =>
          stances.contains(EvidenceStance.supports) &&
          stances.contains(EvidenceStance.contradicts),
    );
  }
}

enum SearchAgentEventType {
  planningStarted,
  planReady,
  queryStarted,
  queryCompleted,
  evidenceEvaluated,
  completed,
}

class SearchAgentEvent {
  const SearchAgentEvent({
    required this.type,
    this.plan,
    this.query,
    this.evidence = const [],
    this.report,
  });

  final SearchAgentEventType type;
  final SearchPlan? plan;
  final SearchQuery? query;
  final List<SearchEvidence> evidence;
  final SearchSufficiencyReport? report;
}

/// A bounded search loop. It never performs more than [maxRounds] planning
/// passes, and surfaces every transition so the UI can explain its work.
class SearchAgent {
  SearchAgent({
    required this.planner,
    required this.executor,
    this.maxRounds = 3,
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now,
       assert(maxRounds > 0);

  final SearchPlanner planner;
  final SearchExecutor executor;
  final int maxRounds;
  final DateTime Function() _clock;

  Stream<SearchAgentEvent> run({
    required String question,
    List<String> preferredDomains = const [],
  }) async* {
    final allEvidence = <SearchEvidence>[];
    for (var round = 1; round <= maxRounds; round++) {
      yield const SearchAgentEvent(type: SearchAgentEventType.planningStarted);
      final plan = await planner.createPlan(
        SearchPlanningRequest(
          question: question,
          round: round,
          previousEvidence: List.unmodifiable(allEvidence),
          preferredDomains: List.unmodifiable(preferredDomains),
        ),
      );
      yield SearchAgentEvent(type: SearchAgentEventType.planReady, plan: plan);
      for (final query in plan.queries) {
        yield SearchAgentEvent(
          type: SearchAgentEventType.queryStarted,
          plan: plan,
          query: query,
        );
        final found = await executor.search(query);
        allEvidence.addAll(found);
        yield SearchAgentEvent(
          type: SearchAgentEventType.queryCompleted,
          plan: plan,
          query: query,
          evidence: List.unmodifiable(found),
        );
      }
      final report = EvidenceEvaluator.assess(plan, allEvidence, now: _clock());
      yield SearchAgentEvent(
        type: SearchAgentEventType.evidenceEvaluated,
        plan: plan,
        evidence: List.unmodifiable(allEvidence),
        report: report,
      );
      if (report.status == EvidenceSufficiency.sufficient ||
          report.status == EvidenceSufficiency.conflicting ||
          round == maxRounds) {
        yield SearchAgentEvent(
          type: SearchAgentEventType.completed,
          plan: plan,
          evidence: List.unmodifiable(allEvidence),
          report: report,
        );
        return;
      }
    }
  }
}
