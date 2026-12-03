import { createContext, useContext, useEffect, useMemo, useRef, useState, type ReactNode } from "react";
import { useMutation, useQuery, useQueryClient } from "@tanstack/react-query";
import { api, type AgentEvent, type AgentRun, type AgentStatus, type Backend } from "../api";
import Markdown from "./Markdown";

/** One conversation shared by the Analyst page and the sidebar Agent tab. */
type Turn = { q: string; run: AgentRun };
const STORE = "esx-analyst";
export const BACKENDS: Backend[] = ["agy", "opencode", "local"];

interface AgentCtx {
  turns: Turn[];
  busy: boolean;
  status?: AgentStatus;
  statusError: unknown;
  ask: (question: string, context?: string) => void;
  asking: boolean;
  askError: unknown;
  clear: () => void;
  setBackend: (b: Backend) => void;
  setModel: (p: Partial<AgentStatus["settings"]>) => void;
  savingSettings: boolean;
  symbols: Set<string>;
}

const Ctx = createContext<AgentCtx | null>(null);

export function useAgent() {
  const c = useContext(Ctx);
  if (!c) throw new Error("useAgent outside AgentProvider");
  return c;
}

export function AgentProvider({ children }: { children: ReactNode }) {
  const qc = useQueryClient();
  const status = useQuery({ queryKey: ["agent"], queryFn: api.agent, staleTime: 60_000 });
  const screen = useQuery({ queryKey: ["screen"], queryFn: api.screen });
  const symbols = useMemo(() => new Set((screen.data?.rows ?? []).map((r) => r.symbol)), [screen.data]);
  const [turns, setTurns] = useState<Turn[]>(() => {
    try { return JSON.parse(localStorage.getItem(STORE) || "[]"); } catch { return []; }
  });
  const live = turns.at(-1)?.run;
  const busy = !!live && (live.state === "queued" || live.state === "running");

  useEffect(() => { try { localStorage.setItem(STORE, JSON.stringify(turns.slice(-30))); } catch { /* full */ } }, [turns]);

  const poll = useQuery({ queryKey: ["run", live?.id], queryFn: () => api.run(live!.id), enabled: busy, refetchInterval: 800 });
  useEffect(() => {
    const r = poll.data;
    if (!r) return;
    setTurns((t) => t.map((x) => (x.run.id === r.id ? { ...x, run: r } : x)));
    if (r.state !== "running" && r.state !== "queued" && r.events.some((e) => e.type === "tool" && (e.name === "extract" || e.name === "collect"))) {
      qc.invalidateQueries({ queryKey: ["jobs"] });
      qc.invalidateQueries({ queryKey: ["collector"] });
    }
  }, [poll.data, qc]);

  const settings = useMutation({ mutationFn: api.agentSettings, onSuccess: () => qc.invalidateQueries({ queryKey: ["agent"] }) });
  const ask = useMutation({
    mutationFn: ({ question, context }: { question: string; context?: string }) => {
      const history = turns.filter((t) => t.run.state === "succeeded").slice(-4)
        .flatMap((t) => [{ role: "user" as const, content: t.q }, { role: "assistant" as const, content: t.run.answer }]);
      const full = context ? `${question}\n\n(Context: the user is looking at ${context} in the app.)` : question;
      return api.ask(full, history, status.data!.settings.backend);
    },
    onSuccess: (run, { question }) => setTurns((t) => [...t, { q: question, run }]),
  });

  const value: AgentCtx = {
    turns, busy, status: status.data, statusError: status.error,
    ask: (question, context) => { if (question.trim() && !busy && status.data) ask.mutate({ question: question.trim(), context }); },
    asking: ask.isPending, askError: ask.error,
    clear: () => setTurns([]),
    setBackend: (b) => settings.mutate({ backend: b }),
    setModel: (p) => settings.mutate(p),
    savingSettings: settings.isPending,
    symbols,
  };
  return <Ctx.Provider value={value}>{children}</Ctx.Provider>;
}

function argText(a: Record<string, unknown>) {
  return Object.entries(a).map(([k, v]) => `${k}=${Array.isArray(v) ? v.join(",") : String(v)}`).join(" ");
}

export function Trace({ events }: { events: AgentEvent[] }) {
  const [open, setOpen] = useState<number | null>(null);
  if (!events.length) return null;
  return (
    <div className="trace">
      {events.map((e, i) => e.type === "tool" ? (
        <div key={i}>
          <button className={`trace-row ${e.ok ? "" : "bad"}`} onClick={() => setOpen(open === i ? null : i)} aria-expanded={open === i}>
            <span className="caret">{open === i ? "▾" : "▸"}</span>
            <span className="tn">{e.name}</span>
            <span className="ta">{argText(e.args)}</span>
            <span className="tm">{e.ok ? `${e.ms} ms` : "error"}</span>
          </button>
          {open === i && <pre className="log trace-out">{e.output}</pre>}
        </div>
      ) : (
        <div key={i} className="trace-row bad static">
          <span className="caret">×</span><span className="tn">refused</span><span className="ta">{e.command || e.kind}</span><span className="tm">blocked</span>
        </div>
      ))}
    </div>
  );
}

/** The conversation, then the composer. `compact` is the sidebar layout. */
export function ChatView({ compact = false, context, suggestions = [] }: { compact?: boolean; context?: string; suggestions?: string[] }) {
  const { turns, busy, status, ask, asking, askError, symbols } = useAgent();
  const [q, setQ] = useState("");
  const end = useRef<HTMLDivElement>(null);
  const live = turns.at(-1)?.run;
  useEffect(() => { end.current?.scrollIntoView({ block: "end" }); }, [turns.length, live?.events.length, live?.answer]);
  const info = status ? status.backends[status.settings.backend] : undefined;
  const submit = (text = q) => { if (text.trim() && !busy && status) { ask(text, context); setQ(""); } };

  return (
    <div className={`chat ${compact ? "compact" : ""}`}>
      <div className="chat-log">
        {!turns.length && (
          <div className="chat-empty">
            <div className="stat-k">Try</div>
            {suggestions.map((t) => <button key={t} className="suggest" disabled={!status} onClick={() => submit(t)}>{t}</button>)}
          </div>
        )}
        {turns.map((t) => (
          <div className="turn" key={t.run.id}>
            <div className="q"><span className="who">YOU</span><div>{t.q}</div></div>
            <div className="a">
              <span className="who">{t.run.backend.toUpperCase()}</span>
              <div>
                <Trace events={t.run.events} />
                {t.run.answer ? <Markdown text={t.run.answer} symbols={symbols} /> : null}
                {(t.run.state === "queued" || t.run.state === "running") && (
                  <div className="thinking"><span className="state running">{t.run.state === "queued" ? "waiting for the model" : "working"}</span>
                    <button className="plain-link" onClick={() => api.cancelRun(t.run.id)}>cancel</button></div>
                )}
                {t.run.error && <div className="down" style={{ marginTop: 6 }}>{t.run.error}</div>}
                {t.run.seconds != null && <div className="foot">{t.run.model} · {t.run.events.filter((e) => e.type === "tool").length} tool calls · {t.run.seconds}s</div>}
              </div>
            </div>
          </div>
        ))}
        <div ref={end} />
      </div>
      <form className="composer" onSubmit={(e) => { e.preventDefault(); submit(); }}>
        <textarea value={q} rows={compact ? 3 : 2} disabled={!status}
          placeholder={busy ? "Waiting for the answer…" : context ? `Ask about ${context}` : "Ask about ESX stocks"}
          onChange={(e) => setQ(e.target.value)}
          onKeyDown={(e) => { if (e.key === "Enter" && !e.shiftKey) { e.preventDefault(); submit(); } }} />
        <button className="btn primary" type="submit" disabled={!q.trim() || busy || asking || !info?.installed}>Ask</button>
      </form>
      {askError ? <div className="down" style={{ padding: "0 12px 10px" }}>{(askError as Error).message}</div> : null}
    </div>
  );
}

export function BackendPicker({ compact = false }: { compact?: boolean }) {
  const { status: s, busy, setBackend, savingSettings } = useAgent();
  if (!s) return null;
  return (
    <div className="seg" role="radiogroup" aria-label="Agent backend" style={{ width: "100%" }}>
      {BACKENDS.map((b) => (
        <button key={b} role="radio" aria-checked={s.settings.backend === b} className={s.settings.backend === b ? "on" : ""}
          style={{ flex: 1, justifyContent: "center" }} disabled={savingSettings || busy} onClick={() => setBackend(b)}
          title={s.backends[b].installed ? s.backends[b].label : `${s.backends[b].label} is not available`}>
          <span className="led" style={{ background: s.backends[b].installed ? "var(--up)" : "var(--down)" }} />
          {compact && b === "agy" ? "agy" : s.backends[b].label}
        </button>
      ))}
    </div>
  );
}
