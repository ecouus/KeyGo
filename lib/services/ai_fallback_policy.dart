/// Controls whether AI answers must use live web search.
enum AiConnectivityMode {
  /// Fail the request if web search is unavailable.
  webRequired,

  /// Prefer web search, but allow one plain-answer retry when the provider
  /// explicitly reports that the web-search tool is unsupported.
  webPreferred,
}

/// User-visible provenance of a completed AI answer.
enum AiAnswerConnectivity { webSearched, notWebSearched }

extension AiAnswerConnectivityLabel on AiAnswerConnectivity {
  String get label => switch (this) {
    AiAnswerConnectivity.webSearched => '已联网搜索',
    AiAnswerConnectivity.notWebSearched => '本次未联网',
  };
}

/// Why a web-search request failed.
enum AiWebFailureKind {
  toolUnsupported,
  authentication,
  permissionDenied,
  rateLimited,
  network,
  server,
  invalidRequest,
  unknown,
}

/// A deliberately conservative policy for retrying without web search.
///
/// Falling back creates a second billable request, so it is allowed only when
/// the user opted into [AiConnectivityMode.webPreferred] and the provider
/// explicitly says the web-search tool is unsupported. Authentication,
/// permission, rate-limit, server and network failures never trigger a retry.
abstract final class AiFallbackPolicy {
  static bool mayRetryWithoutWeb({
    required AiConnectivityMode mode,
    required AiWebFailureKind failure,
  }) =>
      mode == AiConnectivityMode.webPreferred &&
      failure == AiWebFailureKind.toolUnsupported;

  /// Classifies an HTTP failure returned by an OpenAI-compatible provider.
  ///
  /// [responseBody] is inspected only for an explicit unsupported-tool signal.
  /// Vague messages such as "web search failed" remain [unknown] and do not
  /// permit a fallback.
  static AiWebFailureKind classifyHttpFailure(
    int statusCode,
    String responseBody,
  ) {
    if (statusCode == 401) return AiWebFailureKind.authentication;
    if (statusCode == 403) return AiWebFailureKind.permissionDenied;
    if (statusCode == 429) return AiWebFailureKind.rateLimited;
    if (statusCode >= 500) return AiWebFailureKind.server;

    final message = responseBody.toLowerCase();
    final namesWebTool =
        message.contains('web_search') ||
        message.contains('web search') ||
        message.contains('web-search');
    final explicitlyUnsupported =
        message.contains('not supported') ||
        message.contains('unsupported') ||
        message.contains('does not support') ||
        message.contains('unknown tool') ||
        message.contains('unrecognized tool');
    if (namesWebTool && explicitlyUnsupported) {
      return AiWebFailureKind.toolUnsupported;
    }
    if (statusCode >= 400 && statusCode < 500) {
      return AiWebFailureKind.invalidRequest;
    }
    return AiWebFailureKind.unknown;
  }
}
