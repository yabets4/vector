import type { ReactNode } from "react";
import type { ScreenRow } from "../api";
import { typeColor } from "../format";

/** Ticker + company name, with a thin sector bar instead of a logo tile. */
export function Ticker({ row, name = true }: { row: Pick<ScreenRow, "symbol" | "type" | "company">; name?: boolean }) {
  return (
    <div className="tk">
      <span className="tb" style={{ background: typeColor(row.type) }} />
      <span className="s">{row.symbol}</span>
      {name && <span className="c" title={row.company}>{row.company}</span>}
    </div>
  );
}

export function Flag({ row }: { row: ScreenRow }) {
  if (row.pb == null) return <span className="flag na">PENDING</span>;
  return row.checks ? <span className="flag rev" title={row.checks}>REVIEW</span> : <span className="flag ok">OK</span>;
}

export function Change({ v, digits = 2 }: { v?: number | null; digits?: number }) {
  if (v == null || !Number.isFinite(v)) return <span className="muted">—</span>;
  return <span className={v > 0 ? "up" : v < 0 ? "down" : "muted"}>{v > 0 ? "+" : ""}{v.toFixed(digits)}%</span>;
}

export function Panel({ title, sub, actions, children, flush }: {
  title?: ReactNode; sub?: ReactNode; actions?: ReactNode; children: ReactNode; flush?: boolean;
}) {
  return (
    <section className="panel">
      {(title || actions) && (
        <div className="panel-h">
          {title && <h2>{title}</h2>}
          {sub && <span className="sub">{sub}</span>}
          <span className="sp" />
          {actions}
        </div>
      )}
      <div className={`panel-b ${flush ? "flush" : ""}`}>{children}</div>
    </section>
  );
}

export function Stats({ items }: { items: { k: string; v: ReactNode; s?: ReactNode }[] }) {
  return (
    <div className="stats">
      {items.map((i) => (
        <div className="stat" key={i.k}>
          <div className="stat-k">{i.k}</div>
          <div className="stat-v">{i.v}</div>
          {i.s != null && <div className="stat-s">{i.s}</div>}
        </div>
      ))}
    </div>
  );
}

export function Skeleton({ h = 14, w = "100%" }: { h?: number; w?: number | string }) {
  return <div className="skeleton" style={{ height: h, width: w }} />;
}

export function ErrorBox({ error }: { error: unknown }) {
  const msg = error instanceof Error ? error.message : String(error);
  return (
    <div className="error-box">
      <b className="down">API unreachable.</b> {msg}. Start it from D:\ESX: <code className="mono">python -m uvicorn api.server:app --port 8000</code>
    </div>
  );
}

export function KV({ items }: { items: [string, ReactNode][] }) {
  return (
    <div className="kv">
      {items.map(([k, v]) => <div key={k}><span>{k}</span><span>{v}</span></div>)}
    </div>
  );
}
