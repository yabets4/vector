import 'dart:async';

import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:window_manager/window_manager.dart';

import 'agent_view.dart';
import 'format.dart';
import 'palette.dart';
import 'state.dart';
import 'ui.dart';
import 'screens/analyst.dart';
import 'screens/company.dart';
import 'screens/data.dart';
import 'screens/screener.dart';
import 'screens/value.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await windowManager.ensureInitialized();
  const opts = WindowOptions(
    size: Size(1440, 900),
    minimumSize: Size(1080, 660),
    center: true,
    title: 'Vector',
    backgroundColor: C.chrome,
    titleBarStyle: TitleBarStyle.hidden,
  );
  await windowManager.waitUntilReadyToShow(opts, () async {
    await windowManager.setPreventClose(true);
    await windowManager.show();
    await windowManager.focus();
  });
  runApp(const VectorApp());
}

class VectorApp extends StatelessWidget {
  const VectorApp({super.key});
  @override
  Widget build(BuildContext context) => MaterialApp(
        debugShowCheckedModeBanner: false,
        title: 'Vector',
        theme: buildTheme(),
        home: const Frame(),
      );
}

/// Window chrome: custom title bar, content, toast layer, 1px border when restored.
class Frame extends StatefulWidget {
  const Frame({super.key});
  @override
  State<Frame> createState() => _FrameState();
}

class _FrameState extends State<Frame> with WindowListener {
  bool maximized = false, focused = true;
  bool _started = false;

  @override
  void initState() {
    super.initState();
    windowManager.addListener(this);
    windowManager.isMaximized().then((v) => mounted ? setState(() => maximized = v) : null);
    backend.addListener(_onBackend);
    backend.ensure();
  }

  void _onBackend() {
    if (backend.ready && !_started) {
      _started = true;
      market.start();
      agent.load();
    }
  }

  @override
  void dispose() {
    windowManager.removeListener(this);
    super.dispose();
  }

  @override
  void onWindowClose() async {
    backend.stop();
    await windowManager.destroy();
  }

  @override
  void onWindowMaximize() => setState(() => maximized = true);
  @override
  void onWindowUnmaximize() => setState(() => maximized = false);
  @override
  void onWindowFocus() => setState(() => focused = true);
  @override
  void onWindowBlur() => setState(() => focused = false);

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: C.chrome,
      body: Container(
        decoration: maximized ? null : BoxDecoration(border: Border.all(color: focused ? const Color(0xFF2B2F38) : C.line)),
        child: Stack(children: [
          Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            TitleBar(maximized: maximized, focused: focused),
            Expanded(
              child: ListenableBuilder(
                listenable: backend,
                builder: (_, _) => backend.ready ? const Shell() : const BootScreen(),
              ),
            ),
          ]),
          const _Toast(),
        ]),
      ),
    );
  }
}

// ───────────────────────── title bar ─────────────────────────

class TitleBar extends StatelessWidget {
  final bool maximized, focused;
  const TitleBar({super.key, required this.maximized, required this.focused});

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 38,
      child: Stack(children: [
        const Positioned.fill(child: DragToMoveArea(child: ColoredBox(color: C.chrome))),
        Row(children: [
          const SizedBox(width: 14),
          const IgnorePointer(child: VectorMark(size: 18)),
          const SizedBox(width: 10),
          IgnorePointer(
            child: Text('Vector',
                style: ts(size: 13.5, w: FontWeight.w600, color: focused ? C.ink : C.ink3, ls: 0.3).copyWith(fontFamily: brand)),
          ),
          ListenableBuilder(
            listenable: Listenable.merge([nav, backend]),
            builder: (_, _) => !backend.ready
                ? const SizedBox.shrink()
                : IgnorePointer(
                    child: Row(children: [
                      const SizedBox(width: 10),
                      const Icon(FluentIcons.chevron_right_12_regular, size: 12, color: C.ink3),
                      const SizedBox(width: 8),
                      if (nav.company != null) ...[
                        Text(_sectionName(nav.section), style: ts(size: 12.5, color: C.ink3)),
                        const SizedBox(width: 8),
                        const Icon(FluentIcons.chevron_right_12_regular, size: 12, color: C.ink3),
                        const SizedBox(width: 8),
                      ],
                      Text(nav.title, style: ts(size: 12.5, color: focused ? C.ink2 : C.ink3, m: nav.company != null)),
                    ]),
                  ),
          ),
          const Spacer(),
          ListenableBuilder(
            listenable: backend,
            builder: (context, _) => backend.ready ? const _SearchPill() : const SizedBox.shrink(),
          ),
          const Spacer(),
          ListenableBuilder(
            listenable: Listenable.merge([nav, backend, agent]),
            builder: (_, _) => !backend.ready
                ? const SizedBox.shrink()
                : Row(children: [
                    IconBtn(FluentIcons.panel_left_20_regular,
                        tip: 'Market list  (Ctrl+B)', onTap: nav.toggleMarket, active: nav.marketOpen),
                    const SizedBox(width: 2),
                    IconBtn(FluentIcons.panel_right_20_regular,
                        tip: 'Agent panel  (Ctrl+J)', onTap: nav.toggleAgent, active: nav.agentOpen),
                    const SizedBox(width: 10),
                  ]),
          ),
          _Caption(FluentIcons.subtract_16_regular, onTap: windowManager.minimize),
          _Caption(maximized ? FluentIcons.square_multiple_16_regular : FluentIcons.maximize_16_regular,
              onTap: () => maximized ? windowManager.unmaximize() : windowManager.maximize()),
          _Caption(FluentIcons.dismiss_16_regular, close: true, onTap: windowManager.close),
        ]),
      ]),
    );
  }
}

String _sectionName(Section s) => switch (s) {
      Section.screener => 'Screener',
      Section.value => 'Value',
      Section.analyst => 'Analyst',
      Section.data => 'Data',
    };

class _Caption extends StatefulWidget {
  final IconData icon;
  final VoidCallback onTap;
  final bool close;
  const _Caption(this.icon, {required this.onTap, this.close = false});
  @override
  State<_Caption> createState() => _CaptionState();
}

class _CaptionState extends State<_Caption> {
  bool on = false;
  @override
  Widget build(BuildContext context) => MouseRegion(
        onEnter: (_) => setState(() => on = true),
        onExit: (_) => setState(() => on = false),
        child: GestureDetector(
          onTap: widget.onTap,
          child: Container(
            width: 46,
            height: 38,
            color: on ? (widget.close ? const Color(0xFFC42B1C) : const Color(0x14FFFFFF)) : Colors.transparent,
            child: Icon(widget.icon, size: 14, color: on && widget.close ? Colors.white : C.ink2),
          ),
        ),
      );
}

class _SearchPill extends StatelessWidget {
  const _SearchPill();
  @override
  Widget build(BuildContext context) => Hover(
        onTap: () => showPalette(context),
        color: const Color(0xFF14171C),
        hoverColor: const Color(0xFF1B1F26),
        radius: BorderRadius.circular(7),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        child: SizedBox(
          width: 380,
          child: Row(children: [
            const Icon(FluentIcons.search_16_regular, size: 14, color: C.ink3),
            const SizedBox(width: 8),
            Expanded(child: Text('Search stocks, pages and commands', style: ts(size: 12.5, color: C.ink3))),
            const Kbd('Ctrl K'),
          ]),
        ),
      );
}

// ───────────────────────── boot ─────────────────────────

class BootScreen extends StatelessWidget {
  const BootScreen({super.key});
  @override
  Widget build(BuildContext context) {
    final failed = backend.state == 'failed';
    return ColoredBox(
      color: C.bg,
      child: Center(
        child: SizedBox(
          width: 520,
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              const VectorMark(size: 40),
              const SizedBox(width: 14),
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('Vector', style: ts(size: 26, w: FontWeight.w600, h: 1.1).copyWith(fontFamily: brand)),
                Text('Equity research for the Ethiopian Securities Exchange', style: ts(size: 12.5, color: C.ink3)),
              ]),
            ]),
            const SizedBox(height: 28),
            Text(backend.message ?? 'Starting…', style: ts(color: failed ? C.down : C.ink2)),
            const SizedBox(height: 10),
            if (!failed) const ClipRRect(borderRadius: BorderRadius.all(Radius.circular(2)), child: LinearProgressIndicator(minHeight: 3)),
            if (failed) Btn('Retry', primary: true, onTap: backend.ensure),
            const SizedBox(height: 14),
            Container(
              height: 160,
              width: double.infinity,
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(color: C.panel, borderRadius: BorderRadius.circular(8), border: Border.all(color: C.lineSoft)),
              child: SingleChildScrollView(
                  reverse: true, child: SelectableText(backend.log.join('\n'), style: ts(size: 11.5, m: true, color: C.ink3))),
            ),
          ]),
        ),
      ),
    );
  }
}

// ───────────────────────── shell ─────────────────────────

class Shell extends StatelessWidget {
  const Shell({super.key});

  Widget _page() {
    if (nav.company != null) return Company(nav.company!);
    return switch (nav.section) {
      Section.screener => const Screener(),
      Section.value => const Value(),
      Section.analyst => const Analyst(),
      Section.data => const DataPage(),
    };
  }

  @override
  Widget build(BuildContext context) {
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.keyK, control: true): () => showPalette(context),
        const SingleActivator(LogicalKeyboardKey.keyJ, control: true): () => nav.toggleAgent(),
        const SingleActivator(LogicalKeyboardKey.keyB, control: true): nav.toggleMarket,
        const SingleActivator(LogicalKeyboardKey.digit1, control: true): () => nav.go(Section.screener),
        const SingleActivator(LogicalKeyboardKey.digit2, control: true): () => nav.go(Section.value),
        const SingleActivator(LogicalKeyboardKey.digit3, control: true): () => nav.go(Section.analyst),
        const SingleActivator(LogicalKeyboardKey.digit4, control: true): () => nav.go(Section.data),
        const SingleActivator(LogicalKeyboardKey.escape): () => nav.company != null ? nav.back() : null,
        const SingleActivator(LogicalKeyboardKey.arrowLeft, alt: true): () => nav.company != null ? nav.back() : null,
      },
      child: Focus(
        autofocus: true,
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Expanded(
            child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              const _Rail(),
              ListenableBuilder(
                listenable: nav,
                builder: (_, _) => AnimatedSize(
                  duration: const Duration(milliseconds: 160),
                  curve: Curves.easeOutCubic,
                  alignment: Alignment.centerLeft,
                  child: nav.marketOpen ? const _MarketList() : const SizedBox(width: 0),
                ),
              ),
              Expanded(
                child: Container(
                  decoration: const BoxDecoration(
                    color: C.bg,
                    borderRadius: BorderRadius.only(topLeft: Radius.circular(10)),
                    border: Border(top: BorderSide(color: C.line), left: BorderSide(color: C.line)),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    Expanded(
                      child: ListenableBuilder(
                        listenable: nav,
                        builder: (_, _) => AnimatedSwitcher(
                          duration: const Duration(milliseconds: 140),
                          child: KeyedSubtree(key: ValueKey('${nav.section}/${nav.company}'), child: _page()),
                        ),
                      ),
                    ),
                    ListenableBuilder(
                      listenable: nav,
                      builder: (_, _) => nav.agentOpen ? const SizedBox(width: 400, child: SideAgent()) : const SizedBox.shrink(),
                    ),
                  ]),
                ),
              ),
            ]),
          ),
          const StatusBar(),
        ]),
      ),
    );
  }
}

class _Rail extends StatelessWidget {
  const _Rail();

  Widget _item(Section s, String name, IconData off, IconData on, String key) => ListenableBuilder(
        listenable: nav,
        builder: (_, _) {
          final sel = nav.section == s && nav.company == null;
          final within = nav.section == s;
          return Tooltip(
            message: '$name  ($key)',
            preferBelow: false,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
              child: Stack(alignment: Alignment.centerLeft, children: [
                Hover(
                  onTap: () => nav.go(s),
                  color: sel ? C.raised : null,
                  radius: BorderRadius.circular(7),
                  child: SizedBox(
                    width: 40,
                    height: 40,
                    child: Icon(within ? on : off, size: 20, color: within ? C.accentHi : C.ink2),
                  ),
                ),
                AnimatedContainer(
                  duration: const Duration(milliseconds: 160),
                  width: 3,
                  height: within ? 16 : 0,
                  decoration: BoxDecoration(color: C.accent, borderRadius: BorderRadius.circular(2)),
                ),
              ]),
            ),
          );
        },
      );

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 52,
      child: Column(children: [
        const SizedBox(height: 4),
        _item(Section.screener, 'Screener', FluentIcons.table_simple_20_regular, FluentIcons.table_simple_20_filled, 'Ctrl+1'),
        _item(Section.value, 'Value', FluentIcons.scales_20_regular, FluentIcons.scales_20_filled, 'Ctrl+2'),
        _item(Section.analyst, 'Analyst', FluentIcons.sparkle_20_regular, FluentIcons.sparkle_20_filled, 'Ctrl+3'),
        _item(Section.data, 'Data', FluentIcons.database_20_regular, FluentIcons.database_20_filled, 'Ctrl+4'),
        const Spacer(),
        Tooltip(
          message: 'Command palette  (Ctrl+K)',
          child: Hover(
            onTap: () => showPalette(context),
            radius: BorderRadius.circular(7),
            child: const SizedBox(width: 40, height: 40, child: Icon(FluentIcons.search_20_regular, size: 20, color: C.ink2)),
          ),
        ),
        const SizedBox(height: 8),
      ]),
    );
  }
}

class _MarketList extends StatelessWidget {
  const _MarketList();
  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 228,
      child: ListenableBuilder(
        listenable: Listenable.merge([market, nav]),
        builder: (_, _) {
          final rows = market.rows;
          final up = rows.where((r) => (dn(r['chg_1d_pct']) ?? 0) > 0.0001).length;
          final down = rows.where((r) => (dn(r['chg_1d_pct']) ?? 0) < -0.0001).length;
          return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 10, 12, 8),
              child: Row(children: [
                Text('MARKET', style: label(color: C.ink2)),
                const SizedBox(width: 8),
                Text('${rows.length}', style: ts(size: 11, color: C.ink3, m: true)),
                const Spacer(),
                Text('▲$up', style: ts(size: 11, color: C.up, m: true)),
                const SizedBox(width: 6),
                Text('▼$down', style: ts(size: 11, color: C.down, m: true)),
              ]),
            ),
            Expanded(
              child: ListView(padding: const EdgeInsets.fromLTRB(6, 0, 6, 8), children: [
                for (final r in rows)
                  Hover(
                    onTap: () => nav.openCompany(r['symbol'] as String),
                    color: nav.company == r['symbol'] ? C.raised : null,
                    radius: BorderRadius.circular(6),
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                    child: Row(children: [
                      Container(width: 3, height: 22, decoration: BoxDecoration(color: typeColor(r['type'] as String?), borderRadius: BorderRadius.circular(2))),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Text('${r['symbol']}', style: ts(m: true, w: FontWeight.w600, size: 12.5)),
                          Text(_short('${r['company'] ?? ''}'), style: ts(size: 10.5, color: C.ink3), overflow: TextOverflow.ellipsis),
                        ]),
                      ),
                      const SizedBox(width: 6),
                      Sparkline(nums(r['spark']), width: 40, height: 18),
                      const SizedBox(width: 8),
                      Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
                        Text(fmt(dn(r['price'])), style: ts(m: true, size: 12)),
                        Chg(dn(r['chg_1d_pct']), size: 10.5),
                      ]),
                    ]),
                  ),
              ]),
            ),
          ]);
        },
      ),
    );
  }
}

String _short(String s) => s.replaceAll(RegExp(r' Share Company| S\.C\.?', caseSensitive: false), '');

// ───────────────────────── status bar ─────────────────────────

class StatusBar extends StatefulWidget {
  const StatusBar({super.key});
  @override
  State<StatusBar> createState() => _StatusBarState();
}

class _StatusBarState extends State<StatusBar> {
  Timer? _t;
  @override
  void initState() {
    super.initState();
    _t = Timer.periodic(const Duration(seconds: 15), (_) => setState(() {}));
  }

  @override
  void dispose() {
    _t?.cancel();
    super.dispose();
  }

  Widget _seg(Widget child, {String? tip, VoidCallback? onTap}) {
    final w = Hover(
      onTap: onTap,
      radius: BorderRadius.zero,
      padding: const EdgeInsets.symmetric(horizontal: 9),
      child: SizedBox(height: 24, child: Row(mainAxisSize: MainAxisSize.min, children: [child])),
    );
    return tip == null ? w : Tooltip(message: tip, child: w);
  }

  @override
  Widget build(BuildContext context) {
    final eat = DateTime.now().toUtc().add(const Duration(hours: 3));
    final hh = '${eat.hour.toString().padLeft(2, '0')}:${eat.minute.toString().padLeft(2, '0')}';
    return ListenableBuilder(
      listenable: Listenable.merge([market, agent, backend]),
      builder: (_, _) {
        final o = market.system?['ollama'] as Map?;
        final apiOk = backend.ready && market.error == null;
        return Container(
          height: 24,
          color: C.chrome,
          child: DefaultTextStyle(
            style: ts(size: 11.5, color: C.ink3),
            child: Row(children: [
              _seg(Row(children: [Led(apiOk ? C.up : C.down), const SizedBox(width: 7), Text(apiOk ? 'API connected' : 'API offline')]),
                  tip: backend.message, onTap: () => nav.go(Section.data)),
              _seg(Row(children: [
                Led(o?['online'] == true ? C.up : C.ink3),
                const SizedBox(width: 7),
                Text('Ollama · ${o?['model'] ?? '—'}'),
              ]), tip: 'Extraction model', onTap: () => nav.go(Section.data)),
              if (agent.busy)
                _seg(Row(children: [
                  const SizedBox(width: 9, height: 9, child: CircularProgressIndicator(strokeWidth: 1.5)),
                  const SizedBox(width: 7),
                  Text('Agent working', style: ts(size: 11.5, color: C.accentHi)),
                ]), onTap: () => nav.toggleAgent(true)),
              const Spacer(),
              if (market.screen != null) _seg(Text('Screen ${stamp(market.screen!['generated'])} UTC'), tip: 'Refreshes every 30 s', onTap: market.refresh),
              _seg(Text('Addis Ababa $hh')),
              _seg(Text('${agent.backendInfo?['label'] ?? agent.backend}'), tip: 'Agent backend', onTap: () => nav.go(Section.analyst)),
            ]),
          ),
        );
      },
    );
  }
}

class _Toast extends StatelessWidget {
  const _Toast();
  @override
  Widget build(BuildContext context) => Positioned(
        left: 0,
        right: 0,
        bottom: 40,
        child: IgnorePointer(
          child: Center(
            child: ValueListenableBuilder<String?>(
              valueListenable: toastMessage,
              builder: (_, msg, _) => AnimatedOpacity(
                opacity: msg == null ? 0 : 1,
                duration: const Duration(milliseconds: 150),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                  decoration: BoxDecoration(
                    color: const Color(0xFF242932),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: const Color(0xFF343A45)),
                    boxShadow: const [BoxShadow(color: Color(0x88000000), blurRadius: 18, offset: Offset(0, 6))],
                  ),
                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                    const Icon(FluentIcons.checkmark_16_regular, size: 14, color: C.up),
                    const SizedBox(width: 8),
                    Text(msg ?? '', style: ts(size: 12.5)),
                  ]),
                ),
              ),
            ),
          ),
        ),
      );
}
