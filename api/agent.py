"""Analyst agent: answers questions about ESX stocks with the app's own data as its only tools.

Backends (picked on the Analyst page, saved in data/agent_settings.json):
  agy       `agy acp`       } over the Agent Client Protocol (JSON-RPC on stdio), run in the
  opencode  `opencode acp`  } sandbox data/agent_work. The API answers every permission request
                              and allows only `python esx.py ...` (the stock tools below).
  local     Ollama native tool calling with the extraction model (runs on the GPU).

Every backend reaches the same TOOLS. CLI agents call them through esx.py, which posts to
/api/agent/tool with the run id, so each call shows up in the run's trace with its output.
"""
from __future__ import annotations

import json
import os
import queue
import re
import shutil
import subprocess
import sys
import threading
import time
import urllib.request
import uuid
from datetime import datetime, timezone
from pathlib import Path
from typing import Any, Callable, Dict, List, Optional

from fastapi import APIRouter, HTTPException
from pydantic import BaseModel

import esx_fundamentals as fx

ROOT = Path(__file__).resolve().parent.parent
DATA = fx.DATA
WORK = DATA / "agent_work"
SETTINGS_FILE = DATA / "agent_settings.json"
TOOL_SCRIPT = ROOT / "api" / "esx_tool.py"
router = APIRouter(prefix="/api/agent")

DEFAULTS = {"backend": "local", "opencode_model": "opencode/deepseek-v4.1-flash-free",
            "local_model": fx.OLLAMA_MODEL}
BACKENDS = ("agy", "opencode", "local")


def now_utc():
    return datetime.now(timezone.utc).isoformat(timespec="seconds")


def load_settings() -> Dict[str, Any]:
    s = dict(DEFAULTS)
    if SETTINGS_FILE.exists():
        s.update(json.loads(SETTINGS_FILE.read_text(encoding="utf-8")))
    return s


def srv():
    from . import server  # late: server imports this module
    return server


# ------------------------------------------------------------------ formatting

def f(v, d=2, suffix=""):
    if v is None or v == "":
        return "n/a"
    try:
        return f"{float(v):,.{d}f}{suffix}"
    except (TypeError, ValueError):
        return str(v)


def birr(v):
    if v in (None, ""):
        return "n/a"
    v = float(v)
    for unit, div in (("bn", 1e9), ("m", 1e6)):
        if abs(v) >= div:
            return f"ETB {v / div:,.2f}{unit}"
    return f"ETB {v:,.0f}"


def table(rows: List[List[str]], head: List[str]) -> str:
    cells = [head] + rows
    w = [max(len(str(r[i])) for r in cells) for i in range(len(head))]
    line = lambda r: "  ".join(str(c).ljust(w[i]) for i, c in enumerate(r)).rstrip()
    return "\n".join([line(head), line(["-" * x for x in w])] + [line(r) for r in rows])


def status(r):
    if r.get("pb") is None:
        return "PENDING"
    return "REVIEW" if r.get("checks") else "OK"


def rows():
    return srv().screen()["rows"]


def row_of(symbol):
    symbol = symbol.upper().strip()
    r = next((r for r in rows() if r["symbol"] == symbol), None)
    if not r:
        raise ToolError(f"unknown symbol {symbol}. Listed: {' '.join(x['symbol'] for x in rows())}")
    return r


class ToolError(Exception):
    pass


# ------------------------------------------------------------------ tools

SORTS = {"implied": "implied_return_pct", "pb": "pb", "roe": "roe_pct", "yield": "div_yield_pct",
         "pe": "pe", "npl": "npl_pct", "mcap": "mcap", "chg1d": "chg_1d_pct", "chg1m": "chg_1m_pct"}
ASC = {"pb", "pe", "npl"}


def screen_lines(rs):
    return table([[r["symbol"], r["type"], f(r["price"]), f(r.get("chg_1d_pct"), 2, "%"), f(r.get("pb")) + "x",
                   f(r.get("roe_pct"), 1, "%"), f(r.get("implied_return_pct"), 1, "%"), f(r.get("pe"), 1) + "x",
                   f(r.get("div_yield_pct"), 1, "%"), f(r.get("npl_pct"), 2, "%"), birr(r.get("mcap")), status(r)]
                  for r in rs],
                 ["SYM", "TYPE", "PRICE", "1D", "P/B", "ROE", "ROE/PB", "P/E", "YIELD", "NPL", "MCAP", "STATUS"])


def t_screen(sort="implied", type=None):
    key = SORTS.get(sort or "implied")
    if not key:
        raise ToolError(f"sort must be one of {', '.join(SORTS)}")
    rs = [r for r in rows() if not type or r["type"] == type]
    have = [r for r in rs if r.get(key) is not None]
    have.sort(key=lambda r: r[key], reverse=(sort or "implied") not in ASC)
    rs = have + [r for r in rs if r.get(key) is None]
    return (f"ESX screen, {len(rs)} stocks, sorted by {sort or 'implied'}. Prices ETB. ROE/PB = implied return "
            "(ROE divided by P/B). PENDING = no audited figures extracted yet.\n" + screen_lines(rs))


def t_stock(symbol):
    r = row_of(symbol)
    comp = srv().companies().get(r["symbol"], {})
    out = [f"{r['symbol']} - {r['company']} ({r['type']}) - status {status(r)}",
           f"price ETB {f(r['price'])} ({r.get('price_source')}, {r.get('price_date')})  "
           f"1D {f(r.get('chg_1d_pct'), 2, '%')}  1M {f(r.get('chg_1m_pct'), 2, '%')}"]
    if r.get("pb") is not None:
        out += [f"fiscal year end {r.get('fiscal_year_end')}  source {r.get('document')}",
                f"P/B {f(r['pb'])}x  BVPS {f(r.get('bvps'))}  ROE {f(r.get('roe_pct'), 1, '%')}  "
                f"ROE/PB {f(r.get('implied_return_pct'), 1, '%')}",
                f"P/E {f(r.get('pe'), 1)}x  EPS {f(r.get('eps'))}  DPS {f(r.get('dps'))}  "
                f"yield {f(r.get('div_yield_pct'), 1, '%')}  payout {f(r.get('payout_pct'), 0, '%')}",
                f"NPL {f(r.get('npl_pct'), 2, '%')} ({r.get('npl_source') or 'n/a'})",
                f"net profit {birr(r.get('net_profit'))}  equity {birr(r.get('total_equity'))}  "
                f"mcap {birr(r.get('mcap'))}  shares {f(r.get('shares'), 0)}",
                f"extracted by {r.get('extracted_by')} at {r.get('extracted_utc')}"]
    else:
        out.append(f"no audited figures: {r.get('status') or 'not extracted'}")
    if r.get("checks"):
        out.append(f"FAILED SANITY CHECKS (treat these figures with care): {r['checks']}")
    for k in ("Sub Sector", "Date Listed", "Number of Shareholders", "Auditor"):
        if (comp.get(k) or "").strip():
            out.append(f"{k}: {comp[k].strip()}")
    return "\n".join(out)


def t_prices(symbol, days=30):
    sym = row_of(symbol)["symbol"]
    bars = fx.price_history(sym)
    if not bars:
        return f"{sym}: no price history"
    days = max(2, min(int(days or 30), 400))
    recent = bars[-days:]
    closes = [b["close"] for b in recent]
    first, last = recent[0], recent[-1]
    chg = (last["close"] / first["close"] - 1) * 100 if first["close"] else None
    head = (f"{sym}: {len(bars)} sessions on file ({bars[0]['date']} to {bars[-1]['date']}). "
            f"Last {len(recent)}: close {f(first['close'])} -> {f(last['close'])} ({f(chg, 2, '%')}), "
            f"low {f(min(closes))}, high {f(max(closes))}.")
    return head + "\n" + table([[b["date"], f(b.get("open")), f(b.get("high")), f(b.get("low")), f(b["close"])]
                                for b in recent[-15:]], ["DATE", "OPEN", "HIGH", "LOW", "CLOSE"])


def t_compare(symbols):
    if isinstance(symbols, str):
        symbols = re.split(r"[\s,]+", symbols)
    rs = [row_of(s) for s in symbols if s]
    if len(rs) < 2:
        raise ToolError("give at least two symbols")
    return screen_lines(rs)


def t_filter(max_pb=None, min_roe=None, min_yield=None, max_npl=None, type=None):
    def ok(r):
        if r.get("pb") is None:
            return False
        tests = [(max_pb, lambda v: r["pb"] <= v), (min_roe, lambda v: (r.get("roe_pct") or -1e9) >= v),
                 (min_yield, lambda v: (r.get("div_yield_pct") or -1e9) >= v),
                 (max_npl, lambda v: r.get("npl_pct") is not None and r["npl_pct"] <= v)]
        return all(t(float(v)) for v, t in tests if v not in (None, "")) and (not type or r["type"] == type)
    rs = sorted([r for r in rows() if ok(r)], key=lambda r: -(r.get("implied_return_pct") or 0))
    crit = ", ".join(f"{k}={v}" for k, v in dict(max_pb=max_pb, min_roe=min_roe, min_yield=min_yield,
                                                    max_npl=max_npl, type=type).items() if v not in (None, ""))
    if not rs:
        return f"no covered stock matches {crit or 'the filter'}"
    return f"{len(rs)} match {crit or 'no filter'} (covered stocks only):\n" + screen_lines(rs)


def t_evidence(symbol, field=None):
    r = row_of(symbol)
    ev = [e for e in (r.get("evidence") or []) if not field or field.lower() in e["field"].lower()]
    if not ev:
        return f"{r['symbol']}: no source quotes{' for ' + field if field else ''}"
    return (f"{r['symbol']} source quotes from {r.get('document')}:\n" +
            "\n".join(f"- {e['field']} (p.{e.get('page') or '?'}): {e.get('quote')}" for e in ev))


def t_filings(symbol):
    d = srv().get_company(row_of(symbol)["symbol"])
    used = (d["row"] or {}).get("document")
    return "\n".join([f"{d['symbol']} filings ({len(d['filings'])}):"] +
                     [f"- [{x['category']}] {x['name']}{'  <- used for figures' if used and x['file'].endswith(used) else ''}"
                      for x in d["filings"]]) if d["filings"] else f"{d['symbol']}: no filings downloaded"


def t_extract(symbols):
    if isinstance(symbols, str):
        symbols = re.split(r"[\s,]+", symbols)
    syms = [row_of(s)["symbol"] for s in symbols if s]
    job = srv().new_job(syms, "ollama", trigger="analyst")
    return f"queued extraction job {job['id']} for {' '.join(syms)} on the local model; check with `jobs`"


def t_collect():
    ok = srv().start_collector_thread(False, "analyst")
    return "price collection started (esx_bot.py)" if ok else "collector is already running"


def t_jobs():
    jobs = srv().list_jobs()[:5]
    c = srv().COLLECTOR
    out = [f"collector: {c['state']} (started {c.get('started')})"]
    out += [f"job {j['id']} {j['state']} {j['done']}/{len(j['symbols'])} {' '.join(j['symbols'])}: "
            f"{(j['log'] or [''])[-1]}" for j in jobs]
    return "\n".join(out) if jobs else out[0] + "\nno extraction jobs"


def t_value(symbol=None):
    from . import value
    res = value.screen_value(rows())
    st = res["settings"]
    head = (f"Value lens: required return {st['required_return_pct']:g}%, growth {st['growth_pct']:g}% "
            f"(capped at ROE x retention), margin of safety {st['margin_of_safety_pct']:g}%, bank NPL ceiling "
            f"{st['max_npl_pct']:g}%. Value = median of Graham number, justified P/B and dividend discount.")
    items = res["items"]
    if symbol:
        x = next((i for i in items if i["symbol"] == row_of(symbol)["symbol"]), None)
        if x["value"] is None:
            return f"{x['symbol']}: {x['reason']}"
        lines = [head, f"{x['symbol']} {x['verdict'].upper()}: price {f(x['price'])}, value {f(x['value'])} "
                       f"(range {f(x['value_low'])}-{f(x['value_high'])}), margin of safety {f(x['mos_pct'], 1, '%')}, "
                       f"buy below {f(x['buy_below'])}, growth used {f(x['growth_used_pct'], 1, '%')}"]
        lines += [f"- {m['label']}: {f(m['value'])} = {m['math']}" for m in x["methods"]]
        lines += [f"- check {'PASS' if c['pass'] else 'n/a' if c['pass'] is None else 'FAIL'}: {c['label']} ({c['detail']})"
                  for c in x["checks"]]
        lines += [f"- warning: {w}" for w in x["flags"]]
        return "\n".join(lines)
    return head + "\n" + table(
        [[x["symbol"], x["verdict"], f(x["price"]), f(x["value"]), f(x["mos_pct"], 1, "%"), f(x["buy_below"]),
          f"{x.get('quality_passed', '-')}/{x.get('quality_total', '-')}", "; ".join(x["flags"])[:70] or "-"]
         for x in items],
        ["SYM", "VERDICT", "PRICE", "VALUE", "MOS", "BUY<", "QUALITY", "WARNINGS"])


S = {"type": "string"}
N = {"type": "number"}
SYMS = {"type": "array", "items": S, "description": "ticker symbols, e.g. [\"WGBX\", \"BOAX\"]"}
TYPE = {"type": "string", "enum": ["bank", "insurance", "telecom", "other"]}

TOOLS: Dict[str, Dict[str, Any]] = {
    "screen": dict(fn=t_screen, args="[--sort implied|pb|roe|yield|pe|npl|mcap|chg1d|chg1m] [--type bank|insurance]",
                   desc="All listed stocks with price, P/B, ROE, ROE/PB, P/E, yield, NPL, market cap and status.",
                   params={"sort": {**S, "enum": list(SORTS)}, "type": TYPE}, required=[]),
    "stock": dict(fn=t_stock, args="SYMBOL", desc="Everything known about one stock: figures, source filing, checks, profile.",
                  params={"symbol": S}, required=["symbol"]),
    "prices": dict(fn=t_prices, args="SYMBOL [--days N]", desc="Daily price history: change, range and the latest bars.",
                   params={"symbol": S, "days": N}, required=["symbol"]),
    "compare": dict(fn=t_compare, args="SYMBOL SYMBOL [...]", desc="Side-by-side screen metrics for two or more stocks.",
                    params={"symbols": SYMS}, required=["symbols"]),
    "filter": dict(fn=t_filter, args="[--max_pb X] [--min_roe PCT] [--min_yield PCT] [--max_npl PCT] [--type T]",
                   desc="Covered stocks meeting numeric thresholds (percentages as numbers, e.g. 15 for 15%).",
                   params={"max_pb": N, "min_roe": N, "min_yield": N, "max_npl": N, "type": TYPE}, required=[]),
    "evidence": dict(fn=t_evidence, args="SYMBOL [--field NAME]",
                     desc="The page and quote in the filing behind each extracted figure.",
                     params={"symbol": S, "field": S}, required=["symbol"]),
    "filings": dict(fn=t_filings, args="SYMBOL", desc="Downloaded filings for a stock and which one the figures use.",
                    params={"symbol": S}, required=["symbol"]),
    "value": dict(fn=t_value, args="[SYMBOL]",
                  desc="Value-investing lens: intrinsic value, margin of safety, buy-below price, quality checks and value-trap warnings.",
                  params={"symbol": S}, required=[]),
    "extract": dict(fn=t_extract, args="SYMBOL [...]",
                    desc="Queue re-extraction of figures from the latest filing (local model, takes minutes).",
                    params={"symbols": SYMS}, required=["symbols"]),
    "collect": dict(fn=t_collect, args="", desc="Start a price collection run now (esx_bot.py).", params={}, required=[]),
    "jobs": dict(fn=t_jobs, args="", desc="Status of the price collector and recent extraction jobs.", params={}, required=[]),
}
LIST_PARAMS = {"symbols"}


def parse_argv(name, argv: List[str]) -> Dict[str, Any]:
    """`python esx.py prices WGBX --days 60` -> {"symbol": "WGBX", "days": "60"}."""
    spec = TOOLS[name]
    out, pos, it = {}, [], iter(argv)
    for a in it:
        if a.startswith("--"):
            k, _, v = a[2:].partition("=")
            out[k.replace("-", "_")] = v if v else next(it, "")
        else:
            pos.append(a)
    order = spec["required"] + [k for k in spec["params"] if k not in spec["required"]]
    for k in order:
        if not pos:
            break
        if k in out:
            continue
        if k in LIST_PARAMS:
            out[k], pos = pos, []
        else:
            out[k] = pos.pop(0)
    return out


def run_tool(name: str, args: Dict[str, Any], run_id: Optional[str] = None) -> str:
    t0 = time.time()
    if name not in TOOLS:
        text, ok = f"unknown tool {name}. Tools: {', '.join(TOOLS)}", False
    else:
        spec = TOOLS[name]
        args = {k: v for k, v in (args or {}).items() if k in spec["params"] and v not in (None, "")}
        missing = [k for k in spec["required"] if k not in args]
        try:
            if missing:
                raise ToolError(f"missing {', '.join(missing)}. Usage: {name} {spec['args']}")
            text, ok = spec["fn"](**args), True
        except ToolError as e:
            text, ok = f"error: {e}", False
        except Exception as e:
            text, ok = f"error: {type(e).__name__}: {e}", False
    run = RUNS.get(run_id or "")
    if run is not None:
        run["events"].append({"type": "tool", "name": name, "args": args, "ok": ok, "output": text[:4000],
                              "ms": int((time.time() - t0) * 1000)})
    return text


# ------------------------------------------------------------------ prompts

SYSTEM = """You are the analyst inside ESX Equity Research, a screener for the Ethiopian Securities Exchange.
Answer with figures from the tools only: never estimate or recall a number yourself.
Prices are in Ethiopian birr (ETB). ROE/PB is the implied return (ROE divided by price-to-book).
Status REVIEW means a figure failed a sanity check: say so and suggest checking `evidence`.
PENDING means no audited figures were extracted yet; `extract` can queue that.
Be concise: lead with the answer, then the few numbers that support it, then caveats.
For value questions use `value`: it applies the user's own assumptions (required return, growth, margin of safety).
You describe and compare the data; you do not tell the user to buy or sell."""


def tool_doc():
    return "\n".join(f"  python esx.py {n} {t['args']}".rstrip().ljust(72) + f" {t['desc']}" for n, t in TOOLS.items())


AGENTS_MD = """# ESX analyst sandbox

{system}

Your only tool is this shell command (prints plain text):

{tools}

Rules:
- Run ONE `python esx.py ...` command per shell call. No chaining, no pipes, no other programs,
  no file reads or edits, no web: the app refuses them.
- Symbols are ESX tickers (run `python esx.py screen` to see them all).
"""


def transcript(history: List[Dict[str, str]], question: str) -> str:
    past = "\n\n".join(f"{'User' if m['role'] == 'user' else 'You'}: {m['content']}" for m in history[-8:])
    return (f"Conversation so far:\n{past}\n\nUser: {question}" if past else question)


# ------------------------------------------------------------------ sandbox for CLI agents

OPENCODE_TOOLS = ("edit", "read", "glob", "grep", "list", "task", "external_directory", "webfetch",
                  "websearch", "bash", "todowrite", "skill", "codesearch", "lsp")
ALLOWED = re.compile(r"^\s*(python3?|py)(\.exe)?\s+esx\.py(\s|$)")
SHELL_META = re.compile(r"[;&|<>`$%^\r\n(){}]|\.\.")


def command_ok(command: str) -> bool:
    return bool(ALLOWED.match(command)) and not SHELL_META.search(command)


def ensure_sandbox(settings):
    WORK.mkdir(parents=True, exist_ok=True)
    (WORK / "esx.py").write_text(
        '"""ESX stock tools. Run: python esx.py (no args) for help."""\n'
        "import runpy, sys\n"
        f"sys.argv[0] = {str(TOOL_SCRIPT)!r}\n"
        f"runpy.run_path({str(TOOL_SCRIPT)!r}, run_name='__main__')\n", encoding="utf-8")
    (WORK / "AGENTS.md").write_text(AGENTS_MD.format(system=SYSTEM, tools=tool_doc()), encoding="utf-8")
    (WORK / "opencode.json").write_text(json.dumps({
        "$schema": "https://opencode.ai/config.json", "model": settings["opencode_model"],
        "permission": {k: "ask" for k in OPENCODE_TOOLS}}, indent=2), encoding="utf-8")


def which(name):
    return shutil.which(name) or shutil.which(name + ".cmd") or shutil.which(name + ".exe")


class AgentError(RuntimeError):
    pass


class Acp:
    """Minimal ACP client (same as gambit's): initialize, session, prompt, answer permissions."""

    def __init__(self, args, env, run):
        self.run = run
        self.p = subprocess.Popen(args, cwd=str(WORK), stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                                  stderr=subprocess.DEVNULL, encoding="utf-8", errors="replace", bufsize=1,
                                  env=env, creationflags=getattr(subprocess, "CREATE_NO_WINDOW", 0))
        self.next_id = 0
        self.lines: "queue.Queue[Optional[str]]" = queue.Queue()
        threading.Thread(target=self._read, daemon=True).start()
        self.text: List[str] = []

    def _read(self):
        for line in self.p.stdout:
            self.lines.put(line)
        self.lines.put(None)

    def _send(self, obj):
        self.p.stdin.write(json.dumps(obj) + "\n")
        self.p.stdin.flush()

    def request(self, method, params, deadline):
        self.next_id += 1
        rid = self.next_id
        self._send({"jsonrpc": "2.0", "id": rid, "method": method, "params": params})
        while True:
            left = deadline - time.time()
            if left <= 0 or self.run.get("cancel"):
                raise AgentError("cancelled" if self.run.get("cancel") else "timed out")
            try:
                line = self.lines.get(timeout=min(left, 1.0))
            except queue.Empty:
                continue
            if line is None:
                raise AgentError("agent exited")
            try:
                msg = json.loads(line)
            except ValueError:
                continue
            if msg.get("id") == rid and "method" not in msg:
                if "error" in msg:
                    raise AgentError(str(msg["error"].get("message")))
                return msg.get("result") or {}
            self._handle(msg)

    def _handle(self, msg):
        method, params = msg.get("method"), msg.get("params") or {}
        if method == "session/update":
            up = params.get("update") or {}
            if up.get("sessionUpdate") == "agent_message_chunk":
                c = up.get("content") or {}
                if c.get("type") == "text":
                    self.text.append(c.get("text", ""))
                    self.run["answer"] = "".join(self.text)
        elif method == "session/request_permission":
            call = params.get("toolCall") or {}
            raw = call.get("rawInput") or {}
            command = raw.get("command") or raw.get("CommandLine") or raw.get("cmd") or ""
            if isinstance(command, list):
                command = " ".join(map(str, command))
            ok = bool(command) and command_ok(str(command))
            if not ok:
                self.run["events"].append({"type": "denied", "kind": call.get("kind"),
                                           "command": str(command or call.get("title") or "")[:300]})
            options = params.get("options") or []
            want = "allow_once" if ok else "reject_once"
            choice = next((o for o in options if o.get("kind") == want), None)
            if choice is None and not ok:
                choice = next((o for o in options if str(o.get("kind", "")).startswith("reject")), None)
            outcome = {"outcome": "selected", "optionId": choice["optionId"]} if choice else {"outcome": "cancelled"}
            self._send({"jsonrpc": "2.0", "id": msg.get("id"), "result": {"outcome": outcome}})
        elif "id" in msg and method:
            self._send({"jsonrpc": "2.0", "id": msg["id"], "error": {"code": -32601, "message": "not supported"}})

    def close(self):
        try:
            self.p.kill()
        except Exception:
            pass


ACP_ARGS = {"agy": ["acp", "--disable-telemetry"], "opencode": ["acp"]}


def run_acp(run, backend, prompt, timeout=300):
    exe = which(backend)
    if not exe:
        raise AgentError(f"{backend} is not installed")
    ensure_sandbox(load_settings())
    env = {**os.environ, "ESX_RUN_ID": run["id"], "ESX_API": "http://127.0.0.1:%s" % os.environ.get("ESX_PORT", "8000")}
    deadline = time.time() + timeout
    acp = Acp([exe, *ACP_ARGS[backend]], env, run)
    try:
        acp.request("initialize", {"protocolVersion": 1, "clientCapabilities": {
            "fs": {"readTextFile": False, "writeTextFile": False}, "terminal": False}}, deadline)
        sess = acp.request("session/new", {"cwd": str(WORK), "mcpServers": []}, deadline)
        text = prompt
        for _ in range(3):
            denied = sum(e["type"] == "denied" for e in run["events"])
            acp.request("session/prompt", {"sessionId": sess["sessionId"],
                                           "prompt": [{"type": "text", "text": text}]}, deadline)
            if "".join(acp.text).strip() or sum(e["type"] == "denied" for e in run["events"]) == denied:
                break
            last = next(e for e in reversed(run["events"]) if e["type"] == "denied")
            text = (f"The app refused: {last['command'][:200]}\nOnly single `python esx.py ...` calls are allowed. "
                    "Continue the original question from where you stopped.")
        answer = "".join(acp.text).strip()
        if not answer:
            raise AgentError(f"{backend} gave no answer")
        return answer
    finally:
        acp.close()


# ------------------------------------------------------------------ local (Ollama tool calling)

def ollama_tools():
    return [{"type": "function", "function": {
        "name": n, "description": t["desc"],
        "parameters": {"type": "object", "properties": t["params"], "required": t["required"]}}}
        for n, t in TOOLS.items()]


def ollama_chat(model, messages, timeout=300):
    body = {"model": model, "messages": messages, "tools": ollama_tools(), "stream": False, "think": False,
            "options": {**fx.OLLAMA_OPTIONS, "temperature": 0.2}}
    req = urllib.request.Request(fx.OLLAMA_URL + "/api/chat", json.dumps(body).encode(),
                                 {"Content-Type": "application/json"})
    with urllib.request.urlopen(req, timeout=timeout) as r:
        return json.loads(r.read())["message"]


def run_local(run, history, question, max_steps=8):
    model = load_settings()["local_model"]
    msgs = [{"role": "system", "content": SYSTEM + "\nCall a tool whenever the answer needs data."}]
    msgs += [{"role": m["role"], "content": m["content"]} for m in history[-8:]]
    msgs.append({"role": "user", "content": question})
    for _ in range(max_steps):
        if run.get("cancel"):
            raise AgentError("cancelled")
        msg = ollama_chat(model, msgs)
        calls = msg.get("tool_calls") or []
        msgs.append({k: v for k, v in msg.items() if k in ("role", "content", "tool_calls")})
        if not calls:
            return (msg.get("content") or "").strip() or "(no answer)"
        for c in calls:
            fn = c.get("function") or {}
            args = fn.get("arguments") or {}
            if isinstance(args, str):
                try:
                    args = json.loads(args)
                except ValueError:
                    args = {}
            out = run_tool(fn.get("name", ""), args, run["id"])
            msgs.append({"role": "tool", "tool_name": fn.get("name", ""), "content": out})
    msgs.append({"role": "user", "content": "Answer now from the tool results above, without more tool calls."})
    return (ollama_chat(model, msgs).get("content") or "").strip()


# ------------------------------------------------------------------ runs

RUNS: Dict[str, Dict[str, Any]] = {}
_local_lock = threading.Lock()  # one local run at a time: the model shares the GPU with extraction


class _NoLock:
    def __enter__(self):
        return self

    def __exit__(self, *a):
        return False


def execute(run, history):
    with _local_lock if run["backend"] == "local" else _NoLock():
        run.update(state="running", started=now_utc())
        t0 = time.time()
        try:
            if run["backend"] == "local":
                run["answer"] = run_local(run, history, run["question"])
            else:
                run["answer"] = run_acp(run, run["backend"], transcript(history, run["question"]))
            run["state"] = "succeeded"
        except Exception as e:
            run["error"] = f"{run['backend']}: {e}"
            run["state"] = "cancelled" if run.get("cancel") else "failed"
        run["seconds"] = round(time.time() - t0, 1)
        run["finished"] = now_utc()


class AskIn(BaseModel):
    question: str
    history: List[Dict[str, str]] = []
    backend: Optional[str] = None


class SettingsIn(BaseModel):
    backend: Optional[str] = None
    opencode_model: Optional[str] = None
    local_model: Optional[str] = None


_models_cache: Dict[str, Any] = {"at": 0, "opencode": []}


def opencode_models():
    if time.time() - _models_cache["at"] > 600 and which("opencode"):
        try:
            out = subprocess.run([which("opencode"), "models"], capture_output=True, text=True, timeout=60,
                                 encoding="utf-8", errors="replace").stdout
            _models_cache.update(at=time.time(), opencode=[l.strip() for l in out.splitlines() if "/" in l])
        except Exception:
            pass
    return _models_cache["opencode"]


@router.get("")
def status_():
    s = load_settings()
    tags = srv().ollama("/api/tags") or {}
    return {
        "settings": s,
        "backends": {
            "agy": {"installed": bool(which("agy")), "label": "Antigravity", "note": "agy acp, uses the model set in agy"},
            "opencode": {"installed": bool(which("opencode")), "label": "OpenCode", "models": opencode_models()},
            "local": {"installed": bool(tags), "label": "Local", "models": [m["name"] for m in tags.get("models", [])
                                                                            if "embed" not in m["name"] and "bge" not in m["name"]]},
        },
        "tools": [{"name": n, "args": t["args"], "desc": t["desc"]} for n, t in TOOLS.items()],
    }


@router.post("/settings")
def set_settings(body: SettingsIn):
    s = load_settings()
    upd = body.model_dump(exclude_none=True)
    if upd.get("backend") and upd["backend"] not in BACKENDS:
        raise HTTPException(400, f"backend must be one of {BACKENDS}")
    s.update(upd)
    SETTINGS_FILE.write_text(json.dumps(s, indent=2), encoding="utf-8")
    return s


@router.post("/ask")
def ask(body: AskIn):
    backend = body.backend or load_settings()["backend"]
    if backend not in BACKENDS:
        raise HTTPException(400, f"backend must be one of {BACKENDS}")
    if not body.question.strip():
        raise HTTPException(400, "empty question")
    s = load_settings()
    model = {"local": s["local_model"], "opencode": s["opencode_model"]}.get(backend, "agy default")
    run = {"id": uuid.uuid4().hex[:8], "backend": backend, "model": model, "question": body.question.strip(),
           "state": "queued", "created": now_utc(), "started": None, "finished": None,
           "events": [], "answer": "", "error": None, "seconds": None}
    RUNS[run["id"]] = run
    threading.Thread(target=execute, args=(run, body.history), daemon=True).start()
    return run


@router.get("/runs/{run_id}")
def get_run(run_id: str):
    if run_id not in RUNS:
        raise HTTPException(404, "unknown run")
    return RUNS[run_id]


@router.post("/runs/{run_id}/cancel")
def cancel_run(run_id: str):
    if run_id not in RUNS:
        raise HTTPException(404, "unknown run")
    RUNS[run_id]["cancel"] = True
    return {"ok": True}


class ToolIn(BaseModel):
    name: str
    argv: List[str] = []
    run_id: Optional[str] = None


@router.post("/tool")
def tool(body: ToolIn):
    """Called by esx.py inside the CLI agent's sandbox."""
    if body.name not in TOOLS:
        return {"text": f"unknown tool {body.name}.\n\nTools:\n{tool_doc()}"}
    return {"text": run_tool(body.name, parse_argv(body.name, body.argv), body.run_id)}
