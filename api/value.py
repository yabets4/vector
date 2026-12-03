"""Value investing lens over the screen: intrinsic value, margin of safety, quality and value-trap checks.

Three textbook valuations, each from one year of audited figures:
  Graham number      sqrt(22.5 x EPS x BVPS)                 (P/E 15 x P/B 1.5 ceiling)
  Justified P/B      BVPS x (ROE - g) / (r - g)              (residual income, constant growth)
  Dividend discount  DPS x (1 + g) / (r - g)                 (Gordon growth)
Intrinsic value = median of the methods that apply. Margin of safety = 1 - price / value.
Growth g is capped at the sustainable rate ROE x (1 - payout): a company cannot grow book faster
than it retains earnings without raising capital.

The assumptions (required return r, growth g, margin of safety, NPL ceiling) are the user's,
saved in data/value_settings.json. This is a screen, not advice: it ranks what the numbers say.
"""
from __future__ import annotations

import json
import math
from statistics import median
from typing import Any, Dict, List, Optional

from fastapi import APIRouter, HTTPException
from pydantic import BaseModel

import esx_fundamentals as fx

SETTINGS_FILE = fx.DATA / "value_settings.json"
DEFAULTS = {
    "required_return_pct": 25.0,   # cost of equity in ETB terms; T-bills plus an equity premium
    "growth_pct": 10.0,            # long-run nominal growth of book value and dividends
    "margin_of_safety_pct": 30.0,  # discount to intrinsic value before something counts as an opportunity
    "max_npl_pct": 5.0,            # banks above this fail the asset-quality check
}
router = APIRouter(prefix="/api/value")


def load_settings() -> Dict[str, float]:
    s = dict(DEFAULTS)
    if SETTINGS_FILE.exists():
        s.update(json.loads(SETTINGS_FILE.read_text(encoding="utf-8")))
    return s


def num(v) -> Optional[float]:
    try:
        v = float(v)
        return v if math.isfinite(v) else None
    except (TypeError, ValueError):
        return None


def assess(row: Dict[str, Any], s: Dict[str, float]) -> Dict[str, Any]:
    r, g_in = s["required_return_pct"] / 100, s["growth_pct"] / 100
    mos_req = s["margin_of_safety_pct"] / 100
    price, bvps, eps, dps = (num(row.get(k)) for k in ("price", "bvps", "eps", "dps"))
    roe = num(row.get("roe_pct"))
    roe = roe / 100 if roe is not None else None
    payout = num(row.get("payout_pct"))
    payout = payout / 100 if payout is not None else None
    out: Dict[str, Any] = {"symbol": row["symbol"], "company": row["company"], "type": row["type"], "price": price,
                           "chg_1m_pct": row.get("chg_1m_pct"), "spark": row.get("spark"), "methods": [],
                           "checks": [], "flags": []}
    if bvps is None or eps is None or price is None or roe is None:
        out.update(verdict="no_data", value=None, mos_pct=None, buy_below=None,
                   reason=row.get("status") or "no audited figures yet")
        return out

    # growth: the user's long-run rate, capped by what retained earnings can fund
    g_sus = roe * (1 - payout) if payout is not None else None
    g = min(g_in, g_sus) if g_sus is not None else g_in
    g = min(g, r - 0.01)
    out.update(growth_used_pct=g * 100, growth_sustainable_pct=None if g_sus is None else g_sus * 100)

    m = out["methods"]
    if eps > 0 and bvps > 0:
        m.append({"key": "graham", "label": "Graham number", "value": math.sqrt(22.5 * eps * bvps),
                  "math": f"sqrt(22.5 x EPS {eps:,.2f} x BVPS {bvps:,.2f})"})
    if bvps > 0:
        jpb = (roe - g) / (r - g)
        m.append({"key": "justified_pb", "label": "Justified P/B", "value": max(bvps * jpb, 0.0),
                  "math": f"BVPS {bvps:,.2f} x (ROE {roe*100:.1f}% - g {g*100:.1f}%) / (r {r*100:.1f}% - g {g*100:.1f}%)"
                          f" = {jpb:.2f}x book"})
    if dps and dps > 0:
        m.append({"key": "ddm", "label": "Dividend discount", "value": dps * (1 + g) / (r - g),
                  "math": f"DPS {dps:,.2f} x (1 + {g*100:.1f}%) / (r {r*100:.1f}% - g {g*100:.1f}%)"})
    for x in m:
        x["mos_pct"] = (1 - price / x["value"]) * 100 if x["value"] > 0 else None

    vals = [x["value"] for x in m if x["value"] > 0]
    value = median(vals) if vals else None
    mos = (1 - price / value) if value else None
    out.update(value=value, value_low=min(vals) if vals else None, value_high=max(vals) if vals else None,
               mos_pct=None if mos is None else mos * 100,
               buy_below=None if value is None else value * (1 - mos_req),
               pb=num(row.get("pb")), pe=num(row.get("pe")), roe_pct=roe * 100,
               earnings_yield_pct=eps / price * 100 if price else None,
               div_yield_pct=num(row.get("div_yield_pct")), npl_pct=num(row.get("npl_pct")))

    # quality: does the business earn its keep, is the balance sheet clean, are the numbers trustworthy
    c = out["checks"]
    c.append({"key": "roe_over_r", "label": "ROE beats required return", "pass": roe > r,
              "detail": f"ROE {roe*100:.1f}% vs r {r*100:.1f}%"})
    if row["type"] == "bank":
        npl = num(row.get("npl_pct"))
        c.append({"key": "npl", "label": f"NPL under {s['max_npl_pct']:.0f}%",
                  "pass": None if npl is None else npl <= s["max_npl_pct"],
                  "detail": "not reported" if npl is None else f"NPL {npl:.2f}%"})
    if payout is not None:
        c.append({"key": "payout", "label": "Dividend covered by earnings", "pass": payout <= 0.9,
                  "detail": f"payout {payout*100:.0f}%"})
    c.append({"key": "earnings_yield", "label": "Earnings yield beats required return",
              "pass": eps / price > r, "detail": f"E/P {eps/price*100:.1f}% vs r {r*100:.1f}%"})
    c.append({"key": "verified", "label": "Figures passed sanity checks", "pass": not row.get("checks"),
              "detail": row.get("checks") or "all checks passed"})

    # value-trap warnings: cheap for a reason
    f = out["flags"]
    if roe < r and (num(row.get("pb")) or 9) < 1:
        f.append("Below book but ROE under the required return: cheap may be deserved")
    if row["type"] == "bank" and (num(row.get("npl_pct")) or 0) > 2 * s["max_npl_pct"]:
        f.append("Bad loans more than twice the ceiling")
    if payout is not None and payout > 1:
        f.append("Paying out more than it earns")
    if (num(row.get("chg_1m_pct")) or 0) < -15:
        f.append("Price down more than 15% in a month: check for news")
    if len(vals) >= 2 and max(vals) > 3 * min(vals):
        f.append("Methods disagree by more than 3x: value is uncertain")
    if row.get("checks"):
        f.append("Some figures failed a sanity check: verify them in the source filing")

    failed = sum(1 for x in c if x["pass"] is False)
    if value is None:
        verdict = "no_data"
    elif mos >= mos_req and failed == 0 and not row.get("checks"):
        verdict = "opportunity"
    elif mos > 0:
        verdict = "watch"
    else:
        verdict = "expensive"
    out.update(verdict=verdict, quality_passed=sum(1 for x in c if x["pass"]), quality_total=len(c))
    return out


ORDER = {"opportunity": 0, "watch": 1, "expensive": 2, "no_data": 3}


def screen_value(rows: List[Dict[str, Any]], s: Optional[Dict[str, float]] = None) -> Dict[str, Any]:
    s = s or load_settings()
    items = [assess(r, s) for r in rows]
    items.sort(key=lambda x: (ORDER[x["verdict"]], -(x["mos_pct"] if x["mos_pct"] is not None else -1e9)))
    return {"settings": s, "items": items,
            "counts": {k: sum(1 for x in items if x["verdict"] == k) for k in ORDER}}


def rows():
    from . import server
    return server.screen()["rows"]


@router.get("")
def get_value():
    return screen_value(rows())


class ValueSettingsIn(BaseModel):
    required_return_pct: Optional[float] = None
    growth_pct: Optional[float] = None
    margin_of_safety_pct: Optional[float] = None
    max_npl_pct: Optional[float] = None


@router.post("/settings")
def set_settings(body: ValueSettingsIn):
    s = load_settings()
    s.update(body.model_dump(exclude_none=True))
    if not 0 < s["required_return_pct"] <= 60 or not -10 <= s["growth_pct"] < s["required_return_pct"] - 1:
        raise HTTPException(400, "need 0 < required return <= 60 and growth at least 1 point below it")
    if not 0 <= s["margin_of_safety_pct"] < 90:
        raise HTTPException(400, "margin of safety must be between 0 and 90")
    SETTINGS_FILE.write_text(json.dumps(s, indent=2), encoding="utf-8")
    return screen_value(rows(), s)
