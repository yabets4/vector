"""Daily ESX collector. Appends to data/ and logs to data/bot.log.

Usage:  python esx_bot.py          candles and latest quotes
        python esx_bot.py --full   also profiles, new filings and closing prices
"""
import sys
import time
import traceback
from datetime import datetime

import esx_scraper as s

HISTORY = "https://www.aksion.et/api/esx/history"
SYMBOLS = "WGBX GDAB AWAB TELE ABAYB BOAX SIDAX AWIN".split()
FIELDS = "symbol date open high low close snapshots source".split()


def candles():
    path = s.DATA / "prices_candles.csv"
    merged = {(r["symbol"], r["date"]): r for r in s.read_csv(path)}
    # Include symbols from companies.csv so new listings are picked up after --full
    symbols = sorted(set(SYMBOLS) | {r["Symbol"] for r in s.read_csv(s.DATA / "companies.csv")})
    failed = []
    for symbol in symbols:
        try:
            time.sleep(1)
            r = s.session.get(HISTORY, params={"ticker": symbol, "range": "ALL"}, timeout=60)
            r.raise_for_status()
            for c in r.json()["candles"]:
                merged[symbol, c["dateIso"]] = dict(
                    symbol=symbol, date=c["dateIso"], open=c["open"], high=c["high"],
                    low=c["low"], close=c["close"], snapshots=c.get("snapshotCount"),
                    source="aksion.et")
        except Exception as e:
            failed.append("%s: %s" % (symbol, e))
    s.write_csv(path, [merged[k] for k in sorted(merged)], FIELDS)
    if failed:
        raise RuntimeError("; ".join(failed))
    return "%d candle rows" % len(merged)


def quotes():
    path = s.DATA / "quotes_snapshots.csv"
    new = s.latest_quotes()
    if not new:
        raise RuntimeError("no quotes found, page layout may have changed")
    s.write_csv(path, s.read_csv(path) + new,
                ["collected_utc", "symbol", "price", "change_pct", "last_changed_eat", "source"])
    return "%d quotes" % len(new)


def full():
    s.main()  # also appends a quote snapshot
    return "full refresh done"


def main():
    steps = [full, candles] if "--full" in sys.argv else [candles, quotes]
    ok = True
    s.DATA.mkdir(exist_ok=True)
    with open(s.DATA / "bot.log", "a", encoding="utf-8") as log:
        for step in steps:
            try:
                message = step()
            except Exception:
                ok = False
                message = "FAILED\n" + traceback.format_exc()
            line = "%s %s: %s" % (datetime.now().isoformat(timespec="seconds"), step.__name__, message)
            log.write(line + "\n")
            print(line)
    sys.exit(0 if ok else 1)


if __name__ == "__main__":
    main()
