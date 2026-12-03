double? dn(Object? v) => v is num && !v.isNaN ? v.toDouble() : null;

/// 1234567.891 -> "1,234,567.89"
String fmt(num? v, [int dp = 2]) {
  if (v == null || v.isNaN) return '—';
  final parts = v.abs().toStringAsFixed(dp).split('.');
  final i = parts[0];
  final b = StringBuffer(v < 0 ? '-' : '');
  for (var k = 0; k < i.length; k++) {
    if (k > 0 && (i.length - k) % 3 == 0) b.write(',');
    b.write(i[k]);
  }
  if (parts.length > 1) b.write('.${parts[1]}');
  return b.toString();
}

String big(num? v) {
  if (v == null) return '—';
  final a = v.abs();
  if (a >= 1e9) return '${fmt(v / 1e9)}B';
  if (a >= 1e6) return '${fmt(v / 1e6)}M';
  if (a >= 1e3) return '${fmt(v / 1e3, 1)}K';
  return fmt(v, 0);
}

String pct(num? v, [int dp = 1]) => v == null ? '—' : '${v.toStringAsFixed(dp)}%';
String times(num? v) => v == null ? '—' : '${v.toStringAsFixed(2)}×';

/// How far [price] sits above [ref]: "+35.0%" below 2×, then "19.8×" (a "+1881.9%" reads as noise).
String overBy(double price, double ref) {
  final r = price / ref;
  return r >= 2 ? '${r.toStringAsFixed(1)}×' : '+${pct((r - 1) * 100)}';
}

/// Margin of safety as (figure, caption). When the price is above fair value a negative margin
/// says nothing useful, so show how far above it is instead: ("19.8×", "the fair value").
(String, String) mosLabel(double? price, double? value, double? mos) {
  if (mos == null || price == null || value == null || value <= 0) return ('—', 'margin of safety');
  if (mos >= 0) return (pct(mos), 'margin of safety');
  return price / value >= 2 ? (overBy(price, value), 'the fair value') : (overBy(price, value), 'above fair value');
}

/// "2026-12-02T13:10:59" -> "2026-12-02 13:10"
String stamp(Object? s) {
  if (s is! String || s.isEmpty) return '—';
  final t = s.replaceFirst('T', ' ');
  return t.length >= 16 ? t.substring(0, 16) : t;
}
