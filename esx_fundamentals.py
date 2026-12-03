"""Build a valuation screen for every ESX-listed stock: P/B vs ROE, P/E, dividend yield, NPL.

Works for any stock the scraper finds. New listing = new row in companies.csv + documents.csv;
re-running this script picks it up.

Steps per symbol in data/companies.csv:
  1. Pick the latest full-year financial document (annual report or audited statement;
     interim/half-year filings are skipped). Falls back to the prospectus.
  2. Rebuild its text page by page: native text layer, with empty pages filled from the
     OCR cache (data/ocr/_pages, written by esx_ocr.py).
  3. Keep the pages most likely to hold the statements and the dividend proposal.
  4. Ask Claude to pull a fixed set of figures, each with page + quote as evidence.
     Result cached in data/fundamentals/<SYMBOL>.json, keyed by the document's sha256,
     so re-runs cost nothing until a new filing appears.
  5. Apply manual corrections from data/fundamentals_overrides.csv.
  6. Join with the latest price, compute metrics, run sanity checks.

Outputs: data/screen.csv, data/screen.json (read by api/server.py), data/screen.html

Usage:
  python esx_fundamentals.py                 # extract what is missing, rebuild the screen
  python esx_fundamentals.py --refresh WGBX  # re-extract one symbol
  python esx_fundamentals.py --no-llm        # rebuild the screen from cached extractions only

Step 4 runs on a local Ollama model by default (ESX_OLLAMA_MODEL, default qwen3.5:2b, all
layers on the GPU). --backend anthropic uses Claude instead and needs ANTHROPIC_API_KEY.
Every extracted number is searched for in the filing text; misses are flagged in "checks".
"""
import argparse
import csv
import glob
import json
import os
import re
import sys
from datetime import datetime, timezone
from pathlib import Path

DATA = Path(__file__).resolve().parent / "data"
FUND = DATA / "fundamentals"
OVERRIDES = DATA / "fundamentals_overrides.csv"
MODEL = "claude-opus-5-5"
MAX_PAGES = 16          # pages sent to the model per document
MAX_CHARS = 120_000     # hard cap on text sent per document
EXTRACTOR_VERSION = 1   # bump to invalidate every cached extraction

KEYWORDS = {
    r"statement of financial position|balance sheet": 6,
    r"statement of (profit or loss|comprehensive income)|income statement": 6,
    r"total equity": 4,
    r"profit (for|after tax|for the (year|period))": 3,
    r"earnings per share": 3,
    r"dividend": 3,
    r"share capital|paid[- ]up capital": 2,
    r"non[- ]performing|npl|stage 3": 3,
    r"gross (loans|exposure)": 2,
    r"recommend|propos|appropriation": 2,
    r"par value": 2,
}
SKIP_DOC = re.compile(r"interim|unaudited|review|december|half|six[- ]months|quarter", re.I)


# ---------------------------------------------------------------- helpers

def read_csv(path):
    with open(path, newline="", encoding="utf-8-sig") as f:
        return list(csv.DictReader(f))


def num(text):
    """'6,218,635,000' -> 6218635000.0; '' -> None."""
    if text is None:
        return None
    m = re.search(r"-?[\d,]+(\.\d+)?", str(text))
    return float(m.group(0).replace(",", "")) if m else None


def fiscal_year(name):
    """Best guess of the fiscal year a filename covers (year the FY ends)."""
    m = re.search(r"(20\d\d)[-_ ](20)?(\d\d)(?!\d)", name)
    if m and int(m.group(3)) == (int(m.group(1)) + 1) % 100:
        return int(m.group(1)) + 1                      # 2025-26, 2024-2025, 2022_23
    years = [int(y) for y in re.findall(r"20\d\d", name)]
    return max(years) if years else 0


def doc_pages(rel):
    """Page texts for a document: native text, empty pages filled from the OCR cache."""
    native = (DATA / "text" / rel).with_suffix(".txt")
    if not native.exists():
        return []
    raw = native.read_text(encoding="utf-8")
    pages = re.split(r"(?m)^=== page \d+ ===\n", raw)[1:]
    cache = DATA / "ocr" / "_pages" / Path(rel).with_suffix("")
    for i, text in enumerate(pages):
        if len(text.strip()) >= 30:
            continue
        f = cache / ("p%04d.txt" % (i + 1))
        if f.exists():
            pages[i] = f.read_text(encoding="utf-8").split("\n", 1)[-1]
    return pages


def text_chars(pages):
    return sum(len(p.strip()) for p in pages)


def pick_document(symbol, docs):
    """Latest full-year financial doc with usable text; prospectus as fallback."""
    cands = []
    for d in docs:
        if d["symbol"] != symbol or d["status"] != "ok" or not d["file"].lower().endswith(".pdf"):
            continue
        rel = d["file"].split("documents/", 1)[-1]
        name = Path(rel).name
        if d["category"] == "financials" and SKIP_DOC.search(name):
            continue
        if d["category"] not in ("financials", "prospectus"):
            continue
        pages = doc_pages(rel)
        chars = text_chars(pages)
        if chars < 2000:          # scanned and not OCR'd yet
            continue
        rank = (1 if d["category"] == "financials" else 0, fiscal_year(name), chars)
        cands.append((rank, rel, d["sha256"], pages))
    if not cands:
        return None
    cands.sort(key=lambda c: c[0], reverse=True)
    _, rel, sha, pages = cands[0]
    return rel, sha, pages


def select_pages(pages, keywords=None, max_pages=MAX_PAGES, max_chars=MAX_CHARS):
    keywords = keywords or KEYWORDS
    scored = []
    for i, text in enumerate(pages):
        low = text.lower()
        score = sum(w * min(len(re.findall(p, low)), 3) for p, w in keywords.items())
        # pages full of numbers are statement pages
        score += min(len(re.findall(r"\d{1,3}(?:,\d{3}){2,}", text)), 40) / 4
        if score:
            scored.append((score, i))
    best = [i for _, i in sorted(scored, reverse=True)[:max_pages]]
    keep, total = [], 0
    for i in best:                      # fill by score, then restore page order
        size = len(pages[i].strip()) + 20
        if total + size > max_chars:
            if not keep:                # one oversized page: send its start
                keep.append(i)
            continue
        keep.append(i)
        total += size
    return "".join("=== page %d ===\n%s\n" % (i + 1, pages[i].strip()[:max_chars])
                   for i in sorted(keep))


# ---------------------------------------------------------------- extraction

NUM = {"type": ["number", "null"]}
SCHEMA = {
    "type": "object",
    "additionalProperties": False,
    "required": ["company_type", "fiscal_year_end", "unit_note", "net_profit", "net_profit_prior",
                 "total_equity", "total_equity_prior", "share_capital", "share_capital_prior",
                 "par_value",
                 "dividend_total", "dividend_basis", "eps_reported", "eps_unit",
                 "npl_ratio_pct", "stage3_loans", "gross_loans", "evidence", "notes"],
    "properties": {
        "company_type": {"type": "string", "enum": ["bank", "insurance", "other"]},
        "fiscal_year_end": {"type": "string", "description": "YYYY-MM-DD"},
        "unit_note": {"type": "string", "description": "Units used in the source, e.g. Birr'000"},
        "net_profit": NUM, "net_profit_prior": NUM,
        "total_equity": NUM, "total_equity_prior": NUM,
        "share_capital": NUM, "share_capital_prior": NUM, "par_value": NUM,
        "dividend_total": NUM,
        "dividend_basis": {"type": "string",
                           "enum": ["proposed_from_this_year", "declared_in_this_year",
                                    "none_found"]},
        "eps_reported": NUM,
        "eps_unit": {"type": "string", "enum": ["birr_per_share", "percent_of_par", "none"]},
        "npl_ratio_pct": NUM, "stage3_loans": NUM, "gross_loans": NUM,
        "evidence": {"type": "array", "items": {
            "type": "object", "additionalProperties": False,
            "required": ["field", "page", "quote"],
            "properties": {"field": {"type": "string"}, "page": {"type": "integer"},
                           "quote": {"type": "string"}}}},
        "notes": {"type": "string"},
    },
}

PROMPT_RULES = """- Convert every money amount to whole Birr (multiply if the table is in Birr'000 or \
millions). Record the source unit in unit_note.
- Use the company-only (separate) figures if both consolidated and separate are shown \
and they differ only slightly; say which in notes.
- net_profit: profit after tax for the year. total_equity: total equity at year end.
- share_capital / share_capital_prior: paid-up share capital at this and the previous
year end. par_value: Birr per share.
- dividend_total: total cash dividend the board proposes out of THIS year's profit \
(basis proposed_from_this_year). If no proposal is stated, the dividend declared/paid \
during this year (declared_in_this_year). Otherwise null and none_found. Count \
dividends that are capitalised into new shares as dividends.
- eps_reported: as printed. Ethiopian banks often print EPS as a percent of par \
(e.g. "34.40%"): use eps_unit percent_of_par then.
- Banks only: npl_ratio_pct if the text states it; stage3_loans and gross_loans (gross \
loans and advances to customers, Stage 3 and total) from the credit quality table.
- Use null for anything not in the text. Never estimate.
- evidence: one entry per non-null figure with the page number and a short verbatim quote."""

PROMPT = ("""You are extracting figures from an Ethiopian listed company's financial filing \
({company}, ESX symbol {symbol}). The text below is selected pages; some pages are OCR \
output or two-column layouts with interleaved lines, so read carefully.

Extract figures for the latest full fiscal year in the document (Ethiopian companies \
usually close on 30 June). Rules:
""" + PROMPT_RULES + "\n\n{pages}")


def extract(symbol, company, rel, pages_text):
    import anthropic  # imported here so --no-llm works without the SDK
    client = anthropic.Anthropic()
    resp = client.beta.messages.create(
        model=MODEL,
        max_tokens=16000,
        betas=["server-side-fallback-2026-07-01"],
        fallbacks="default",
        output_config={"effort": "high",
                       "format": {"type": "json_schema", "schema": SCHEMA}},
        messages=[{"role": "user", "content": PROMPT.format(
            company=company, symbol=symbol, pages=pages_text)}],
    )
    if resp.stop_reason == "refusal":
        raise RuntimeError("model declined: %s" % resp.stop_details)
    if resp.stop_reason == "max_tokens":
        raise RuntimeError("output truncated (max_tokens)")
    text = next(b.text for b in resp.content if b.type == "text")
    return json.loads(text)


# ---------------------------------------------------------------- local model (Ollama)

OLLAMA_URL = os.environ.get("OLLAMA_HOST", "http://127.0.0.1:11434").rstrip("/")
if not OLLAMA_URL.startswith("http"):
    OLLAMA_URL = "http://" + OLLAMA_URL
OLLAMA_MODEL = os.environ.get("ESX_OLLAMA_MODEL", "qwen3.5-2b-text")  # qwen3.5:2b-q4_K_M without the vision projector (models/qwen3.5-2b-text.Modelfile)
# num_gpu=99 offloads every layer to the GPU; without it Ollama's memory estimate on a
# 2 GB card often leaves layers in system RAM. num_ctx is kept small so weights + KV cache fit.
OLLAMA_OPTIONS = {"num_ctx": 8192, "num_gpu": 99, "temperature": 0}
SMALL_CHARS = 14_000    # text per call for the local model (~5k tokens of number-heavy text)

# A small model does better with one focused question per call than one big schema.
GROUPS = [
    ("statements",
     ["fiscal_year_end", "unit_note", "net_profit", "net_profit_prior", "total_equity",
      "total_equity_prior", "share_capital", "share_capital_prior", "par_value",
      "eps_reported", "eps_unit"],
     {r"statement of financial position|balance sheet": 8,
      r"statement of (profit or loss|comprehensive income)|income statement": 8,
      r"total equity": 5, r"profit (for|after tax)": 4, r"earnings per share": 3,
      r"share capital": 3},
     "From the statement of financial position and the statement of profit or loss."),
    ("dividend",
     ["dividend_total", "dividend_basis"],
     {r"dividend": 6, r"recommend|propos|appropriation": 5, r"distribut": 3},
     "From the board's dividend proposal, or the dividend paid line in the cash flow or "
     "changes-in-equity statement."),
    ("credit",
     ["npl_ratio_pct", "stage3_loans", "gross_loans"],
     {r"non[- ]performing|npl": 6, r"stage 3": 5, r"gross (loans|exposure)": 4,
      r"credit quality": 4},
     "From the credit quality / loan classification table or the NPL ratio in the text."),
]


def group_schema(fields):
    props = {f: SCHEMA["properties"][f] for f in fields}
    props["evidence"] = SCHEMA["properties"]["evidence"]
    return {"type": "object", "additionalProperties": False,
            "required": list(props), "properties": props}


def ollama_chat(prompt, schema):
    import requests
    r = requests.post(OLLAMA_URL + "/api/chat", timeout=1800, json={
        "model": OLLAMA_MODEL, "stream": False, "think": False, "keep_alive": "10m",
        "format": schema, "options": OLLAMA_OPTIONS,
        "messages": [{"role": "user", "content": prompt}]})
    r.raise_for_status()
    return json.loads(r.json()["message"]["content"])


def extract_local(symbol, company, company_type, pages):
    data = {"company_type": company_type, "evidence": [], "notes": "local model %s" % OLLAMA_MODEL}
    for name, fields, keywords, where in GROUPS:
        if name == "credit" and company_type != "bank":
            data.update({f: None for f in fields})
            continue
        text = select_pages(pages, keywords, max_pages=6, max_chars=SMALL_CHARS)
        rules = "\n".join(line for line in PROMPT_RULES.splitlines()
                          if any(f in line for f in fields) or line.startswith("- Convert")
                          or line.startswith("- Use null"))
        prompt = ("Extract figures from %s (ESX: %s), latest full fiscal year. %s\n"
                  "Rules:\n%s\n- evidence: page number and short exact quote per figure.\n\n%s"
                  % (company, symbol, where, rules, text))
        out = ollama_chat(prompt, group_schema(fields))
        data["evidence"] += out.pop("evidence", [])
        data.update(out)
    return data


def verify_numbers(data, pages):
    """Fields whose value cannot be found in the document text, in any common unit."""
    blob = re.sub(r"(?<=\d)[,\s](?=\d{3}\b)", "", "\n".join(pages))
    bad = []
    for field in ("net_profit", "total_equity", "share_capital", "dividend_total",
                  "stage3_loans", "gross_loans", "npl_ratio_pct", "eps_reported"):
        v = data.get(field)
        if v is None:
            continue
        forms = set()
        for div in (1, 1e3, 1e6, 1e9):
            x = abs(v) / div
            if x >= 1 and abs(x - round(x)) < 1e-6:
                forms.add(str(int(round(x))))
            forms.update({"%.2f" % x, "%.1f" % x})
        if not any(re.search(r"(?<![\d.])" + re.escape(f) + r"(?![\d])", blob) for f in forms):
            bad.append(field)
    return bad


def load_or_extract(symbol, company, docs, refresh, use_llm, backend="ollama", company_type="other"):
    path = FUND / ("%s.json" % symbol)
    picked = pick_document(symbol, docs)
    cached = json.loads(path.read_text(encoding="utf-8")) if path.exists() else None
    if picked is None:
        if cached:
            return cached, "no usable document; using cached extraction"
        return None, "no usable document (scanned filings need esx_ocr.py first)"
    rel, sha, pages = picked
    fresh = (cached and cached.get("sha256") == sha
             and cached.get("extractor_version") == EXTRACTOR_VERSION)
    if cached and (fresh or not use_llm) and not refresh:
        note = "" if fresh else "cached extraction is from an older document"
        return cached, note
    if not use_llm:
        return None, "not extracted yet (run without --no-llm)"
    if backend == "anthropic":
        data, model = extract(symbol, company, rel, select_pages(pages)), MODEL
    else:
        data, model = extract_local(symbol, company, company_type, pages), OLLAMA_MODEL
    data["company_type"] = company_type          # from the ESX profile, not the model
    data["unverified_fields"] = verify_numbers(data, pages)
    data.update({"symbol": symbol, "document": rel, "sha256": sha,
                 "extracted_by": model, "extractor_version": EXTRACTOR_VERSION,
                 "extracted_utc": datetime.now(timezone.utc).isoformat(timespec="seconds")})
    FUND.mkdir(exist_ok=True)
    path.write_text(json.dumps(data, indent=2, ensure_ascii=False), encoding="utf-8")
    return data, "extracted"


def apply_overrides(symbol, data):
    if not OVERRIDES.exists():
        return []
    applied = []
    for row in read_csv(OVERRIDES):
        if row["symbol"].strip().upper() != symbol or not row["field"].strip():
            continue
        field, value = row["field"].strip(), row["value"].strip()
        data[field] = None if value == "" else (num(value) if field in SCHEMA["properties"]
                                                 and SCHEMA["properties"][field] == NUM
                                                 else value)
        applied.append(field)
    return applied


# ---------------------------------------------------------------- prices

def latest_prices():
    """symbol -> (price, date, source). Newest source wins."""
    best = {}

    def offer(sym, price, date, src):
        if price is None:
            return
        if sym not in best or date > best[sym][1]:
            best[sym] = (price, date, src)

    for r in read_csv(DATA / "prices_daily.csv") if (DATA / "prices_daily.csv").exists() else []:
        offer(r["symbol"], num(r["close"]), r["date"], "stockmarket.et close")
    for r in read_csv(DATA / "prices_candles.csv") if (DATA / "prices_candles.csv").exists() else []:
        offer(r["symbol"], num(r["close"]), r["date"], "aksion.et daily candle")
    for f in sorted(glob.glob(str(DATA / "esx_ticker_*.csv"))):
        for r in read_csv(f):
            offer(r["symbol"], num(r["price"]), r["date"], "esx.et ticker")
    if (DATA / "quotes_snapshots.csv").exists():
        for r in read_csv(DATA / "quotes_snapshots.csv"):
            offer(r["symbol"], num(r["price"]), r["collected_utc"][:10] + "T" +
                  r["collected_utc"][11:19], "aksion.et snapshot")
    return best


def price_history(symbol):
    """Daily bars for one symbol, oldest first: [{date, open, high, low, close, source}].

    aksion.et candles (collected by esx_bot.py) give full OHLC and win; stockmarket.et
    closes, esx.et ticker files and intraday snapshots fill days the candles miss.
    """
    bars = {}

    def close_only(date, price, src):
        if price is not None and date not in bars:
            bars[date] = {"date": date, "open": None, "high": None, "low": None,
                          "close": price, "source": src}

    if (DATA / "prices_candles.csv").exists():
        for r in read_csv(DATA / "prices_candles.csv"):
            if r["symbol"] == symbol and num(r["close"]) is not None:
                bars[r["date"]] = {"date": r["date"], "open": num(r["open"]), "high": num(r["high"]),
                                   "low": num(r["low"]), "close": num(r["close"]), "source": "aksion.et"}
    if (DATA / "prices_daily.csv").exists():
        for r in read_csv(DATA / "prices_daily.csv"):
            if r["symbol"] == symbol:
                close_only(r["date"], num(r["close"]), "stockmarket.et")
    for f in sorted(glob.glob(str(DATA / "esx_ticker_*.csv"))):
        for r in read_csv(f):
            if r["symbol"] == symbol:
                close_only(r["date"], num(r["price"]), "esx.et ticker")
    if (DATA / "quotes_snapshots.csv").exists():
        snaps = {}
        for r in read_csv(DATA / "quotes_snapshots.csv"):
            if r["symbol"] == symbol and num(r["price"]) is not None:
                snaps[r["collected_utc"][:10]] = num(r["price"])  # last snapshot of the day
        for d, p in snaps.items():
            close_only(d, p, "aksion.et snapshot")
    return [bars[d] for d in sorted(bars)]


# ---------------------------------------------------------------- metrics

def listed_par(company):
    """Par value from the ESX profile, snapped to a usual par (listed capital may include premium)."""
    cap, shares = num(company.get("Listed Capital")), num(company.get("Listed Shares"))
    if not cap or not shares:
        return None
    raw = cap / shares
    usual = min((1, 10, 50, 100, 500, 1000), key=lambda p: abs(p - raw) / p)
    return usual if abs(usual - raw) / usual < 0.15 else raw


def pct(a, b):
    return None if a is None or not b else 100.0 * a / b


def metrics(company, data, price):
    par = data.get("par_value") or listed_par(company)
    cap = data.get("share_capital")
    shares = cap / par if cap and par else None
    eq, eq0 = data.get("total_equity"), data.get("total_equity_prior")
    profit = data.get("net_profit")
    avg_eq = (eq + eq0) / 2 if eq and eq0 else eq
    bvps = eq / shares if eq and shares else None
    eps = profit / shares if profit is not None and shares else None
    # a dividend paid during the year went to last year's shareholders: use last year's count
    div_cap = cap
    if data.get("dividend_basis") == "declared_in_this_year" and data.get("share_capital_prior"):
        div_cap = data["share_capital_prior"]
    dps = data["dividend_total"] / (div_cap / par) if data.get("dividend_total") and div_cap and par else None
    npl = data.get("npl_ratio_pct")
    npl_src = "reported" if npl is not None else ""
    if npl is None and data.get("stage3_loans") and data.get("gross_loans"):
        npl, npl_src = pct(data["stage3_loans"], data["gross_loans"]), "stage 3 / gross"
    m = {
        "shares": shares, "par": par, "bvps": bvps, "eps": eps, "dps": dps,
        "roe_pct": pct(profit, avg_eq),
        "pb": price / bvps if price and bvps else None,
        "pe": price / eps if price and eps and eps > 0 else None,
        "div_yield_pct": pct(dps, price),
        # paid-during-year dividends came out of last year's profit
        "payout_pct": pct(data.get("dividend_total"),
                          data.get("net_profit_prior")
                          if data.get("dividend_basis") == "declared_in_this_year" else profit),
        "npl_pct": npl, "npl_source": npl_src,
        "mcap": price * shares if price and shares else None,
    }
    if m["roe_pct"] is not None and m["pb"]:
        m["implied_return_pct"] = m["roe_pct"] / m["pb"]   # earnings yield on price
    else:
        m["implied_return_pct"] = None
    return m


def company_type(company):
    nature = (company.get("Nature of Business", "") + " " + company.get("Sub Sector", "")).lower()
    return "bank" if "bank" in nature else "insurance" if "insur" in nature else "other"


def checks(data, m):
    """Sanity checks; any failure means a human should look at the evidence."""
    out = []
    if data.get("unverified_fields"):
        out.append("not found in filing text: " + ", ".join(data["unverified_fields"]))
    eps_r, unit = data.get("eps_reported"), data.get("eps_unit")
    if eps_r and m["eps"] and m["par"]:
        printed = eps_r * m["par"] / 100 if unit == "percent_of_par" else eps_r
        ratio = m["eps"] / printed if printed else 0
        # year-end shares vs weighted-average shares: capital raises explain up to ~40%
        if not 0.55 < ratio < 1.45:
            out.append("EPS mismatch: computed %.1f vs printed %.1f" % (m["eps"], printed))
    if m["roe_pct"] is not None and not -50 < m["roe_pct"] < 80:
        out.append("ROE out of range")
    if data.get("total_equity") and data.get("share_capital") and \
            data["total_equity"] < 0.5 * data["share_capital"]:
        out.append("equity below half of share capital")
    if m["payout_pct"] is not None and m["payout_pct"] > 120:
        out.append("payout above 120%")
    if m["npl_pct"] is not None and not 0 <= m["npl_pct"] < 60:
        out.append("NPL out of range")
    if not data.get("share_capital"):
        out.append("no share capital")
    return out


# ---------------------------------------------------------------- output

COLUMNS = ["symbol", "company", "type", "fiscal_year_end", "price", "price_date", "price_source",
           "pb", "roe_pct", "implied_return_pct", "pe", "div_yield_pct", "dividend_basis",
           "payout_pct", "npl_pct", "npl_source", "bvps", "eps", "dps", "shares", "mcap",
           "net_profit", "total_equity", "document", "extracted_by", "overrides", "checks",
           "status"]


def fmt(v, nd=2):
    if v is None:
        return ""
    if isinstance(v, float):
        return ("%." + str(nd) + "f") % v
    return v


def build_html(rows, generated):
    template = (Path(__file__).resolve().parent / "screen_template.html").read_text(encoding="utf-8")
    payload = json.dumps({"generated": generated, "rows": rows}, ensure_ascii=False)
    return template.replace("/*__DATA__*/null", payload)


def build_row(c, docs, prices, refresh=False, use_llm=True, backend="ollama"):
    """Extract (or load cached) fundamentals for one company and compute its screen row."""
    sym = c["Symbol"].strip().upper()
    try:
        data, status = load_or_extract(sym, c["Company Name"], docs, refresh,
                                       use_llm, backend, company_type(c))
    except Exception as e:  # keep going; one bad filing must not kill the screen
        data, status = None, "extraction failed: %s" % e
    price, pdate, psrc = prices.get(sym, (None, "", ""))
    row = {"symbol": sym, "company": c["Company Name"], "type": company_type(c), "price": price,
           "price_date": pdate, "price_source": psrc, "status": status}
    if data:
        data = dict(data)
        row["overrides"] = ",".join(apply_overrides(sym, data))
        m = metrics(c, data, price)
        row.update(m)
        row.update({k: data.get(k) for k in ("fiscal_year_end", "dividend_basis",
                                             "net_profit", "total_equity", "document",
                                             "extracted_by", "extracted_utc")})
        row["type"] = data.get("company_type") or row["type"]
        row["checks"] = "; ".join(checks(data, m))
        row["evidence"] = data.get("evidence", [])
    return row


def build_rows(refresh=(), use_llm=True, backend="ollama", log=print):
    refresh = {s.upper() for s in refresh}
    companies = read_csv(DATA / "companies.csv")
    docs = read_csv(DATA / "documents.csv")
    prices = latest_prices()
    rows = []
    for c in companies:
        sym = c["Symbol"].strip().upper()
        row = build_row(c, docs, prices, sym in refresh, use_llm, backend)
        rows.append(row)
        if log:
            log("%-6s %s%s" % (sym, row["status"] or "ok",
                                (" | CHECK: " + row["checks"]) if row.get("checks") else ""))
    return rows


def write_outputs(rows):
    with open(DATA / "screen.csv", "w", newline="", encoding="utf-8-sig") as f:
        w = csv.DictWriter(f, COLUMNS, extrasaction="ignore")
        w.writeheader()
        for r in rows:
            w.writerow({k: fmt(r.get(k)) for k in COLUMNS})
    generated = datetime.now(timezone.utc).strftime("%Y-%m-%d %H:%M UTC")
    (DATA / "screen.json").write_text(json.dumps({"generated": generated, "rows": rows},
                                                 ensure_ascii=False, indent=1), encoding="utf-8")
    (DATA / "screen.html").write_text(build_html(rows, generated), encoding="utf-8")


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--refresh", nargs="*", default=[], help="symbols to re-extract")
    ap.add_argument("--no-llm", action="store_true", help="never call the model")
    ap.add_argument("--backend", choices=["ollama", "anthropic"], default="ollama",
                    help="ollama = local model (default); anthropic = Claude API")
    args = ap.parse_args()
    rows = build_rows(args.refresh, not args.no_llm, args.backend)
    write_outputs(rows)
    print("wrote data/screen.csv, data/screen.json, data/screen.html")


if __name__ == "__main__":
    sys.exit(main())
