"""HTTP API over the ESX pipeline, plus the built React app.

  uvicorn api.server:app --port 8000          (run from the repo root)

Endpoints
  GET  /api/screen                 screen rows (cached extractions only; never calls the model)
  GET  /api/companies/{symbol}     profile, screen row, price history, filings
  GET  /api/system                 Ollama models and GPU load, coverage
  GET  /api/jobs, /api/jobs/{id}   extraction jobs and their logs
  POST /api/jobs                   {"symbols": [...], "backend": "ollama"} re-extract in the background
  POST /api/publish                rewrite data/screen.csv, screen.json, screen.html
  GET  /api/collector              esx_bot.py status: last runs, candle coverage, live run output
  POST /api/collector/run          {"full": false} run esx_bot.py (full = also filings, text, OCR, auto-extract)
  GET  /api/agent, POST /api/agent/ask, GET /api/agent/runs/{id}   analyst agent (agy | opencode | local)
  GET  /api/value, POST /api/value/settings   value lens: intrinsic value, margin of safety, quality
  POST /api/scheduler              {"enabled": true, "auto_extract": true} automatic collection
"""
import json
import re
import subprocess
import sys
import threading
import time
import urllib.request
import uuid
from datetime import datetime, timedelta, timezone
from pathlib import Path
from typing import Optional

from fastapi import FastAPI, HTTPException
from fastapi.responses import FileResponse
from fastapi.staticfiles import StaticFiles
from pydantic import BaseModel

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT))
import esx_fundamentals as fx  # noqa: E402

DATA = fx.DATA
DIST = ROOT / "web" / "dist"
app = FastAPI(title="ESX Equity Screen API")

# ------------------------------------------------------------------ screen cache

_lock = threading.Lock()
_cache = {"at": 0.0, "payload": None}
CACHE_SECONDS = 60


def now_utc():
    return datetime.now(timezone.utc).isoformat(timespec="seconds")


def screen(force=False):
    with _lock:
        if force or not _cache["payload"] or time.time() - _cache["at"] > CACHE_SECONDS:
            rows = fx.build_rows(use_llm=False, log=None)
            for r in rows:
                add_market(r)
            _cache.update(at=time.time(), payload={"generated": now_utc(), "rows": rows})
        return _cache["payload"]


def add_market(row):
    """Day change, 1-month change and a 60-session sparkline from the price history."""
    bars = fx.price_history(row["symbol"])
    closes = [b["close"] for b in bars]
    row["spark"] = closes[-60:]
    row["chg_1d_pct"] = (closes[-1] / closes[-2] - 1) * 100 if len(closes) > 1 and closes[-2] else None
    ref = next((b["close"] for b in reversed(bars[:-1]) if b["date"] <= shift_month(bars[-1]["date"])), None) if bars else None
    row["chg_1m_pct"] = (closes[-1] / ref - 1) * 100 if ref else None


def shift_month(date):
    y, m, d = int(date[:4]), int(date[5:7]), date[8:10]
    y, m = (y - 1, 12) if m == 1 else (y, m - 1)
    return "%04d-%02d-%s" % (y, m, d)


def invalidate():
    with _lock:
        _cache["payload"] = None


def companies():
    return {c["Symbol"].strip().upper(): c for c in fx.read_csv(DATA / "companies.csv")}


@app.get("/api/screen")
def get_screen():
    return screen()


@app.get("/api/companies/{symbol}")
def get_company(symbol: str):
    symbol = symbol.upper()
    comp = companies().get(symbol)
    if not comp:
        raise HTTPException(404, "unknown symbol")
    row = next((r for r in screen()["rows"] if r["symbol"] == symbol), None)

    prices = fx.price_history(symbol)

    filings = [{"category": d["category"], "file": d["file"], "name": Path(d["file"]).name,
                "bytes": fx.num(d["bytes"]), "url": d["url"], "status": d["status"]}
               for d in fx.read_csv(DATA / "documents.csv") if d["symbol"].strip().upper() == symbol]

    profile = {k: (v or "").strip() for k, v in comp.items() if k != "Symbol"}
    return {"symbol": symbol, "profile": profile, "row": row, "prices": prices, "filings": filings}


# ------------------------------------------------------------------ system

def ollama(path):
    try:
        with urllib.request.urlopen(fx.OLLAMA_URL + path, timeout=3) as r:
            return json.loads(r.read())
    except Exception:
        return None


@app.get("/api/system")
def get_system():
    tags, ps = ollama("/api/tags"), ollama("/api/ps")
    rows = screen()["rows"]
    return {
        "ollama": {
            "url": fx.OLLAMA_URL, "online": tags is not None, "model": fx.OLLAMA_MODEL,
            "installed": [{"name": m["name"], "size": m.get("size")} for m in (tags or {}).get("models", [])],
            "loaded": [{"name": m["name"], "size": m.get("size"), "size_vram": m.get("size_vram"),
                        "expires_at": m.get("expires_at")} for m in (ps or {}).get("models", [])],
            "options": fx.OLLAMA_OPTIONS,
        },
        "coverage": {"listed": len(rows), "covered": sum(1 for r in rows if r.get("pb") is not None),
                     "flagged": sum(1 for r in rows if r.get("checks"))},
        "extractor_version": fx.EXTRACTOR_VERSION,
    }


# ------------------------------------------------------------------ jobs

class JobIn(BaseModel):
    symbols: list[str]
    backend: str = "ollama"


JOBS: dict[str, dict] = {}
_job_lock = threading.Lock()  # one extraction at a time: the GPU holds one model


def run_job(job):
    with _job_lock:
        job.update(state="running", started=now_utc())
        try:
            comps, docs, prices = companies(), fx.read_csv(DATA / "documents.csv"), fx.latest_prices()
            for sym in job["symbols"]:
                job["log"].append(f"{sym}: extracting with {job['backend']}…")
                t0 = time.time()
                row = fx.build_row(comps[sym], docs, prices, refresh=True, backend=job["backend"])
                msg = row["status"] or "ok"
                if row.get("checks"):
                    msg += " | review: " + row["checks"]
                job["log"].append(f"{sym}: {msg} ({time.time() - t0:.0f}s)")
                job["done"] += 1
            invalidate()
            job["state"] = "succeeded"
        except Exception as e:
            job["log"].append(f"error: {e}")
            job["state"] = "failed"
        job["finished"] = now_utc()


def new_job(syms, backend, trigger="manual"):
    job = {"id": uuid.uuid4().hex[:8], "symbols": syms, "backend": backend, "trigger": trigger, "state": "queued",
           "created": now_utc(), "started": None, "finished": None, "done": 0, "log": []}
    JOBS[job["id"]] = job
    threading.Thread(target=run_job, args=(job,), daemon=True).start()
    return job


@app.post("/api/jobs")
def create_job(body: JobIn):
    comps = companies()
    syms = [s.upper() for s in body.symbols]
    bad = [s for s in syms if s not in comps]
    if bad or not syms:
        raise HTTPException(400, f"unknown symbols: {bad}" if bad else "no symbols")
    if body.backend not in ("ollama", "anthropic"):
        raise HTTPException(400, "backend must be ollama or anthropic")
    return new_job(syms, body.backend)


@app.get("/api/jobs")
def list_jobs():
    return sorted(JOBS.values(), key=lambda j: j["created"], reverse=True)


@app.get("/api/jobs/{job_id}")
def get_job(job_id: str):
    if job_id not in JOBS:
        raise HTTPException(404, "unknown job")
    return JOBS[job_id]


@app.post("/api/publish")
def publish():
    payload = screen(force=True)
    fx.write_outputs(payload["rows"])
    return {"ok": True, "generated": payload["generated"]}


# ------------------------------------------------------------------ market data collector (esx_bot.py)

class CollectorIn(BaseModel):
    full: bool = False


COLLECTOR = {"state": "idle", "full": False, "trigger": None, "started": None, "finished": None, "output": []}
_collector_lock = threading.Lock()
OCR_PYTHON = ROOT / ".venv-ocr" / "Scripts" / "python.exe"


def collector_steps(full):
    """Prices only, or the whole intake: profiles + new filings, text layer, OCR for scans."""
    steps = [("collect", [sys.executable, str(ROOT / "esx_bot.py")] + (["--full"] if full else []))]
    if full:
        steps.append(("text", [sys.executable, "-I", str(ROOT / "esx_extract.py")]))
        if OCR_PYTHON.exists():
            steps.append(("ocr", [str(OCR_PYTHON), "-I", str(ROOT / "esx_ocr.py")]))
    return steps


def stale_symbols():
    """Companies whose newest usable filing differs from the one their figures came from."""
    docs = fx.read_csv(DATA / "documents.csv")
    out = []
    for sym in companies():
        picked = fx.pick_document(sym, docs)
        if not picked:
            continue
        path = fx.FUND / f"{sym}.json"
        cached = json.loads(path.read_text(encoding="utf-8")) if path.exists() else {}
        if cached.get("sha256") != picked[1] or cached.get("extractor_version") != fx.EXTRACTOR_VERSION:
            out.append(sym)
    return out


def run_collector(full, trigger="manual"):
    """Caller holds _collector_lock; released here."""
    COLLECTOR.update(state="running", full=full, trigger=trigger, started=now_utc(), finished=None, output=[])
    out = COLLECTOR["output"]
    ok = True
    try:
        for name, cmd in collector_steps(full):
            out.append(f"-- {name}: {Path(cmd[1] if cmd[1] != '-I' else cmd[2]).name} {' '.join(cmd[2:])}".rstrip())
            proc = subprocess.Popen(cmd, cwd=ROOT, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                                    text=True, encoding="utf-8", errors="replace")
            for line in proc.stdout:
                out.append(line.rstrip())
                del out[:-400]  # OCR is chatty; keep the tail
            if proc.wait() != 0:
                ok = False
                out.append(f"-- {name} exited {proc.returncode}")
        if full and SCHED["auto_extract"]:
            busy = {s for j in JOBS.values() if j["state"] in ("queued", "running") for s in j["symbols"]}
            stale = [s for s in stale_symbols() if s not in busy]
            out.append(f"-- filings newer than the extracted figures: {' '.join(stale) or 'none'}")
            if stale:
                job = new_job(stale, "ollama", trigger="new filing")
                out.append(f"-- queued extraction job {job['id']}")
    except Exception as e:
        out.append(f"error: {e}")
        ok = False
    COLLECTOR["state"] = "succeeded" if ok else "failed"
    COLLECTOR["finished"] = now_utc()
    invalidate()
    _collector_lock.release()


def start_collector_thread(full, trigger):
    if not _collector_lock.acquire(blocking=False):
        return False
    threading.Thread(target=run_collector, args=(full, trigger), daemon=True).start()
    return True


@app.get("/api/collector")
def get_collector():
    log = (DATA / "bot.log").read_text(encoding="utf-8").splitlines() if (DATA / "bot.log").exists() else []
    runs = [l for l in log if re.match(r"\d{4}-\d\d-\d\dT", l)]
    candles = fx.read_csv(DATA / "prices_candles.csv") if (DATA / "prices_candles.csv").exists() else []
    per_symbol = {}
    for r in candles:
        d = per_symbol.setdefault(r["symbol"], {"symbol": r["symbol"], "bars": 0, "first": r["date"], "last": r["date"]})
        d["bars"] += 1
        d["first"], d["last"] = min(d["first"], r["date"]), max(d["last"], r["date"])
    quotes = fx.read_csv(DATA / "quotes_snapshots.csv") if (DATA / "quotes_snapshots.csv").exists() else []
    return {
        "run": COLLECTOR,
        "last_run": runs[-1][:19] if runs else None,
        "log": log[-40:],
        "candles": {"rows": len(candles), "symbols": sorted(per_symbol.values(), key=lambda d: d["symbol"])},
        "quotes": {"rows": len(quotes), "last": max((q["collected_utc"] for q in quotes), default=None)},
        "schedule": schedule_view(),
    }


@app.post("/api/collector/run")
def start_collector(body: CollectorIn):
    if not start_collector_thread(body.full, "manual"):
        raise HTTPException(409, "collector is already running")
    return {"ok": True}


# ------------------------------------------------------------------ scheduler
# Runs inside the API process: prices every price_every_min minutes during the session
# (Mon-Fri, East Africa Time) and the full intake once a day after the close. A full intake
# that finds a newer filing than the one behind a company's figures queues its extraction,
# so the screen follows new filings without anyone pressing a button.

EAT = timezone(timedelta(hours=3))
SCHED_FILE = DATA / "scheduler.json"
SCHED = {"enabled": True, "auto_extract": True, "price_every_min": 30,
         "session": ["09:00", "16:00"], "nightly_at": "18:00",
         "last_prices": None, "last_nightly": None}
if SCHED_FILE.exists():
    SCHED.update(json.loads(SCHED_FILE.read_text(encoding="utf-8")))


def save_sched():
    SCHED_FILE.write_text(json.dumps(SCHED, indent=2), encoding="utf-8")


def minutes(hhmm):
    h, m = map(int, hhmm.split(":"))
    return h * 60 + m


def at(day, mins):
    return day.replace(hour=mins // 60, minute=mins % 60, second=0, microsecond=0)


def next_prices(now):
    lo, hi = map(minutes, SCHED["session"])
    last = datetime.fromisoformat(SCHED["last_prices"]) if SCHED["last_prices"] else None
    t = max(now, last + timedelta(minutes=SCHED["price_every_min"])) if last else now
    for _ in range(10):  # at most a weekend plus a day of skipping
        m = t.hour * 60 + t.minute
        if t.weekday() < 5 and lo <= m < hi:
            return t
        t = at(t, lo) if t.weekday() < 5 and m < lo else at(t + timedelta(days=1), lo)
    return t


def next_nightly(now):
    t = at(now, minutes(SCHED["nightly_at"]))
    if SCHED["last_nightly"] == now.date().isoformat():
        t += timedelta(days=1)
    return t  # in the past = due now (also catches up if the API was off at nightly_at)


def schedule_view():
    now = datetime.now(EAT)
    return {**SCHED, "next_prices": next_prices(now).isoformat(timespec="minutes"),
            "next_nightly": max(now, next_nightly(now)).isoformat(timespec="minutes")}


def scheduler_loop():
    while True:
        try:
            now = datetime.now(EAT)
            if SCHED["enabled"]:
                if next_nightly(now) <= now and start_collector_thread(True, "nightly"):
                    SCHED["last_nightly"] = now.date().isoformat()
                    SCHED["last_prices"] = now.isoformat(timespec="seconds")  # full run also collects prices
                    save_sched()
                elif next_prices(now) <= now and start_collector_thread(False, "schedule"):
                    SCHED["last_prices"] = now.isoformat(timespec="seconds")
                    save_sched()
        except Exception as e:  # never let the loop die
            print("scheduler:", e, file=sys.stderr)
        time.sleep(20)


@app.on_event("startup")
def start_scheduler():
    threading.Thread(target=scheduler_loop, daemon=True, name="scheduler").start()


class ScheduleIn(BaseModel):
    enabled: Optional[bool] = None
    auto_extract: Optional[bool] = None


@app.post("/api/scheduler")
def set_scheduler(body: ScheduleIn):
    SCHED.update(body.model_dump(exclude_none=True))
    save_sched()
    return schedule_view()


# ------------------------------------------------------------------ analyst agent (api/agent.py)

from . import agent as _agent  # noqa: E402  (needs the helpers above)
app.include_router(_agent.router)
from . import value as _value  # noqa: E402
app.include_router(_value.router)


# ------------------------------------------------------------------ React app

if DIST.exists():
    app.mount("/assets", StaticFiles(directory=DIST / "assets"), name="assets")

    @app.get("/{path:path}", include_in_schema=False)
    def spa(path: str):
        f = DIST / path
        return FileResponse(f if path and f.is_file() else DIST / "index.html")
