import { Fragment, useEffect, useState } from "react";
import { Link } from "react-router-dom";
import { useMutation, useQuery, useQueryClient } from "@tanstack/react-query";
import { api, type ValueItem, type ValueSettings, type Verdict } from "../api";
import { num, pct, typeColor } from "../format";
import { ErrorBox, Panel, Skeleton, Stats } from "../components/ui";

const VERDICT: Record<Verdict, { label: string; cls: string; desc: string }> = {
  opportunity: { label: "OPPORTUNITY", cls: "ok", desc: "below the buy price and passes every quality check" },
  watch: { label: "WATCH", cls: "rev", desc: "below value, but short of the margin or failing a check" },
  expensive: { label: "EXPENSIVE", cls: "down", desc: "priced above intrinsic value" },
  no_data: { label: "NO DATA", cls: "na", desc: "no audited figures yet" },
};

const FIELDS: { k: keyof ValueSettings; label: string; hint: string; step: number }[] = [
  { k: "required_return_pct", label: "Required return", hint: "what you demand per year in birr; T-bills plus a premium for equity risk", step: 0.5 },
  { k: "growth_pct", label: "Long-run growth", hint: "nominal growth of book and dividends; capped per stock at ROE × retention", step: 0.5 },
  { k: "margin_of_safety_pct", label: "Margin of safety", hint: "discount to value you insist on before buying", step: 5 },
  { k: "max_npl_pct", label: "Bank NPL ceiling", hint: "banks with more bad loans than this fail asset quality", step: 0.5 },
];

function Assumptions({ s, onSave, saving, error }: { s: ValueSettings; onSave: (p: ValueSettings) => void; saving: boolean; error: unknown }) {
  const [draft, setDraft] = useState(s);
  useEffect(() => setDraft(s), [s]);
  const dirty = FIELDS.some((f) => Number(draft[f.k]) !== s[f.k]);
  return (
    <Panel title="Your assumptions" sub="every value on this page follows from these four numbers"
      actions={<>
        {dirty && <button className="btn" onClick={() => setDraft(s)}>Reset</button>}
        <button className="btn primary" disabled={!dirty || saving} onClick={() => onSave(draft)}>Apply</button>
      </>} flush>
      <div className="assume">
        {FIELDS.map((f) => (
          <label key={f.k}>
            <span className="stat-k">{f.label}</span>
            <span className="field"><input type="number" step={f.step} value={draft[f.k]}
              onChange={(e) => setDraft({ ...draft, [f.k]: Number(e.target.value) })}
              onKeyDown={(e) => { if (e.key === "Enter" && dirty) onSave(draft); }} />%</span>
            <span className="hint">{f.hint}</span>
          </label>
        ))}
      </div>
      {error ? <div className="down" style={{ padding: "0 12px 10px" }}>{(error as Error).message}</div> : null}
    </Panel>
  );
}

/** One row per stock, each on its own scale: method range, intrinsic value, buy zone and price. */
function ValueRange({ items }: { items: ValueItem[] }) {
  const rows = items.filter((x) => x.value != null && x.price != null);
  const W = 1100, L = 64, R = 96, H = 26; // wide viewBox keeps text near 11px on a full-width panel
  return (
    <svg className="vrange" viewBox={`0 0 ${W} ${rows.length * H + 22}`} role="img" aria-label="Price against intrinsic value range for each stock">
      {rows.map((x, i) => {
        const hi = Math.max(x.price!, x.value_high!, x.value!) * 1.08;
        const sx = (v: number) => L + (v / hi) * (W - L - R);
        const y = i * H + 8;
        const v = VERDICT[x.verdict];
        return (
          <g key={x.symbol}>
            <title>{`${x.symbol}: price ${num(x.price)}, value ${num(x.value)} (range ${num(x.value_low)}–${num(x.value_high)}), buy below ${num(x.buy_below)}`}</title>
            <rect x={L - 58} y={y + 3} width={3} height={14} fill={typeColor(x.type as never)} />
            <text x={L - 50} y={y + 14} className="vr-sym">{x.symbol}</text>
            <rect x={sx(0)} y={y + 9} width={sx(x.buy_below!) - sx(0)} height={2} className="vr-buy" />
            <rect x={sx(x.value_low!)} y={y + 4} width={Math.max(sx(x.value_high!) - sx(x.value_low!), 2)} height={12} rx={2} className="vr-range" />
            <line x1={sx(x.value!)} x2={sx(x.value!)} y1={y + 1} y2={y + 19} className="vr-value" />
            <path d={`M${sx(x.price!)} ${y + 3} l5 7 l-5 7 l-5 -7z`} className={`vr-price ${v.cls}`} />
            <text x={W - R + 10} y={y + 14} className={`vr-mos ${v.cls}`}>{x.mos_pct! >= 0 ? "+" : ""}{x.mos_pct!.toFixed(0)}% MoS</text>
          </g>
        );
      })}
      <g transform={`translate(${L}, ${rows.length * H + 12})`} className="vr-legend">
        <path d="M4 -5 l4 5 l-4 5 l-4 -5z" className="vr-price" /><text x={14} y={4}>price</text>
        <rect x={62} y={-5} width={22} height={10} rx={2} className="vr-range" /><text x={90} y={4}>value range (3 methods)</text>
        <line x1={236} x2={236} y1={-7} y2={7} className="vr-value" /><text x={244} y={4}>intrinsic value</text>
        <rect x={340} y={-1} width={22} height={2} className="vr-buy" /><text x={368} y={4}>buy zone (below buy price)</text>
      </g>
    </svg>
  );
}

function Detail({ x, s }: { x: ValueItem; s: ValueSettings }) {
  return (
    <div className="vdetail">
      <div>
        <div className="stat-k">How the value is built</div>
        <table className="data">
          <tbody>
            {x.methods.map((m) => (
              <tr key={m.key} style={{ cursor: "default" }}>
                <td className="l txt">{m.label}</td>
                <td className="strong">{num(m.value)}</td>
                <td className={m.mos_pct != null && m.mos_pct >= 0 ? "up" : "down"}>{pct(m.mos_pct, 0)}</td>
                <td className="l muted" style={{ whiteSpace: "normal", fontSize: 11 }}>{m.math}</td>
              </tr>
            ))}
            <tr style={{ cursor: "default" }}>
              <td className="l txt strong">Intrinsic value (median)</td><td className="strong" style={{ color: "var(--accent)" }}>{num(x.value)}</td>
              <td>{pct(x.mos_pct, 0)}</td>
              <td className="l muted" style={{ fontSize: 11 }}>buy below {num(x.buy_below)} = value × (1 − {s.margin_of_safety_pct}%) · growth used {pct(x.growth_used_pct)}{x.growth_sustainable_pct != null ? `, sustainable ${pct(x.growth_sustainable_pct)}` : ""}</td>
            </tr>
          </tbody>
        </table>
      </div>
      <div>
        <div className="stat-k">Quality</div>
        <ul className="checks">
          {x.checks.map((c) => (
            <li key={c.key}><span className={c.pass ? "up" : c.pass === false ? "down" : "muted"}>{c.pass ? "PASS" : c.pass === false ? "FAIL" : "N/A"}</span>{c.label}<small>{c.detail}</small></li>
          ))}
        </ul>
        {x.flags.length > 0 && <>
          <div className="stat-k" style={{ marginTop: 10 }}>Value-trap warnings</div>
          <ul className="checks">{x.flags.map((f) => <li key={f}><span className="warn">WARN</span>{f}</li>)}</ul>
        </>}
        <Link className="btn" style={{ marginTop: 10 }} to={`/company/${x.symbol}`}>Open {x.symbol}</Link>
      </div>
    </div>
  );
}

export default function Value() {
  const qc = useQueryClient();
  const q = useQuery({ queryKey: ["value"], queryFn: api.value, refetchInterval: 60_000 });
  const save = useMutation({ mutationFn: api.valueSettings, onSuccess: (d) => qc.setQueryData(["value"], d) });
  const [open, setOpen] = useState<string | null>(null);

  if (q.error) return <div className="page"><ErrorBox error={q.error} /></div>;
  if (!q.data) return <div className="page"><Skeleton h={64} /><Skeleton h={120} /><Skeleton h={300} /></div>;
  const { items, counts, settings: s } = q.data;
  const covered = items.filter((x) => x.value != null);
  const best = covered[0];

  return (
    <div className="page">
      <div className="ph">
        <h1>Value</h1>
        <span className="meta">intrinsic value · margin of safety · quality · value traps</span>
      </div>

      <Stats items={[
        { k: "Opportunities", v: <span className="up">{counts.opportunity}</span>, s: VERDICT.opportunity.desc },
        { k: "Watch", v: <span className="warn">{counts.watch}</span>, s: VERDICT.watch.desc },
        { k: "Expensive", v: <span className="down">{counts.expensive}</span>, s: VERDICT.expensive.desc },
        { k: "No data", v: counts.no_data, s: "extract their filings first" },
        { k: "Widest margin", v: best ? <>{best.symbol} <small>{pct(best.mos_pct, 0)}</small></> : "—", s: best ? `price ${num(best.price)} vs value ${num(best.value)}` : "" },
      ]} />

      <Assumptions s={s} onSave={(p) => save.mutate(p)} saving={save.isPending} error={save.error} />

      <Panel title="Price against value" sub="each row on its own scale · hover for numbers">
        <ValueRange items={items} />
      </Panel>

      <Panel title="Ranking" sub="click a row for the working" flush>
        <div className="table-wrap">
          <table className="data">
            <thead><tr>
              <th className="l">Stock</th><th className="l">Verdict</th><th>Price</th><th>Value</th><th>Margin</th><th>Buy below</th>
              <th>To buy price</th><th>ROE − r</th><th>P/B</th><th>E/P</th><th>Yield</th><th>Quality</th><th className="l">Warnings</th>
            </tr></thead>
            <tbody>
              {items.map((x) => {
                const v = VERDICT[x.verdict];
                const toBuy = x.price && x.buy_below ? (x.buy_below / x.price - 1) * 100 : null;
                return (
                  <Fragment key={x.symbol}>
                    <tr className={open === x.symbol ? "active" : ""} onClick={() => x.value != null && setOpen(open === x.symbol ? null : x.symbol)}>
                      <td className="l"><div className="tk"><span className="tb" style={{ background: typeColor(x.type as never) }} /><span className="s">{x.symbol}</span><span className="c">{x.company}</span></div></td>
                      <td className="l"><span className={`flag ${v.cls}`} title={v.desc}>{v.label}</span></td>
                      <td>{num(x.price)}</td>
                      <td className="strong">{num(x.value)}</td>
                      <td className={x.mos_pct == null ? "muted" : x.mos_pct >= s.margin_of_safety_pct ? "up" : x.mos_pct >= 0 ? "warn" : "down"}>{pct(x.mos_pct, 0)}</td>
                      <td>{num(x.buy_below)}</td>
                      <td className={toBuy == null ? "muted" : toBuy >= 0 ? "up" : "muted"} title="how far the price can move before it reaches the buy price">{toBuy == null ? "—" : toBuy >= 0 ? "in zone" : pct(toBuy, 0)}</td>
                      <td className={x.roe_pct == null ? "muted" : x.roe_pct > s.required_return_pct ? "up" : "down"}>{x.roe_pct == null ? "—" : `${x.roe_pct - s.required_return_pct > 0 ? "+" : ""}${(x.roe_pct - s.required_return_pct).toFixed(1)}`}</td>
                      <td>{x.pb != null ? `${x.pb.toFixed(2)}×` : "—"}</td>
                      <td>{pct(x.earnings_yield_pct)}</td>
                      <td>{pct(x.div_yield_pct)}</td>
                      <td>{x.quality_total ? `${x.quality_passed}/${x.quality_total}` : "—"}</td>
                      <td className="l txt muted" style={{ maxWidth: 260, overflow: "hidden", textOverflow: "ellipsis" }} title={x.flags.join("\n")}>{x.value == null ? x.reason : x.flags.length ? `${x.flags.length}: ${x.flags[0]}` : "none"}</td>
                    </tr>
                    {open === x.symbol && <tr className="vdetail-row"><td colSpan={13}><Detail x={x} s={s} /></td></tr>}
                  </Fragment>
                );
              })}
            </tbody>
          </table>
        </div>
      </Panel>

      <div className="foot" style={{ lineHeight: 1.6 }}>
        Methods: Graham number √(22.5 × EPS × BVPS); justified P/B = (ROE − g) ÷ (r − g) × BVPS; dividend discount = DPS × (1 + g) ÷ (r − g).
        Value is the median of the three. Built on one year of audited figures, so it cannot judge earnings stability or a trend; read the filing before acting.
        This page ranks what the numbers say under your assumptions. It is a screen, not a recommendation.
      </div>
    </div>
  );
}
