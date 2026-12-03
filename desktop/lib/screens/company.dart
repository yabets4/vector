import 'dart:math' as math;

import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter/material.dart';

import '../agent_view.dart' show Md;
import '../api.dart';
import '../format.dart';
import '../rating.dart';
import '../value_bar.dart';
import '../state.dart';
import '../ui.dart';
import 'value.dart' show ValueDetail;

class Company extends StatelessWidget {
  final String symbol;
  const Company(this.symbol, {super.key});

  Future<(J, J?)> _load() async {
    final r = await Future.wait([Api.company(symbol), Api.value()]);
    final items = (r[1]['items'] as List).cast<J>();
    final v = items.where((i) => i['symbol'] == symbol).firstOrNull;
    return (r[0], v);
  }

  @override
  Widget build(BuildContext context) {
    return Poll<(J, J?)>(
      key: ValueKey(symbol),
      load: _load,
      every: const Duration(seconds: 60),
      builder: (context, d, _) => CompanyBody(symbol, d.$1, d.$2),
    );
  }
}

/// Terminal-style workspace: toolbar, full-bleed chart, tabbed detail pane, fixed inspector.
/// Fills the window; only the tab pane and the inspector scroll.
class CompanyBody extends StatefulWidget {
  final String symbol;
  final J c;
  final J? v;
  const CompanyBody(this.symbol, this.c, this.v, {super.key});
  @override
  State<CompanyBody> createState() => _CompanyBodyState();
}

class _CompanyBodyState extends State<CompanyBody> {
  int range = 0; // sessions, 0 = all
  int tab = 0;

  @override
  Widget build(BuildContext context) {
    final c = widget.c, v = widget.v, symbol = widget.symbol;
    final row = c['row'] as J?;
    final profile = (c['profile'] as J?) ?? {};
    final prices = (c['prices'] as List).cast<J>();
    final filings = (c['filings'] as List).cast<J>();
    final evidence = ((row?['evidence'] as List?) ?? const []).cast<J>();
    final name = '${row?['company'] ?? profile['Company Name'] ?? symbol}';
    final price = dn(row?['price']) ?? (prices.isNotEmpty ? dn(prices.last['close']) : null);
    final shown = range == 0 || prices.length <= range ? prices : prices.sublist(prices.length - range);

    void onRange(int r) => setState(() => range = r);

    return SelectionArea(
      child: LayoutBuilder(builder: (context, box) {
        // Narrow when the agent panel (and/or market list) is open: the inspector becomes a tab.
        final narrow = box.maxWidth < 1000;
        final panes = <(String, int?, Widget)>[
          if (narrow) ('Key stats', null, _Inspector(row: row, v: v, price: price)),
          (
            'Value lens',
            null,
            SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(20, 14, 20, 20),
              child: v == null ? _Empty('No valuation for $symbol yet.') : ValueDetail(v, showLink: false),
            ),
          ),
          ('Evidence', evidence.length, _EvidenceList(evidence)),
          ('Filings', filings.length, _FilingList(filings)),
          ('Profile', null, _ProfileGrid(profile)),
        ];
        final sel = tab.clamp(0, panes.length - 1);
        final rangeSeg = SelectionContainer.disabled(
          child: Seg<int>(
            options: const [(22, '1M'), (66, '3M'), (132, '6M'), (250, '1Y'), (0, 'All')],
            value: range,
            onChanged: onRange,
          ),
        );
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          _Toolbar(symbol: symbol, name: name, price: price, row: row, compact: narrow, rangeSeg: narrow ? null : rangeSeg),
          const Divider(color: C.line),
          Expanded(
            child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  Expanded(flex: 11, child: _ChartArea(shown, compact: narrow, trailing: narrow ? rangeSeg : null)),
                  const Divider(color: C.line),
                  _TabStrip(tabs: [for (final p in panes) (p.$1, p.$2)], value: sel, onChanged: (i) => setState(() => tab = i)),
                  const Divider(),
                  Expanded(flex: 8, child: panes[sel].$3),
                ]),
              ),
              if (!narrow) ...[
                const VerticalDivider(width: 1, color: C.line),
                SizedBox(width: 312, child: _Inspector(row: row, v: v, price: price)),
              ],
            ]),
          ),
        ]);
      }),
    );
  }
}

// ───────────────────────── toolbar ─────────────────────────

class _Toolbar extends StatelessWidget {
  final String symbol, name;
  final double? price;
  final J? row;
  final bool compact;
  final Widget? rangeSeg;
  const _Toolbar(
      {required this.symbol, required this.name, required this.price, required this.row, required this.compact, this.rangeSeg});

  @override
  Widget build(BuildContext context) {
    final type = row?['type'] as String?;
    final chg = dn(row?['chg_1d_pct']);
    final up = (chg ?? 0) >= 0;
    final abs = price != null && chg != null ? price! - price! / (1 + chg / 100) : null;
    return Container(
      height: 58,
      color: const Color(0xFF111418),
      padding: const EdgeInsets.symmetric(horizontal: 12),
      child: Row(children: [
        SelectionContainer.disabled(child: IconBtn(FluentIcons.arrow_left_20_regular, onTap: nav.back, tip: 'Back  (Esc)', size: 18)),
        const SizedBox(width: 10),
        Container(width: 3, height: 30, decoration: BoxDecoration(color: typeColor(type), borderRadius: BorderRadius.circular(2))),
        const SizedBox(width: 10),
        Flexible(
          flex: 0,
          child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(symbol, style: ts(size: 19, w: FontWeight.w600, h: 1.05).copyWith(fontFamily: brand, letterSpacing: 0.4)),
          Text(name.replaceAll(RegExp(r' Share Company| S\.C\.?', caseSensitive: false), ''),
              style: ts(size: 11.5, color: C.ink3), overflow: TextOverflow.ellipsis),
          ]),
        ),
        SizedBox(width: compact ? 14 : 22),
        Container(width: 1, height: 30, color: C.line),
        SizedBox(width: compact ? 14 : 22),
        Text(fmt(price), style: ts(size: compact ? 20 : 22, m: true, h: 1)),
        const SizedBox(width: 10),
        if (chg != null)
          Tooltip(
            message: 'Change since the previous close',
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              decoration: BoxDecoration(color: (up ? C.up : C.down).withValues(alpha: 0.14), borderRadius: BorderRadius.circular(5)),
              child: Text(
                '${abs == null || compact ? '' : '${up ? '+' : ''}${fmt(abs)}  '}${up ? '+' : ''}${chg.toStringAsFixed(2)}% today',
                style: ts(size: 12.5, m: true, w: FontWeight.w600, color: up ? C.up : C.down),
              ),
            ),
          ),
        const SizedBox(width: 18),
        Expanded(
          child: compact
              ? const SizedBox.shrink()
              : Text(
                  ['ETB', stamp(row?['price_date']), if (row?['price_source'] != null) '${row!['price_source']}'].join('  ·  '),
                  style: ts(size: 11.5, color: C.ink3),
                  overflow: TextOverflow.ellipsis,
                ),
        ),
        SelectionContainer.disabled(
          child: Row(children: [
            if (rangeSeg != null) ...[rangeSeg!, const SizedBox(width: 10)],
            IconBtn(FluentIcons.copy_16_regular,
                tip: 'Copy summary', onTap: () => copyText(_summary(symbol, name, price, row), what: 'Summary copied')),
            const SizedBox(width: 4),
            if (compact)
              IconBtn(FluentIcons.sparkle_20_regular, tip: 'Ask the agent', active: nav.agentOpen, onTap: () => nav.toggleAgent(true))
            else
              Btn('Ask agent', primary: true, icon: FluentIcons.sparkle_16_regular, onTap: () => nav.toggleAgent(true)),
          ]),
        ),
      ]),
    );
  }
}

String _summary(String sym, String name, double? price, J? r) => [
      '$sym — $name',
      'Price ${fmt(price)} ETB (1D ${pct(dn(r?['chg_1d_pct']), 2)}, 1M ${pct(dn(r?['chg_1m_pct']), 2)})',
      'P/B ${times(dn(r?['pb']))} · ROE ${pct(dn(r?['roe_pct']))} · ROE÷P/B ${pct(dn(r?['implied_return_pct']))}',
      'P/E ${times(dn(r?['pe']))} · Div yield ${pct(dn(r?['div_yield_pct']))} · Mkt cap ${big(dn(r?['mcap']))}',
      if (r?['type'] == 'bank') 'NPL ${pct(dn(r?['npl_pct']), 2)}',
    ].join('\n');

// ───────────────────────── chart area ─────────────────────────

class _ChartArea extends StatelessWidget {
  final List<J> prices;
  final bool compact;
  final Widget? trailing;
  const _ChartArea(this.prices, {this.compact = false, this.trailing});
  @override
  Widget build(BuildContext context) {
    final closes = [for (final x in prices) ?dn(x['close'])];
    if (closes.length < 2) return Center(child: Text('Not enough prices for a chart.', style: ts(color: C.ink3)));
    final hi = closes.reduce(math.max), lo = closes.reduce(math.min);
    final ret = closes.first == 0 ? null : (closes.last / closes.first - 1) * 100;
    Widget s(String k, String val, [Color? col, String? tip]) {
      final w = Padding(
        padding: const EdgeInsets.only(right: 20),
        child: Text.rich(TextSpan(children: [
          TextSpan(text: '$k  ', style: ts(size: 11.5, color: C.ink3)),
          TextSpan(text: val, style: ts(size: 12, m: true, color: col ?? C.ink, w: FontWeight.w600)),
        ])),
      );
      return tip == null ? w : Tooltip(message: tip, child: w);
    }
    final up = (ret ?? 0) >= 0;
    final pill = ret == null
        ? null
        : Container(
            margin: const EdgeInsets.only(right: 20),
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
            decoration: BoxDecoration(color: (up ? C.up : C.down).withValues(alpha: 0.14), borderRadius: BorderRadius.circular(5)),
            child: Text('${up ? 'Up' : 'Down'} ${ret.abs().toStringAsFixed(2)}% in ${prices.length} sessions',
                style: ts(size: 12, w: FontWeight.w600, color: up ? C.up : C.down)),
          );
    return Stack(children: [
      Positioned.fill(child: Padding(padding: const EdgeInsets.fromLTRB(16, 40, 0, 6), child: PriceChart(prices))),
      Positioned(
        left: 18,
        right: 10,
        top: trailing == null ? 12 : 7,
        child: SelectionContainer.disabled(
          child: Row(children: [
            ?pill,
            s('High', fmt(hi), null, 'Highest close in this period'),
            s('Low', fmt(lo), null, 'Lowest close in this period'),
            if (!compact) s('Start', fmt(closes.first), null, 'First close in this period'),
            const Spacer(),
            ?trailing,
          ]),
        ),
      ),
    ]);
  }
}

// ───────────────────────── tabs ─────────────────────────

class _TabStrip extends StatelessWidget {
  final List<(String, int?)> tabs;
  final int value;
  final ValueChanged<int> onChanged;
  const _TabStrip({required this.tabs, required this.value, required this.onChanged});
  @override
  Widget build(BuildContext context) => SelectionContainer.disabled(
        child: Container(
          height: 36,
          color: const Color(0xFF111418),
          padding: const EdgeInsets.symmetric(horizontal: 8),
          child: Row(children: [
            for (var i = 0; i < tabs.length; i++)
              Hover(
                onTap: () => onChanged(i),
                radius: BorderRadius.zero,
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  decoration: BoxDecoration(border: Border(bottom: BorderSide(color: i == value ? C.accent : Colors.transparent, width: 2))),
                  alignment: Alignment.center,
                  child: Row(children: [
                    Text(tabs[i].$1, style: ts(size: 12.5, color: i == value ? C.ink : C.ink2, w: i == value ? FontWeight.w600 : null)),
                    if (tabs[i].$2 != null) ...[
                      const SizedBox(width: 6),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 5),
                        decoration: BoxDecoration(color: C.raised, borderRadius: BorderRadius.circular(4)),
                        child: Text('${tabs[i].$2}', style: ts(size: 10.5, color: C.ink3, m: true)),
                      ),
                    ],
                  ]),
                ),
              ),
          ]),
        ),
      );
}

class _Empty extends StatelessWidget {
  final String text;
  const _Empty(this.text);
  @override
  Widget build(BuildContext context) => Text(text, style: ts(color: C.ink3));
}

class _EvidenceList extends StatelessWidget {
  final List<J> evidence;
  const _EvidenceList(this.evidence);
  @override
  Widget build(BuildContext context) {
    if (evidence.isEmpty) return const Padding(padding: EdgeInsets.all(20), child: _Empty('No evidence recorded.'));
    return ListView.separated(
      padding: const EdgeInsets.symmetric(vertical: 4),
      itemCount: evidence.length,
      separatorBuilder: (_, _) => const Divider(),
      itemBuilder: (_, i) {
        final e = evidence[i];
        return Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            SizedBox(width: 160, child: Text('${e['field']}', style: ts(size: 12, m: true, color: C.accentHi))),
            SizedBox(width: 60, child: Text(e['page'] == null ? '' : 'p. ${e['page']}', style: ts(size: 11.5, m: true, color: C.ink3))),
            Expanded(child: Text('“${e['quote']}”', style: ts(size: 12.5, color: C.ink2, h: 1.45))),
          ]),
        );
      },
    );
  }
}

class _FilingList extends StatelessWidget {
  final List<J> filings;
  const _FilingList(this.filings);
  @override
  Widget build(BuildContext context) {
    if (filings.isEmpty) return const Padding(padding: EdgeInsets.all(20), child: _Empty('No filings downloaded.'));
    return ListView(padding: const EdgeInsets.symmetric(vertical: 4), children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(20, 6, 20, 6),
        child: Row(children: [
          const SizedBox(width: 26),
          Expanded(child: Text('NAME', style: label())),
          SizedBox(width: 120, child: Text('CATEGORY', style: label())),
          SizedBox(width: 70, child: Text('SIZE', style: label(), textAlign: TextAlign.right)),
        ]),
      ),
      const Divider(),
      for (final f in filings)
        Container(
          decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: C.lineSoft))),
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
          child: Row(children: [
            const Icon(FluentIcons.document_pdf_16_regular, size: 16, color: C.down),
            const SizedBox(width: 10),
            Expanded(child: Text('${f['name']}', style: ts(size: 12.5), overflow: TextOverflow.ellipsis)),
            SizedBox(width: 120, child: Text('${f['category'] ?? ''}', style: ts(size: 12, color: C.ink3))),
            SizedBox(
              width: 70,
              child: Text(f['bytes'] == null ? '' : '${(dn(f['bytes'])! / 1e6).toStringAsFixed(1)} MB',
                  style: ts(size: 12, m: true, color: C.ink3), textAlign: TextAlign.right),
            ),
          ]),
        ),
    ]);
  }
}

class _ProfileGrid extends StatelessWidget {
  final J profile;
  const _ProfileGrid(this.profile);
  @override
  Widget build(BuildContext context) {
    final url = profile['profile_url'] as String?;
    final entries = profile.entries.where((e) => e.key != 'profile_url').toList();
    if (entries.isEmpty) return const Padding(padding: EdgeInsets.all(20), child: _Empty('No profile.'));
    return ListView(padding: const EdgeInsets.fromLTRB(20, 8, 20, 20), children: [
      for (final e in entries)
        Container(
          decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: C.lineSoft))),
          padding: const EdgeInsets.only(top: 8),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            SizedBox(width: 200, child: Padding(padding: const EdgeInsets.only(top: 2), child: Text(e.key, style: ts(size: 12, color: C.ink3)))),
            // Md turns websites and emails into working links.
            Expanded(child: Md('${e.value}'.replaceAll(' | ', '\n\n'))),
          ]),
        ),
      if (url != null)
        Padding(
          padding: const EdgeInsets.only(top: 12),
          child: Align(
            alignment: Alignment.centerLeft,
            child: SelectionContainer.disabled(
                child: Btn('Open on the exchange site', icon: FluentIcons.open_16_regular, onTap: () => openUrl(url))),
          ),
        ),
    ]);
  }
}

// ───────────────────────── inspector ─────────────────────────

class _Inspector extends StatelessWidget {
  final J? row, v;
  final double? price;
  const _Inspector({required this.row, required this.v, required this.price});

  @override
  Widget build(BuildContext context) {
    final r = row;
    final implied = dn(r?['implied_return_pct']);
    final npl = dn(r?['npl_pct']);
    return Container(
      color: const Color(0xFF111418),
      child: ListView(padding: EdgeInsets.zero, children: [
        if (v != null && v!['verdict'] != 'no_data') _ValueGauge(v: v!, price: price),
        if ((r?['checks'] as String?)?.isNotEmpty == true)
          Container(
            margin: const EdgeInsets.fromLTRB(14, 12, 14, 0),
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(color: C.amber.withValues(alpha: 0.08), borderRadius: BorderRadius.circular(6)),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Icon(FluentIcons.warning_16_regular, size: 14, color: C.amber),
              const SizedBox(width: 8),
              Expanded(child: Text('${r!['checks']}', style: ts(size: 11.5, color: C.ink2))),
            ]),
          ),
        if (r == null)
          const Padding(padding: EdgeInsets.all(14), child: _Empty('No fundamentals extracted yet.'))
        else ...[
          _Signals(r),
          LayoutBuilder(builder: (context, box) {
            final groups = <Widget>[
              _Group('Valuation', [
                ('P/B', times(dn(r['pb'])), rate('pb', r)),
                ('P/E', times(dn(r['pe'])), rate('pe', r)),
                ('ROE ÷ P/B', pct(implied), rate('implied', r)),
                ('Div yield', pct(dn(r['div_yield_pct'])), rate('yield', r)),
                ('Market cap', big(dn(r['mcap'])), null),
              ]),
              _Group('Quality', [
                ('ROE', pct(dn(r['roe_pct'])), rate('roe', r)),
                ('Payout', pct(dn(r['payout_pct']), 0), rate('payout', r)),
                if (r['type'] == 'bank') ('NPL', pct(npl, 2), rate('npl', r)),
              ]),
              _Group('Per share', [
                ('Book value', fmt(dn(r['bvps'])), null),
                ('Earnings', fmt(dn(r['eps'])), rate('eps', r)),
                ('Dividend', fmt(dn(r['dps'])), null),
              ]),
              _Group('Statements', [
                ('Net profit', big(dn(r['net_profit'])), rate('profit', r)),
                ('Total equity', big(dn(r['total_equity'])), null),
                if (r['fiscal_year_end'] != null) ('FY end', '${r['fiscal_year_end']}', null),
              ]),
            ];
            // Wide pane (inspector shown as a tab): two columns so values sit near their labels.
            if (box.maxWidth < 560) return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: groups);
            return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              for (var i = 0; i < groups.length; i += 2)
                Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Expanded(child: groups[i]),
                  const SizedBox(width: 24),
                  Expanded(child: i + 1 < groups.length ? groups[i + 1] : const SizedBox()),
                ]),
            ]);
          }),
          if (r['document'] != null || r['extracted_by'] != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 14, 14, 16),
              child: Text(
                ['Source: ${r['document'] ?? 'filing'}', if (r['extracted_by'] != null) 'Extracted by ${r['extracted_by']}'].join('\n'),
                style: ts(size: 11, color: C.ink3, h: 1.5),
              ),
            ),
        ],
      ]),
    );
  }
}

/// Strengths and watch-outs, in plain words.
class _Signals extends StatelessWidget {
  final J r;
  const _Signals(this.r);
  @override
  Widget build(BuildContext context) {
    final all = [for (final k in ratedKeys) ?rate(k, r)];
    final pros = all.where((x) => x.good == true).toList();
    final cons = all.where((x) => x.good == false).toList();
    if (pros.isEmpty && cons.isEmpty) return const SizedBox.shrink();
    Widget col(String title, List<Rating> items, bool good) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Icon(good ? FluentIcons.arrow_trending_16_regular : FluentIcons.warning_16_regular, size: 14, color: good ? C.up : C.down),
            const SizedBox(width: 6),
            Text('${title.toUpperCase()}  ${items.length}', style: label(color: good ? C.up : C.down)),
          ]),
          const SizedBox(height: 6),
          if (items.isEmpty) Text(good ? 'None on these rules.' : 'Nothing flagged.', style: ts(size: 12, color: C.ink3)),
          for (final x in items)
            Tooltip(
              message: x.rule,
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 3),
                child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Padding(
                    padding: const EdgeInsets.only(top: 5),
                    child: Container(width: 6, height: 6, decoration: BoxDecoration(color: good ? C.up : C.down, shape: BoxShape.circle)),
                  ),
                  const SizedBox(width: 8),
                  Expanded(child: Text(x.why, style: ts(size: 12.5, color: C.ink))),
                ]),
              ),
            ),
        ]);
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 14, 14, 2),
      child: LayoutBuilder(builder: (context, box) {
        final a = col('Strengths', pros, true), b = col('Watch-outs', cons, false);
        if (box.maxWidth < 520) return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [a, const SizedBox(height: 14), b]);
        return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(child: a),
          const SizedBox(width: 24),
          Expanded(child: b),
        ]);
      }),
    );
  }
}

class _Group extends StatelessWidget {
  final String title;
  final List<(String, String, Rating?)> rows;
  const _Group(this.title, this.rows);
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(14, 16, 14, 0),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(title.toUpperCase(), style: label()),
          const SizedBox(height: 6),
          for (final (k, val, rt) in rows)
            Tooltip(
              message: rt == null ? '' : '${rt.why}\n${rt.rule}',
              child: Container(
                margin: const EdgeInsets.symmetric(vertical: 1),
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
                decoration: BoxDecoration(
                  color: rt?.good == null ? null : rt!.color.withValues(alpha: 0.08),
                  borderRadius: BorderRadius.circular(4),
                ),
                child: Row(children: [
                  Expanded(child: Text(k, style: ts(size: 12.5, color: C.ink2))),
                  if (rt?.good != null) ...[
                    // Check / cross, not arrows: arrows would read as price direction.
                    Icon(rt!.good! ? Icons.check : Icons.close, size: 12, color: rt.color),
                    const SizedBox(width: 4),
                  ],
                  Text(val, style: ts(size: 12.5, m: true, color: rt?.color ?? C.ink)),
                ]),
              ),
            ),
        ]),
      );
}

/// Price against the fair-value range: where the stock sits between buy-below and value.
class _ValueGauge extends StatelessWidget {
  final J v;
  final double? price;
  const _ValueGauge({required this.v, required this.price});
  @override
  Widget build(BuildContext context) {
    final verdict = v['verdict'] as String?;
    final col = verdictColor(verdict);
    final mos = mosLabel(price, dn(v['value']), dn(v['mos_pct']));
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [col.withValues(alpha: 0.10), Colors.transparent]),
        border: const Border(bottom: BorderSide(color: C.lineSoft)),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Text('VALUE LENS', style: label()),
          const Spacer(),
          Text((verdict ?? '').replaceAll('_', ' ').toUpperCase(), style: ts(size: 11, w: FontWeight.w700, color: col, ls: 0.8)),
        ]),
        const SizedBox(height: 10),
        Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
          Text(mos.$1, style: ts(size: 26, m: true, color: col, h: 1)),
          const SizedBox(width: 8),
          Padding(padding: const EdgeInsets.only(bottom: 3), child: Text(mos.$2, style: ts(size: 11.5, color: C.ink3))),
        ]),
        const SizedBox(height: 14),
        ValueBar(price: price, buy: dn(v['buy_below']), value: dn(v['value'])),
        const SizedBox(height: 10),
        const ValueBarLegend(),
      ]),
    );
  }
}

// ───────────────────────── chart painter ─────────────────────────

/// Close-price area chart with a full crosshair.
class PriceChart extends StatefulWidget {
  final List<J> prices;
  const PriceChart(this.prices, {super.key});
  @override
  State<PriceChart> createState() => _PriceChartState();
}

class _PriceChartState extends State<PriceChart> {
  int? hover;
  @override
  Widget build(BuildContext context) {
    final closes = [for (final p in widget.prices) dn(p['close']) ?? 0.0];
    return LayoutBuilder(builder: (context, box) {
      int idx(double x) => ((x - _ChartPainter.left) / (box.maxWidth - _ChartPainter.left - _ChartPainter.right) * (closes.length - 1))
          .round()
          .clamp(0, closes.length - 1);
      return MouseRegion(
        cursor: SystemMouseCursors.precise,
        onHover: (e) => setState(() => hover = idx(e.localPosition.dx)),
        onExit: (_) => setState(() => hover = null),
        child: CustomPaint(
          size: Size(box.maxWidth, box.maxHeight),
          painter: _ChartPainter(closes, [for (final p in widget.prices) '${p['date']}'], hover),
        ),
      );
    });
  }
}

class _ChartPainter extends CustomPainter {
  static const left = 4.0, right = 76.0, top = 6.0, bottom = 22.0;
  final List<double> v;
  final List<String> dates;
  final int? hover;
  _ChartPainter(this.v, this.dates, this.hover);

  void _text(Canvas c, String s, Offset at, {Color color = C.ink3, double size = 11, bool alignRight = false, Color? bg}) {
    final tp = TextPainter(text: TextSpan(text: s, style: ts(size: size, color: color, m: true)), textDirection: TextDirection.ltr)..layout();
    final o = alignRight ? at - Offset(tp.width, 0) : at;
    if (bg != null) {
      c.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(o.dx - 6, o.dy - 3, tp.width + 12, tp.height + 6), const Radius.circular(4)),
          Paint()..color = bg);
    }
    tp.paint(c, o);
  }

  String _d(String d) => d.length >= 10 ? d.substring(0, 10) : d;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width - left - right, h = size.height - top - bottom;
    var lo = v.reduce(math.min), hi = v.reduce(math.max);
    final pad = (hi - lo) * 0.1 + 1e-9;
    lo -= pad;
    hi += pad;
    double x(int i) => left + i / (v.length - 1) * w;
    double y(double p) => top + (1 - (p - lo) / (hi - lo)) * h;

    final grid = Paint()..color = C.lineSoft;
    final lastY = y(v.last);
    for (var k = 0; k <= 5; k++) {
      final p = lo + (hi - lo) * k / 5;
      canvas.drawLine(Offset(left, y(p)), Offset(left + w, y(p)), grid);
      if ((y(p) - lastY).abs() > 16) _text(canvas, fmt(p), Offset(left + w + 10, y(p) - 7));
    }
    final ticks = math.min(6, v.length);
    for (var k = 0; k < ticks; k++) {
      final i = ((v.length - 1) * k / (ticks - 1)).round();
      canvas.drawLine(Offset(x(i), top), Offset(x(i), top + h), grid);
      final tp = TextPainter(text: TextSpan(text: _d(dates[i]), style: ts(size: 11, color: C.ink3, m: true)), textDirection: TextDirection.ltr)
        ..layout();
      final tx = (x(i) - tp.width / 2).clamp(left, left + w - tp.width);
      tp.paint(canvas, Offset(tx, size.height - 16));
    }
    final up = v.last >= v.first;
    final col = up ? C.up : C.down;
    final line = Path(), area = Path();
    for (var i = 0; i < v.length; i++) {
      if (i == 0) {
        line.moveTo(x(i), y(v[i]));
        area.moveTo(x(i), top + h);
        area.lineTo(x(i), y(v[i]));
      } else {
        line.lineTo(x(i), y(v[i]));
        area.lineTo(x(i), y(v[i]));
      }
    }
    area.lineTo(x(v.length - 1), top + h);
    area.close();
    canvas.drawPath(
        area,
        Paint()
          ..shader = LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [col.withValues(alpha: 0.20), col.withValues(alpha: 0)])
              .createShader(Rect.fromLTWH(0, top, size.width, h)));
    canvas.drawPath(line, Paint()
      ..color = col
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.8
      ..strokeJoin = StrokeJoin.round);

    final dash = Paint()..color = col.withValues(alpha: 0.5);
    for (var xx = left; xx < left + w; xx += 6) {
      canvas.drawLine(Offset(xx, lastY), Offset(math.min(xx + 3, left + w), lastY), dash);
    }
    _text(canvas, fmt(v.last), Offset(left + w + 10, lastY - 7), color: Colors.white, bg: col);

    final hv = hover;
    if (hv != null) {
      final px = x(hv), py = y(v[hv]);
      final cross = Paint()..color = C.ink3;
      for (var yy = top; yy < top + h; yy += 5) {
        canvas.drawLine(Offset(px, yy), Offset(px, math.min(yy + 2.5, top + h)), cross);
      }
      for (var xx = left; xx < left + w; xx += 5) {
        canvas.drawLine(Offset(xx, py), Offset(math.min(xx + 2.5, left + w), py), cross);
      }
      canvas.drawCircle(Offset(px, py), 5.5, Paint()..color = C.bg);
      canvas.drawCircle(Offset(px, py), 4, Paint()..color = col);
      _text(canvas, fmt(v[hv]), Offset(left + w + 10, py - 7), color: C.ink, bg: const Color(0xFF2A303A));
      final chg = v.first == 0 ? 0 : (v[hv] / v.first - 1) * 100;
      final label = '${_d(dates[hv])}   ${fmt(v[hv])}   ${chg >= 0 ? '+' : ''}${chg.toStringAsFixed(2)}%';
      _text(canvas, label, Offset(px > size.width / 2 ? px - 12 : px + 12, top + 6),
          color: C.ink, size: 12, alignRight: px > size.width / 2, bg: const Color(0xFF242932));
    }
  }

  @override
  bool shouldRepaint(_ChartPainter o) => o.hover != hover || o.v != v;
}
