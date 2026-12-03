import 'dart:io';

import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'api.dart';
import 'format.dart';
import 'state.dart';
import 'ui.dart';

class _Cmd {
  final String title, hint, group;
  final IconData icon;
  final VoidCallback run;
  final Widget? trailing;
  const _Cmd(this.title, this.hint, this.group, this.icon, this.run, {this.trailing});
}

bool _paletteOpen = false;

/// Ctrl+K: jump to any stock, page or action.
Future<void> showPalette(BuildContext context) async {
  if (_paletteOpen) return;
  _paletteOpen = true;
  await showGeneralDialog(
    context: context,
    barrierDismissible: true,
    barrierLabel: 'palette',
    barrierColor: const Color(0x99000000),
    transitionDuration: const Duration(milliseconds: 120),
    pageBuilder: (_, _, _) => const _Palette(),
    transitionBuilder: (_, a, _, child) => FadeTransition(
      opacity: a,
      child: SlideTransition(
          position: Tween(begin: const Offset(0, -0.015), end: Offset.zero).chain(CurveTween(curve: Curves.easeOutCubic)).animate(a),
          child: child),
    ),
  );
  _paletteOpen = false;
}

class _Palette extends StatefulWidget {
  const _Palette();
  @override
  State<_Palette> createState() => _PaletteState();
}

class _PaletteState extends State<_Palette> {
  final q = TextEditingController();
  final sc = ScrollController();
  int sel = 0;

  List<_Cmd> _all() => [
        for (final r in market.rows)
          _Cmd('${r['symbol']}', '${r['company'] ?? ''}', 'Stocks', FluentIcons.arrow_trending_lines_20_regular,
              () => nav.openCompany(r['symbol'] as String),
              trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                Text(fmt(dn(r['price'])), style: ts(m: true, size: 12, color: C.ink2)),
                const SizedBox(width: 10),
                SizedBox(width: 62, child: Align(alignment: Alignment.centerRight, child: Chg(dn(r['chg_1d_pct']), size: 11.5))),
              ])),
        _Cmd('Screener', 'Ctrl+1', 'Go to', FluentIcons.table_simple_20_regular, () => nav.go(Section.screener)),
        _Cmd('Value', 'Ctrl+2', 'Go to', FluentIcons.scales_20_regular, () => nav.go(Section.value)),
        _Cmd('Analyst', 'Ctrl+3', 'Go to', FluentIcons.sparkle_20_regular, () => nav.go(Section.analyst)),
        _Cmd('Data', 'Ctrl+4', 'Go to', FluentIcons.database_20_regular, () => nav.go(Section.data)),
        _Cmd('Toggle agent panel', 'Ctrl+J', 'Actions', FluentIcons.panel_right_20_regular, () => nav.toggleAgent()),
        _Cmd('Toggle market list', 'Ctrl+B', 'Actions', FluentIcons.panel_left_20_regular, nav.toggleMarket),
        _Cmd('New conversation', 'Clear the agent chat', 'Actions', FluentIcons.add_16_regular, () {
          if (!agent.busy) agent.clear();
        }),
        _Cmd('Open chat history folder', 'Every conversation, saved in full', 'Actions', FluentIcons.folder_open_16_regular, () async {
          await Directory(Agent.sessionsDir).create(recursive: true);
          openUrl(Uri.file(Agent.sessionsDir).toString());
        }),
        _Cmd('Update prices', 'Run the price collector now', 'Actions', FluentIcons.arrow_sync_16_regular, () async {
          try {
            await Api.runCollector(false);
            toast('Price update started');
          } catch (e) {
            toast('Could not start: $e');
          }
        }),
        _Cmd('Refresh screen', 'Reload prices and ratios', 'Actions', FluentIcons.arrow_clockwise_16_regular, () {
          market.refresh();
          toast('Refreshing');
        }),
      ];

  List<_Cmd> _filtered() {
    final t = q.text.trim().toLowerCase();
    final all = _all();
    if (t.isEmpty) return all.where((c) => c.group != 'Stocks').toList() + all.where((c) => c.group == 'Stocks').toList();
    int score(_Cmd c) {
      final a = c.title.toLowerCase(), b = c.hint.toLowerCase();
      if (a == t) return 0;
      if (a.startsWith(t)) return 1;
      if (a.contains(t)) return 2;
      if (b.contains(t)) return 3;
      return 99;
    }

    final hits = all.where((c) => score(c) < 99).toList()..sort((x, y) => score(x).compareTo(score(y)));
    return hits;
  }

  void _run(_Cmd c) {
    Navigator.of(context).pop();
    c.run();
  }

  void _move(int d, int n) {
    if (n == 0) return;
    setState(() => sel = (sel + d) % n < 0 ? n - 1 : (sel + d) % n);
    final y = sel * 40.0;
    if (sc.hasClients) {
      final top = sc.offset, h = sc.position.viewportDimension;
      if (y < top) sc.jumpTo(y);
      if (y + 40 > top + h) sc.jumpTo(y + 40 - h);
    }
  }

  @override
  void dispose() {
    q.dispose();
    sc.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final items = _filtered();
    if (sel >= items.length) sel = 0;
    return Align(
      alignment: const Alignment(0, -0.62),
      child: Material(
        color: Colors.transparent,
        child: Container(
          width: 620,
          constraints: const BoxConstraints(maxHeight: 460),
          decoration: BoxDecoration(
            color: const Color(0xFF161A20),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: const Color(0xFF2C313A)),
            boxShadow: const [BoxShadow(color: Color(0xAA000000), blurRadius: 40, offset: Offset(0, 16))],
          ),
          clipBehavior: Clip.antiAlias,
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            CallbackShortcuts(
              bindings: {
                const SingleActivator(LogicalKeyboardKey.arrowDown): () => _move(1, items.length),
                const SingleActivator(LogicalKeyboardKey.arrowUp): () => _move(-1, items.length),
                const SingleActivator(LogicalKeyboardKey.enter): () => items.isEmpty ? null : _run(items[sel]),
                const SingleActivator(LogicalKeyboardKey.escape): () => Navigator.of(context).pop(),
              },
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 6, 12, 6),
                child: Row(children: [
                  const Icon(FluentIcons.search_20_regular, size: 18, color: C.ink3),
                  const SizedBox(width: 10),
                  Expanded(
                    child: TextField(
                      controller: q,
                      autofocus: true,
                      style: ts(size: 15),
                      cursorColor: C.accentHi,
                      decoration: InputDecoration(
                        hintText: 'Type a symbol, company, page or command',
                        hintStyle: ts(size: 15, color: C.ink3),
                        filled: false,
                        border: InputBorder.none,
                        enabledBorder: InputBorder.none,
                        focusedBorder: InputBorder.none,
                        contentPadding: const EdgeInsets.symmetric(vertical: 12),
                      ),
                      onChanged: (_) => setState(() => sel = 0),
                    ),
                  ),
                  const Kbd('Esc'),
                ]),
              ),
            ),
            const Divider(color: C.line),
            Flexible(
              child: items.isEmpty
                  ? Padding(padding: const EdgeInsets.all(22), child: Text('Nothing matches.', style: ts(color: C.ink3)))
                  : ListView.builder(
                      controller: sc,
                      shrinkWrap: true,
                      padding: const EdgeInsets.all(6),
                      itemCount: items.length,
                      itemExtent: 40,
                      itemBuilder: (_, i) {
                        final c = items[i];
                        final on = i == sel;
                        return MouseRegion(
                          onHover: (_) => sel != i ? setState(() => sel = i) : null,
                          cursor: SystemMouseCursors.click,
                          child: GestureDetector(
                            onTap: () => _run(c),
                            child: Container(
                              padding: const EdgeInsets.symmetric(horizontal: 10),
                              decoration: BoxDecoration(
                                color: on ? C.accent.withValues(alpha: 0.16) : null,
                                borderRadius: BorderRadius.circular(7),
                              ),
                              child: Row(children: [
                                Icon(c.icon, size: 16, color: on ? C.accentHi : C.ink3),
                                const SizedBox(width: 12),
                                Text(c.title, style: ts(size: 13, w: FontWeight.w600, m: c.group == 'Stocks')),
                                const SizedBox(width: 10),
                                Expanded(child: Text(c.hint, style: ts(size: 12, color: C.ink3), overflow: TextOverflow.ellipsis)),
                                if (c.trailing != null) c.trailing! else Text(c.group, style: ts(size: 11, color: C.ink3)),
                              ]),
                            ),
                          ),
                        );
                      },
                    ),
            ),
            Container(
              color: const Color(0xFF12151A),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
              child: Row(children: [
                const Kbd('↑ ↓'),
                const SizedBox(width: 6),
                Text('move', style: ts(size: 11, color: C.ink3)),
                const SizedBox(width: 14),
                const Kbd('Enter'),
                const SizedBox(width: 6),
                Text('open', style: ts(size: 11, color: C.ink3)),
                const Spacer(),
                Text('${items.length} results', style: ts(size: 11, color: C.ink3)),
              ]),
            ),
          ]),
        ),
      ),
    );
  }
}
