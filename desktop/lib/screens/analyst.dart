import 'package:flutter/material.dart';

import '../agent_view.dart';
import '../api.dart';
import '../state.dart';
import '../ui.dart';

class Analyst extends StatelessWidget {
  const Analyst({super.key});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 14, 20, 16),
      child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            PageHeader('Analyst', actions: [
              const BackendPicker(),
              const _ModelPicker(),
              ListenableBuilder(
                listenable: agent,
                builder: (_, _) => Btn('New conversation',
                    icon: Icons.add, onTap: agent.busy || agent.turns.isEmpty ? null : agent.clear),
              ),
            ]),
            const SizedBox(height: 12),
            const Expanded(child: Panel(pad: false, expand: true, child: ChatView(suggestions: SideAgent.suggest))),
          ]),
        ),
        const SizedBox(width: 12),
        const SizedBox(width: 300, child: _Tools()),
      ]),
    );
  }
}

class _ModelPicker extends StatelessWidget {
  const _ModelPicker();
  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: agent,
      builder: (context, _) {
        final s = agent.status;
        final b = agent.backend;
        if (s == null || b == 'agy') {
          return b == 'agy' ? Text('model set in agy', style: ts(size: 12, color: C.ink3)) : const SizedBox.shrink();
        }
        final models = ((agent.backendInfo?['models'] as List?) ?? const []).cast<String>();
        final key = '${b}_model';
        final cur = (s['settings'] as J?)?[key] as String?;
        if (models.isEmpty) return Text('no models found', style: ts(size: 12, color: C.down));
        return Container(
          height: 30,
          constraints: const BoxConstraints(maxWidth: 260),
          padding: const EdgeInsets.symmetric(horizontal: 10),
          decoration: BoxDecoration(color: C.raised, borderRadius: BorderRadius.circular(6)),
          child: DropdownButtonHideUnderline(
            child: DropdownButton<String>(
              value: models.contains(cur) ? cur : null,
              hint: Text('choose model', style: ts(size: 12.5, color: C.ink3)),
              dropdownColor: C.raised,
              isDense: true,
              isExpanded: true,
              style: ts(size: 12.5, m: true),
              items: [for (final m in models) DropdownMenuItem(value: m, child: Text(m, overflow: TextOverflow.ellipsis))],
              onChanged: agent.busy ? null : (m) => agent.setSettings({key: m}),
            ),
          ),
        );
      },
    );
  }
}

class _Tools extends StatelessWidget {
  const _Tools();
  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: agent,
      builder: (context, _) {
        final tools = ((agent.status?['tools'] as List?) ?? const []).cast<J>();
        return Panel(
          title: 'Tools',
          sub: '${tools.length} the agent can call',
          expand: true,
          pad: false,
          child: ListView(padding: const EdgeInsets.all(14), children: [
            for (final t in tools)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text.rich(TextSpan(children: [
                    TextSpan(text: '${t['name']}', style: ts(m: true, w: FontWeight.w600, color: C.accentHi)),
                    TextSpan(text: ' ${t['args'] ?? ''}', style: ts(m: true, size: 12, color: C.ink3)),
                  ])),
                  Text('${t['desc']}', style: ts(size: 12, color: C.ink2)),
                ]),
              ),
            if (agent.statusError != null) Text('${agent.statusError}', style: ts(color: C.down, size: 12)),
          ]),
        );
      },
    );
  }
}
