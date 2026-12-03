"""Collect public data on Ethiopian Securities Exchange (ESX) listed stocks.

Sources (public pages only, plain GET):
  esx.et           company profiles, prospectuses, financials, announcements, newsletters
  stockmarket.et   daily closing prices embedded in each stock page
  aksion.et        latest quote per stock (each run appends a snapshot)

Usage:  python esx_scraper.py            (re-run any time; existing files are kept)
"""
import csv
import hashlib
import json
import re
import time
from datetime import datetime, timezone
from pathlib import Path
from urllib.parse import unquote, urljoin, urlsplit

import requests
from bs4 import BeautifulSoup, NavigableString

DATA = Path(__file__).resolve().parent / "data"
ESX = "https://esx.et"
SM = "https://www.stockmarket.et"
AKSION = "https://www.aksion.et/data-intelligence/live-stock-price"
DOC_RE = re.compile(r"\.(pdf|xlsx?|docx?|csv)($|\?)", re.I)
LABELS = [
    "Symbol", "Listed Capital", "Listed Shares", "Number of Shareholders", "Company Name",
    "Security Type", "Nature of Business", "Date of Incorporation", "Date Listed",
    "Company Address", "Telephone", "Email", "Website", "Auditor", "Board Of Directors",
    "Sub Sector", "Prospectus", "Financial Statements", "Corporate Announcements",
]
DOC_SECTIONS = {"Prospectus": "prospectus", "Financial Statements": "financials",
                "Corporate Announcements": "announcements"}

session = requests.Session()
session.headers["User-Agent"] = "esx-dataset-collector/1.0"


def get(url):
    time.sleep(0.5)  # be polite to small servers
    r = session.get(url, timeout=120)
    r.raise_for_status()
    return r


def soup_of(url):
    r = get(url)
    r.encoding = "utf-8"
    return BeautifulSoup(r.text, "html.parser"), r.text


def write_csv(path, rows, fields):
    path.parent.mkdir(parents=True, exist_ok=True)
    with open(path, "w", newline="", encoding="utf-8-sig") as f:
        w = csv.DictWriter(f, fieldnames=fields, extrasaction="ignore")
        w.writeheader()
        w.writerows(rows)


def read_csv(path):
    if not path.exists():
        return []
    with open(path, newline="", encoding="utf-8-sig") as f:
        return list(csv.DictReader(f))


def company_urls():
    xml = get(ESX + "/wp-sitemap-posts-at_biz_dir-1.xml").text
    return re.findall(r"<loc>(.*?)</loc>", xml)


def parse_company(url):
    soup, _ = soup_of(url)
    for t in soup(["script", "style", "header", "footer", "nav"]):
        t.extract()
    values, docs, label = {}, [], None
    for node in soup.descendants:
        if isinstance(node, NavigableString):
            text = " ".join(node.split())
            if not text:
                continue
            if text in LABELS:
                label = text
            elif text.startswith("ESX provides you with access"):
                label = None
            elif label in DOC_SECTIONS:
                # Most links are plain text (some contain spaces), one per line
                if text.startswith("http") and DOC_RE.search(text):
                    docs.append((DOC_SECTIONS[label], text))
            elif label:
                values.setdefault(label, []).append(text)
    row = {k: " | ".join(v) for k, v in values.items()}
    row["profile_url"] = url
    return row, docs


def download(symbol, category, url):
    name = unquote(urlsplit(url).path.rsplit("/", 1)[-1])
    name = re.sub(r"[^\w.\- ]", "_", name)[-120:]
    path = DATA / "documents" / symbol / category / name
    rec = {"symbol": symbol, "category": category, "url": url,
           "file": path.relative_to(DATA).as_posix(), "status": "ok"}
    try:
        if not path.exists():
            body = get(url).content
            if name.lower().endswith(".pdf") and not body.startswith(b"%PDF"):
                raise ValueError("server did not return a PDF")
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_bytes(body)
        body = path.read_bytes()
        rec["bytes"] = len(body)
        rec["sha256"] = hashlib.sha256(body).hexdigest()
    except Exception as e:
        rec["status"], rec["file"] = "failed: %s" % e, ""
    print("  ", rec["status"], symbol, category, name)
    return rec


def flight_payload(html):
    """Join the Next.js data chunks embedded in a page."""
    chunks = re.findall(r'self\.__next_f\.push\(\[1,"((?:[^"\\]|\\.)*)"\]\)', html)
    return "".join(json.loads('"' + c + '"') for c in chunks)


def price_history(symbol):
    url = "%s/stock-market-data/%s/" % (SM, symbol.lower())
    try:
        _, html = soup_of(url)
    except requests.HTTPError as e:
        print("   no price page for", symbol, e.response.status_code)
        return []
    data = flight_payload(html)
    i = data.find('"points":[')
    if i < 0:
        return []
    points = json.JSONDecoder().raw_decode(data, i + len('"points":'))[0]
    clean = lambda v: "" if v in (None, "$undefined") else v
    return [{"symbol": symbol, "date": p["date"], "close": p["price"],
             "open": clean(p.get("open")), "high": clean(p.get("high")),
             "low": clean(p.get("low")), "volume": clean(p.get("volume")), "source": url}
            for p in points]


def latest_quotes():
    soup, _ = soup_of(AKSION)
    now = datetime.now(timezone.utc).isoformat(timespec="seconds")
    rows = {}
    for tr in soup.find_all("tr"):
        c = [x.get_text(strip=True) for x in tr.find_all("td")]
        if len(c) >= 5 and re.fullmatch(r"[A-Z]{3,6}", c[0]):
            rows[c[0]] = {"collected_utc": now, "symbol": c[0], "price": c[2],
                          "change_pct": c[3].rstrip("%"),
                          "last_changed_eat": c[-1], "source": AKSION}
    return list(rows.values())


def main():
    companies, documents, prices = [], [], []
    for url in company_urls():
        row, docs = parse_company(url)
        symbol = re.sub(r"\W", "", row.get("Symbol", "")) or url.rstrip("/").rsplit("/", 1)[-1]
        row["Symbol"] = symbol
        print(symbol, "-", len(docs), "documents")
        companies.append(row)
        documents += [download(symbol, cat, u) for cat, u in dict.fromkeys((d, u) for d, u in docs)]
        prices += price_history(symbol)

    # Exchange-wide newsletters (market statistics)
    soup, _ = soup_of(ESX + "/news-and-resources/newsletter-2/")
    news = {urljoin(ESX, a["href"]) for a in soup.find_all("a", href=DOC_RE)}
    documents += [download("_MARKET", "newsletters", u) for u in sorted(news) if "Newsletter" in u]

    write_csv(DATA / "companies.csv", companies, ["Symbol"] + [l for l in LABELS if l != "Symbol" and l not in DOC_SECTIONS] + ["profile_url"])
    write_csv(DATA / "documents.csv", documents, ["symbol", "category", "file", "bytes", "status", "url", "sha256"])

    # Merge, so history grows even after the source drops old sessions
    path = DATA / "prices_daily.csv"
    merged = {(r["symbol"], r["date"]): r for r in read_csv(path) + prices}
    write_csv(path, [merged[k] for k in sorted(merged)],
              ["symbol", "date", "close", "open", "high", "low", "volume", "source"])

    path = DATA / "quotes_snapshots.csv"
    quotes = latest_quotes()
    write_csv(path, read_csv(path) + quotes,
              ["collected_utc", "symbol", "price", "change_pct", "last_changed_eat", "source"])

    failed = [d for d in documents if d["status"] != "ok"]
    print("\ncompanies %d | documents %d (%d failed) | price rows %d | quotes %d" % (
        len(companies), len(documents), len(failed), len(merged), len(quotes)))


if __name__ == "__main__":
    main()
