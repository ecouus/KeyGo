import 'package:aggregate_search/services/search_agent_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final now = DateTime.utc(2026, 8, 2);

  SearchEvidence evidence({
    required String id,
    required String queryId,
    required String url,
    SearchSourceKind kind = SearchSourceKind.official,
    String? claimKey,
    EvidenceStance stance = EvidenceStance.supports,
    double relevance = .9,
  }) => SearchEvidence(
    id: id,
    queryId: queryId,
    source: SearchSource(
      url: url,
      title: id,
      kind: kind,
      publishedAt: now.subtract(const Duration(days: 1)),
    ),
    excerpt: 'Evidence $id',
    relevance: relevance,
    claimKey: claimKey,
    stance: stance,
  );

  test('ranks relevant official corroborated evidence first', () {
    final ranked = EvidenceEvaluator.rank([
      evidence(
        id: 'blog',
        queryId: 'one',
        url: 'https://blog.example.test/story',
        kind: SearchSourceKind.community,
        relevance: .95,
      ),
      evidence(
        id: 'official-a',
        queryId: 'one',
        url: 'https://official.example.test/news',
        claimKey: 'release-date',
      ),
      evidence(
        id: 'official-b',
        queryId: 'one',
        url: 'https://docs.example.test/release',
        kind: SearchSourceKind.academic,
        claimKey: 'release-date',
      ),
    ], now: now);

    expect(ranked.first.evidence.id, 'official-a');
    expect(ranked.first.corroboration, .5);
    expect(ranked.last.evidence.id, 'blog');
  });

  test('marks coverage from two independent domains as sufficient', () {
    const plan = SearchPlan(
      question: 'What changed?',
      queries: [
        SearchQuery(id: 'official', text: 'official updates'),
        SearchQuery(id: 'api', text: 'api changes'),
      ],
    );
    final report = EvidenceEvaluator.assess(plan, [
      evidence(
        id: 'one',
        queryId: 'official',
        url: 'https://news.example.test/update',
      ),
      evidence(id: 'two', queryId: 'api', url: 'https://docs.example.test/api'),
    ], now: now);

    expect(report.status, EvidenceSufficiency.sufficient);
    expect(report.coveredQueries, 2);
    expect(report.independentDomains, 2);
  });

  test(
    'reports contradictory claims instead of silently treating them true',
    () {
      const plan = SearchPlan(
        question: 'Is it released?',
        queries: [SearchQuery(id: 'release', text: 'release status')],
      );
      final report = EvidenceEvaluator.assess(plan, [
        evidence(
          id: 'yes',
          queryId: 'release',
          url: 'https://official.example.test/release',
          claimKey: 'release',
        ),
        evidence(
          id: 'no',
          queryId: 'release',
          url: 'https://other.example.test/release',
          claimKey: 'release',
          stance: EvidenceStance.contradicts,
        ),
      ], now: now);

      expect(report.status, EvidenceSufficiency.conflicting);
    },
  );

  test(
    'agent performs a second bounded round only while evidence is partial',
    () async {
      final planner = _RoundPlanner();
      final agent = SearchAgent(
        planner: planner,
        executor: _FixtureExecutor(now),
        maxRounds: 3,
        clock: () => now,
      );

      final events = await agent.run(question: 'Research this').toList();
      final reports = events
          .where(
            (event) => event.type == SearchAgentEventType.evidenceEvaluated,
          )
          .map((event) => event.report!)
          .toList();

      expect(planner.rounds, 2);
      expect(reports.map((report) => report.status), [
        EvidenceSufficiency.partial,
        EvidenceSufficiency.sufficient,
      ]);
      expect(events.last.type, SearchAgentEventType.completed);
      expect(events.last.evidence, hasLength(3));
    },
  );
}

class _RoundPlanner implements SearchPlanner {
  var rounds = 0;

  @override
  Future<SearchPlan> createPlan(SearchPlanningRequest request) async {
    rounds++;
    if (request.round == 1) {
      return const SearchPlan(
        question: 'Research this',
        queries: [
          SearchQuery(id: 'primary', text: 'primary source'),
          SearchQuery(id: 'missing', text: 'missing evidence'),
        ],
      );
    }
    return const SearchPlan(
      question: 'Research this',
      round: 2,
      queries: [SearchQuery(id: 'follow-up', text: 'cross check')],
    );
  }
}

class _FixtureExecutor implements SearchExecutor {
  _FixtureExecutor(this.now);

  final DateTime now;

  @override
  Future<List<SearchEvidence>> search(SearchQuery query) async {
    SearchEvidence make(String id, String url) => SearchEvidence(
      id: id,
      queryId: query.id,
      source: SearchSource(
        url: url,
        title: id,
        kind: SearchSourceKind.official,
        publishedAt: now,
      ),
      excerpt: id,
      relevance: .9,
    );
    return switch (query.id) {
      'primary' => [make('primary', 'https://one.example.test/a')],
      'follow-up' => [
        make('follow-up', 'https://two.example.test/a'),
        make('second', 'https://three.example.test/a'),
      ],
      _ => [],
    };
  }
}
