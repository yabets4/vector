import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'api.dart';
import 'state.dart';
import 'ui.dart';

/// Small Markdown renderer: headings, lists, pipe tables, code fences, **bold**, `code`, links.
///
/// Links (`[text](url)`, `<url>`, bare https:// or www.) open in the default browser on click and offer
/// Open / Copy on right-click. Known ticker symbols open the company page. Everything is a plain
/// TextSpan (no WidgetSpan), so drag-select + Ctrl+C copies the whole answer including links.
class Md extends StatefulWidget {
  final String text;
  const Md(this.text, {super.key});
  @override
  State<Md> createState() => _MdState();
}

class _MdState extends State<Md> {
  final List<GestureRecognizer> _recs = [];

  static final _inline = RegExp(
    r'(\[[^\]\n]+\]\([^)\s]+\))' // [text](url)
    r'|(<(?:https?://|mailto:)[^>\s]+>)' // <url>
    r'|((?:https?://|www\.)[^\s<>"`]+)' // bare url
    r'|(\*\*[^*]+\*\*)' // bold
    r'|(`[^`]+`)' // code
    r'|(\b[A-Z]{3,5}\b)', // ticker
  );
  static final _bullet = RegExp(r'^\s*([-*•]|\d+[.)])\s+');
  static final _sepRow = RegExp(r'^\|?\s*:?-{2,}');
  static final _isUrl = RegExp(r'^(https?://|www\.|mailto:)\S+$');

  void _clear() {
    for (final r in _recs) {
      r.dispose();
    }
    _recs.clear();
  }

  @override
  void dispose() {
    _clear();
    super.dispose();
  }

  /// Bare URLs often swallow trailing punctuation or a closing bracket.
  static (String, String) _trimUrl(String u) {
    var tail = '';
    while (u.isNotEmpty) {
      final c = u[u.length - 1];
      final unbalanced = c == ')' && '('.allMatches(u).length < ')'.allMatches(u).length;
      if ('.,;:!?\'"*_]'.contains(c) || unbalanced) {
        tail = c + tail;
        u = u.substring(0, u.length - 1);
      } else {
        break;
      }
    }
    return (u, tail);
  }

  TextSpan _link(String text, String url, TextStyle base) {
    final r = TapGestureRecognizer()
      ..onTap = (() => openUrl(url))
      ..onSecondaryTapUp = ((d) => showLinkMenu(context, d.globalPosition, url));
    _recs.add(r);
    return TextSpan(
      text: text,
      style: base.copyWith(color: C.blue, decoration: TextDecoration.underline, decorationColor: C.blue.withValues(alpha: 0.5)),
      recognizer: r,
      mouseCursor: SystemMouseCursors.click,
    );
  }

  List<InlineSpan> _spans(String s, TextStyle base) {
    final syms = market.symbols;
    final out = <InlineSpan>[];
    var at = 0;
    for (final m in _inline.allMatches(s)) {
      final tok = m.group(0)!;
      if (m.group(6) != null && !syms.contains(tok)) continue;
      if (m.start > at) out.add(TextSpan(text: s.substring(at, m.start)));
      if (m.group(1) != null) {
        final close = tok.indexOf('](');
        out.add(_link(tok.substring(1, close), tok.substring(close + 2, tok.length - 1), base));
      } else if (m.group(2) != null) {
        final u = tok.substring(1, tok.length - 1);
        out.add(_link(u, u, base));
      } else if (m.group(3) != null) {
        final (u, tail) = _trimUrl(tok);
        out.add(_link(u, u, base));
        if (tail.isNotEmpty) out.add(TextSpan(text: tail));
      } else if (m.group(4) != null) {
        out.add(TextSpan(
            style: const TextStyle(fontWeight: FontWeight.w700), children: _spans(tok.substring(2, tok.length - 2), base)));
      } else if (m.group(5) != null) {
        final code = tok.substring(1, tok.length - 1);
        final st = base.copyWith(fontFamily: mono, fontFamilyFallback: const ['Consolas'], fontSize: (base.fontSize ?? 13) - 0.5);
        if (_isUrl.hasMatch(code)) {
          out.add(_link(code, code, st));
        } else {
          out.add(TextSpan(text: code, style: st.copyWith(color: C.accentHi, backgroundColor: const Color(0xFF1E2230))));
        }
      } else {
        final r = TapGestureRecognizer()..onTap = (() => nav.openCompany(tok));
        _recs.add(r);
        out.add(TextSpan(
          text: tok,
          style: base.copyWith(color: C.accentHi, fontFamily: mono, fontFamilyFallback: const ['Consolas'], fontWeight: FontWeight.w600),
          recognizer: r,
          mouseCursor: SystemMouseCursors.click,
        ));
      }
      at = m.end;
    }
    if (at < s.length) out.add(TextSpan(text: s.substring(at)));
    return out;
  }

  Widget _para(String s, TextStyle st) => Text.rich(TextSpan(style: st, children: _spans(s, st)));

  @override
  Widget build(BuildContext context) {
    _clear();
    final base = ts(size: 13.5, h: 1.5);
    final lines = widget.text.replaceAll('\r', '').split('\n');
    final blocks = <Widget>[];
    final para = <String>[];
    void flush() {
      if (para.isNotEmpty) {
        blocks.add(_para(para.join(' '), base));
        para.clear();
      }
    }

    for (var i = 0; i < lines.length; i++) {
      final l = lines[i];
      final t = l.trim();
      if (t.startsWith('```')) {
        flush();
        final code = <String>[];
        for (i++; i < lines.length && !lines[i].trim().startsWith('```'); i++) {
          code.add(lines[i]);
        }
        blocks.add(_CodeBlock(code.join('\n')));
      } else if (t.startsWith('|')) {
        flush();
        final rows = <List<String>>[];
        for (; i < lines.length && lines[i].trim().startsWith('|'); i++) {
          final r = lines[i].trim();
          if (_sepRow.hasMatch(r) && !r.contains(RegExp(r'[A-Za-z0-9]'))) continue;
          var cells = r.split('|');
          if (cells.isNotEmpty && cells.first.trim().isEmpty) cells = cells.sublist(1);
          if (cells.isNotEmpty && cells.last.trim().isEmpty) cells = cells.sublist(0, cells.length - 1);
          rows.add([for (final c in cells) c.trim()]);
        }
        i--;
        if (rows.isEmpty) continue;
        final n = rows.map((r) => r.length).reduce((a, b) => a > b ? a : b);
        blocks.add(Container(
          decoration: BoxDecoration(border: Border.all(color: C.line), borderRadius: BorderRadius.circular(6)),
          clipBehavior: Clip.antiAlias,
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Table(
              defaultColumnWidth: const IntrinsicColumnWidth(),
              border: const TableBorder(horizontalInside: BorderSide(color: C.lineSoft)),
              children: [
                for (var r = 0; r < rows.length; r++)
                  TableRow(
                    decoration: r == 0 ? const BoxDecoration(color: C.raised) : null,
                    children: [
                      for (var c = 0; c < n; c++)
                        Padding(
                          padding: const EdgeInsets.fromLTRB(10, 6, 14, 6),
                          child: _para(c < rows[r].length ? rows[r][c] : '',
                              r == 0 ? ts(size: 11.5, color: C.ink2, w: FontWeight.w600) : ts(size: 12.5, m: true)),
                        ),
                    ],
                  ),
              ],
            ),
          ),
        ));
      } else if (t.startsWith('#')) {
        flush();
        final h = t.replaceFirst(RegExp(r'^#+\s*'), '');
        blocks.add(Padding(padding: const EdgeInsets.only(top: 4), child: _para(h, ts(size: 14.5, w: FontWeight.w700))));
      } else if (_bullet.hasMatch(l)) {
        flush();
        final m = _bullet.firstMatch(l)!;
        final marker = RegExp(r'\d').hasMatch(m.group(1)!) ? m.group(1)! : '•';
        final indent = (l.length - l.trimLeft().length) ~/ 2 * 14.0;
        blocks.add(Padding(
          padding: EdgeInsets.only(left: indent),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            SizedBox(width: 20, child: Text(marker, style: base.copyWith(color: C.ink3))),
            Expanded(child: _para(l.substring(m.end), base)),
          ]),
        ));
      } else if (t.isEmpty) {
        flush();
      } else {
        para.add(t);
      }
    }
    flush();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [for (final b in blocks) Padding(padding: const EdgeInsets.only(bottom: 8), child: b)],
    );
  }
}

class _CodeBlock extends StatelessWidget {
  final String code;
  const _CodeBlock(this.code);
  @override
  Widget build(BuildContext context) => Container(
        width: double.infinity,
        decoration: BoxDecoration(color: const Color(0xFF0A0C0F), border: Border.all(color: C.line), borderRadius: BorderRadius.circular(6)),
        child: Stack(children: [
          Padding(padding: const EdgeInsets.fromLTRB(12, 10, 40, 10), child: Text(code, style: ts(size: 12.5, m: true))),
          Positioned(
            top: 4,
            right: 4,
            child: IconBtn(FluentIcons.copy_16_regular, size: 14, tip: 'Copy code', onTap: () => copyText(code, what: 'Code copied')),
          ),
        ]),
      );
}

String _argText(Object? a) {
  if (a is! Map) return '';
  return a.entries.map((e) => '${e.key}=${e.value is List ? (e.value as List).join(',') : e.value}').join(' ');
}

class Trace extends StatefulWidget {
  final List events;
  const Trace(this.events, {super.key});
  @override
  State<Trace> createState() => _TraceState();
}

class _TraceState extends State<Trace> {
  int? open;
  bool expanded = false;
  @override
  Widget build(BuildContext context) {
    if (widget.events.isEmpty) return const SizedBox.shrink();
    final n = widget.events.length;
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      decoration: BoxDecoration(border: Border.all(color: C.lineSoft), borderRadius: BorderRadius.circular(7), color: const Color(0xFF101318)),
      clipBehavior: Clip.antiAlias,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Hover(
          onTap: () => setState(() => expanded = !expanded),
          radius: BorderRadius.zero,
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          child: Row(children: [
            Icon(expanded ? FluentIcons.chevron_down_12_regular : FluentIcons.chevron_right_12_regular, size: 12, color: C.ink3),
            const SizedBox(width: 8),
            const Icon(FluentIcons.wrench_16_regular, size: 13, color: C.ink3),
            const SizedBox(width: 6),
            Text('$n tool ${n == 1 ? 'step' : 'steps'}', style: ts(size: 12, color: C.ink2)),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                widget.events.map((e) => e['type'] == 'tool' ? e['name'] : 'refused').join(' · '),
                style: ts(size: 11.5, m: true, color: C.ink3),
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ]),
        ),
        if (expanded) ...[
          const Divider(),
          for (var i = 0; i < n; i++) _row(i, widget.events[i] as J),
        ],
      ]),
    );
  }

  Widget _row(int i, J e) {
    final tool = e['type'] == 'tool';
    final ok = tool && e['ok'] == true;
    final row = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      child: Row(children: [
        SizedBox(
            width: 16,
            child: Icon(tool ? (ok ? FluentIcons.checkmark_12_regular : FluentIcons.dismiss_12_regular) : FluentIcons.prohibited_12_regular,
                size: 12, color: ok ? C.up : C.down)),
        Text(tool ? e['name'] as String : 'refused', style: ts(size: 12, m: true, color: ok ? C.accentHi : C.down, w: FontWeight.w600)),
        const SizedBox(width: 8),
        Expanded(
            child: Text(tool ? _argText(e['args']) : '${e['command'] ?? e['kind'] ?? ''}',
                style: ts(size: 12, m: true, color: C.ink2), overflow: TextOverflow.ellipsis)),
        Text(tool ? (ok ? '${e['ms']} ms' : 'error') : 'blocked', style: ts(size: 11, m: true, color: C.ink3)),
      ]),
    );
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      tool ? Hover(onTap: () => setState(() => open = open == i ? null : i), radius: BorderRadius.zero, child: row) : row,
      if (open == i)
        Container(
          constraints: const BoxConstraints(maxHeight: 260),
          padding: const EdgeInsets.fromLTRB(26, 2, 10, 10),
          child: SingleChildScrollView(child: Md('```\n${e['output'] ?? ''}\n```')),
        ),
    ]);
  }
}

/// The conversation plus the composer. [compact] is the side panel layout.
class ChatView extends StatefulWidget {
  final bool compact;
  final String? context;
  final List<String> suggestions;
  const ChatView({super.key, this.compact = false, this.context, this.suggestions = const []});
  @override
  State<ChatView> createState() => _ChatViewState();
}

class _ChatViewState extends State<ChatView> {
  final q = TextEditingController();
  final sc = ScrollController();
  final focus = FocusNode();
  String _sig = '';

  @override
  void dispose() {
    q.dispose();
    sc.dispose();
    focus.dispose();
    super.dispose();
  }

  void submit([String? text]) {
    final t = text ?? q.text;
    if (t.trim().isEmpty || agent.busy || agent.asking) return;
    agent.ask(t, widget.context);
    q.clear();
  }

  void _autoscroll() {
    final live = agent.live;
    final sig = '${agent.turns.length}:${(live?['events'] as List?)?.length}:${(live?['answer'] as String?)?.length}:${live?['state']}';
    if (sig == _sig) return;
    _sig = sig;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (sc.hasClients) sc.animateTo(sc.position.maxScrollExtent, duration: const Duration(milliseconds: 200), curve: Curves.easeOut);
    });
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([agent, market]),
      builder: (context, _) {
        _autoscroll();
        final ready = agent.status != null && agent.backendInfo?['installed'] == true;
        final pad = widget.compact ? 14.0 : 22.0;
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Expanded(
            child: agent.turns.isEmpty
                ? ListView(padding: EdgeInsets.all(pad), children: [
                    const SizedBox(height: 12),
                    const Center(child: VectorMark(size: 34)),
                    const SizedBox(height: 12),
                    Center(child: Text('Ask about any ESX stock', style: ts(size: 14, w: FontWeight.w600))),
                    const SizedBox(height: 4),
                    Center(child: Text('The agent reads prices, filings and ratios with its tools.', style: ts(size: 12, color: C.ink3))),
                    const SizedBox(height: 18),
                    for (final s in widget.suggestions)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 6),
                        child: Hover(
                          onTap: ready ? () => submit(s) : null,
                          color: C.panel,
                          radius: BorderRadius.circular(8),
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                          child: Row(children: [
                            const Icon(FluentIcons.sparkle_16_regular, size: 14, color: C.accent),
                            const SizedBox(width: 10),
                            Expanded(child: Text(s, style: ts(color: C.ink2, size: 12.5))),
                          ]),
                        ),
                      ),
                  ])
                : SelectionArea(
                    child: ListView.builder(
                      controller: sc,
                      padding: EdgeInsets.all(pad),
                      itemCount: agent.turns.length,
                      itemBuilder: (_, i) => _turn(agent.turns[i]),
                    ),
                  ),
          ),
          Padding(
            padding: EdgeInsets.fromLTRB(pad - 4, 4, pad - 4, 10),
            child: _Composer(
              controller: q,
              focus: focus,
              enabled: agent.status != null,
              canSend: ready && !agent.busy && !agent.asking,
              busy: agent.busy,
              hint: agent.busy
                  ? 'Waiting for the answer…'
                  : widget.context != null
                      ? 'Ask about ${widget.context}'
                      : 'Ask about ESX stocks',
              onSend: submit,
            ),
          ),
          if (agent.askError != null)
            Padding(padding: const EdgeInsets.fromLTRB(16, 0, 16, 10), child: Text(agent.askError!, style: ts(color: C.down, size: 12))),
          if (agent.status != null && !ready)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
              child: Text('${agent.backendInfo?['label'] ?? agent.backend} is not available. Pick another backend.',
                  style: ts(color: C.down, size: 12)),
            ),
        ]);
      },
    );
  }

  Widget _turn(Turn t) {
    final r = t.run;
    final state = r['state'] as String?;
    final running = state == 'queued' || state == 'running';
    final events = (r['events'] as List?) ?? const [];
    final tools = events.where((e) => e['type'] == 'tool').length;
    final answer = (r['answer'] as String?) ?? '';
    return Padding(
      padding: const EdgeInsets.only(bottom: 22),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Align(
          alignment: Alignment.centerRight,
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: widget.compact ? 320 : 620),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 9),
              decoration: BoxDecoration(
                color: C.accent.withValues(alpha: 0.14),
                border: Border.all(color: C.accent.withValues(alpha: 0.22)),
                borderRadius: const BorderRadius.only(
                    topLeft: Radius.circular(12), topRight: Radius.circular(12), bottomLeft: Radius.circular(12), bottomRight: Radius.circular(4)),
              ),
              child: Md(t.q),
            ),
          ),
        ),
        const SizedBox(height: 12),
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Padding(padding: EdgeInsets.only(top: 2), child: VectorMark(size: 20)),
          const SizedBox(width: 10),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Trace(events),
              if (answer.isNotEmpty) Md(answer),
              if (running)
                Row(children: [
                  const SizedBox(width: 12, height: 12, child: CircularProgressIndicator(strokeWidth: 1.6)),
                  const SizedBox(width: 8),
                  Text(state == 'queued' ? 'Waiting for the model' : 'Working', style: ts(size: 12, color: C.accentHi)),
                  const SizedBox(width: 12),
                  Btn('Stop', icon: FluentIcons.stop_16_filled, onTap: agent.cancel),
                ]),
              if (r['error'] != null)
                Padding(padding: const EdgeInsets.only(top: 4), child: Text('${r['error']}', style: ts(color: C.down, size: 12.5))),
              if (!running && (answer.isNotEmpty || r['seconds'] != null))
                SelectionContainer.disabled(
                  child: Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Row(children: [
                      if (answer.isNotEmpty)
                        IconBtn(FluentIcons.copy_16_regular, size: 14, tip: 'Copy answer', onTap: () => copyText(answer, what: 'Answer copied')),
                      const SizedBox(width: 6),
                      if (r['seconds'] != null)
                        Text('${r['backend'] ?? ''} · ${r['model'] ?? ''} · $tools tool calls · ${r['seconds']}s',
                            style: ts(size: 11, color: C.ink3, m: true)),
                    ]),
                  ),
                ),
            ]),
          ),
        ]),
      ]),
    );
  }
}

class _Composer extends StatelessWidget {
  final TextEditingController controller;
  final FocusNode focus;
  final bool enabled, canSend, busy;
  final String hint;
  final void Function([String?]) onSend;
  const _Composer(
      {required this.controller, required this.focus, required this.enabled, required this.canSend, required this.busy, required this.hint, required this.onSend});

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([focus, controller]),
      builder: (_, _) => Container(
        decoration: BoxDecoration(
          color: C.panel,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: focus.hasFocus ? C.accent.withValues(alpha: 0.7) : C.line),
        ),
        padding: const EdgeInsets.fromLTRB(12, 4, 6, 6),
        child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
          Expanded(
            child: CallbackShortcuts(
              bindings: {const SingleActivator(LogicalKeyboardKey.enter): () => onSend()},
              child: TextField(
                controller: controller,
                focusNode: focus,
                minLines: 1,
                maxLines: 8,
                enabled: enabled,
                style: ts(size: 13.5),
                decoration: InputDecoration(
                  hintText: hint,
                  filled: false,
                  border: InputBorder.none,
                  enabledBorder: InputBorder.none,
                  focusedBorder: InputBorder.none,
                  disabledBorder: InputBorder.none,
                  contentPadding: const EdgeInsets.symmetric(vertical: 9),
                ),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.only(bottom: 2),
            child: Tooltip(
              message: 'Send  (Enter)\nNew line  (Shift+Enter)',
              child: Hover(
                onTap: canSend && controller.text.trim().isNotEmpty ? () => onSend() : null,
                color: canSend && controller.text.trim().isNotEmpty ? C.accent : C.raised,
                hoverColor: C.accentHi,
                radius: BorderRadius.circular(7),
                child: SizedBox(
                  width: 32,
                  height: 30,
                  child: Icon(FluentIcons.send_20_filled, size: 16, color: canSend && controller.text.trim().isNotEmpty ? Colors.white : C.ink3),
                ),
              ),
            ),
          ),
        ]),
      ),
    );
  }
}

class BackendPicker extends StatelessWidget {
  final bool compact;
  const BackendPicker({super.key, this.compact = false});
  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: agent,
      builder: (context, _) {
        final s = agent.status;
        if (s == null) return const SizedBox.shrink();
        final b = s['backends'] as J;
        return Seg<String>(
          options: [for (final k in ['agy', 'opencode', 'local']) (k, compact && k == 'agy' ? 'agy' : '${(b[k] as J)['label']}')],
          value: agent.backend,
          lead: (k) => Led((b[k] as J)['installed'] == true ? C.up : C.down, glow: false),
          onChanged: agent.busy ? null : (k) => agent.setSettings({'backend': k}),
        );
      },
    );
  }
}

/// Right-hand panel that follows the current page.
class SideAgent extends StatelessWidget {
  const SideAgent({super.key});
  static const suggest = ['Which stocks are below their buy price?', 'What changed in prices today?', 'Which banks have the lowest NPL?'];
  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([nav, agent]),
      builder: (context, _) {
        final ctx = nav.context;
        return Container(
          decoration: const BoxDecoration(color: Color(0xFF101317), border: Border(left: BorderSide(color: C.line))),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            SizedBox(
              height: 44,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(14, 0, 8, 0),
                child: Row(children: [
                  const Icon(FluentIcons.sparkle_16_regular, size: 15, color: C.accentHi),
                  const SizedBox(width: 8),
                  Text('Agent', style: ts(size: 13, w: FontWeight.w600)),
                  if (agent.busy) ...[const SizedBox(width: 8), const Led(C.accent)],
                  const Spacer(),
                  const BackendPicker(compact: true),
                  const SizedBox(width: 4),
                  IconBtn(FluentIcons.add_16_regular, tip: 'New conversation', onTap: agent.busy || agent.turns.isEmpty ? null : agent.clear),
                  IconBtn(FluentIcons.dismiss_16_regular, tip: 'Close  (Ctrl+J)', onTap: () => nav.toggleAgent(false)),
                ]),
              ),
            ),
            const Divider(color: C.line),
            if (ctx != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(14, 8, 14, 0),
                child: Row(children: [
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                    decoration: BoxDecoration(color: C.raised, borderRadius: BorderRadius.circular(5)),
                    child: Row(mainAxisSize: MainAxisSize.min, children: [
                      const Icon(FluentIcons.eye_12_regular, size: 12, color: C.ink3),
                      const SizedBox(width: 6),
                      Text(ctx, style: ts(size: 11.5, color: C.ink2)),
                    ]),
                  ),
                ]),
              ),
            Expanded(child: ChatView(compact: true, context: ctx, suggestions: suggest)),
          ]),
        );
      },
    );
  }
}
