import 'dart:convert';

import 'package:http/http.dart' as http;

class McpTool {
  const McpTool({required this.name, required this.description});

  final String name;
  final String description;
}

class McpClient {
  McpClient({required this.endpoint, http.Client? client})
    : _client = client ?? http.Client(),
      _ownsClient = client == null;

  final Uri endpoint;
  final http.Client _client;
  final bool _ownsClient;
  var _requestId = 0;

  static const protocolVersion = '2025-06-18';

  Future<Map<String, dynamic>> initialize() => _request('initialize', {
    'protocolVersion': protocolVersion,
    'capabilities': <String, dynamic>{},
    'clientInfo': {'name': 'KeyGo', 'version': '1.0.0'},
  });

  Future<List<McpTool>> listTools() async {
    final result = await _request('tools/list', <String, dynamic>{});
    final tools = result['tools'];
    if (tools is! List) return const [];
    return tools
        .whereType<Map>()
        .map((item) {
          final map = Map<String, dynamic>.from(item);
          return McpTool(
            name: map['name']?.toString() ?? '',
            description: map['description']?.toString() ?? '',
          );
        })
        .where((tool) => tool.name.isNotEmpty)
        .toList();
  }

  Future<String> callTool(String name, Map<String, dynamic> arguments) async {
    final result = await _request('tools/call', {
      'name': name,
      'arguments': arguments,
    });
    if (result['isError'] == true) throw StateError('MCP 工具执行失败');
    final content = result['content'];
    if (content is! List) return jsonEncode(result);
    final text = content
        .whereType<Map>()
        .map((item) => item['text'])
        .whereType<String>()
        .where((value) => value.trim().isNotEmpty)
        .join('\n');
    return text.isEmpty ? jsonEncode(result) : text;
  }

  Future<Map<String, dynamic>> _request(
    String method,
    Map<String, dynamic> params,
  ) async {
    final response = await _client
        .post(
          endpoint,
          headers: const {
            'Content-Type': 'application/json',
            'Accept': 'application/json, text/event-stream',
            'MCP-Protocol-Version': protocolVersion,
          },
          body: jsonEncode({
            'jsonrpc': '2.0',
            'id': ++_requestId,
            'method': method,
            'params': params,
          }),
        )
        .timeout(const Duration(seconds: 20));
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw StateError('MCP HTTP ${response.statusCode}');
    }
    final payload = _decodeResponse(response.body);
    if (payload['error'] case final error?) {
      final message = error is Map ? error['message'] : error;
      throw StateError('MCP：${message ?? '未知错误'}');
    }
    final result = payload['result'];
    if (result is! Map) throw const FormatException('MCP 返回格式无效');
    return Map<String, dynamic>.from(result);
  }

  static Map<String, dynamic> _decodeResponse(String body) {
    for (final line in const LineSplitter().convert(body)) {
      if (!line.startsWith('data:')) continue;
      final value = jsonDecode(line.substring(5).trim());
      if (value is Map) return Map<String, dynamic>.from(value);
    }
    final value = jsonDecode(body);
    if (value is Map) return Map<String, dynamic>.from(value);
    throw const FormatException('MCP 返回格式无效');
  }

  void close() {
    if (_ownsClient) _client.close();
  }
}

class AihotMcp {
  AihotMcp({McpClient? client})
    : _client =
          client ??
          McpClient(endpoint: Uri.parse('https://aihot.virxact.com/api/mcp'));

  final McpClient _client;

  Future<List<McpTool>> testConnection() async {
    await _client.initialize();
    return _client.listTools();
  }

  Future<String> collectContext({
    required String query,
    required bool latest24Hours,
    required bool briefing,
    required int limit,
  }) async {
    await _client.initialize();
    final result = briefing
        ? await _client.callTool('aihot_get_latest', {
            'window': latest24Hours ? '24h' : '7d',
            'mode': 'selected',
            'limit': limit.clamp(1, 30),
          })
        : await _client.callTool('aihot_search', {
            'q': query.length > 200 ? query.substring(0, 200) : query,
            'window': latest24Hours ? '24h' : '7d',
            'limit': limit.clamp(1, 30),
          });
    return result;
  }

  void close() => _client.close();
}
