import { useCallback, useEffect, useRef, useState } from "react";
import { Link } from "react-router-dom";
import { useMutation, useQuery, useQueryClient } from "@tanstack/react-query";
import { api, isCovered } from "../api";
import { bytes, since } from "../format";
import { ErrorBox, Flag, Panel, Skeleton, Stats } from "../components/ui";
import CollectorPanel from "../components/CollectorPanel";


export default function Pipeline() {
  const qc = useQueryClient();
  const screen = useQuery({ queryKey: ["screen"], queryFn: api.screen });
  const system = useQuery({ queryKey: ["system"], queryFn: api.system, refetchInterval: 5_000 });
  const jobs = useQuery({
    queryKey: ["jobs"], queryFn: api.jobs,
    refetchInterval: (q) => (q.state.data?.some((j) => j.state === "running" || j.state === "queued") ? 2_000 : 10_000),
  });
  const [picked, setPicked] = useState<Set<string>>(new Set());
  const [toast, setToast] = useState<string | null>(null);
  const flash = useCallback((m: string) => { setToast(m); setTimeout(() => setToast(null), 3000); }, []);

  const run = useMutation({
    mutationFn: (syms: string[]) => api.createJob(syms),
    onSuccess: (j) => { setPicked(new Set()); qc.invalidateQueries({ queryKey: ["jobs"] }); flash(`Job ${j.id} started for ${j.symbols.join(", ")}`); },
    onError: (e) => flash((e as Error).message),
  });
  const publish = useMutation({
    mutationFn: api.publish,
    onSuccess: () => { qc.invalidateQueries({ queryKey: ["screen"] }); flash("Wrote screen.csv, screen.json and screen.html"); },
    onError: (e) => flash((e as Error).message),
  });

  // refresh the screen once a job finishes
  const finished = (jobs.data ?? []).filter((j) => j.finished).map((j) => j.id).join(",");
  const seen = useRef<string | null>(null);
  useEffect(() => {
    if (seen.current !== null && finished !== seen.current) {
      qc.invalidateQueries({ queryKey: ["screen"] });
      qc.invalidateQueries({ queryKey: ["company"] });
    }
    seen.current = finished;
  }, [finished, qc]);

  if (screen.error) return <div className="page"><ErrorBox error={screen.error} /></div>;
  const rows = screen.data?.rows ?? [];
  const sys = system.data;
  const loaded = sys?.ollama.loaded[0];
  const vramPct = loaded?.size ? Math.round(((loaded.size_vram ?? 0) / loaded.size) * 100) : 0;
  const busy = (jobs.data ?? []).some((j) => j.state === "running" || j.state === "queued");
  const toggle = (s: string) => setPicked((p) => { const n = new Set(p); n.has(s) ? n.delete(s) : n.add(s); return n; });
  const installed = sys?.ollama.installed.some((m) => m.name === sys.ollama.model || m.name === sys.ollama.model + ":latest");

  return (
    <div className="page">
      <div className="ph">
        <h1>Data</h1>
        <span className="meta">filings → local model → evidence-checked figures · prices → esx_bot.py</span>
        <span className="sp" />
        <button className="btn" disabled={publish.isPending} onClick={() => publish.mutate()}>Publish screen files</button>
      </div>

      <Stats items={[
        { k: "Listed", v: sys?.coverage.listed ?? "—", s: "companies.csv" },
        { k: "Covered", v: sys?.coverage.covered ?? "—", s: "audited figures" },
        { k: "Review", v: <span className={sys?.coverage.flagged ? "warn" : ""}>{sys?.coverage.flagged ?? "—"}</span>, s: "failed a check" },
        { k: "Extractor", v: sys ? <span className={sys.ollama.online ? "up" : "down"}>{sys.ollama.online ? "ONLINE" : "OFFLINE"}</span> : "—", s: sys ? `${sys.ollama.model} · v${sys.extractor_version}` : "" },
        { k: "GPU offload", v: loaded ? `${vramPct}%` : "IDLE", s: loaded ? `${bytes(loaded.size_vram)} in VRAM` : "no model loaded" },
      ]} />

      <div className="cols-2-1">
        <Panel title="Coverage" sub="select, then extract · one at a time on the GPU"
          actions={<button className="btn primary" disabled={!picked.size || run.isPending} onClick={() => run.mutate([...picked])}>Extract{picked.size ? ` ${picked.size}` : ""}</button>} flush>
          {screen.isLoading ? <div className="panel-b"><Skeleton h={200} /></div> : (
            <div className="table-wrap">
              <table className="data">
                <thead><tr><th className="l" style={{ width: 30 }}></th><th className="l">Symbol</th><th className="l">Filing used</th><th className="l">Extracted by</th><th className="l">When</th><th className="l">State</th></tr></thead>
                <tbody>
                  {rows.map((r) => (
                    <tr key={r.symbol} onClick={() => toggle(r.symbol)} className={picked.has(r.symbol) ? "active" : ""}>
                      <td className="l"><input type="checkbox" checked={picked.has(r.symbol)} onChange={() => toggle(r.symbol)} onClick={(e) => e.stopPropagation()} aria-label={`Select ${r.symbol}`} style={{ accentColor: "var(--accent)" }} /></td>
                      <td className="l"><Link to={`/company/${r.symbol}`} onClick={(e) => e.stopPropagation()} className="strong">{r.symbol}</Link></td>
                      <td className="l txt ink2" style={{ maxWidth: 300, overflow: "hidden", textOverflow: "ellipsis" }} title={r.document ?? ""}>{r.document?.split("/").pop() ?? "—"}</td>
                      <td className="l txt muted" style={{ maxWidth: 200, overflow: "hidden", textOverflow: "ellipsis" }} title={r.extracted_by ?? ""}>{r.extracted_by ?? "—"}</td>
                      <td className="l muted">{since(r.extracted_utc)}</td>
                      <td className="l">{isCovered(r) ? <Flag row={r} /> : <span className="flag na" title={r.status ?? ""}>PENDING</span>}</td>
                    </tr>
                  ))}
                </tbody>
              </table>
            </div>
          )}
        </Panel>

        <Panel title="Local model" sub={sys?.ollama.url ?? ""}>
          {!sys ? <Skeleton h={160} /> : (
            <div style={{ display: "grid", gap: 12 }}>
              <div>
                <div style={{ display: "flex", justifyContent: "space-between", marginBottom: 5 }}>
                  <span className="muted">GPU share</span><span className="mono">{loaded ? `${vramPct}%` : "—"}</span>
                </div>
                <div className="meter"><span style={{ width: `${vramPct}%` }} /></div>
                <div className="foot" style={{ marginTop: 5 }}>{loaded ? `${bytes(loaded.size_vram)} of ${bytes(loaded.size)} on GPU` : "loads on next extraction · num_gpu 99 = all layers on GPU"}</div>
              </div>
              <table className="data">
                <thead><tr><th className="l">Installed</th><th>Size</th></tr></thead>
                <tbody>
                  {sys.ollama.installed.map((m) => (
                    <tr key={m.name} style={{ cursor: "default" }}>
                      <td className="l">{m.name}{m.name.startsWith(sys.ollama.model) && <span style={{ color: "var(--accent)", marginLeft: 8 }}>◂ extractor</span>}</td>
                      <td>{bytes(m.size)}</td>
                    </tr>
                  ))}
                </tbody>
              </table>
              {!installed && <div className="notice"><b>MISSING</b>{sys.ollama.model} is not installed yet.</div>}
              <div className="foot mono">{Object.entries(sys.ollama.options).map(([k, v]) => `${k}=${v}`).join("  ")}</div>
            </div>
          )}
        </Panel>
      </div>

      <CollectorPanel onMessage={flash} />

      <Panel title="Extraction jobs" sub={busy ? "running · refreshing every 2 s" : "since API start"} flush>
        {jobs.error ? <div className="panel-b"><ErrorBox error={jobs.error} /></div> : !(jobs.data ?? []).length ? <div className="empty">No jobs yet.</div> : (
          <div>
            {jobs.data!.map((j) => (
              <div key={j.id} style={{ padding: "10px 12px", borderBottom: "1px solid var(--line)" }}>
                <div style={{ display: "flex", alignItems: "center", gap: 12, flexWrap: "wrap" }}>
                  <span className={`state ${j.state}`}>{j.state}</span>
                  <span className="mono strong">{j.symbols.join(" ")}</span>
                  <span className="muted mono" style={{ fontSize: 11 }}>#{j.id} · {j.backend}{j.trigger && j.trigger !== "manual" ? ` · ${j.trigger}` : ""}</span>
                  <span style={{ flex: 1 }} />
                  <span className="muted mono" style={{ fontSize: 11 }}>{j.done}/{j.symbols.length} · {since(j.started ?? j.created)}</span>
                </div>
                <div className="meter" style={{ margin: "8px 0" }}><span style={{ width: `${(j.done / j.symbols.length) * 100}%` }} /></div>
                {j.log.length > 0 && <pre className="log">{j.log.join("\n")}</pre>}
              </div>
            ))}
          </div>
        )}
      </Panel>
      {toast && <div className="toast" role="status">{toast}</div>}
    </div>
  );
}
