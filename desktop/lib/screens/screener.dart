import 'package:flutter/material.dart';

import '../api.dart';
import '../format.dart';
import '../rating.dart';
import '../state.dart';
import '../ui.dart';

class _Col {
  final String label;
  final double width;
  final double? Function(J r)? sortv;
  final String Function(J r)? sorts;
  final Widget Function(J r) cell;
  final String? tip;
  const _Col(this.label, this.width, this.cell, {this.sortv, this.sorts, this.tip});
}

Widget _num(String s, {Color c = C.ink}) => Text(s, style: ts(m: true, color: c), textAlign: TextAlign.right);

/// Metric cell tinted green (strength) or red (weakness) by the shared rules in rating.dart.
Widget _rated(String s, Rating? rt) {
  final cell = Align(
    alignment: Alignment.centerRight,
    child: Container(
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
      decoration: BoxDecoration(
        color: rt?.good == null ? null : rt!.color.withValues(alpha: 0.13),
        borderRadius: BorderRadius.circular(4),
      ),
      child: Text(s, style: ts(m: true, color: rt?.good == null ? (s == '—' ? C.ink3 : C.ink) : rt!.color)),
    ),
  );
  return rt == null ? cell : Tooltip(message: '${rt.why}\n${rt.rule}', child: cell);
}

final _cols = <_Col>[
  _Col('Symbol', 86, (r) => Row(children: [
        Container(width: 3, height: 16, color: typeColor(r['type'] as String?)),
        const SizedBox(width: 8),
        Text(r['symbol'] as String, style: ts(m: true, w: FontWeight.w700)),
      ]), sorts: (r) => r['symbol'] as String),
  _Col('Company', 0, (r) => Text((r['company'] as String).replaceAll(RegExp(r' Share Company| S\.C\.?', caseSensitive: false), ''),
      style: ts(color: C.ink2), overflow: TextOverflow.ellipsis), sorts: (r) => r['company'] as String),
  _Col('Price', 96, (r) => _num(fmt(dn(r['price']))), sortv: (r) => dn(r['price'])),
  _Col('1D', 74, (r) => Align(alignment: Alignment.centerRight, child: Chg(dn(r['chg_1d_pct']))), sortv: (r) => dn(r['chg_1d_pct'])),
  _Col('1M', 74, (r) => Align(alignment: Alignment.centerRight, child: Chg(dn(r['chg_1m_pct']))), sortv: (r) => dn(r['chg_1m_pct'])),
  _Col('60 sessions', 100, (r) => Center(child: Sparkline(nums(r['spark'])))),
  _Col('P/B', 66, (r) => _rated(times(dn(r['pb'])), rate('pb', r)), sortv: (r) => dn(r['pb'])),
  _Col('ROE', 66, (r) => _rated(pct(dn(r['roe_pct'])), rate('roe', r)), sortv: (r) => dn(r['roe_pct'])),
  _Col('ROE÷P/B', 80, (r) => _rated(pct(dn(r['implied_return_pct'])), rate('implied', r)), sortv: (r) => dn(r['implied_return_pct']), tip: 'Earnings yield on book: ROE ÷ P/B'),
  _Col('P/E', 62, (r) => _rated(times(dn(r['pe'])), rate('pe', r)), sortv: (r) => dn(r['pe'])),
  _Col('Div yld', 70, (r) => _rated(pct(dn(r['div_yield_pct'])), rate('yield', r)), sortv: (r) => dn(r['div_yield_pct'])),
  _Col('NPL', 70, (r) => _rated(pct(dn(r['npl_pct']), 2), rate('npl', r)), sortv: (r) => dn(r['npl_pct'])),
  _Col('Mkt cap', 84, (r) => _num(big(dn(r['mcap']))), sortv: (r) => dn(r['mcap'])),
];

class Screener extends StatefulWidget {
  const Screener({super.key});
  @override
  State<Screener> createState() => _ScreenerState();
}

class _ScreenerState extends State<Screener> {
  int sortCol = 8;
  bool asc = false;
  String type = 'all';
  String query = '';

  List<J> _rows() {
    final q = query.toLowerCase();
    final rows = market.rows.where((r) {
      if (type != 'all' && r['type'] != type) return false;
      if (q.isNotEmpty && !'${r['symbol']} ${r['company']}'.toLowerCase().contains(q)) return false;
      return true;
    }).toList();
    final c = _cols[sortCol];
    rows.sort((a, b) {
      if (c.sorts != null) return (asc ? 1 : -1) * c.sorts!(a).compareTo(c.sorts!(b));
      final x = c.sortv!(a), y = c.sortv!(b);
      if (x == null && y == null) return 0;
      if (x == null) return 1; // blanks last either way
      if (y == null) return -1;
      return (asc ? 1 : -1) * x.compareTo(y);
    });
    return rows;
  }

  Widget _cell(_Col c, Widget child) =>
      c.width == 0 ? Expanded(child: child) : SizedBox(width: c.width, child: child);

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: market,
      builder: (context, _) {
        if (market.screen == null) return market.error != null ? ErrorBox(market.error!, onRetry: market.refresh) : const Loading();
        final rows = _rows();
        final all = market.rows;
        final covered = all.where((r) => r['pb'] != null && r['roe_pct'] != null).length;
        return Padding(
          padding: const EdgeInsets.fromLTRB(20, 14, 20, 16),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            PageHeader('Screener', meta: '${all.length} listed · $covered with fundamentals', actions: [
              SizedBox(
                width: 220,
                child: TextField(
                  style: ts(size: 12.5),
                  decoration: const InputDecoration(
                      hintText: 'Filter',
                      prefixIcon: Icon(Icons.filter_list, size: 15, color: C.ink3),
                      prefixIconConstraints: BoxConstraints(minWidth: 32)),
                  onChanged: (v) => setState(() => query = v),
                ),
              ),
              Seg<String>(
                options: const [('all', 'All'), ('bank', 'Banks'), ('insurance', 'Insurance'), ('other', 'Other')],
                value: type,
                onChanged: (v) => setState(() => type = v),
              ),
            ]),
            const SizedBox(height: 12),
            Expanded(
              child: Panel(
                pad: false,
                expand: true,
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    Container(
                      color: const Color(0xFF171A20),
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                      child: Row(children: [
                        for (var i = 0; i < _cols.length; i++)
                          _cell(
                            _cols[i],
                            GestureDetector(
                              onTap: _cols[i].sortv == null && _cols[i].sorts == null
                                  ? null
                                  : () => setState(() {
                                        if (sortCol == i) {
                                          asc = !asc;
                                        } else {
                                          sortCol = i;
                                          asc = _cols[i].sorts != null;
                                        }
                                      }),
                              child: Tooltip(
                                message: _cols[i].tip ?? '',
                                child: Text(
                                  '${_cols[i].label}${sortCol == i ? (asc ? ' ▲' : ' ▼') : ''}',
                                  textAlign: i <= 1 ? TextAlign.left : (i == 5 ? TextAlign.center : TextAlign.right),
                                  style: label(color: sortCol == i ? C.accentHi : C.ink3),
                                ),
                              ),
                            ),
                          ),
                      ]),
                    ),
                    const Divider(),
                    Expanded(
                      child: ListView.separated(
                        itemCount: rows.length,
                        separatorBuilder: (_, _) => const Divider(),
                        itemBuilder: (_, i) {
                          final r = rows[i];
                          return Hover(
                            onTap: () => nav.openCompany(r['symbol'] as String),
                            radius: BorderRadius.zero,
                            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                            child: Row(children: [for (final c in _cols) _cell(c, c.cell(r))]),
                          );
                        },
                      ),
                    ),
                  ]),
              ),
            ),
          ]),
        );
      },
    );
  }
}
