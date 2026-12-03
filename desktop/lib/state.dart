import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import 'api.dart';

/// Starts the FastAPI backend if nothing answers on :8000, and stops it on exit
/// (only when this app started it).
class Backend extends ChangeNotifier {
  Process? _proc;
  final List<String> log = [];
  String state = 'checking'; // checking | starting | running | external | failed
  String? message;
  String? root;

  bool get ready => state == 'running' || state == 'external';
  bool get ownsProcess => _proc != null;

  void _add(String line) {
    log.add(line);
    if (log.length > 400) log.removeRange(0, log.length - 400);
    notifyListeners();
  }

  static Future<bool> ping() async {
    try {
      await Api.req('/api/system', timeout: const Duration(seconds: 3));
      return true;
    } catch (_) {
      return false;
    }
  }

  static String? findRoot() {
    bool ok(String d) => File('$d${Platform.pathSeparator}api${Platform.pathSeparator}server.py').existsSync();
    final env = Platform.environment['ESX_ROOT'];
    if (env != null && ok(env)) return env;
    for (final start in [File(Platform.resolvedExecutable).parent, Directory.current]) {
      Directory? d = start;
      for (var i = 0; i < 8 && d != null; i++) {
        if (ok(d.path)) return d.path;
        final p = d.parent;
        d = p.path == d.path ? null : p;
      }
    }
    return ok(r'D:\ESX') ? r'D:\ESX' : null;
  }

  Future<void> ensure() async {
    state = 'checking';
    message = null;
    notifyListeners();
    if (await ping()) {
      state = 'external';
      message = 'Using the API already running on :8000.';
      notifyListeners();
      return;
    }
    root = findRoot();
    if (root == null) {
      state = 'failed';
      message = 'Could not find the ESX folder (api/server.py). Set ESX_ROOT.';
      notifyListeners();
      return;
    }
    state = 'starting';
    message = 'Starting the API in $root';
    notifyListeners();
    for (final exe in ['pythonw', 'python']) {
      try {
        _proc = await Process.start(exe, ['-m', 'uvicorn', 'api.server:app', '--port', '8000'], workingDirectory: root);
        _add('> $exe -m uvicorn api.server:app --port 8000');
        break;
      } on ProcessException catch (e) {
        _add('$exe: ${e.message}');
      }
    }
    final p = _proc;
    if (p == null) {
      state = 'failed';
      message = 'Python was not found on PATH.';
      notifyListeners();
      return;
    }
    for (final s in [p.stdout, p.stderr]) {
      s.transform(const Utf8Decoder(allowMalformed: true)).transform(const LineSplitter()).listen(_add);
    }
    unawaited(p.exitCode.then((code) {
      _add('API process exited with code $code');
      _proc = null;
      if (state != 'external') {
        state = 'failed';
        message = 'The API stopped (exit $code). See the log.';
      }
      notifyListeners();
    }));
    for (var i = 0; i < 90; i++) {
      await Future.delayed(const Duration(milliseconds: 500));
      if (_proc == null) return;
      if (await ping()) {
        state = 'running';
        message = 'API started by this app. It stops when you close the window.';
        notifyListeners();
        return;
      }
    }
    state = 'failed';
    message = 'The API did not answer within 45 s.';
    notifyListeners();
  }

  void stop() {
    _proc?.kill();
    _proc = null;
  }
}

enum Section { screener, value, analyst, data }

class Nav extends ChangeNotifier {
  Section section = Section.screener;
  String? company;
  bool agentOpen = false;
  bool marketOpen = true;

  void go(Section s) {
    section = s;
    company = null;
    notifyListeners();
  }

  void openCompany(String sym) {
    company = sym;
    notifyListeners();
  }

  void back() {
    company = null;
    notifyListeners();
  }

  void toggleAgent([bool? open]) {
    agentOpen = open ?? !agentOpen;
    notifyListeners();
  }

  void toggleMarket() {
    marketOpen = !marketOpen;
    notifyListeners();
  }

  String get title => company ?? switch (section) {
        Section.screener => 'Screener',
        Section.value => 'Value',
        Section.analyst => 'Analyst',
        Section.data => 'Data',
      };

  /// What the agent is told the user is looking at.
  String? get context {
    if (company != null) return company;
    return switch (section) {
      Section.screener => 'the Screener',
      Section.value => 'the Value page',
      Section.data => 'the Data page',
      Section.analyst => null,
    };
  }
}

/// Screen + system status, shared by the sidebar, top bar and pages.
class Market extends ChangeNotifier {
  J? screen;
  J? system;
  Object? error;
  Timer? _t;

  List<J> get rows => [for (final r in (screen?['rows'] as List? ?? const [])) r as J];
  Set<String> get symbols => {for (final r in rows) r['symbol'] as String};

  void start() {
    refresh();
    _t ??= Timer.periodic(const Duration(seconds: 30), (_) => refresh());
  }

  Future<void> refresh() async {
    try {
      final r = await Future.wait([Api.screen(), Api.system()]);
      screen = r[0];
      system = r[1];
      error = null;
    } catch (e) {
      error = e;
    }
    notifyListeners();
  }
}

class Turn {
  final String q;
  J run;
  Turn(this.q, this.run);
  J toJson() => {'q': q, 'run': run};
}

/// One conversation, shared by the Analyst page and the side panel.
class Agent extends ChangeNotifier {
  List<Turn> turns = [];
  J? status;
  Object? statusError;
  bool asking = false;
  String? askError;
  Timer? _poll;
  VoidCallback? onToolsDone;

  /// Every conversation is kept in full under %APPDATA%\esx_desktop\sessions\<id>.json:
  /// questions, answers, tool calls with their full output, timings and model. Nothing is trimmed,
  /// and "New conversation" starts a new file instead of deleting the old one.
  static String get dataDir => '${Platform.environment['APPDATA'] ?? Directory.systemTemp.path}\\esx_desktop';
  static String get sessionsDir => '$dataDir\\sessions';
  File get _file => File('$dataDir\\chat.json');
  File _sessionFile(String id) => File('$sessionsDir\\$id.json');
  String sessionId = _newId();
  String _lastSaved = '';

  static String _newId() {
    final n = DateTime.now();
    String two(int v) => v.toString().padLeft(2, '0');
    return '${n.year}-${two(n.month)}-${two(n.day)}_${two(n.hour)}${two(n.minute)}${two(n.second)}';
  }

  J? get live => turns.isEmpty ? null : turns.last.run;
  bool get busy => live != null && (live!['state'] == 'queued' || live!['state'] == 'running');
  String get backend => (status?['settings'] as J?)?['backend'] as String? ?? 'local';
  J? get backendInfo => (status?['backends'] as J?)?[backend] as J?;

  Future<void> load() async {
    try {
      if (_file.existsSync()) {
        final d = jsonDecode(await _file.readAsString());
        final l = d is Map ? d['turns'] as List : d as List; // old format: bare list
        if (d is Map && d['id'] is String) sessionId = d['id'] as String;
        turns = [for (final t in l) Turn(t['q'] as String, t['run'] as J)];
      }
    } catch (_) {/* corrupt file: start fresh */}
    notifyListeners();
    await refreshStatus();
    if (busy) _startPoll();
  }

  /// Writes the whole conversation (no trimming) to chat.json and its session file.
  /// Called after every poll tick, so a partial answer survives a crash.
  Future<void> _save() async {
    if (turns.isEmpty) return;
    try {
      final body = const JsonEncoder.withIndent(' ').convert({
        'id': sessionId,
        'saved': DateTime.now().toIso8601String(),
        'turns': [for (final t in turns) t.toJson()],
      });
      if (body == _lastSaved) return;
      _lastSaved = body;
      await Directory(sessionsDir).create(recursive: true);
      for (final f in [_file, _sessionFile(sessionId)]) {
        final tmp = File('${f.path}.tmp');
        await tmp.writeAsString(body, flush: true);
        await tmp.rename(f.path);
      }
    } catch (_) {/* disk full or locked: next tick retries */}
  }

  Future<void> refreshStatus() async {
    try {
      status = await Api.agent();
      statusError = null;
    } catch (e) {
      statusError = e;
    }
    notifyListeners();
  }

  Future<void> ask(String question, String? context) async {
    final q = question.trim();
    if (q.isEmpty || busy || asking || status == null) return;
    asking = true;
    askError = null;
    notifyListeners();
    final history = <J>[
      for (final t in turns.where((t) => t.run['state'] == 'succeeded').toList().reversed.take(4).toList().reversed) ...[
        {'role': 'user', 'content': t.q},
        {'role': 'assistant', 'content': t.run['answer'] ?? ''},
      ]
    ];
    final full = context != null ? '$q\n\n(Context: the user is looking at $context in the app.)' : q;
    try {
      final run = await Api.ask(full, history, backend);
      turns.add(Turn(q, run));
      _startPoll();
      unawaited(_save());
    } catch (e) {
      askError = '$e';
    }
    asking = false;
    notifyListeners();
  }

  void _startPoll() {
    _poll?.cancel();
    _poll = Timer.periodic(const Duration(milliseconds: 800), (_) async {
      final id = live?['id'] as String?;
      if (id == null || !busy) {
        _poll?.cancel();
        return;
      }
      try {
        final r = await Api.run(id);
        final i = turns.indexWhere((t) => t.run['id'] == r['id']);
        if (i >= 0) turns[i].run = r;
        unawaited(_save());
        if (!busy) {
          _poll?.cancel();
          unawaited(_save());
          final ev = (r['events'] as List? ?? const []);
          if (ev.any((e) => e['type'] == 'tool' && (e['name'] == 'extract' || e['name'] == 'collect'))) onToolsDone?.call();
        }
      } on ApiError catch (e) {
        // run lost (API restarted)
        live!['state'] = 'failed';
        live!['error'] = '$e';
        _poll?.cancel();
        unawaited(_save());
      } catch (_) {/* transient network error: keep polling */}
      notifyListeners();
    });
  }

  Future<void> cancel() async {
    final id = live?['id'] as String?;
    if (id != null) {
      try {
        await Api.cancelRun(id);
      } catch (_) {}
    }
  }

  /// Starts a new conversation. The old one stays in its session file.
  Future<void> clear() async {
    await _save();
    turns = [];
    sessionId = _newId();
    _lastSaved = '';
    try {
      if (_file.existsSync()) await _file.delete();
    } catch (_) {}
    notifyListeners();
  }

  Future<void> setSettings(J p) async {
    try {
      await Api.agentSettings(p);
    } catch (e) {
      askError = '$e';
    }
    await refreshStatus();
  }
}

final backend = Backend();
final nav = Nav();
final market = Market();
final agent = Agent();
