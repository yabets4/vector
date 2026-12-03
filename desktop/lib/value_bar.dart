import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'format.dart';
import 'ui.dart';

/// Where the current price sits against the buy-below price and fair value.
///
/// Three named zones: green "Buy zone" (under buy-below), amber "Fair-price zone" (buy-below to
/// fair value), red "Above fair value". Every marker is labelled in words on the bar itself.
/// [compact] draws a one-line version for table rows (labels move to the tooltip and [ValueBarLegend]).
class ValueBar extends StatelessWidget {
  final double? price, buy, value;
  final bool compact;
  const ValueBar({super.key, required this.price, required this.buy, required this.value, this.compact = false});

  @override
  Widget build(BuildContext context) {
    final bar = SizedBox(
      height: compact ? 22 : 78,
      width: double.infinity,
      child: CustomPaint(painter: _BarPainter(price, buy, value, compact)),
    );
    if (!compact) return bar;
    return Tooltip(
      message: 'Current price ${fmt(price)}\nBuy below ${fmt(buy)}\nFair value ${fmt(value)}',
      child: bar,
    );
  }
}

/// Swatch legend naming the zones and the price marker.
class ValueBarLegend extends StatelessWidget {
  const ValueBarLegend({super.key});
  @override
  Widget build(BuildContext context) {
    Widget sw(Color c, String t) => Row(mainAxisSize: MainAxisSize.min, children: [
          Container(width: 14, height: 6, decoration: BoxDecoration(color: c, borderRadius: BorderRadius.circular(3))),
          const SizedBox(width: 6),
          Text(t, style: ts(size: 11.5, color: C.ink2)),
        ]);
    return Wrap(spacing: 14, runSpacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
      sw(_buyZone, 'Buy zone'),
      sw(_fairZone, 'Fair-price zone'),
      sw(_overZone, 'Above fair value'),
      Row(mainAxisSize: MainAxisSize.min, children: [
        const Icon(Icons.arrow_drop_down, size: 18, color: Colors.white),
        Text('Current price', style: ts(size: 11.5, color: C.ink2)),
      ]),
    ]);
  }
}

final _buyZone = C.up.withValues(alpha: 0.65);
final _fairZone = C.amber.withValues(alpha: 0.55);
final _overZone = C.down.withValues(alpha: 0.5);

class _BarPainter extends CustomPainter {
  final double? price, buy, value;
  final bool compact;
  _BarPainter(this.price, this.buy, this.value, this.compact);

  TextPainter _tp(String s, {Color color = C.ink2, double size = 11, FontWeight? w, TextAlign align = TextAlign.center}) =>
      TextPainter(
        text: TextSpan(text: s, style: ts(size: size, color: color, w: w, h: 1.25)),
        textAlign: align,
        textDirection: TextDirection.ltr,
      )..layout();

  @override
  void paint(Canvas canvas, Size s) {
    final pts = [?price, ?buy, ?value];
    if (pts.length < 2) return;
    final a = pts.reduce(math.min) * 0.85, b = pts.reduce(math.max) * 1.1;
    double x(double p) => ((p - a) / (b - a) * s.width).clamp(0, s.width);

    final barTop = compact ? s.height / 2 - 3 : 30.0;
    const barH = 8.0;
    final r = const Radius.circular(4);

    // zones
    final buyX = buy == null ? null : x(buy!);
    final valX = value == null ? null : x(value!);
    canvas.drawRRect(RRect.fromLTRBR(0, barTop, s.width, barTop + barH, r), Paint()..color = C.raised);
    if (buyX != null) {
      canvas.drawRRect(RRect.fromLTRBAndCorners(0, barTop, buyX, barTop + barH, topLeft: r, bottomLeft: r), Paint()..color = _buyZone);
    }
    if (buyX != null && valX != null) {
      canvas.drawRect(Rect.fromLTRB(buyX, barTop, valX, barTop + barH), Paint()..color = _fairZone);
    }
    if (valX != null) {
      canvas.drawRRect(RRect.fromLTRBAndCorners(valX, barTop, s.width, barTop + barH, topRight: r, bottomRight: r), Paint()..color = _overZone);
    }

    // buy-below and fair-value ticks with labels underneath
    final ticks = <(double, String, String)>[
      if (buyX != null) (buyX, 'Buy below', fmt(buy)),
      if (valX != null) (valX, 'Fair value', fmt(value)),
    ];
    double? lastRight;
    for (final (tx, name, num) in ticks) {
      canvas.drawRect(Rect.fromLTWH(tx - 1, barTop - 4, 2, barH + 8), Paint()..color = C.ink);
      if (compact) continue;
      final tp = _tp('$name\n$num', color: C.ink2);
      var lx = (tx - tp.width / 2).clamp(0.0, s.width - tp.width);
      if (lastRight != null && lx < lastRight + 8) lx = lastRight + 8; // keep labels apart
      tp.paint(canvas, Offset(lx, barTop + barH + 6));
      lastRight = lx + tp.width;
    }

    // current price pin
    if (price != null) {
      final px = x(price!);
      final pinTop = compact ? 0.0 : barTop - 12;
      final tri = Path()
        ..moveTo(px - 6, pinTop)
        ..lineTo(px + 6, pinTop)
        ..lineTo(px, pinTop + 8)
        ..close();
      canvas.drawPath(tri, Paint()..color = Colors.white);
      canvas.drawRect(Rect.fromLTWH(px - 1, pinTop + 6, 2, barTop + barH + 2 - pinTop - 6), Paint()..color = Colors.white);
      if (!compact) {
        final tp = _tp('Current price  ${fmt(price)}', color: C.ink, w: FontWeight.w600);
        final lx = (px - tp.width / 2).clamp(0.0, s.width - tp.width);
        tp.paint(canvas, Offset(lx, 0));
      }
    }
  }

  @override
  bool shouldRepaint(_BarPainter o) => o.price != price || o.buy != buy || o.value != value || o.compact != compact;
}
