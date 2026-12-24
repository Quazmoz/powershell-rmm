import 'dart:convert';
import 'package:http/http.dart' as http;
import '../models/app_models.dart';

/// Local transport only. The session token is never persisted or compiled in.
class ServerManagementService {
  ServerManagementService({
    required String baseUrl,
    required String operatorToken,
  }) : _base = _validateBase(baseUrl),
       _token = _validateToken(operatorToken);

  final Uri _base;
  final String _token;

  static Uri _validateBase(String raw) {
    final uri = Uri.tryParse(raw);
    if (uri == null ||
        uri.scheme != 'http' ||
        (uri.host != '127.0.0.1' && uri.host != '::1') ||
        !uri.hasPort ||
        uri.port < 1 ||
        uri.port > 65535 ||
        uri.userInfo.isNotEmpty ||
        uri.hasQuery ||
        uri.hasFragment ||
        (uri.path.isNotEmpty && uri.path != '/')) {
      throw const FormatException(
        'Only literal loopback HTTP URLs are allowed.',
      );
    }
    return uri;
  }

  static String _validateToken(String token) {
    if (token.length < 32 ||
        token.length > 256 ||
        token.codeUnits.any((value) => value < 33 || value > 126)) {
      throw const FormatException('Invalid operator token.');
    }
    return token;
  }

  Future<http.Response> _request(String method, List<String> path) async {
    final client = http.Client();
    try {
      final req = http.Request(method, _base.replace(pathSegments: path))
        ..followRedirects = false
        ..headers['Authorization'] = 'Bearer $_token';
      final streamed = await client
          .send(req)
          .timeout(const Duration(seconds: 20));
      return await http.Response.fromStream(
        streamed,
      ).timeout(const Duration(seconds: 20));
    } finally {
      client.close();
    }
  }

  Future<List<String>> getConnectedAgents() async {
    final response = await _request('GET', ['api', 'listAgents']);
    if (response.statusCode != 200) throw StateError('Hub request failed.');
    final data = jsonDecode(response.body) as Map<String, dynamic>;
    return List<String>.from(data['agents'] as List);
  }

  Future<AgentResponseResult> _read(
    String agentId,
    String action,
    String method,
  ) async {
    try {
      final response = await _request(method, [
        'api',
        'agents',
        agentId,
        action,
      ]);
      if (response.statusCode != 200) {
        return AgentResponseResult(
          success: false,
          message: 'Hub returned HTTP ${response.statusCode}.',
        );
      }
      return AgentResponseResult.fromHttpResponse(
        jsonDecode(response.body) as Map<String, dynamic>,
      );
    } catch (_) {
      return AgentResponseResult(
        success: false,
        message: 'Unable to read agent status.',
      );
    }
  }

  Future<AgentResponseResult> getDiskSpace(String serverName) =>
      _read(serverName, 'diskSpace', 'POST');

  Future<AgentResponseResult> getServerStatus(String serverName) =>
      getDiskSpace(serverName);

  Future<AgentResponseResult> getOSInfo(String serverName) =>
      _read(serverName, 'os_info', 'GET');
}
