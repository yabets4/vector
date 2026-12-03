export type CompanyType = "bank" | "insurance" | "other";

export interface Evidence {
  field: string;
  page: number | null;
  quote: string;
}

export interface ScreenRow {
  symbol: string;
  company: string;
  type: CompanyType;
  status: string | null;
  price: number | null;
  price_date: string;
  price_source: string;
  fiscal_year_end?: string | null;
  pb?: number | null;
  roe_pct?: number | null;
  implied_return_pct?: number | null;
  pe?: number | null;
  div_yield_pct?: number | null;
  dividend_basis?: "proposed_from_this_year" | "declared_in_this_year" | "none_found" | null;
  payout_pct?: number | null;
  npl_pct?: number | null;
  npl_source?: string;
  bvps?: number | null;
  eps?: number | null;
  dps?: number | null;
  par?: number | null;
  shares?: number | null;
  mcap?: number | null;
  net_profit?: number | null;
  total_equity?: number | null;
  document?: string | null;
  extracted_by?: string | null;
  extracted_utc?: string | null;
  overrides?: string;
  checks?: string;
  evidence?: Evidence[];
  spark?: number[];
  chg_1d_pct?: number | null;
  chg_1m_pct?: number | null;
}

export interface Screen {
  generated: string;
  rows: ScreenRow[];
}

export interface PricePoint {
  date: string;
  open: number | null;
  high: number | null;
  low: number | null;
  close: number;
  source: string;
}

export interface Filing {
  category: string;
  file: string;
  name: string;
  bytes: number | null;
  url: string;
  status: string;
}

export interface CompanyDetail {
  symbol: string;
  profile: Record<string, string>;
  row: ScreenRow | null;
  prices: PricePoint[];
  filings: Filing[];
}

export interface OllamaModel {
  name: string;
  size?: number;
  size_vram?: number;
  expires_at?: string;
}

export interface SystemInfo {
  ollama: {
    url: string;
    online: boolean;
    model: string;
    installed: OllamaModel[];
    loaded: OllamaModel[];
    options: Record<string, number>;
  };
  coverage: { listed: number; covered: number; flagged: number };
  extractor_version: number;
}

export interface Job {
  id: string;
  symbols: string[];
  backend: string;
  state: "queued" | "running" | "succeeded" | "failed";
  created: string;
  started: string | null;
  finished: string | null;
  done: number;
  log: string[];
  trigger?: string;
}

export interface Schedule {
  enabled: boolean;
  auto_extract: boolean;
  price_every_min: number;
  session: [string, string];
  nightly_at: string;
  last_prices: string | null;
  last_nightly: string | null;
  next_prices: string;
  next_nightly: string;
}

export interface Collector {
  run: { state: "idle" | "running" | "succeeded" | "failed"; full: boolean; trigger?: string | null; started: string | null; finished: string | null; output: string[] };
  last_run: string | null;
  log: string[];
  candles: { rows: number; symbols: { symbol: string; bars: number; first: string; last: string }[] };
  quotes: { rows: number; last: string | null };
  schedule?: Schedule;
}

export type Verdict = "opportunity" | "watch" | "expensive" | "no_data";

export interface ValueSettings { required_return_pct: number; growth_pct: number; margin_of_safety_pct: number; max_npl_pct: number }

export interface ValueItem {
  symbol: string; company: string; type: string; price: number | null; chg_1m_pct?: number | null; spark?: number[];
  verdict: Verdict; reason?: string;
  value: number | null; value_low?: number | null; value_high?: number | null; mos_pct: number | null; buy_below: number | null;
  growth_used_pct?: number; growth_sustainable_pct?: number | null;
  pb?: number | null; pe?: number | null; roe_pct?: number; earnings_yield_pct?: number | null; div_yield_pct?: number | null; npl_pct?: number | null;
  methods: { key: string; label: string; value: number; mos_pct: number | null; math: string }[];
  checks: { key: string; label: string; pass: boolean | null; detail: string }[];
  flags: string[];
  quality_passed?: number; quality_total?: number;
}

export interface ValueScreen { settings: ValueSettings; items: ValueItem[]; counts: Record<Verdict, number> }

export type Backend = "agy" | "opencode" | "local";

export interface AgentStatus {
  settings: { backend: Backend; opencode_model: string; local_model: string };
  backends: Record<Backend, { installed: boolean; label: string; note?: string; models?: string[] }>;
  tools: { name: string; args: string; desc: string }[];
}

export type AgentEvent =
  | { type: "tool"; name: string; args: Record<string, unknown>; ok: boolean; output: string; ms: number }
  | { type: "denied"; kind?: string; command: string };

export interface AgentRun {
  id: string;
  backend: Backend;
  model: string;
  question: string;
  state: "queued" | "running" | "succeeded" | "failed" | "cancelled";
  created: string;
  events: AgentEvent[];
  answer: string;
  error: string | null;
  seconds: number | null;
}

async function req<T>(path: string, init?: RequestInit): Promise<T> {
  const r = await fetch(path, {
    ...init,
    headers: { "Content-Type": "application/json", ...(init?.headers || {}) },
  });
  if (!r.ok) {
    let msg = `${r.status} ${r.statusText}`;
    try {
      const body = await r.json();
      if (body?.detail) msg = typeof body.detail === "string" ? body.detail : JSON.stringify(body.detail);
    } catch {
      /* not JSON */
    }
    throw new Error(msg);
  }
  return r.json() as Promise<T>;
}

export const api = {
  screen: () => req<Screen>("/api/screen"),
  company: (sym: string) => req<CompanyDetail>(`/api/companies/${encodeURIComponent(sym)}`),
  system: () => req<SystemInfo>("/api/system"),
  jobs: () => req<Job[]>("/api/jobs"),
  createJob: (symbols: string[], backend = "ollama") =>
    req<Job>("/api/jobs", { method: "POST", body: JSON.stringify({ symbols, backend }) }),
  collector: () => req<Collector>("/api/collector"),
  runCollector: (full = false) => req<{ ok: boolean }>("/api/collector/run", { method: "POST", body: JSON.stringify({ full }) }),
  setSchedule: (p: Partial<Pick<Schedule, "enabled" | "auto_extract">>) => req<Schedule>("/api/scheduler", { method: "POST", body: JSON.stringify(p) }),
  value: () => req<ValueScreen>("/api/value"),
  valueSettings: (p: Partial<ValueSettings>) => req<ValueScreen>("/api/value/settings", { method: "POST", body: JSON.stringify(p) }),
  agent: () => req<AgentStatus>("/api/agent"),
  agentSettings: (p: Partial<AgentStatus["settings"]>) => req<AgentStatus["settings"]>("/api/agent/settings", { method: "POST", body: JSON.stringify(p) }),
  ask: (question: string, history: { role: "user" | "assistant"; content: string }[], backend: Backend) =>
    req<AgentRun>("/api/agent/ask", { method: "POST", body: JSON.stringify({ question, history, backend }) }),
  run: (id: string) => req<AgentRun>(`/api/agent/runs/${id}`),
  cancelRun: (id: string) => req<{ ok: boolean }>(`/api/agent/runs/${id}/cancel`, { method: "POST" }),
  publish: () => req<{ ok: boolean; generated: string }>("/api/publish", { method: "POST" }),
};

export const isCovered = (r: ScreenRow) => r.pb != null && r.roe_pct != null;
