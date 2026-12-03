import type { CompanyType } from "./api";

export const TYPES: CompanyType[] = ["bank", "insurance", "other"];
export const TYPE_LABEL: Record<CompanyType, string> = { bank: "Banks", insurance: "Insurance", other: "Other" };
export const TYPE_SINGULAR: Record<CompanyType, string> = { bank: "Bank", insurance: "Insurance", other: "Other" };
export const typeColor = (t?: CompanyType | null) => `var(--series-${TYPES.indexOf(t ?? "other") + 1 || 3})`;

const ok = (v: unknown): v is number => typeof v === "number" && Number.isFinite(v);

export function num(v: number | null | undefined, digits = 2, suffix = ""): string {
  if (!ok(v)) return "—";
  return v.toLocaleString("en-US", { minimumFractionDigits: digits, maximumFractionDigits: digits }) + suffix;
}

export const pct = (v: number | null | undefined, digits = 1) => num(v, digits, "%");
export const times = (v: number | null | undefined, digits = 2) => num(v, digits, "×");

export function compact(v: number | null | undefined): string {
  if (!ok(v)) return "—";
  const a = Math.abs(v);
  if (a >= 1e12) return num(v / 1e12, 2) + "T";
  if (a >= 1e9) return num(v / 1e9, 1) + "B";
  if (a >= 1e6) return num(v / 1e6, 0) + "M";
  if (a >= 1e3) return num(v / 1e3, 0) + "K";
  return num(v, 0);
}

export const birr = (v: number | null | undefined) => (ok(v) ? "ETB " + compact(v) : "—");

export function median(values: (number | null | undefined)[]): number | null {
  const s = values.filter(ok).sort((a, b) => a - b);
  if (!s.length) return null;
  const m = s.length >> 1;
  return s.length % 2 ? s[m] : (s[m - 1] + s[m]) / 2;
}

export const BASIS_LABEL: Record<string, string> = {
  proposed_from_this_year: "Proposed from this year's profit",
  declared_in_this_year: "Paid during the year",
  none_found: "None found",
};

export function niceStep(raw: number): number {
  const p = 10 ** Math.floor(Math.log10(raw));
  const n = raw / p;
  return (n < 1.5 ? 1 : n < 3 ? 2 : n < 7 ? 5 : 10) * p;
}

export function ticks(lo: number, hi: number, n: number): number[] {
  const s = niceStep((hi - lo) / n);
  const out: number[] = [];
  for (let v = Math.ceil(lo / s) * s; v <= hi + 1e-9; v += s) out.push(+v.toFixed(6));
  return out;
}

export function since(iso?: string | null): string {
  if (!iso) return "—";
  const t = Date.parse(iso.includes("T") && !/[Z+]/.test(iso.slice(10)) ? iso + "Z" : iso);
  if (Number.isNaN(t)) return iso;
  const s = Math.round((Date.now() - t) / 1000);
  if (s < 60) return "just now";
  if (s < 3600) return `${Math.round(s / 60)} min ago`;
  if (s < 86400) return `${Math.round(s / 3600)} h ago`;
  return `${Math.round(s / 86400)} d ago`;
}

export const bytes = (b?: number | null) =>
  !ok(b) ? "—" : b >= 1e9 ? num(b / 1e9, 2) + " GB" : b >= 1e6 ? num(b / 1e6, 1) + " MB" : num(b / 1e3, 0) + " KB";
