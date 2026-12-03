import { useMemo, useRef, useState } from "react";
import type { PricePoint } from "../api";
import { niceStep, num } from "../format";

const W = 1000, H = 320, M = { l: 58, r: 16, t: 14, b: 30 };
const RANGES = [["1M", 31], ["3M", 92], ["6M", 183], ["All", 0]] as const;
const fmtDate = (d: string) => new Date(d + "T00:00:00").toLocaleDateString("en-US", { month: "short", day: "numeric" });

export default function PriceChart({ data }: { data: PricePoint[] }) {
  const host = useRef<HTMLDivElement>(null);
  const [hover, setHover] = useState<number | null>(null);
  const hasOhlc = data.some((d) => d.open != null && d.high != null && d.low != null);
  const [mode, setMode] = useState<"line" | "candles">(hasOhlc ? "candles" : "line");
  const [range, setRange] = useState<number>(92);

  const bars = useMemo(() => {
    if (!range || !data.length) return data;
    const end = new Date(data[data.length - 1].date + "T00:00:00");
    end.setDate(end.getDate() - range);
    const cut = end.toISOString().slice(0, 10);
    const out = data.filter((d) => d.date >= cut);
    return out.length >= 2 ? out : data.slice(-2);
  }, [data, range]);

  const g = useMemo(() => {
    if (bars.length < 2) return null;
    const hi0 = Math.max(...bars.map((d) => (mode === "candles" ? d.high ?? d.close : d.close)));
    const lo0 = Math.min(...bars.map((d) => (mode === "candles" ? d.low ?? d.close : d.close)));
    const pad = (hi0 - lo0 || hi0 * 0.05) * 0.1;
    const step = niceStep((hi0 - lo0 + 2 * pad) / 4);
    const lo = Math.floor((lo0 - pad) / step) * step, hi = Math.ceil((hi0 + pad) / step) * step;
    const yt: number[] = [];
    for (let v = lo; v <= hi + 1e-9; v += step) yt.push(+v.toFixed(6));
    const n = bars.length, slot = (W - M.l - M.r) / n;
    const X = (i: number) => M.l + slot * (i + 0.5);
    const Y = (v: number) => H - M.b - ((v - lo) / (hi - lo)) * (H - M.t - M.b);
    const line = bars.map((d, i) => `${i ? "L" : "M"}${X(i).toFixed(1)} ${Y(d.close).toFixed(1)}`).join("");
    const area = `${line}L${X(n - 1)} ${Y(lo)}L${X(0)} ${Y(lo)}Z`;
    const every = Math.max(1, Math.ceil(n / 7));
    const xt = bars.map((_, i) => i).filter((i) => i % every === 0);
    return { X, Y, yt, line, area, xt, slot };
  }, [bars, mode]);

  const onMove = (e: React.MouseEvent) => {
    const r = host.current!.getBoundingClientRect();
    const x = ((e.clientX - r.left) / r.width) * W;
    const i = Math.floor((x - M.l) / ((W - M.l - M.r) / bars.length));
    setHover(i >= 0 && i < bars.length ? i : null);
  };
  const h = hover != null ? bars[hover] : null;
  const prev = hover != null && hover > 0 ? bars[hover - 1].close : null;
  const chg = h && prev ? ((h.close - prev) / prev) * 100 : null;
  const left = g && hover != null ? (g.X(hover) / W) * 100 : 0;
  const first = bars[0], last = bars[bars.length - 1];
  const rangeChg = first && last && first !== last ? ((last.close - first.close) / first.close) * 100 : null;

  return (
    <div>
      <div className="toolbar" style={{ marginBottom: 10 }}>
        <div className="seg" role="group" aria-label="Range">
          {RANGES.map(([l, d]) => <button key={l} className={range === d ? "on" : ""} onClick={() => setRange(d)}>{l}</button>)}
        </div>
        {hasOhlc && (
          <div className="seg" role="group" aria-label="Chart type">
            <button className={mode === "candles" ? "on" : ""} onClick={() => setMode("candles")}>Candles</button>
            <button className={mode === "line" ? "on" : ""} onClick={() => setMode("line")}>Line</button>
          </div>
        )}
        <div className="spacer" />
        {rangeChg != null && (
          <span className="muted mono" style={{ fontSize: 11.5 }}>
            {bars.length} sessions · <span className={rangeChg >= 0 ? "up" : "down"}>{rangeChg >= 0 ? "+" : ""}{num(rangeChg, 1)}%</span>
          </span>
        )}
      </div>
      {!g ? <div className="empty">Not enough price history yet.</div> : (
        <div className="chart" ref={host} onMouseMove={onMove} onMouseLeave={() => setHover(null)}>
          <svg viewBox={`0 0 ${W} ${H}`} role="img" aria-label="Daily price history">
            <g className="axis">
              {g.yt.map((v) => (
                <g key={v}>
                  <line x1={M.l} x2={W - M.r} y1={g.Y(v)} y2={g.Y(v)} />
                  <text x={M.l - 10} y={g.Y(v) + 4} textAnchor="end">{num(v, v >= 100 ? 0 : 2)}</text>
                </g>
              ))}
              {g.xt.map((i) => <text key={i} x={g.X(i)} y={H - 8} textAnchor="middle">{fmtDate(bars[i].date)}</text>)}
            </g>
            {hover != null && <rect x={g.X(hover) - g.slot / 2} y={M.t} width={g.slot} height={H - M.t - M.b} fill="var(--hover)" />}
            {mode === "line" ? (
              <>
                <path className="area" d={g.area} />
                <path className="line" d={g.line} />
              </>
            ) : bars.map((d, i) => {
              const o = d.open ?? (i ? bars[i - 1].close : d.close);
              const hi = d.high ?? Math.max(o, d.close), lo = d.low ?? Math.min(o, d.close);
              const up = d.close >= o, c = up ? "var(--up)" : "var(--down)";
              const bw = Math.max(2, Math.min(14, g.slot * 0.62));
              const top = g.Y(Math.max(o, d.close)), bh = Math.max(1.5, Math.abs(g.Y(o) - g.Y(d.close)));
              return (
                <g key={d.date}>
                  <line x1={g.X(i)} x2={g.X(i)} y1={g.Y(hi)} y2={g.Y(lo)} stroke={c} strokeWidth={1.2} />
                  <rect x={g.X(i) - bw / 2} y={top} width={bw} height={bh} fill={c} rx={0} opacity={d.open == null ? 0.45 : 1} />
                </g>
              );
            })}
            {h && hover != null && mode === "line" && (
              <circle cx={g.X(hover)} cy={g.Y(h.close)} r={5} fill="var(--series-1)" stroke="var(--panel)" strokeWidth={2} />
            )}
          </svg>
          {h && (
            <div className="tooltip" style={{ left: `calc(${left}% + ${left > 70 ? -230 : 14}px)`, top: 8, minWidth: 190 }}>
              <div className="t">{new Date(h.date + "T00:00:00").toLocaleDateString("en-US", { weekday: "short", year: "numeric", month: "short", day: "numeric" })}</div>
              <div className="c">{h.source}</div>
              {h.open != null && <div className="r"><span>Open</span><b>{num(h.open)}</b></div>}
              {h.high != null && <div className="r"><span>High</span><b>{num(h.high)}</b></div>}
              {h.low != null && <div className="r"><span>Low</span><b>{num(h.low)}</b></div>}
              <div className="r"><span>Close</span><b>{num(h.close)}</b></div>
              {chg != null && <div className="r"><span>Change</span><b className={chg >= 0 ? "up" : "down"}>{chg >= 0 ? "+" : ""}{num(chg, 2)}%</b></div>}
            </div>
          )}
        </div>
      )}
    </div>
  );
}
