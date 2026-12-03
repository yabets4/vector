import 'package:flutter/material.dart';

import 'api.dart';
import 'format.dart';
import 'ui.dart';

// ───────────────────────── good / bad rating ─────────────────────────

/// A judgement on one metric: green = strength, red = weakness, grey = neither.
class Rating {
  final bool? good; // true good, false bad, null neutral
  final String why; // shown in tooltip and in the strengths / watch-outs list
  final String rule;
  const Rating(this.good, this.why, this.rule);
  Color get color => good == null ? C.ink : (good! ? C.up : C.down);
}

/// Rule of thumb per metric. Thresholds suit ESX banks and insurers; they are a screen, not advice.
Rating? rate(String key, J r) {
  double? n(String k) => dn(r[k]);
  switch (key) {
    case 'pb':
      final x = n('pb');
      if (x == null) return null;
      const rule = 'Good below 1×, weak above 2×';
      if (x < 1) return Rating(true, 'Trades below book value (P/B ${times(x)})', rule);
      if (x > 2) return Rating(false, 'Expensive against book (P/B ${times(x)})', rule);
      return const Rating(null, 'Fairly priced against book', rule);
    case 'pe':
      final x = n('pe');
      if (x == null) return null;
      const rule = 'Good below 8×, weak above 20× or negative';
      if (x <= 0) return Rating(false, 'Loss-making (P/E ${times(x)})', rule);
      if (x < 8) return Rating(true, 'Cheap on earnings (P/E ${times(x)})', rule);
      if (x > 20) return Rating(false, 'Expensive on earnings (P/E ${times(x)})', rule);
      return const Rating(null, 'Normal earnings multiple', rule);
    case 'implied':
      final x = n('implied_return_pct');
      if (x == null) return null;
      const rule = 'ROE ÷ P/B: good at 25% or more, weak below 10%';
      if (x >= 25) return Rating(true, 'High earnings yield on the price paid (${pct(x)})', rule);
      if (x < 10) return Rating(false, 'Low earnings yield on the price paid (${pct(x)})', rule);
      return const Rating(null, 'Moderate earnings yield', rule);
    case 'yield':
      final x = n('div_yield_pct');
      if (x == null) return null;
      const rule = 'Good at 8% or more, weak below 3%';
      if (x <= 0) return const Rating(false, 'Pays no dividend', rule);
      if (x >= 8) return Rating(true, 'Strong dividend yield (${pct(x)})', rule);
      if (x < 3) return Rating(false, 'Low dividend yield (${pct(x)})', rule);
      return const Rating(null, 'Average dividend yield', rule);
    case 'roe':
      final x = n('roe_pct');
      if (x == null) return null;
      const rule = 'Good at 15% or more, weak below 8%';
      if (x >= 15) return Rating(true, 'Strong profitability (ROE ${pct(x)})', rule);
      if (x < 8) return Rating(false, 'Weak profitability (ROE ${pct(x)})', rule);
      return const Rating(null, 'Average profitability', rule);
    case 'payout':
      final x = n('payout_pct');
      if (x == null) return null;
      const rule = 'Good between 30% and 80%, weak above 100%';
      if (x > 100) return Rating(false, 'Pays out more than it earns (${pct(x, 0)})', rule);
      if (x >= 30 && x <= 80) return Rating(true, 'Dividend well covered by earnings (${pct(x, 0)} payout)', rule);
      return const Rating(null, 'Payout outside the usual range', rule);
    case 'npl':
      final x = n('npl_pct');
      if (x == null) return null;
      const rule = 'Good at 3% or less, weak above 5% (regulatory ceiling)';
      if (x <= 3) return Rating(true, 'Clean loan book (NPL ${pct(x, 2)})', rule);
      if (x > 5) return Rating(false, 'High bad loans (NPL ${pct(x, 2)})', rule);
      return const Rating(null, 'Bad loans close to the ceiling', rule);
    case 'eps':
    case 'profit':
      final x = n(key == 'eps' ? 'eps' : 'net_profit');
      if (x == null) return null;
      if (x < 0) return const Rating(false, 'Made a loss last year', 'Negative is a loss');
      return null;
    case 'momentum':
      final x = n('chg_1m_pct');
      if (x == null) return null;
      const rule = 'One-month price move of 5% or more either way';
      if (x >= 5) return Rating(true, 'Price up ${pct(x)} over the past month', rule);
      if (x <= -5) return Rating(false, 'Price down ${pct(x.abs())} over the past month', rule);
      return null;
  }
  return null;
}

const ratedKeys = ['implied', 'pb', 'pe', 'roe', 'npl', 'yield', 'payout', 'profit', 'momentum'];

