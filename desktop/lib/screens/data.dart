import 'package:flutter/material.dart';

import '../api.dart';
import '../format.dart';
import '../state.dart';
import '../ui.dart';

typedef _D = ({J collector, List<dynamic> jobs, J system});

Future<_D> _load() async {
  final r = await Future.wait([Api.collector(), Api.jobs(), Api.system()]);
  return (collector: r[0] as J, jobs: r[1] as List<dynamic>, system: r[2] as J);
}

String _when(Object? iso) {
  if (iso == null) return '—';
  final s = '$iso';
  return s.length >= 16 ? s.substring(0, 16).replaceFirst('T', ' ') : s;
}

String _gb(Object? b) => b is num ? '${(b / 1e9).toStringAsFixed(1)} GB' : '—';

Color _stateColor(Object? s) => switch (s) {
      'running' || 'queued' => C.accent,
      'succeeded' => C.up,
      'failed' => C.down,
      _ => C.ink3,
    };

class DataPage extends StatelessWidget {
  const DataPage({super.key});
  @override
  Widget build(BuildContext context) {
    return Poll<_D>(
      load: _load,
      every: const Duration(seconds: 4),
      builder: (context, d, reload) => _Body(d, reload),
    );
  }
}

class _Body extends StatefulWidget {
  final _D d;
  final Future<void> Function() reload;
  const _Body(this.d, this.reload);
  @override
  State<_Body> createState() => _BodyState();
}

class _BodyState extends State<_Body> {
  String? openJob;
  Object? actionError;

  Future<void> _act(Future<Object?> Function() f) async {
    try {
      await f();
      setState(() => actionError = null);
    } catch (e) {
      setState(() => actionError = e);
    }
    await widget.reload();
    market.refresh();
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.d.collector, sys = widget.d.system;
    final run = c['run'] as J, sch = c['schedule'] as J;
    final running = run['state'] == 'running';
    final out = ((run['output'] as List?) ?? const []).cast<String>();
    final log = ((c['log'] as List?) ?? const []).cast<String>();
    final jobs = widget.d.jobs.cast<J>();
    final o = sys['ollama'] as J, cov = sys['coverage'] as J;
    final candles = c['candles'] as J, quotes = c['quotes'] as J;

    return ListView(padding: const EdgeInsets.fromLTRB(20, 14, 20, 20), children: [
      PageHeader('Data',
          meta: '${cov['covered']}/${cov['listed']} with fundamentals · ${cov['flagged']} flagged · extractor v${sys['extractor_version']}'),
      if (actionError != null) Padding(padding: const EdgeInsets.only(top: 8), child: Text('$actionError', style: ts(color: C.down))),
      const SizedBox(height: 12),
      Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Expanded(
          child: Panel(
            title: 'Collector',
            trailing: Row(mainAxisSize: MainAxisSize.min, children: [
              Led(_stateColor(run['state'])),
              const SizedBox(width: 6),
              Text('${run['state']}${running && run['full'] == true ? ' (full)' : ''}', style: ts(size: 12, color: C.ink2)),
            ]),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Wrap(spacing: 24, runSpacing: 10, children: [
                Stat('Last run', _when(c['last_run'])),
                Stat('Candles', '${fmt((candles['rows'] as num).toDouble(), 0)} rows · ${(candles['symbols'] as List).length} symbols'),
                Stat('Quotes', '${fmt((quotes['rows'] as num).toDouble(), 0)} rows'),
                Stat('Last quote', _when(quotes['last'])),
              ]),
              const SizedBox(height: 14),
              Row(children: [
                Btn('Update prices', primary: true, icon: Icons.refresh, onTap: running ? null : () => _act(() => Api.runCollector(false))),
                const SizedBox(width: 8),
                Tooltip(
                  message: 'Prices plus new filings. New filings queue extraction if auto-extract is on (uses Ollama).',
                  child: Btn('Full intake', icon: Icons.download, onTap: running ? null : () => _act(() => Api.runCollector(true))),
                ),
              ]),
              if (out.isNotEmpty) ...[
                const SizedBox(height: 12),
                _LogBox(out, height: 160),
              ],
            ]),
          ),
        ),
        const SizedBox(width: 12),
        SizedBox(
          width: 360,
          child: Panel(
            title: 'Schedule',
            sub: 'East Africa Time',
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              _Toggle('Automatic collection', sch['enabled'] == true, (v) => _act(() => Api.setSchedule({'enabled': v}))),
              _Toggle('Auto-extract new filings', sch['auto_extract'] == true, (v) => _act(() => Api.setSchedule({'auto_extract': v})),
                  note: 'Runs the local model when a filing is newer than the figures.'),
              const SizedBox(height: 8),
              _kv('Prices', 'every ${sch['price_every_min']} min, ${(sch['session'] as List).join('–')} Mon–Fri'),
              _kv('Next prices', sch['enabled'] == true ? _when(sch['next_prices']) : 'off'),
              _kv('Last prices', _when(sch['last_prices'])),
              _kv('Full intake', 'daily at ${sch['nightly_at']}'),
              _kv('Next intake', sch['enabled'] == true ? _when(sch['next_nightly']) : 'off'),
              _kv('Last intake', '${sch['last_nightly'] ?? '—'}'),
            ]),
          ),
        ),
      ]),
      const SizedBox(height: 12),
      Panel(
        title: 'Extraction jobs',
        sub: jobs.isEmpty ? 'none since the API started' : '${jobs.length} since the API started',
        pad: false,
        child: Column(children: [
          for (final j in jobs) ...[
            Hover(
              onTap: () => setState(() => openJob = openJob == j['id'] ? null : j['id'] as String),
              radius: BorderRadius.zero,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                child: Row(children: [
                  Led(_stateColor(j['state'])),
                  const SizedBox(width: 8),
                  SizedBox(width: 80, child: Text('${j['state']}', style: ts(size: 12.5, color: C.ink2))),
                  SizedBox(width: 80, child: Text('${j['trigger']}', style: ts(size: 12.5, color: C.ink3))),
                  SizedBox(width: 80, child: Text('${j['backend']}', style: ts(size: 12.5, color: C.ink3))),
                  Expanded(child: Text((j['symbols'] as List).join(' '), style: ts(m: true, size: 12.5), overflow: TextOverflow.ellipsis)),
                  Text('${j['done']}/${(j['symbols'] as List).length}', style: ts(m: true, size: 12.5)),
                  const SizedBox(width: 16),
                  SizedBox(width: 130, child: Text(_when(j['created']), style: ts(size: 12, color: C.ink3), textAlign: TextAlign.right)),
                ]),
              ),
            ),
            if (openJob == j['id'])
              Padding(padding: const EdgeInsets.fromLTRB(14, 0, 14, 12), child: _LogBox(((j['log'] as List?) ?? const []).cast<String>(), height: 180)),
            const Divider(),
          ],
          if (jobs.isEmpty) Padding(padding: const EdgeInsets.all(14), child: Text('No jobs.', style: ts(color: C.ink3))),
        ]),
      ),
      const SizedBox(height: 12),
      Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Expanded(
          child: Panel(
            title: 'Ollama',
            trailing: Row(mainAxisSize: MainAxisSize.min, children: [
              Led(o['online'] == true ? C.up : C.down),
              const SizedBox(width: 6),
              Text(o['online'] == true ? 'online' : 'offline', style: ts(size: 12, color: C.ink2)),
            ]),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              _kv('URL', '${o['url']}'),
              _kv('Extract model', '${o['model']}'),
              const SizedBox(height: 8),
              Text('LOADED IN MEMORY', style: ts(size: 11, color: C.ink3, w: FontWeight.w600, ls: 0.5)),
              const SizedBox(height: 4),
              if ((o['loaded'] as List).isEmpty) Text('nothing loaded', style: ts(size: 12.5, color: C.ink3)),
              for (final m in (o['loaded'] as List).cast<J>())
                _kv('${m['name']}', '${_gb(m['size'])} · ${_gb(m['size_vram'])} VRAM · until ${_when(m['expires_at'])}'),
              const SizedBox(height: 8),
              Text('INSTALLED', style: ts(size: 11, color: C.ink3, w: FontWeight.w600, ls: 0.5)),
              const SizedBox(height: 4),
              for (final m in (o['installed'] as List).cast<J>()) _kv('${m['name']}', _gb(m['size'])),
            ]),
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Panel(
            title: 'Logs',
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('COLLECTOR (bot.log)', style: ts(size: 11, color: C.ink3, w: FontWeight.w600, ls: 0.5)),
              const SizedBox(height: 4),
              _LogBox(log, height: 160),
              const SizedBox(height: 10),
              Text('API (${backend.state})', style: ts(size: 11, color: C.ink3, w: FontWeight.w600, ls: 0.5)),
              const SizedBox(height: 4),
              ListenableBuilder(
                listenable: backend,
                builder: (_, _) => _LogBox(
                    backend.log.isEmpty ? ['The API was already running; its output is in its own window.'] : backend.log,
                    height: 160),
              ),
            ]),
          ),
        ),
      ]),
    ]);
  }
}

Widget _kv(String k, String v) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        SizedBox(width: 120, child: Text(k, style: ts(size: 12.5, color: C.ink3), overflow: TextOverflow.ellipsis)),
        Expanded(child: Text(v, style: ts(size: 12.5, m: true))),
      ]),
    );

class _Toggle extends StatelessWidget {
  final String label;
  final String? note;
  final bool value;
  final ValueChanged<bool> onChanged;
  const _Toggle(this.label, this.value, this.onChanged, {this.note});
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 4),
        child: Row(children: [
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(label, style: ts()),
              if (note != null) Text(note!, style: ts(size: 11.5, color: C.ink3)),
            ]),
          ),
          Toggle(value, onChanged: onChanged),
        ]),
      );
}

class _LogBox extends StatelessWidget {
  final List<String> lines;
  final double height;
  const _LogBox(this.lines, {required this.height});
  @override
  Widget build(BuildContext context) => Container(
        height: height,
        width: double.infinity,
        decoration: BoxDecoration(color: const Color(0xFF0A0C0F), border: Border.all(color: C.lineSoft), borderRadius: BorderRadius.circular(6)),
        padding: const EdgeInsets.all(10),
        child: SingleChildScrollView(
          reverse: true,
          child: SelectableText(lines.join('\n'), style: ts(size: 11.5, m: true, color: C.ink2)),
        ),
      );
}
