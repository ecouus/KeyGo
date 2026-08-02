import 'dart:convert';

import 'package:aggregate_search/services/mcp_client.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  test('MCP 可完成握手、工具发现和只读调用', () async {
    final methods = <String>[];
    final client = MockClient((request) async {
      final payload = jsonDecode(request.body) as Map<String, dynamic>;
      final method = payload['method'] as String;
      methods.add(method);
      final result = switch (method) {
        'initialize' => {
          'protocolVersion': McpClient.protocolVersion,
          'capabilities': {
            'tools': {'listChanged': true},
          },
          'serverInfo': {'name': 'aihot', 'version': '1.0.0'},
        },
        'tools/list' => {
          'tools': [
            {'name': 'aihot_get_latest', 'description': 'Latest AI news'},
          ],
        },
        'tools/call' => {
          'content': [
            {'type': 'text', 'text': 'AI news with https://example.com'},
          ],
          'isError': false,
        },
        _ => <String, dynamic>{},
      };
      return http.Response(
        'event: message\ndata: ${jsonEncode({'jsonrpc': '2.0', 'id': payload['id'], 'result': result})}\n\n',
        200,
        headers: {'content-type': 'text/event-stream'},
      );
    });
    final mcp = McpClient(
      endpoint: Uri.parse('https://example.com/mcp'),
      client: client,
    );

    await mcp.initialize();
    final tools = await mcp.listTools();
    final result = await mcp.callTool('aihot_get_latest', {'limit': 5});

    expect(tools.single.name, 'aihot_get_latest');
    expect(result, contains('https://example.com'));
    expect(methods, ['initialize', 'tools/list', 'tools/call']);
  });
}
