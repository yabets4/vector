import { BackendPicker, ChatView, useAgent } from "../components/AgentChat";
import { ErrorBox, Panel, Skeleton } from "../components/ui";

const SUGGEST = [
  "Which banks look cheapest on ROE ÷ P/B, and are any figures flagged?",
  "Which stocks are below their buy price on the value lens, and what are the warnings?",
  "Compare WGBX and BOAX: valuation, dividend and asset quality.",
  "How has AWAB traded over the last 30 sessions?",
];

export default function Analyst() {
  const { status: s, statusError, turns, busy, clear, setModel } = useAgent();
  if (statusError) return <div className="page"><ErrorBox error={statusError} /></div>;
  const backend = s?.settings.backend;
  const info = backend ? s!.backends[backend] : undefined;

  return (
    <div className="page analyst">
      <div className="ph">
        <h1>Analyst</h1>
        <span className="meta">an agent that answers with this app's data · every tool call is shown · also in the sidebar</span>
        <span className="sp" />
        {turns.length > 0 && <button className="btn" disabled={busy} onClick={clear}>New conversation</button>}
      </div>

      <div className="cols-2-1">
        <section className="panel chat-page"><ChatView suggestions={SUGGEST} /></section>

        <div style={{ display: "grid", gap: 12, alignContent: "start" }}>
          <Panel title="Agent" sub="where the reasoning runs">
            {!s ? <Skeleton h={120} /> : (
              <div style={{ display: "grid", gap: 12 }}>
                <BackendPicker />
                {!info?.installed && <div className="notice"><b>MISSING</b>{backend === "local" ? "Ollama is not running." : `${backend} is not on PATH.`}</div>}
                {(backend === "opencode" || backend === "local") && (
                  <label className="kv-field"><span className="stat-k">Model</span>
                    <select value={backend === "opencode" ? s.settings.opencode_model : s.settings.local_model}
                      onChange={(e) => setModel(backend === "opencode" ? { opencode_model: e.target.value } : { local_model: e.target.value })}>
                      {[...new Set([backend === "opencode" ? s.settings.opencode_model : s.settings.local_model, ...(info?.models ?? [])])].map((m) => <option key={m}>{m}</option>)}
                    </select></label>
                )}
                <div className="foot">
                  {backend === "agy" && "Antigravity over ACP, with the model set in agy. Runs in data/agent_work; the app allows only `python esx.py …` commands."}
                  {backend === "opencode" && "OpenCode over ACP in data/agent_work. Every tool is set to ask; the app allows only `python esx.py …` commands."}
                  {backend === "local" && "Ollama tool calling on this GPU. Waits while an extraction job holds the model."}
                </div>
              </div>
            )}
          </Panel>
          <Panel title="Tools" sub="the agent's only access" flush>
            <table className="data">
              <tbody>
                {(s?.tools ?? []).map((t) => (
                  <tr key={t.name} style={{ cursor: "default" }} title={t.args}>
                    <td className="l strong" style={{ width: 80 }}>{t.name}</td>
                    <td className="l txt muted" style={{ whiteSpace: "normal" }}>{t.desc}</td>
                  </tr>
                ))}
              </tbody>
            </table>
          </Panel>
        </div>
      </div>
    </div>
  );
}
