import { useMemo, useRef, useState } from "react";
import type { ScreenRow } from "../api";
import { niceStep, num, pct, ticks, times, typeColor } from "../format";

interface Props {
  rows: ScreenRow[];
  hurdle: number;
  active: string | null;
  onHover: (sym: string | null) => void;
  onSelect: (sym: string) => void;
}

const W = 1000, H = 440, M = { l: 52, r: 22, t: 16, b: 48 };

export default function ScatterChart({ rows, hurdle, active, onHover, onSelect }: Props) {
  const host = useRef<HTMLDivElement>(null);
  const [tip, setTip] = useState<{ x: number; y: number; row: ScreenRow } | null>(null);
  const pts = rows.filter((r) => r.pb != null && r.roe_pct != null) as (ScreenRow & { pb: number; roe_pct: number })[];

  const geo = useMemo(() => {
    const xr = Math.max(1, ...pts.map((p) => p.pb)) * 1.18;
    const xs = niceStep(xr / 5);
    const xmax = Math.ceil(xr / xs) * xs;
    const ymin = Math.min(0, ...pts.map((p) => p.roe_pct));
    const yr = Math.max(10, ...pts.map((p) => p.roe_pct)) * 1.15;
    const ys = niceStep((yr - ymin) / 5);
    const ymax = Math.ceil(yr / ys) * ys;
    const X = (v: number) => M.l + (v / xmax) * (W - M.l - M.r);
    const Y = (v: number) => H - M.b - ((v - ymin) / (ymax - ymin)) * (H - M.t - M.b);
    return { xmax, ymin, ymax, X, Y };
  }, [pts]);
  const { xmax, ymin, ymax, X, Y } = geo;

  // place each label where it hits no other label or dot
  const labels = useMemo(() => {
    const placed: number[][] = [];
    return [...pts].sort((a, b) => b.roe_pct - a.roe_pct).map((p) => {
      const cx = X(p.pb), cy = Y(p.roe_pct), w = p.symbol.length * 7.6 + 2, h = 13;
      const cands: [number, number, "start" | "end" | "middle"][] = [
        [cx + 12, cy + 4, "start"], [cx - 12, cy + 4, "end"], [cx, cy - 13, "middle"],
        [cx, cy + 23, "middle"], [cx + 12, cy - 10, "start"], [cx + 12, cy + 18, "start"],
      ];
      let pick = cands[0];
      for (const c of cands) {
        const x0 = c[2] === "start" ? c[0] : c[2] === "end" ? c[0] - w : c[0] - w / 2;
        const box = [x0, c[1] - 10, x0 + w, c[1] + 3];
        const hit = placed.some((b) => !(box[2] < b[0] || box[0] > b[2] || box[3] < b[1] || box[1] > b[3]))
          || pts.some((q) => q !== p && Math.abs(X(q.pb) - (box[0] + box[2]) / 2) < w / 2 + 8 && Math.abs(Y(q.roe_pct) - (box[1] + box[3]) / 2) < h / 2 + 8);
        if (!hit && box[2] < W - 2 && box[0] > M.l) { pick = c; placed.push(box); break; }
      }
      return { sym: p.symbol, x: pick[0], y: pick[1], anchor: pick[2] };
    });
  }, [pts, X, Y]);

  if (!pts.length) return <div className="empty">No companies match these filters.</div>;

  const xEnd = hurdle > 0 ? Math.min(xmax, ymax / hurdle) : 0;
  const lx = Math.min(xEnd, xmax * 0.9);

  const move = (e: React.MouseEvent, row: ScreenRow) => {
    const r = host.current!.getBoundingClientRect();
    let x = e.clientX - r.left + 16, y = e.clientY - r.top + 16;
    if (x + 230 > r.width) x -= 262;
    if (y + 200 > r.height) y -= 210;
    setTip({ x, y, row });
  };

  return (
    <div className="chart" ref={host}>
      <svg viewBox={`0 0 ${W} ${H}`} role="img" aria-label="Scatter of price-to-book against return on equity">
        {hurdle > 0 && (
          <path d={`M${X(0)} ${Y(0)} L${X(xEnd)} ${Y(xEnd * hurdle)} L${X(xEnd)} ${Y(ymax)} L${X(0)} ${Y(ymax)} Z`} fill="var(--zone)" />
        )}
        <g className="axis">
          {ticks(ymin, ymax, 5).map((v) => (
            <g key={"y" + v}>
              <line x1={M.l} x2={W - M.r} y1={Y(v)} y2={Y(v)} className={v === 0 ? "base" : ""} />
              <text x={M.l - 10} y={Y(v) + 4} textAnchor="end">{v}%</text>
            </g>
          ))}
          {ticks(0, xmax, 6).map((v) => (
            <text key={"x" + v} x={X(v)} y={H - M.b + 20} textAnchor="middle">{v}×</text>
          ))}
        </g>
        <text className="axis-title" x={(W + M.l) / 2} y={H - 8} textAnchor="middle">Price-to-book</text>
        <text className="axis-title" transform={`translate(13 ${(H - M.b + M.t) / 2}) rotate(-90)`} textAnchor="middle">Return on equity</text>
        {hurdle > 0 && (
          <>
            <path className="hurdle" d={`M${X(0)} ${Y(0)} L${X(xEnd)} ${Y(xEnd * hurdle)}`} />
            <text className="hurdle-label" x={X(lx) + 8} y={Y(lx * hurdle) + 15}>{hurdle}% hurdle</text>
          </>
        )}
        {pts.map((p) => {
          const on = active === p.symbol;
          return (
            <circle
              key={p.symbol}
              className={`dot ${active && !on ? "dim" : ""} ${on ? "active" : ""}`}
              cx={X(p.pb)} cy={Y(p.roe_pct)} r={on ? 10 : 7.5} fill={typeColor(p.type)}
              onMouseEnter={(e) => { onHover(p.symbol); move(e, p); }}
              onMouseMove={(e) => move(e, p)}
              onMouseLeave={() => { onHover(null); setTip(null); }}
              onClick={() => onSelect(p.symbol)}
              tabIndex={0}
              role="button"
              aria-label={`${p.symbol}: P/B ${times(p.pb)}, ROE ${pct(p.roe_pct)}`}
              onKeyDown={(e) => e.key === "Enter" && onSelect(p.symbol)}
            />
          );
        })}
        {labels.map((l) => (
          <text key={l.sym} className={`dlabel ${active && active !== l.sym ? "dim" : ""}`} x={l.x} y={l.y} textAnchor={l.anchor}>{l.sym}</text>
        ))}
      </svg>
      {tip && (
        <div className="tooltip" style={{ left: tip.x, top: tip.y }}>
          <div className="t">{tip.row.symbol}</div>
          <div className="c">{tip.row.company}</div>
          {([
            ["P/B", times(tip.row.pb)], ["ROE", pct(tip.row.roe_pct)], ["ROE ÷ P/B", pct(tip.row.implied_return_pct)],
            ["P/E", times(tip.row.pe, 1)], ["Dividend yield", pct(tip.row.div_yield_pct)],
            ["NPL", tip.row.npl_pct != null ? pct(tip.row.npl_pct, 2) : "n/a"], ["Price", "ETB " + num(tip.row.price)],
          ] as const).map(([k, v]) => <div className="r" key={k}><span>{k}</span><b>{v}</b></div>)}
        </div>
      )}
    </div>
  );
}
