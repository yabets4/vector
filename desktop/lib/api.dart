import 'dart:async';
import 'dart:convert';
import 'dart:io';

typedef J = Map<String, dynamic>;

class ApiError implements Exception {
  final String message;
  ApiError(this.message);
  @override
  String toString() => message;
}

/// Thin client for the FastAPI backend in api/server.py.
class Api {
  static const base = 'http://127.0.0.1:8000';
  static final HttpClient _http = HttpClient()..connectionTimeout = const Duration(seconds: 4);

  static Future<dynamic> req(String path,
      {String method = 'GET', Object? body, Duration timeout = const Duration(seconds: 60)}) async {
    final rq = await _http.openUrl(method, Uri.parse('$base$path')).timeout(timeout);
    rq.headers.contentType = ContentType.json;
    if (body != null) rq.add(utf8.encode(jsonEncode(body)));
    final rs = await rq.close().timeout(timeout);
    final text = await rs.transform(const Utf8Decoder(allowMalformed: true)).join().timeout(timeout);
    if (rs.statusCode >= 400) {
      var msg = '${rs.statusCode} ${rs.reasonPhrase}';
      try {
        final d = (jsonDecode(text) as Map)['detail'];
        if (d != null) msg = d is String ? d : jsonEncode(d);
      } catch (_) {/* not JSON */}
      throw ApiError(msg);
    }
    return text.isEmpty ? null : jsonDecode(text);
  }

  static Future<J> _j(String path, {String method = 'GET', Object? body}) async =>
      (await req(path, method: method, body: body)) as J;

  static Future<J> screen() => _j('/api/screen');
  static Future<J> company(String sym) => _j('/api/companies/${Uri.encodeComponent(sym)}');
  static Future<J> system() => _j('/api/system');
  static Future<List<dynamic>> jobs() async => (await req('/api/jobs')) as List<dynamic>;
  static Future<J> createJob(List<String> symbols, [String backend = 'ollama']) =>
      _j('/api/jobs', method: 'POST', body: {'symbols': symbols, 'backend': backend});
  static Future<J> collector() => _j('/api/collector');
  static Future<J> runCollector(bool full) => _j('/api/collector/run', method: 'POST', body: {'full': full});
  static Future<J> setSchedule(J p) => _j('/api/scheduler', method: 'POST', body: p);
  static Future<J> value() => _j('/api/value');
  static Future<J> valueSettings(J p) => _j('/api/value/settings', method: 'POST', body: p);
  static Future<J> agent() => _j('/api/agent');
  static Future<J> agentSettings(J p) => _j('/api/agent/settings', method: 'POST', body: p);
  static Future<J> ask(String question, List<J> history, String backend) =>
      _j('/api/agent/ask', method: 'POST', body: {'question': question, 'history': history, 'backend': backend});
  static Future<J> run(String id) => _j('/api/agent/runs/$id');
  static Future<void> cancelRun(String id) => req('/api/agent/runs/$id/cancel', method: 'POST');
}
