import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import 'format.dart';

/// Vector palette: graphite window chrome, violet signal accent.
class C {
  static const chrome = Color(0xFF08090B); // title bar, rail, status bar
  static const bg = Color(0xFF0E1013); // content canvas
  static const panel = Color(0xFF14171C); // panes and cards
  static const raised = Color(0xFF1B1F26); // hover, selected, inputs
  static const hover = Color(0xFF20252D);
  static const line = Color(0xFF232830);
  static const lineSoft = Color(0xFF1A1E24);
  static const ink = Color(0xFFE8EAEE);
  static const ink2 = Color(0xFF9AA2AD);
  static const ink3 = Color(0xFF5D6570);
  static const up = Color(0xFF2FC48D);
  static const down = Color(0xFFF2626B);
  static const accent = Color(0xFF8E7CFF);
  static const accentHi = Color(0xFFB2A6FF);
  static const amber = Color(0xFFF2B33D);
  static const blue = Color(0xFF5CB3FF);
}

const mono = 'Cascadia Mono';
const brand = 'Bahnschrift';
const _monoFallback = ['Consolas', 'Courier New'];

TextStyle ts({double size = 13, Color color = C.ink, FontWeight? w, bool m = false, double? ls, double h = 1.35}) => TextStyle(
      fontSize: size,
      color: color,
      fontWeight: w,
      fontFamily: m ? mono : null,
      fontFamilyFallback: m ? _monoFallback : null,
      height: h,
      letterSpacing: ls,
      fontFeatures: m ? const [FontFeature.tabularFigures()] : null,
    );

/// Section label: small, tracked, quiet.
TextStyle label({Color color = C.ink3}) => ts(size: 10.5, color: color, w: FontWeight.w600, ls: 0.9);

ThemeData buildTheme() {
  final border = OutlineInputBorder(borderSide: const BorderSide(color: C.line), borderRadius: BorderRadius.circular(6));
  return ThemeData(
    brightness: Brightness.dark,
    scaffoldBackgroundColor: C.bg,
    canvasColor: C.panel,
    fontFamily: 'Segoe UI',
    splashFactory: NoSplash.splashFactory,
    highlightColor: Colors.transparent,
    hoverColor: C.hover,
    focusColor: C.accent.withValues(alpha: 0.18),
    visualDensity: VisualDensity.compact,
    colorScheme: const ColorScheme.dark(primary: C.accent, secondary: C.blue, surface: C.panel, onPrimary: Colors.white),
    dividerColor: C.line,
    dividerTheme: const DividerThemeData(color: C.lineSoft, space: 1, thickness: 1),
    scrollbarTheme: ScrollbarThemeData(
      thickness: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.hovered) ? 8 : 4),
      radius: const Radius.circular(4),
      thumbColor: WidgetStateProperty.all(C.ink3.withValues(alpha: 0.45)),
      crossAxisMargin: 2,
    ),
    inputDecorationTheme: InputDecorationTheme(
      isDense: true,
      filled: true,
      fillColor: C.raised,
      contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
      hintStyle: ts(color: C.ink3),
      labelStyle: ts(color: C.ink2, size: 12),
      border: border,
      enabledBorder: border.copyWith(borderSide: const BorderSide(color: Colors.transparent)),
      focusedBorder: border.copyWith(borderSide: const BorderSide(color: C.accent)),
    ),
    tooltipTheme: TooltipThemeData(
      decoration: BoxDecoration(
        color: const Color(0xFF22262E),
        border: Border.all(color: const Color(0xFF30353E)),
        borderRadius: BorderRadius.circular(5),
        boxShadow: const [BoxShadow(color: Color(0x66000000), blurRadius: 12, offset: Offset(0, 4))],
      ),
      textStyle: ts(size: 12),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
      waitDuration: const Duration(milliseconds: 500),
    ),
    popupMenuTheme: PopupMenuThemeData(
      color: const Color(0xFF1C2027),
      elevation: 12,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8), side: const BorderSide(color: Color(0xFF2C313A))),
      textStyle: ts(size: 12.5),
    ),
    textSelectionTheme: TextSelectionThemeData(selectionColor: C.accent.withValues(alpha: 0.35), cursorColor: C.accentHi),
    progressIndicatorTheme: const ProgressIndicatorThemeData(color: C.accent, linearTrackColor: C.raised),
  );
}

Color verdictColor(String? v) => switch (v) {
      'opportunity' => C.up,
      'watch' => C.amber,
      'expensive' => C.down,
      _ => C.ink3,
    };

Color typeColor(String? t) => switch (t) {
      'bank' => C.blue,
      'insurance' => const Color(0xFFC792EA),
      _ => C.ink3,
    };

// ───────────────────────── system integration ─────────────────────────

final toastMessage = ValueNotifier<String?>(null);
Timer? _toastTimer;

void toast(String msg) {
  toastMessage.value = msg;
  _toastTimer?.cancel();
  _toastTimer = Timer(const Duration(milliseconds: 1800), () => toastMessage.value = null);
}

Future<void> copyText(String text, {String what = 'Copied'}) async {
  await Clipboard.setData(ClipboardData(text: text));
  toast(what);
}

/// Opens a link in the default browser (or the registered app for mailto:, file: ...).
Future<void> openUrl(String raw) async {
  var s = raw.trim();
  if (s.startsWith('www.')) s = 'https://$s';
  final uri = Uri.tryParse(s);
  if (uri == null || !uri.hasScheme) {
    toast('Not a valid link');
    return;
  }
  try {
    final ok = await launchUrl(uri, mode: LaunchMode.externalApplication);
    if (!ok) toast('No app can open this link');
  } catch (_) {
    toast('Could not open the link');
  }
}

/// Right-click menu for a link: Open / Copy.
Future<void> showLinkMenu(BuildContext context, Offset at, String url) async {
  final overlay = Overlay.of(context).context.findRenderObject() as RenderBox;
  final pick = await showMenu<String>(
    context: context,
    position: RelativeRect.fromRect(at & const Size(1, 1), Offset.zero & overlay.size),
    items: [
      _menuItem('open', Icons.open_in_new, 'Open link'),
      _menuItem('copy', Icons.link, 'Copy link'),
    ],
  );
  if (pick == 'open') openUrl(url);
  if (pick == 'copy') copyText(url, what: 'Link copied');
}

PopupMenuItem<String> _menuItem(String v, IconData icon, String text) => PopupMenuItem(
      value: v,
      height: 32,
      child: Row(children: [Icon(icon, size: 15, color: C.ink2), const SizedBox(width: 10), Text(text, style: ts(size: 12.5))]),
    );

// ───────────────────────── primitives ─────────────────────────

/// Hover-highlight surface without Material ripples.
class Hover extends StatefulWidget {
  final Widget child;
  final VoidCallback? onTap;
  final GestureTapUpCallback? onSecondaryTapUp;
  final Color? color, hoverColor;
  final BorderRadius radius;
  final EdgeInsetsGeometry? padding;
  final MouseCursor? cursor;
  const Hover({
    super.key,
    required this.child,
    this.onTap,
    this.onSecondaryTapUp,
    this.color,
    this.hoverColor,
    this.radius = const BorderRadius.all(Radius.circular(6)),
    this.padding,
    this.cursor,
  });
  @override
  State<Hover> createState() => _HoverState();
}

class _HoverState extends State<Hover> {
  bool on = false, down = false;
  @override
  Widget build(BuildContext context) {
    final active = widget.onTap != null;
    final bg = down && active
        ? C.raised
        : on && active
            ? (widget.hoverColor ?? C.hover)
            : widget.color;
    return MouseRegion(
      cursor: widget.cursor ?? (active ? SystemMouseCursors.click : MouseCursor.defer),
      onEnter: (_) => setState(() => on = true),
      onExit: (_) => setState(() => (on = false, down = false)),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        onTapDown: active ? (_) => setState(() => down = true) : null,
        onTapUp: active ? (_) => setState(() => down = false) : null,
        onTapCancel: () => setState(() => down = false),
        onSecondaryTapUp: widget.onSecondaryTapUp,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 90),
          padding: widget.padding,
          decoration: BoxDecoration(color: bg, borderRadius: widget.radius),
          child: widget.child,
        ),
      ),
    );
  }
}

class Panel extends StatelessWidget {
  final String? title, sub;
  final Widget? trailing;
  final Widget child;
  final bool pad, expand;
  const Panel({super.key, this.title, this.sub, this.trailing, required this.child, this.pad = true, this.expand = false});

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: C.panel,
        border: Border.all(color: C.lineSoft),
        borderRadius: BorderRadius.circular(8),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: expand ? MainAxisSize.max : MainAxisSize.min,
        children: [
          if (title != null) ...[
            Container(
              height: 38,
              padding: const EdgeInsets.fromLTRB(14, 0, 10, 0),
              child: Row(children: [
                Text(title!.toUpperCase(), style: label(color: C.ink2)),
                if (sub != null) ...[
                  const SizedBox(width: 10),
                  Flexible(child: Text(sub!, style: ts(size: 12, color: C.ink3), overflow: TextOverflow.ellipsis)),
                ],
                const Spacer(),
                ?trailing,
              ]),
            ),
            const Divider(),
          ],
          if (expand)
            Expanded(child: pad ? Padding(padding: const EdgeInsets.all(14), child: child) : child)
          else
            pad ? Padding(padding: const EdgeInsets.all(14), child: child) : child,
        ],
      ),
    );
  }
}

/// Page title row used by every section: title, quiet meta text, actions on the right.
class PageHeader extends StatelessWidget {
  final String title;
  final String? meta;
  final List<Widget> actions;
  final Widget? lead;
  const PageHeader(this.title, {super.key, this.meta, this.actions = const [], this.lead});
  @override
  Widget build(BuildContext context) => SizedBox(
        height: 36,
        child: Row(children: [
          if (lead != null) ...[lead!, const SizedBox(width: 8)],
          Text(title, style: ts(size: 18, w: FontWeight.w600, h: 1.1).copyWith(fontFamily: brand)),
          if (meta != null) ...[
            const SizedBox(width: 14),
            Flexible(child: Text(meta!, style: ts(color: C.ink3, size: 12), overflow: TextOverflow.ellipsis)),
          ],
          const Spacer(),
          for (var i = 0; i < actions.length; i++) ...[if (i > 0) const SizedBox(width: 8), actions[i]],
        ]),
      );
}

class Chg extends StatelessWidget {
  final double? v;
  final double size;
  final bool pill;
  const Chg(this.v, {super.key, this.size = 12, this.pill = false});
  @override
  Widget build(BuildContext context) {
    final x = v;
    if (x == null) return Text('—', style: ts(size: size, color: C.ink3, m: true));
    final c = x > 0.0001 ? C.up : (x < -0.0001 ? C.down : C.ink3);
    final t = Text('${x > 0 ? '+' : ''}${x.toStringAsFixed(2)}%', style: ts(size: size, color: c, m: true));
    if (!pill) return t;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
      decoration: BoxDecoration(color: c.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(4)),
      child: t,
    );
  }
}

class Led extends StatelessWidget {
  final Color color;
  final bool glow;
  const Led(this.color, {super.key, this.glow = true});
  @override
  Widget build(BuildContext context) => Container(
        width: 7,
        height: 7,
        decoration: BoxDecoration(
          color: color,
          shape: BoxShape.circle,
          boxShadow: glow ? [BoxShadow(color: color.withValues(alpha: 0.55), blurRadius: 6)] : null,
        ),
      );
}

class Stat extends StatelessWidget {
  final String k, v;
  final Color? color;
  final String? tip;
  const Stat(this.k, this.v, {super.key, this.color, this.tip});
  @override
  Widget build(BuildContext context) {
    final w = Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
      Text(k.toUpperCase(), style: label()),
      const SizedBox(height: 4),
      Text(v, style: ts(size: 16, color: color ?? C.ink, m: true)),
    ]);
    return tip == null ? w : Tooltip(message: tip!, child: w);
  }
}

class Btn extends StatelessWidget {
  final String label;
  final VoidCallback? onTap;
  final bool primary;
  final IconData? icon;
  const Btn(this.label, {super.key, this.onTap, this.primary = false, this.icon});
  @override
  Widget build(BuildContext context) {
    final on = onTap != null;
    final fg = primary ? (on ? Colors.white : Colors.white54) : (on ? C.ink : C.ink3);
    return Hover(
      onTap: onTap,
      color: primary ? (on ? C.accent : C.accent.withValues(alpha: 0.35)) : C.raised,
      hoverColor: primary ? C.accentHi.withValues(alpha: 0.9) : C.hover,
      radius: BorderRadius.circular(6),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        if (icon != null) ...[Icon(icon, size: 15, color: fg), const SizedBox(width: 6)],
        Text(label, style: ts(size: 12.5, color: fg, w: FontWeight.w600)),
      ]),
    );
  }
}

/// Square icon button for toolbars.
class IconBtn extends StatelessWidget {
  final IconData icon;
  final String? tip;
  final VoidCallback? onTap;
  final bool active;
  final double size;
  const IconBtn(this.icon, {super.key, this.tip, this.onTap, this.active = false, this.size = 16});
  @override
  Widget build(BuildContext context) {
    final b = Hover(
      onTap: onTap,
      color: active ? C.accent.withValues(alpha: 0.16) : null,
      radius: BorderRadius.circular(5),
      padding: const EdgeInsets.all(6),
      child: Icon(icon, size: size, color: active ? C.accentHi : (onTap == null ? C.ink3 : C.ink2)),
    );
    return tip == null ? b : Tooltip(message: tip!, child: b);
  }
}

/// Segmented control.
class Seg<T> extends StatelessWidget {
  final List<(T, String)> options;
  final T value;
  final ValueChanged<T>? onChanged;
  final Widget Function(T)? lead;
  const Seg({super.key, required this.options, required this.value, this.onChanged, this.lead});
  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(borderRadius: BorderRadius.circular(7), color: C.raised),
      padding: const EdgeInsets.all(2),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        for (final (v, l) in options)
          Hover(
            onTap: onChanged == null ? null : () => onChanged!(v),
            color: v == value ? const Color(0xFF2A303A) : null,
            hoverColor: v == value ? const Color(0xFF2A303A) : C.hover,
            radius: BorderRadius.circular(5),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              if (lead != null) ...[lead!(v), const SizedBox(width: 6)],
              Text(l, style: ts(size: 12, color: v == value ? C.ink : C.ink2, w: v == value ? FontWeight.w600 : null)),
            ]),
          ),
      ]),
    );
  }
}

/// Windows-style toggle switch.
class Toggle extends StatelessWidget {
  final bool value;
  final ValueChanged<bool>? onChanged;
  const Toggle(this.value, {super.key, this.onChanged});
  @override
  Widget build(BuildContext context) => MouseRegion(
        cursor: SystemMouseCursors.click,
        child: GestureDetector(
          onTap: onChanged == null ? null : () => onChanged!(!value),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 140),
            width: 40,
            height: 20,
            padding: const EdgeInsets.all(3),
            decoration: BoxDecoration(
              color: value ? C.accent : Colors.transparent,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: value ? C.accent : C.ink2),
            ),
            child: AnimatedAlign(
              duration: const Duration(milliseconds: 140),
              curve: Curves.easeOutCubic,
              alignment: value ? Alignment.centerRight : Alignment.centerLeft,
              child: Container(
                width: 12,
                height: 12,
                decoration: BoxDecoration(color: value ? Colors.white : C.ink2, shape: BoxShape.circle),
              ),
            ),
          ),
        ),
      );
}

class ErrorBox extends StatelessWidget {
  final Object error;
  final VoidCallback? onRetry;
  const ErrorBox(this.error, {super.key, this.onRetry});
  @override
  Widget build(BuildContext context) => Center(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          const Icon(Icons.cloud_off_outlined, size: 28, color: C.ink3),
          const SizedBox(height: 10),
          Text('Could not load', style: ts(size: 15, w: FontWeight.w600)),
          const SizedBox(height: 6),
          SelectableText('$error', style: ts(color: C.down, m: true, size: 12)),
          if (onRetry != null) ...[const SizedBox(height: 12), Btn('Retry', onTap: onRetry)],
        ]),
      );
}

class Loading extends StatelessWidget {
  const Loading({super.key});
  @override
  Widget build(BuildContext context) =>
      const Center(child: SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2)));
}

/// Loads with [load], refreshes every [every], keeps the last good value.
class Poll<T> extends StatefulWidget {
  final Future<T> Function() load;
  final Duration? every;
  final Widget Function(BuildContext context, T data, Future<void> Function() reload) builder;
  const Poll({super.key, required this.load, required this.builder, this.every});
  @override
  State<Poll<T>> createState() => _PollState<T>();
}

class _PollState<T> extends State<Poll<T>> {
  T? data;
  Object? error;
  Timer? timer;

  @override
  void initState() {
    super.initState();
    reload();
    if (widget.every != null) timer = Timer.periodic(widget.every!, (_) => reload());
  }

  Future<void> reload() async {
    try {
      final v = await widget.load();
      if (mounted) setState(() => (data = v, error = null));
    } catch (e) {
      if (mounted) setState(() => error = e);
    }
  }

  @override
  void dispose() {
    timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final d = data;
    if (d == null) return error != null ? ErrorBox(error!, onRetry: reload) : const Loading();
    return widget.builder(context, d, reload);
  }
}

class Sparkline extends StatelessWidget {
  final List<double> values;
  final double width, height;
  const Sparkline(this.values, {super.key, this.width = 84, this.height = 22});
  @override
  Widget build(BuildContext context) => SizedBox(width: width, height: height, child: CustomPaint(painter: _SparkPainter(values)));
}

class _SparkPainter extends CustomPainter {
  final List<double> v;
  _SparkPainter(this.v);
  @override
  void paint(Canvas canvas, Size size) {
    if (v.length < 2) return;
    final lo = v.reduce(math.min), hi = v.reduce(math.max);
    final span = (hi - lo) == 0 ? 1 : hi - lo;
    final p = Path(), a = Path();
    for (var i = 0; i < v.length; i++) {
      final x = i / (v.length - 1) * size.width;
      final y = size.height - 2 - (v[i] - lo) / span * (size.height - 4);
      if (i == 0) {
        p.moveTo(x, y);
        a.moveTo(x, size.height);
        a.lineTo(x, y);
      } else {
        p.lineTo(x, y);
        a.lineTo(x, y);
      }
    }
    a.lineTo(size.width, size.height);
    a.close();
    final c = v.last >= v.first ? C.up : C.down;
    canvas.drawPath(
        a,
        Paint()
          ..shader = LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [c.withValues(alpha: 0.22), c.withValues(alpha: 0)])
              .createShader(Offset.zero & size));
    canvas.drawPath(p, Paint()
      ..color = c
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.4
      ..strokeJoin = StrokeJoin.round);
  }

  @override
  bool shouldRepaint(_SparkPainter o) => o.v != v;
}

/// The Vector mark: a rising vector arrow inside a rounded tile.
class VectorMark extends StatelessWidget {
  final double size;
  const VectorMark({super.key, this.size = 18});
  @override
  Widget build(BuildContext context) => SizedBox(width: size, height: size, child: CustomPaint(painter: _MarkPainter()));
}

class _MarkPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size s) {
    final r = RRect.fromRectAndRadius(Offset.zero & s, Radius.circular(s.width * 0.26));
    canvas.drawRRect(
        r,
        Paint()
          ..shader = const LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [Color(0xFFA897FF), Color(0xFF5B45E0)])
              .createShader(Offset.zero & s));
    final w = s.width;
    final stroke = Paint()
      ..color = Colors.white
      ..style = PaintingStyle.stroke
      ..strokeWidth = w * 0.11
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    // V-shaped path that kicks up into an arrow: down, then up and to the right.
    final p = Path()
      ..moveTo(w * 0.22, w * 0.34)
      ..lineTo(w * 0.44, w * 0.72)
      ..lineTo(w * 0.76, w * 0.26);
    canvas.drawPath(p, stroke);
    final head = Path()
      ..moveTo(w * 0.56, w * 0.25)
      ..lineTo(w * 0.77, w * 0.25)
      ..lineTo(w * 0.77, w * 0.46);
    canvas.drawPath(head, stroke);
  }

  @override
  bool shouldRepaint(_) => false;
}

/// Keyboard hint chip.
class Kbd extends StatelessWidget {
  final String k;
  const Kbd(this.k, {super.key});
  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
        decoration: BoxDecoration(color: C.raised, borderRadius: BorderRadius.circular(4), border: Border.all(color: C.line)),
        child: Text(k, style: ts(size: 10.5, color: C.ink3)),
      );
}

List<double> nums(Object? l) => l is List ? [for (final x in l) ?dn(x)] : const [];
