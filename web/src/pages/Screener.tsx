import { useMemo, useState } from "react";
import { useNavigate } from "react-router-dom";
import { useQuery } from "@tanstack/react-query";
import { api, isCovered, type CompanyType, type ScreenRow } from "../api";
import { TYPE_LABEL, TYPES, median, pct, times, typeColor } from "../format";
import ScatterChart from "../components/ScatterChart";
import ScreenTable from "../components/ScreenTable";
import { ErrorBox, Panel, Skeleton, Stats } from "../components/ui";
import { IconSearch } from "../components/Icons";

function Ranking({ rows, hurdle, active, onHover, onSelect }: {
  rows: ScreenRow[]; hurdle: number; active: string | null; onHover: (s: string | null) => void; onSelect: (s: string) => void;
}) {
  const ranked = rows.filter((r) => r.implied_return_pct != null).sort((a, b) => b.implied_return_pct! - a.implied_return_pct!);
  const max = Math.max(hurdle, ...ranked.map((r) => r.implied_return_pct!)) || 1;
  if (!ranked.length) return <div className="empty">No matches.</div>;
  return (
    <>
      <ul className="rank">
        {ranked.map((r, i) => (
          <li key={r.symbol} className={active === r.symbol ? "active" : ""}
            onMouseEnter={() => onHover(r.symbol)} onMouseLeave={() => onHover(null)} onClick={() => onSelect(r.symbol)}>
            <span className="n">{i + 1}</span>
            <span className="s">{r.symbol}</span>
            <span className="bar">
              <span style={{ width: `${Math.max(1, (r.implied_return_pct! / max) * 100)}%`, background: typeColor(r.type) }} />
              {hurdle > 0 && <i style={{ left: `${(hurdle / max) * 100}%` }} />}
            </span>
            <span className="v">{pct(r.implied_return_pct)}</span>
          </li>
        ))}
      </ul>
      <div className="rank-foot">Dashed mark: {hurdle}% hurdle. {ranked.filter((r) => r.implied_return_pct! >= hurdle).length} of {ranked.length} clear it.</div>
    </>
  );
}

export default function Screener() {
  const nav = useNavigate();
  const { data, error, isLoading } = useQuery({ queryKey: ["screen"], queryFn: api.screen });
  const [type, setType] = useState<"all" | CompanyType>("all");
  const [q, setQ] = useState("");
  const [hurdle, setHurdle] = useState(15);
  const [flagged, setFlagged] = useState(false);
  const [active, setActive] = useState<string | null>(null);

  const covered = useMemo(() => (data?.rows ?? []).filter(isCovered), [data]);
  const visible = useMemo(() => {
    const s = q.trim().toLowerCase();
    return covered.filter((r) => (type === "all" || r.type === type)
      && (!s || r.symbol.toLowerCase().includes(s) || r.company.toLowerCase().includes(s))
      && (!flagged || !!r.checks));
  }, [covered, type, q, flagged]);

  if (error) return <div className="page"><ErrorBox error={error} /></div>;
  const open = (s: string) => nav(`/company/${s}`);
  const present = TYPES.filter((t) => covered.some((r) => r.type === t));
  const pending = (data?.rows ?? []).filter((r) => !isCovered(r));
  const best = [...visible].sort((a, b) => (b.implied_return_pct ?? -1e9) - (a.implied_return_pct ?? -1e9))[0];

  return (
    <div className="page">
      <div className="ph">
        <h1>Valuation screen</h1>
        <span className="meta">{data ? `${covered.length}/${data.rows.length} covered · latest audited FY · prices live` : "loading"}</span>
        <span className="sp" />
        <a className="btn" href="/api/screen" download="esx-screen.json">Export JSON</a>
      </div>

      {isLoading ? <Skeleton h={58} /> : (
        <Stats items={[
          { k: "Median P/B", v: times(median(visible.map((r) => r.pb))), s: "price ÷ book per share" },
          { k: "Median ROE", v: pct(median(visible.map((r) => r.roe_pct))), s: "profit ÷ avg equity" },
          { k: "Median ROE ÷ P/B", v: pct(median(visible.map((r) => r.implied_return_pct))), s: "return bought at price" },
          { k: "Median P/E", v: times(median(visible.map((r) => r.pe)), 1), s: "price ÷ EPS" },
          { k: "Median div yield", v: pct(median(visible.map((r) => r.div_yield_pct))), s: "DPS ÷ price" },
          { k: "Top implied", v: best ? best.symbol : "—", s: best ? pct(best.implied_return_pct) : "" },
        ]} />
      )}

      <div className="toolbar">
        <div className="seg" role="group" aria-label="Sector">
          <button className={type === "all" ? "on" : ""} onClick={() => setType("all")}>All <span className="count">{covered.length}</span></button>
          {present.map((t) => (
            <button key={t} className={type === t ? "on" : ""} onClick={() => setType(t)}>
              <span className="sw" style={{ background: typeColor(t) }} />{TYPE_LABEL[t]} <span className="count">{covered.filter((r) => r.type === t).length}</span>
            </button>
          ))}
        </div>
        <label className="field"><IconSearch /><input type="search" placeholder="Symbol or name" value={q} onChange={(e) => setQ(e.target.value)} /></label>
        <label className="field" title="Required return; use the T-bill yield as a floor">Hurdle <input type="number" min={0} max={100} value={hurdle} onChange={(e) => setHurdle(Math.max(0, +e.target.value || 0))} />%</label>
        <label className="check"><input type="checkbox" checked={flagged} onChange={(e) => setFlagged(e.target.checked)} />Review only</label>
      </div>

      <div className="cols-2-1">
        <Panel title="P/B vs ROE" sub="above the line clears the hurdle"
          actions={<div className="legend">{present.map((t) => <span key={t}><span className="sw" style={{ background: typeColor(t) }} />{TYPE_LABEL[t]}</span>)}<span><span className="zone" />Above hurdle</span></div>}>
          {isLoading ? <Skeleton h={360} /> : <ScatterChart rows={visible} hurdle={hurdle} active={active} onHover={setActive} onSelect={open} />}
        </Panel>
        <Panel title="Implied return" sub="ROE ÷ P/B" flush>
          {isLoading ? <div className="panel-b"><Skeleton h={260} /></div> : <Ranking rows={visible} hurdle={hurdle} active={active} onHover={setActive} onSelect={open} />}
        </Panel>
      </div>

      <Panel title="Screen" sub={`${visible.length} rows`} flush>
        {isLoading ? <div className="panel-b"><Skeleton h={220} /></div> : <ScreenTable rows={visible} active={active} onHover={setActive} onSelect={open} />}
      </Panel>

      {pending.length > 0 && (
        <Panel title="No audited figures yet" sub="extract from Data" flush>
          <table className="data">
            <tbody>
              {pending.map((r) => (
                <tr key={r.symbol} onClick={() => open(r.symbol)}>
                  <td className="l txt" style={{ width: 70 }}><span className="mono strong">{r.symbol}</span></td>
                  <td className="l txt ink2">{r.company}</td>
                  <td className="l txt muted">{r.status}</td>
                  <td>{r.price?.toFixed(2) ?? "—"}</td>
                </tr>
              ))}
            </tbody>
          </table>
        </Panel>
      )}

      <div className="foot">Figures from audited filings on esx.et, each checked against the filing text. Bank EPS is reported as % of par; fiscal years end 30 June. Not investment advice.</div>
    </div>
  );
}
