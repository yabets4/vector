import 'package:flutter/material.dart';

import '../api.dart';
import '../format.dart';
import '../state.dart';
import '../ui.dart';
import '../value_bar.dart';

class Value extends StatefulWidget {
  const Value({super.key});
  @override
  State<Value> createState() => _ValueState();
}

class _ValueState extends State<Value> {
  J? data;
  Object? error;
  String? open;
  final ctl = {for (final k in ['required_return_pct', 'growth_pct', 'margin_of_safety_pct', 'max_npl_pct']) k: TextEditingController()};

  @override
  void initState() {
    super.initState();
    _load(Api.value());
  }

  Future<void> _load(Future<J> f) async {
    try {
      final d = await f;
      final s = d['settings'] as J;
      for (final e in ctl.entries) {
        e.value.text = '${s[e.key]}';
      }
      setState(() => (data = d, error = null));
    } catch (e) {
      setState(() => error = e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final d = data;
    if (d == null) return error != null ? ErrorBox(error!, onRetry: () => _load(Api.value())) : const Loading();
    final items = (d['items'] as List).cast<J>();
    final counts = d['counts'] as J;
    const labels = {'required_return_pct': 'Required return %', 'growth_pct': 'Growth %', 'margin_of_safety_pct': 'Margin of safety %', 'max_npl_pct': 'Max NPL %'};
    return ListView(padding: const EdgeInsets.fromLTRB(20, 14, 20, 20), children: [
      PageHeader('Value',
          meta: '${counts['opportunity'] ?? 0} opportunity · ${counts['watch'] ?? 0} watch · ${counts['expensive'] ?? 0} expensive · ${counts['no_data'] ?? 0} no data'),
      const SizedBox(height: 12),
      Panel(
        title: 'Assumptions',
        child: Wrap(spacing: 14, runSpacing: 10, crossAxisAlignment: WrapCrossAlignment.end, children: [
          for (final e in ctl.entries)
            SizedBox(
              width: 150,
              child: TextField(controller: e.value, style: ts(m: true), decoration: InputDecoration(labelText: labels[e.key])),
            ),
          Btn('Apply', primary: true, onTap: () {
            final p = <String, dynamic>{for (final e in ctl.entries) e.key: double.tryParse(e.value.text)};
            p.removeWhere((_, v) => v == null);
            _load(Api.valueSettings(p));
          }),
          if (error != null) Text('$error', style: ts(color: C.down, size: 12)),
        ]),
      ),
      const SizedBox(height: 12),
      Panel(
        title: 'Ranking',
        trailing: const ValueBarLegend(),
        pad: false,
        child: Column(children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 8, 14, 6),
            child: Row(children: [
              SizedBox(width: 70, child: Text('SYMBOL', style: label())),
              SizedBox(width: 100, child: Text('VERDICT', style: label())),
              SizedBox(width: 90, child: Text('CURRENT PRICE', style: label(), textAlign: TextAlign.right)),
              SizedBox(width: 90, child: Text('FAIR VALUE', style: label(), textAlign: TextAlign.right)),
              SizedBox(width: 80, child: Text('MARGIN', style: label(), textAlign: TextAlign.right)),
              const SizedBox(width: 16),
              Expanded(child: Text('WHERE THE PRICE SITS', style: label())),
            ]),
          ),
          const Divider(),
          for (final it in items) ...[
            Hover(
              onTap: () => setState(() => open = open == it['symbol'] ? null : it['symbol'] as String),
              radius: BorderRadius.zero,
              color: open == it['symbol'] ? C.raised : null,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                child: Row(children: [
                  SizedBox(width: 70, child: Text('${it['symbol']}', style: ts(m: true, w: FontWeight.w700))),
                  SizedBox(width: 100, child: Text('${it['verdict']}'.replaceAll('_', ' '), style: ts(size: 12, color: verdictColor(it['verdict'] as String?)))),
                  SizedBox(width: 90, child: Text(fmt(dn(it['price'])), style: ts(m: true), textAlign: TextAlign.right)),
                  SizedBox(width: 90, child: Text(fmt(dn(it['value'])), style: ts(m: true, color: C.ink2), textAlign: TextAlign.right)),
                  SizedBox(width: 80, child: Text(_mosCell(it), style: ts(m: true, color: verdictColor(it['verdict'] as String?)), textAlign: TextAlign.right)),
                  const SizedBox(width: 16),
                  Expanded(child: ValueBar(price: dn(it['price']), buy: dn(it['buy_below']), value: dn(it['value']), compact: true)),
                ]),
              ),
            ),
            if (open == it['symbol'])
              Padding(padding: const EdgeInsets.fromLTRB(14, 0, 14, 14), child: ValueDetail(it)),
            const Divider(),
          ],
        ]),
      ),
      const SizedBox(height: 10),
      Text('A screen, not a recommendation. Check the filings before acting.', style: ts(size: 12, color: C.ink3)),
    ]);
  }
}

/// Value lens: fair value against price, each method's upside, quality checks and warnings, all colored.
class ValueDetail extends StatelessWidget {
  final J it;
  final bool showLink;
  const ValueDetail(this.it, {super.key, this.showLink = true});

  @override
  Widget build(BuildContext context) {
    final methods = ((it['methods'] as List?) ?? const []).cast<J>();
    final checks = ((it['checks'] as List?) ?? const []).cast<J>();
    final flags = ((it['flags'] as List?) ?? const []).cast<String>();
    final price = dn(it['price']);
    final value = dn(it['value']);
    final buy = dn(it['buy_below']);
    final mos = dn(it['mos_pct']);
    final passed = checks.where((c) => c['pass'] == true).length;
    final failed = checks.where((c) => c['pass'] == false).length;

    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (it['reason'] != null)
        Padding(padding: const EdgeInsets.only(bottom: 12), child: Text('${it['reason']}', style: ts(color: C.ink2))),
      if (price != null && value != null)
        Wrap(spacing: 10, runSpacing: 10, children: [
          _Tile('Fair value', fmt(value), _upside(value, price), 'Average of the methods below, against the price'),
          if (buy != null)
            _Tile('Buy below', fmt(buy), price <= buy ? (true, 'Price is under it') : (false, '${overBy(price, buy)} above it'),
                'Fair value minus your margin of safety'),
          _Tile('Price', fmt(price), null, 'Latest price'),
          if (mos != null && mos >= 0)
            _Tile('Margin of safety', pct(mos), mos > 0 ? (true, 'Discount to fair value') : (false, 'No discount'),
                'How far the price is below fair value'),
          if (mos != null && mos < 0)
            _Tile('Over fair value', overBy(price, value), (false, 'No margin of safety'),
                'How far the price is above fair value'),
        ]),
      if (methods.isNotEmpty) ...[
        const SizedBox(height: 18),
        Text('METHODS', style: label()),
        const SizedBox(height: 6),
        for (final m in methods) _MethodRow(m, price),
      ],
      if (checks.isNotEmpty) ...[
        const SizedBox(height: 18),
        Row(children: [
          Text('QUALITY CHECKS', style: label()),
          const SizedBox(width: 10),
          Text('$passed passed', style: ts(size: 11.5, color: C.up, w: FontWeight.w600)),
          if (failed > 0) ...[const SizedBox(width: 8), Text('$failed failed', style: ts(size: 11.5, color: C.down, w: FontWeight.w600))],
        ]),
        const SizedBox(height: 8),
        Wrap(spacing: 8, runSpacing: 8, children: [for (final ch in checks) _CheckChip(ch)]),
      ],
      if (flags.isNotEmpty) ...[
        const SizedBox(height: 14),
        for (final f in flags)
          Container(
            margin: const EdgeInsets.only(bottom: 6),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            decoration: BoxDecoration(
              color: C.amber.withValues(alpha: 0.08),
              borderRadius: BorderRadius.circular(6),
              border: Border.all(color: C.amber.withValues(alpha: 0.25)),
            ),
            child: Row(children: [
              const Icon(Icons.warning_amber_rounded, size: 15, color: C.amber),
              const SizedBox(width: 8),
              Expanded(child: Text(f, style: ts(size: 12.5))),
            ]),
          ),
      ],
      if (showLink) ...[
        const SizedBox(height: 10),
        Align(alignment: Alignment.centerLeft, child: Btn('Open ${it['symbol']}', onTap: () => nav.openCompany(it['symbol'] as String))),
      ],
    ]);
  }
}

/// (good?, text) for a value against the price.
(bool, String) _upside(double value, double price) {
  final u = (value / price - 1) * 100;
  return u >= 0 ? (true, '${pct(u)} upside') : (false, '${pct(u.abs())} downside');
}

class _Tile extends StatelessWidget {
  final String k, v;
  final (bool, String)? note;
  final String tip;
  const _Tile(this.k, this.v, this.note, this.tip);
  @override
  Widget build(BuildContext context) {
    final c = note == null ? C.ink3 : (note!.$1 ? C.up : C.down);
    return Tooltip(
      message: tip,
      child: Container(
        width: 170,
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
        decoration: BoxDecoration(
          color: note == null ? C.raised : c.withValues(alpha: 0.08),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: note == null ? C.line : c.withValues(alpha: 0.3)),
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(k.toUpperCase(), style: label()),
          const SizedBox(height: 4),
          Text(v, style: ts(size: 17, m: true, h: 1.1)),
          const SizedBox(height: 3),
          Text(note?.$2 ?? ' ', style: ts(size: 11.5, color: c, w: FontWeight.w600)),
        ]),
      ),
    );
  }
}

class _MethodRow extends StatelessWidget {
  final J m;
  final double? price;
  const _MethodRow(this.m, this.price);
  @override
  Widget build(BuildContext context) {
    final v = dn(m['value']);
    final p = price;
    final up = v != null && p != null && p > 0 ? (v / p - 1) * 100 : null;
    final c = up == null ? C.ink3 : (up >= 0 ? C.up : C.down);
    return Container(
      decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: C.lineSoft))),
      padding: const EdgeInsets.symmetric(vertical: 7),
      child: Row(children: [
        SizedBox(width: 160, child: Text('${m['label']}', style: ts(size: 12.5))),
        SizedBox(width: 96, child: Text(fmt(v), style: ts(m: true, size: 12.5), textAlign: TextAlign.right)),
        const SizedBox(width: 12),
        SizedBox(
          width: 96,
          child: up == null
              ? const SizedBox()
              : Tooltip(
                  message: 'Against the price',
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                    decoration: BoxDecoration(color: c.withValues(alpha: 0.13), borderRadius: BorderRadius.circular(4)),
                    child: Text('${up >= 0 ? '+' : '−'}${up.abs().toStringAsFixed(1)}%',
                        style: ts(size: 12, m: true, w: FontWeight.w600, color: c), textAlign: TextAlign.center),
                  ),
                ),
        ),
        const SizedBox(width: 14),
        Expanded(child: Text('${m['math'] ?? ''}', style: ts(size: 11.5, m: true, color: C.ink3), overflow: TextOverflow.ellipsis)),
      ]),
    );
  }
}

class _CheckChip extends StatelessWidget {
  final J ch;
  const _CheckChip(this.ch);
  @override
  Widget build(BuildContext context) {
    final pass = ch['pass'];
    final c = pass == true ? C.up : (pass == false ? C.down : C.ink3);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: c.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: c.withValues(alpha: 0.3)),
      ),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        Icon(pass == true ? Icons.check : (pass == false ? Icons.close : Icons.remove), size: 14, color: c),
        const SizedBox(width: 6),
        Text('${ch['label']}', style: ts(size: 12.5, w: FontWeight.w600)),
        const SizedBox(width: 8),
        Text('${ch['detail'] ?? ''}', style: ts(size: 12, color: C.ink2)),
      ]),
    );
  }
}

/// Ranking cell: the margin of safety, or "19.8× over" / "+35.0% over" when the price is above fair value.
String _mosCell(J it) {
  final p = dn(it['price']), v = dn(it['value']), m = dn(it['mos_pct']);
  if (m == null || p == null || v == null || v <= 0) return '—';
  return m >= 0 ? pct(m) : '${overBy(p, v)} over';
}
