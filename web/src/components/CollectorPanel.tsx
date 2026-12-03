import { useEffect, useRef } from "react";
import { useMutation, useQuery, useQueryClient } from "@tanstack/react-query";
import { api, type Schedule } from "../api";
import { since } from "../format";
import { Panel, Skeleton } from "./ui";

const DAY = new Intl.DateTimeFormat("en-GB", { weekday: "short", timeZone: "Africa/Addis_Ababa" });

/** "13:30" today, "Thu 09:00" otherwise; times are EAT (the API sends +03:00). */
function when(iso: string) {
  const d = new Date(iso);
  const today = DAY.format(d) === DAY.format(new Date()) && Date.now() - d.getTime() < 86_400_000;
  return `${today ? "" : DAY.format(d) + " "}${iso.slice(11, 16)}`;
}

function OnOff({ on, onChange, disabled, label }: { on: boolean; onChange: (v: boolean) => void; disabled?: boolean; label: string }) {
  return (
    <span className="seg" role="group" aria-label={label}>
      <button className={on ? "on" : ""} disabled={disabled} onClick={() => onChange(true)}>ON</button>
      <button className={!on ? "on" : ""} disabled={disabled} onClick={() => onChange(false)}>OFF</button>
    </span>
  );
}

function ScheduleBar({ s, onMessage }: { s: Schedule; onMessage: (m: string) => void }) {
  const qc = useQueryClient();
  const set = useMutation({
    mutationFn: api.setSchedule,
    onSuccess: () => qc.invalidateQueries({ queryKey: ["collector"] }),
    onError: (e) => onMessage((e as Error).message),
  });
  return (
    <div className="sched">
      <div>
        <span className="stat-k">Automatic</span>
        <OnOff label="Automatic collection" on={s.enabled} disabled={set.isPending} onChange={(v) => set.mutate({ enabled: v })} />
      </div>
      <div>
        <span className="stat-k">Prices</span>
        <span>every {s.price_every_min} min · Mon–Fri {s.session[0]}–{s.session[1]} EAT</span>
        <span className="muted">next <b className="mono">{s.enabled ? when(s.next_prices) : "—"}</b></span>
      </div>
      <div>
        <span className="stat-k">Filings</span>
        <span>full intake daily {s.nightly_at} · download, text, OCR</span>
        <span className="muted">next <b className="mono">{s.enabled ? when(s.next_nightly) : "—"}</b></span>
      </div>
      <div>
        <span className="stat-k">New filing → extract</span>
        <OnOff label="Extract new filings automatically" on={s.auto_extract} disabled={set.isPending} onChange={(v) => set.mutate({ auto_extract: v })} />
      </div>
    </div>
  );
}

export default function CollectorPanel({ onMessage }: { onMessage: (m: string) => void }) {
  const qc = useQueryClient();
  const q = useQuery({
    queryKey: ["collector"], queryFn: api.collector,
    refetchInterval: (s) => (s.state.data?.run.state === "running" ? 1_500 : 15_000),
  });
  const run = useMutation({
    mutationFn: (full: boolean) => api.runCollector(full),
    onSuccess: () => { qc.invalidateQueries({ queryKey: ["collector"] }); onMessage("Collector started"); },
    onError: (e) => onMessage((e as Error).message),
  });

  // a finished run means new prices (and maybe a queued extraction): refresh what shows them
  const state = q.data?.run.state;
  const prev = useRef(state);
  useEffect(() => {
    if (prev.current === "running" && state && state !== "running") {
      qc.invalidateQueries({ queryKey: ["screen"] });
      qc.invalidateQueries({ queryKey: ["company"] });
      qc.invalidateQueries({ queryKey: ["jobs"] });
      onMessage(state === "succeeded" ? "Market data updated" : "Collector finished with errors, see output");
    }
    prev.current = state;
  }, [state, qc, onMessage]);

  const d = q.data;
  const busy = state === "running" || run.isPending;
  const showRun = d && d.run.state !== "idle";
  return (
    <Panel
      title="Market data"
      sub={<>esx_bot.py · aksion.et candles + quotes{d?.last_run ? ` · last run ${since(d.last_run)}` : ""}</>}
      actions={<>
        {d && <span className={`state ${d.run.state}`}>{d.run.state}{d.run.trigger && d.run.state !== "idle" ? ` · ${d.run.trigger}` : ""}</span>}
        <button className="btn" disabled={busy} onClick={() => run.mutate(true)} title="Profiles, new filings, text, OCR, then extract anything newer than its figures">Full intake</button>
        <button className="btn primary" disabled={busy} onClick={() => run.mutate(false)}>Collect prices</button>
      </>}
      flush
    >
      {!d ? <div className="panel-b"><Skeleton h={160} /></div> : (
        <>
          {d.schedule && <ScheduleBar s={d.schedule} onMessage={onMessage} />}
          <div className="cols-1-1" style={{ gap: 0 }}>
            <table className="data" style={{ borderRight: "1px solid var(--line)" }}>
              <thead><tr><th className="l">Symbol</th><th>Bars</th><th className="l">First</th><th className="l">Last</th></tr></thead>
              <tbody>
                {d.candles.symbols.map((s) => (
                  <tr key={s.symbol} style={{ cursor: "default" }}>
                    <td className="l strong">{s.symbol}</td><td>{s.bars}</td><td className="l muted">{s.first}</td><td className="l">{s.last}</td>
                  </tr>
                ))}
                <tr style={{ cursor: "default" }}>
                  <td className="l muted">Total</td><td>{d.candles.rows}</td>
                  <td className="l muted" colSpan={2}>{d.quotes.rows} quote snapshots{d.quotes.last ? ` · newest ${since(d.quotes.last)}` : ""}</td>
                </tr>
              </tbody>
            </table>
            <div style={{ padding: 10 }}>
              <div className="stat-k" style={{ marginBottom: 6 }}>{showRun ? `run output${d.run.full ? " · full intake" : ""}` : "data/bot.log"}</div>
              <pre className="log" style={{ maxHeight: 300 }}>{(showRun ? d.run.output : d.log).join("\n") || "No runs yet."}</pre>
            </div>
          </div>
        </>
      )}
    </Panel>
  );
}

