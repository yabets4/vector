import { useEffect, useState } from "react";
import { NavLink, Route, Routes, useLocation } from "react-router-dom";
import { useQuery } from "@tanstack/react-query";
import { api } from "./api";
import { num, typeColor } from "./format";
import { Change } from "./components/ui";
import { AgentProvider, BackendPicker, ChatView, useAgent } from "./components/AgentChat";
import Screener from "./pages/Screener";
import Company from "./pages/Company";
import Pipeline from "./pages/Pipeline";
import Analyst from "./pages/Analyst";
import Value from "./pages/Value";

function useTheme() {
  const [theme, setTheme] = useState(() => document.documentElement.dataset.theme || "dark");
  useEffect(() => {
    document.documentElement.dataset.theme = theme;
    try { localStorage.setItem("esx-theme", theme); } catch { /* private mode */ }
  }, [theme]);
  return [theme, () => setTheme((t) => (t === "dark" ? "light" : "dark"))] as const;
}

function useClock() {
  const [now, setNow] = useState(() => new Date());
  useEffect(() => {
    const t = setInterval(() => setNow(new Date()), 30_000);
    return () => clearInterval(t);
  }, []);
  // ESX trades on East Africa Time (UTC+3)
  return now.toLocaleTimeString("en-GB", { timeZone: "Africa/Addis_Ababa", hour: "2-digit", minute: "2-digit" });
}

const SIDE_SUGGEST = ["Which stocks are below their buy price?", "What changed in prices today?", "Which banks have the lowest NPL?"];

/** What the user is looking at, sent with sidebar questions so "this stock" resolves. */
function pageContext(path: string) {
  const m = path.match(/^\/company\/([A-Za-z]+)/);
  if (m) return m[1].toUpperCase();
  return { "/value": "the Value page", "/": "the Screener" }[path];
}

function SideAgent({ path }: { path: string }) {
  const { turns, busy, clear } = useAgent();
  const ctx = pageContext(path);
  return (
    <div className="side-agent">
      <div className="side-agent-h">
        <BackendPicker compact />
        {turns.length > 0 && <button className="plain-link" disabled={busy} onClick={clear}>clear</button>}
      </div>
      {ctx && <div className="side-ctx">asking about <b>{ctx}</b></div>}
      <ChatView compact context={ctx} suggestions={SIDE_SUGGEST} />
    </div>
  );
}

export default function App() {
  return <AgentProvider><Shell /></AgentProvider>;
}

function useSideTab() {
  const [tab, setTab] = useState<"watch" | "agent">(() => (localStorage.getItem("esx-side") as "agent") || "watch");
  useEffect(() => { try { localStorage.setItem("esx-side", tab); } catch { /* private mode */ } }, [tab]);
  return [tab, setTab] as const;
}

function Shell() {
  const [side, setSide] = useSideTab();
  const { busy } = useAgent();
  const [theme, toggle] = useTheme();
  const clock = useClock();
  const loc = useLocation();
  const screen = useQuery({ queryKey: ["screen"], queryFn: api.screen, refetchInterval: 60_000 });
  const system = useQuery({ queryKey: ["system"], queryFn: api.system, refetchInterval: 15_000 });
  const rows = screen.data?.rows ?? [];
  const online = system.data?.ollama.online;

  useEffect(() => {
    document.querySelector(".work")?.scrollTo(0, 0);
  }, [loc.pathname]);

  return (
    <div className={`shell ${side === "agent" ? "side-wide" : ""}`}>
      <header className="topbar">
        <div className="wordmark"><b>ESX</b> EQUITY RESEARCH</div>
        <nav className="tabs-top">
          <NavLink to="/" end>Screener</NavLink>
          <NavLink to="/value">Value</NavLink>
          <NavLink to="/analyst">Analyst</NavLink>
          <NavLink to="/pipeline">Data</NavLink>
        </nav>
        <div className="right">
          <span title="Local extraction model">
            <span className="led" style={{ background: online ? "var(--up)" : online === false ? "var(--down)" : "var(--ink-3)" }} />
            {system.data?.ollama.model ?? "model"}
          </span>
          <span className="mono">EAT {clock}</span>
          <button className="plain" onClick={toggle} aria-label="Toggle light or dark theme">{theme === "dark" ? "LIGHT" : "DARK"}</button>
        </div>
      </header>

      <div className="tape" aria-label="Latest prices">
        {rows.map((r) => (
          <NavLink key={r.symbol} to={`/company/${r.symbol}`}>
            <span className="s">{r.symbol}</span>
            <span className="p">{num(r.price)}</span>
            <Change v={r.chg_1d_pct} />
          </NavLink>
        ))}
      </div>

      <aside className="side">
        <div className="side-tabs" role="tablist">
          <button role="tab" aria-selected={side === "watch"} className={side === "watch" ? "on" : ""} onClick={() => setSide("watch")}>Watchlist <span>{rows.length}</span></button>
          <button role="tab" aria-selected={side === "agent"} className={side === "agent" ? "on" : ""} onClick={() => setSide("agent")}>Agent {busy && <span className="led" style={{ background: "var(--accent)" }} />}</button>
        </div>
        {side === "agent" ? <SideAgent path={loc.pathname} /> : <>
        <ul className="watch">
          {rows.map((r) => (
            <li key={r.symbol}>
              <NavLink to={`/company/${r.symbol}`}>
                <span className="tb" style={{ background: typeColor(r.type) }} />
                <span><div className="s">{r.symbol}</div><div className="c">{r.company.replace(/ Share Company| S\.C\.?/i, "")}</div></span>
                <span className="p">{num(r.price)}<small><Change v={r.chg_1d_pct} /></small></span>
              </NavLink>
            </li>
          ))}
        </ul>
        <div className="side-foot">
          <span>{screen.data ? `screen ${screen.data.generated.slice(11, 16)} UTC` : "loading…"}</span>
          <span>prices: aksion.et · stockmarket.et</span>
        </div>
        </>}
      </aside>

      <main className="work">
        <Routes>
          <Route path="/" element={<Screener />} />
          <Route path="/company/:symbol" element={<Company />} />
          <Route path="/value" element={<Value />} />
          <Route path="/analyst" element={<Analyst />} />
          <Route path="/pipeline" element={<Pipeline />} />
          <Route path="*" element={<div className="page"><div className="empty">Not found.</div></div>} />
        </Routes>
      </main>
    </div>
  );
}
