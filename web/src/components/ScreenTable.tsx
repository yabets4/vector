import { useMemo, useState, type ReactNode } from "react";
import type { ScreenRow } from "../api";
import { compact, num, pct, times } from "../format";
import { Change, Flag, Ticker } from "./ui";
import Sparkline from "./Sparkline";

const change = (v?: number | null) => <Change v={v} />;

interface Col {
  key: string;
  label: string;
  value: (r: ScreenRow) => number | string | null | undefined;
  cell: (r: ScreenRow) => ReactNode;
  left?: boolean;
  ascFirst?: boolean;
}

const COLS: Col[] = [
  {
    key: "symbol", label: "Company", left: true, ascFirst: true, value: (r) => r.symbol,
    cell: (r) => <Ticker row={r} />,
  },
  { key: "price", label: "Price", value: (r) => r.price, cell: (r) => num(r.price) },
  { key: "d1", label: "1D", value: (r) => r.chg_1d_pct, cell: (r) => change(r.chg_1d_pct) },
  { key: "m1", label: "1M", value: (r) => r.chg_1m_pct, cell: (r) => change(r.chg_1m_pct) },
  { key: "trend", label: "60D", value: (r) => (r.spark && r.spark.length > 1 ? r.spark[r.spark.length - 1] / r.spark[0] : null), cell: (r) => <Sparkline values={r.spark} /> },
  { key: "pb", label: "P/B", value: (r) => r.pb, cell: (r) => times(r.pb) },
  { key: "roe", label: "ROE", value: (r) => r.roe_pct, cell: (r) => pct(r.roe_pct) },
  { key: "ir", label: "ROE ÷ P/B", value: (r) => r.implied_return_pct, cell: (r) => <span style={{ color: "var(--accent)" }}>{pct(r.implied_return_pct)}</span> },
  { key: "pe", label: "P/E", value: (r) => r.pe, cell: (r) => times(r.pe, 1) },
  { key: "dy", label: "Div yield", value: (r) => r.div_yield_pct, cell: (r) => pct(r.div_yield_pct) },
  { key: "payout", label: "Payout", value: (r) => r.payout_pct, cell: (r) => pct(r.payout_pct, 0) },
  { key: "npl", label: "NPL", value: (r) => r.npl_pct, cell: (r) => (r.npl_pct != null ? pct(r.npl_pct, 2) : <span className="muted">n/a</span>) },
  { key: "mcap", label: "Mkt cap", value: (r) => r.mcap, cell: (r) => compact(r.mcap) },
  { key: "fy", label: "FY end", left: true, ascFirst: true, value: (r) => r.fiscal_year_end, cell: (r) => <span className="muted">{r.fiscal_year_end || "—"}</span> },
  { key: "status", label: "Status", left: true, value: (r) => (r.checks ? 1 : 0), cell: (r) => <Flag row={r} /> },
];

interface Props {
  rows: ScreenRow[];
  active: string | null;
  onHover: (sym: string | null) => void;
  onSelect: (sym: string) => void;
}

export default function ScreenTable({ rows, active, onHover, onSelect }: Props) {
  const [sort, setSort] = useState<{ key: string; dir: 1 | -1 }>({ key: "ir", dir: -1 });

  const sorted = useMemo(() => {
    const col = COLS.find((c) => c.key === sort.key) ?? COLS[0];
    return [...rows].sort((a, b) => {
      const x = col.value(a), y = col.value(b);
      const ex = x == null || x === "", ey = y == null || y === "";
      if (ex || ey) return Number(ex) - Number(ey); // blanks always last
      return (typeof x === "number" && typeof y === "number" ? x - y : String(x).localeCompare(String(y))) * sort.dir;
    });
  }, [rows, sort]);

  const click = (c: Col) =>
    setSort((s) => (s.key === c.key ? { key: c.key, dir: (s.dir * -1) as 1 | -1 } : { key: c.key, dir: c.ascFirst ? 1 : -1 }));

  return (
    <div className="table-wrap">
      <table className="data">
        <thead>
          <tr>
            {COLS.map((c) => {
              const on = sort.key === c.key;
              return (
                <th key={c.key} className={`sortable ${c.left ? "l" : ""} ${on ? "sorted" : ""}`} onClick={() => click(c)}
                  aria-sort={on ? (sort.dir === 1 ? "ascending" : "descending") : "none"}>
                  {c.label}<span style={{ display: "inline-block", width: 12 }}>{on ? (sort.dir === 1 ? " ↑" : " ↓") : ""}</span>
                </th>
              );
            })}
          </tr>
        </thead>
        <tbody>
          {sorted.map((r) => (
            <tr key={r.symbol} className={active === r.symbol ? "active" : ""}
              onMouseEnter={() => onHover(r.symbol)} onMouseLeave={() => onHover(null)} onClick={() => onSelect(r.symbol)}>
              {COLS.map((c) => <td key={c.key} className={c.left ? "l" : ""}>{c.cell(r)}</td>)}
            </tr>
          ))}
          {!rows.length && <tr><td colSpan={COLS.length} className="empty">No companies match these filters.</td></tr>}
        </tbody>
      </table>
    </div>
  );
}
