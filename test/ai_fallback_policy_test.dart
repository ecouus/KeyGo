import 'package:flutter_test/flutter_test.dart';
import 'package:aggregate_search/services/ai_fallback_policy.dart';

void main() {
  group('AiFallbackPolicy', () {
    test('only explicit unsupported tool can fall back in preferred mode', () {
      expect(
        AiFallbackPolicy.mayRetryWithoutWeb(
          mode: AiConnectivityMode.webPreferred,
          failure: AiWebFailureKind.toolUnsupported,
        ),
        isTrue,
      );
      for (final failure in AiWebFailureKind.values.where(
        (value) => value != AiWebFailureKind.toolUnsupported,
      )) {
        expect(
          AiFallbackPolicy.mayRetryWithoutWeb(
            mode: AiConnectivityMode.webPreferred,
            failure: failure,
          ),
          isFalse,
          reason: failure.name,
        );
      }
    });

    test('required mode never falls back', () {
      expect(
        AiFallbackPolicy.mayRetryWithoutWeb(
          mode: AiConnectivityMode.webRequired,
          failure: AiWebFailureKind.toolUnsupported,
        ),
        isFalse,
      );
    });

    test('classifies explicit unsupported web tool response', () {
      expect(
        AiFallbackPolicy.classifyHttpFailure(
          400,
          '{"error":{"message":"Tool web_search is not supported"}}',
        ),
        AiWebFailureKind.toolUnsupported,
      );
      expect(
        AiFallbackPolicy.classifyHttpFailure(400, 'Unknown tool: web_search'),
        AiWebFailureKind.toolUnsupported,
      );
    });

    test('401, 403 and 429 override misleading response messages', () {
      for (final entry in {
        401: AiWebFailureKind.authentication,
        403: AiWebFailureKind.permissionDenied,
        429: AiWebFailureKind.rateLimited,
      }.entries) {
        expect(
          AiFallbackPolicy.classifyHttpFailure(
            entry.key,
            'web_search unsupported',
          ),
          entry.value,
        );
      }
    });

    test('vague errors cannot trigger a second request', () {
      expect(
        AiFallbackPolicy.classifyHttpFailure(400, 'web search failed'),
        AiWebFailureKind.invalidRequest,
      );
      expect(
        AiFallbackPolicy.classifyHttpFailure(503, 'web_search unsupported'),
        AiWebFailureKind.server,
      );
    });

    test('answer labels clearly disclose connectivity', () {
      expect(AiAnswerConnectivity.webSearched.label, '已联网搜索');
      expect(AiAnswerConnectivity.notWebSearched.label, '本次未联网');
    });
  });
}
