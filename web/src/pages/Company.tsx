import { useState } from "react";
import { useNavigate, useParams } from "react-router-dom";
import { useMutation, useQuery } from "@tanstack/react-query";
import { api } from "../api";
import { BASIS_LABEL, TYPE_SINGULAR, birr, bytes, compact, num, pct, since, times, typeColor } from "../format";
import PriceChart from "../components/PriceChart";
import { Change, ErrorBox, Flag, KV, Panel, Skeleton, Stats } from "../components/ui";

const PROFILE_FIELDS = ["Nature of Business", "Sub Sector", "Security Type", "Date of Incorporation", "Date Listed",
  "Listed Capital", "Listed Shares", "Number of Shareholders", "Auditor", "Company Address", "Telephone", "Email", "Website"];

export default function Company() {
  const { symbol = "" } = useParams();
  const nav = useNavigate();
  const [tab, setTab] = useState<"evidence" | "filings" | "profile">("evidence");
  const { data, error, isLoading } = useQuery({ queryKey: ["company", symbol], queryFn: () => api.company(symbol) });
  const extract = useMutation({ mutationFn: () => api.createJob([symbol]), onSuccess: () => nav("/pipeline") });

  if (error) return <div className="page"><ErrorBox error={error} /></div>;
  if (isLoading || !data) return <div className="page"><Skeleton h={64} /><Skeleton h={58} /><Skeleton h={340} /></div>;

  const r = data.row;
  const last = data.prices.at(-1);
  const covered = r?.pb != null;
  const checks = r?.checks ? r.checks.split(";").map((s) => s.trim()).filter(Boolean) : [];
  const prof = data.profile;
  const closes = data.prices.map((b) => b.close);
  const hi = closes.length ? Math.max(...closes) : null, lo = closes.length ? Math.min(...closes) : null;

  return (
    <div className="page">
      <div className="quote">
        <div>
          <div style={{ display: "flex", alignItems: "center", gap: 10 }}>
            <span style={{ width: 3, height: 22, background: typeColor(r?.type) }} />
            <span className="sym">{symbol}</span>
            {r && <Flag row={r} />}
          </div>
          <div className="name">{prof["Company Name"]} · {TYPE_SINGULAR[r?.type ?? "other"]}{r?.fiscal_year_end ? ` · FY ${r.fiscal_year_end}` : ""}</div>
        </div>
        <span className="sp" />
        <div style={{ textAlign: "right" }}>
          <div className="px"><small>ETB</small>{num(r?.price ?? last?.close)}</div>
          <div className="chg"><Change v={r?.chg_1d_pct} /> <span className="muted">1D</span> &nbsp; <Change v={r?.chg_1m_pct} /> <span className="muted">1M</span></div>
        </div>
        <div className="src" style={{ textAlign: "right" }}>
          {r?.price_source}<br />{r?.price_date.replace("T", " ")}<br />range {num(lo)} – {num(hi)}
        </div>
      </div>

      {checks.length > 0 && (
        <div className="notice"><b>REVIEW</b>These figures failed a sanity check. Compare them with the source quotes.
          <ul>{checks.map((c) => <li key={c}>{c}</li>)}</ul></div>
      )}

      {covered ? (
        <Stats items={[
          { k: "P/B", v: times(r!.pb), s: `BVPS ${num(r!.bvps)}` },
          { k: "ROE", v: pct(r!.roe_pct), s: "on avg equity" },
          { k: "ROE ÷ P/B", v: <span style={{ color: "var(--accent)" }}>{pct(r!.implied_return_pct)}</span>, s: "implied return" },
          { k: "P/E", v: times(r!.pe, 1), s: `EPS ${num(r!.eps)}` },
          { k: "Div yield", v: pct(r!.div_yield_pct), s: `DPS ${num(r!.dps)}` },
          { k: "NPL", v: r!.npl_pct != null ? pct(r!.npl_pct, 2) : "n/a", s: r!.npl_source || (r!.type === "bank" ? "not found" : "not a bank") },
          { k: "Mkt cap", v: birr(r!.mcap), s: `${compact(r!.shares)} shares` },
        ]} />
      ) : (
        <Panel title="No audited figures" sub={r?.status ?? ""} actions={<button className="btn primary" disabled={extract.isPending} onClick={() => extract.mutate()}>Extract now</button>}>
          <span className="ink2">Reads the latest audited filing on the local model and records a page and quote for every figure.</span>
          {extract.error && <div className="down" style={{ marginTop: 8 }}>{(extract.error as Error).message}</div>}
        </Panel>
      )}

      <div className="cols-2-1">
        <Panel title="Price" sub={`${data.prices.length} sessions · aksion.et daily bars, gaps from stockmarket.et`}>
          <PriceChart data={data.prices} />
        </Panel>
        <Panel title="Fundamentals" sub={r?.fiscal_year_end ? `FY ended ${r.fiscal_year_end}` : ""}>
          {covered ? (
            <KV items={[
              ["Net profit", birr(r!.net_profit)],
              ["Total equity", birr(r!.total_equity)],
              ["Book value / share", num(r!.bvps)],
              ["EPS", num(r!.eps)],
              ["DPS", num(r!.dps)],
              ["Payout", pct(r!.payout_pct, 0)],
              ["Dividend basis", BASIS_LABEL[r!.dividend_basis ?? ""] ?? "—"],
              ["Par value", r!.par ? num(r!.par, 0) : "—"],
              ["Shares", compact(r!.shares)],
              ["Shareholders", prof["Number of Shareholders"] || "—"],
            ]} />
          ) : <div className="empty">Pending extraction.</div>}
        </Panel>
      </div>

      <section className="panel">
        <div className="subtabs" role="tablist">
          {([["evidence", `Sources ${r?.evidence?.length ?? 0}`], ["filings", `Filings ${data.filings.length}`], ["profile", "Profile"]] as const).map(([k, l]) => (
            <button key={k} role="tab" aria-selected={tab === k} className={tab === k ? "on" : ""} onClick={() => setTab(k)}>{l}</button>
          ))}
          <span className="sp" />
          {covered && <button className="btn" disabled={extract.isPending} onClick={() => extract.mutate()}>Re-extract</button>}
        </div>

        {tab === "evidence" && (r?.evidence?.length ? (
          <>
            <table className="evidence">
              <tbody>
                {r.evidence.map((e, i) => (
                  <tr key={i}><td>{e.field.replace(/_/g, " ")}</td><td>p.{e.page ?? "?"}</td><td>{e.quote}</td></tr>
                ))}
              </tbody>
            </table>
            <div className="foot" style={{ padding: "8px 10px" }}>
              {r.document} · {r.extracted_by}{r.extracted_utc ? ` · ${since(r.extracted_utc)}` : ""}{r.overrides ? ` · overrides: ${r.overrides}` : ""}
            </div>
          </>
        ) : <div className="empty">No source quotes recorded.</div>)}

        {tab === "filings" && (
          <table className="data">
            <thead><tr><th className="l">Category</th><th className="l">File</th><th>Size</th><th className="l">Used</th></tr></thead>
            <tbody>
              {data.filings.map((f) => (
                <tr key={f.file} onClick={() => window.open(f.url, "_blank", "noopener")}>
                  <td className="l txt muted">{f.category}</td>
                  <td className="l txt" style={{ maxWidth: 520, overflow: "hidden", textOverflow: "ellipsis" }} title={f.name}>{f.name}</td>
                  <td>{bytes(f.bytes)}</td>
                  <td className="l">{r?.document === f.file.replace(/^documents\//, "") ? <span className="flag ok">USED</span> : ""}</td>
                </tr>
              ))}
              {!data.filings.length && <tr><td colSpan={4} className="empty">No filings downloaded.</td></tr>}
            </tbody>
          </table>
        )}

        {tab === "profile" && (
          <div className="cols-1-1 panel-b">
            <KV items={PROFILE_FIELDS.filter((k) => prof[k]).map((k) => [k, k === "Website"
              ? <a href={/^https?:/.test(prof[k]) ? prof[k] : `https://${prof[k]}`} target="_blank" rel="noreferrer" style={{ color: "var(--accent-2)" }}>{prof[k]}</a>
              : prof[k]])} />
            <div>
              <div className="stat-k" style={{ marginBottom: 6 }}>Board of directors</div>
              <div className="profile-text">{prof["Board Of Directors"]?.replace(/;\s*/g, "\n") || "—"}</div>
              {prof.profile_url && <a className="btn" style={{ marginTop: 12 }} href={prof.profile_url} target="_blank" rel="noreferrer">ESX profile</a>}
            </div>
          </div>
        )}
      </section>
    </div>
  );
}
