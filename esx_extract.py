"""Extract text and tables from the downloaded ESX PDFs.

Usage:  python -I esx_extract.py
Writes data/text/<symbol>/<category>/<name>.txt and .tables.csv, plus data/extraction.csv.
Pages without a text layer (scans) are counted, not OCRed.
"""
import csv
import logging
from pathlib import Path

import pdfplumber

DATA = Path(__file__).resolve().parent / "data"
logging.getLogger("pdfminer").setLevel(logging.ERROR)


def extract(pdf_path, out):
    texts, rows, empty = [], [], 0
    with pdfplumber.open(pdf_path) as pdf:
        for number, page in enumerate(pdf.pages, 1):
            text = page.extract_text() or ""
            empty += len(text.strip()) < 30
            texts.append("=== page %d ===\n%s" % (number, text))
            for t, table in enumerate(page.extract_tables(), 1):
                rows += [[number, t] + [" ".join((c or "").split()) for c in row] for row in table]
            page.flush_cache()
        pages = len(pdf.pages)
    out.parent.mkdir(parents=True, exist_ok=True)
    Path(str(out) + ".txt").write_text("\n".join(texts), encoding="utf-8")
    with open(str(out) + ".tables.csv", "w", newline="", encoding="utf-8-sig") as f:
        w = csv.writer(f)
        w.writerow(["page", "table", "cells..."])
        w.writerows(rows)
    return pages, empty, len(rows)


def main():
    report = []
    for pdf_path in sorted((DATA / "documents").rglob("*.pdf")):
        rel = pdf_path.relative_to(DATA / "documents")
        out = DATA / "text" / rel.with_suffix("")
        rec = {"file": rel.as_posix()}
        try:
            rec["pages"], rec["pages_without_text"], rec["table_rows"] = extract(pdf_path, out)
            rec["status"] = "ok"
        except Exception as e:
            rec["status"] = "failed: %s" % e
        report.append(rec)
        print(rec, flush=True)
    with open(DATA / "extraction.csv", "w", newline="", encoding="utf-8-sig") as f:
        w = csv.DictWriter(f, ["file", "pages", "pages_without_text", "table_rows", "status"])
        w.writeheader()
        w.writerows(report)


if __name__ == "__main__":
    main()
