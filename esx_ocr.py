"""OCR the PDF pages that have no text layer. Resumable: finished pages are cached.

Usage:  .venv-ocr\\Scripts\\python.exe -I esx_ocr.py
Run esx_extract.py first. Writes data/ocr/<symbol>/<category>/<name>.txt (full document,
native and OCR pages) and data/ocr.csv. Page cache: data/ocr/_pages/.
"""
import csv
import re
import time
from pathlib import Path

import numpy as np
import pypdfium2 as pdfium
from rapidocr import RapidOCR

DATA = Path(__file__).resolve().parent / "data"
SCALE = 2.0  # about 144 dpi


def to_lines(result):
    """Rebuild reading order: boxes on the same row become one line, tab separated."""
    if not result.txts:
        return "", 0.0
    items = sorted(
        ((float(b[:, 1].mean()), float(b[:, 0].min()), float(np.ptp(b[:, 1])), t)
         for b, t in zip(result.boxes, result.txts)))
    rows = []
    for y, x, h, text in items:
        if rows and abs(y - rows[-1][0]) < h * 0.5:
            rows[-1][1].append((x, text))
        else:
            rows.append((y, [(x, text)]))
    lines = ["\t".join(t for _, t in sorted(cells)) for _, cells in rows]
    return "\n".join(lines), float(np.mean(result.scores))


def priority(name):
    """Latest statements first, announcements and old filings after."""
    if "financials" in name and re.search(r"June-30-2026|2025-26|Reviewed|Interim", name, re.I):
        return 0
    return 1 if "financials" in name else 2


def native_pages(rel):
    text = (DATA / "text" / rel).with_suffix(".txt").read_text(encoding="utf-8")
    return re.split(r"(?m)^=== page \d+ ===\n", text)[1:]


def main():
    with open(DATA / "extraction.csv", newline="", encoding="utf-8-sig") as f:
        todo = [r["file"] for r in csv.DictReader(f) if int(r["pages_without_text"] or 0)]
    todo.sort(key=lambda n: (priority(n), n))
    engine = RapidOCR(params={"Global.log_level": "error"})
    report = []
    for index, name in enumerate(todo, 1):
        rel = Path(name)
        cache = DATA / "ocr" / "_pages" / rel.with_suffix("")
        cache.mkdir(parents=True, exist_ok=True)
        pages = native_pages(rel)
        doc = pdfium.PdfDocument(str(DATA / "documents" / rel))
        scores, started = [], time.time()
        for number, native in enumerate(pages, 1):
            if len(native.strip()) >= 30:
                continue
            page_file = cache / ("p%04d.txt" % number)
            if page_file.exists():
                head, text = page_file.read_text(encoding="utf-8").split("\n", 1)
                score = float(head)
            else:
                image = np.array(doc[number - 1].render(scale=SCALE).to_pil().convert("RGB"))
                text, score = to_lines(engine(image[:, :, ::-1], use_cls=False))
                temp = page_file.with_suffix(".tmp")
                temp.write_text("%.4f\n%s" % (score, text), encoding="utf-8")
                temp.replace(page_file)
            pages[number - 1] = text + "\n"
            scores.append(score)
        doc.close()
        out = (DATA / "ocr" / rel).with_suffix(".txt")
        out.parent.mkdir(parents=True, exist_ok=True)
        out.write_text("".join("=== page %d ===\n%s\n" % (n, t.rstrip())
                               for n, t in enumerate(pages, 1)), encoding="utf-8")
        found = [s for s in scores if s]
        report.append({"file": name, "ocr_pages": len(scores),
                       "pages_nothing_found": len(scores) - len(found),
                       "mean_confidence": round(float(np.mean(found)), 3) if found else ""})
        with open(DATA / "ocr.csv", "w", newline="", encoding="utf-8-sig") as f:
            w = csv.DictWriter(f, ["file", "ocr_pages", "pages_nothing_found", "mean_confidence"])
            w.writeheader()
            w.writerows(report)
        print("[%d/%d] %s: %d pages, %.0fs" % (index, len(todo), name, len(scores),
                                               time.time() - started), flush=True)
    print("done")


if __name__ == "__main__":
    main()
