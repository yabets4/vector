<div align="center">

<img src="docs/logo.svg" width="96" alt="Vector logo">

# Vector

**An AI-powered equity research terminal for the Ethiopian Securities Exchange.**

It reads every filing, pulls out the numbers, values every stock and tells you what's cheap and why.

[![License: MIT](https://img.shields.io/badge/license-MIT-8E7CFF?style=flat-square)](LICENSE)
![Flutter](https://img.shields.io/badge/Flutter-desktop-5CB3FF?style=flat-square&logo=flutter&logoColor=white)
![FastAPI](https://img.shields.io/badge/FastAPI-backend-2FC48D?style=flat-square&logo=fastapi&logoColor=white)
![Ollama](https://img.shields.io/badge/Ollama-local%20LLM-14171C?style=flat-square&logo=ollama&logoColor=white)
![Claude](https://img.shields.io/badge/Claude-optional-F2B33D?style=flat-square&logo=anthropic&logoColor=white)

<br>

<img src="docs/screenshot.png" alt="Vector desktop app: AWAB company page with price chart, value lens and valuation" width="100%">

</div>

---

## Why Vector

The ESX is young. Its filings are scanned PDFs scattered across websites, and there's no Bloomberg
terminal for it. Vector builds one from scratch:

- 🕷️ **Scrapes everything.** Company profiles, prospectuses, annual reports, announcements and live prices, from public sources only.
- 👁️ **Reads scanned PDFs.** Native text extraction plus OCR for image-only pages.
- 🧠 **Extracts the numbers with an LLM.** A local model (runs on your GPU, free) or Claude pulls net profit, equity, EPS, dividends and NPL. Every figure comes with the **page number and a quote** as evidence, so nothing is a black box.
- 📐 **Values every stock three ways.** Graham number, justified P/B and dividend discount. The median becomes the fair value.
- 🚦 **Flags opportunities and traps.** Margin of safety, buy zone, quality checks, strengths and watch-outs.
- 💬 **Has an analyst agent you can talk to.** It answers questions using only Vector's own data as tools, and every tool call is traced.
- 🔄 **Updates itself.** A daily collector appends new prices and filings, then re-extracts only what changed.

## The value lens

<table>
<tr>
<td width="62%" valign="top">

Every stock gets a fair value, a buy-below price and a verdict: **Opportunity**, **Watch** or **Avoid**.
The math is on screen, not hidden:

<img src="docs/methods.png" alt="Valuation methods with formulas and quality checks">

You set the assumptions (required return, growth, margin of safety, NPL ceiling).
Growth is capped at ROE × (1 − payout), because a company can't grow its book faster than it retains earnings.

</td>
<td width="38%" valign="top">

<img src="docs/value-lens.png" alt="Value lens panel: margin of safety bar, strengths, watch-outs, valuation and quality">

</td>
</tr>
</table>

## How it works

```
 esx.et · stockmarket.et · aksion.et
              │
              ▼
   esx_scraper.py / esx_bot.py ──► data/documents (PDFs), prices, quotes
              │
              ▼
   esx_extract.py ──► text + tables      esx_ocr.py ──► OCR for scanned pages
              │
              ▼
   esx_fundamentals.py ──► LLM extraction (Ollama or Claude) with page + quote evidence
              │                cached per document sha256, so re-runs are free
              ▼
   api/  FastAPI: screen, value lens, analyst agent, jobs, collector
              │
      ┌───────┴────────┐
      ▼                ▼
  desktop/          web/
  Flutter app       React + Vite
```

## Quick start

You need Python 3.11+, Node 20+, Flutter (for the desktop app) and, optionally, [Ollama](https://ollama.com) for free local extraction.

**1. Install**

```sh
git clone https://github.com/yabets4/vector.git
cd vector
python -m venv .venv
.venv/Scripts/activate                 # Linux/macOS: source .venv/bin/activate
pip install -r requirements.txt

python -m venv .venv-ocr               # OCR gets its own venv
.venv-ocr/Scripts/pip install -r requirements-ocr.txt
```

**2. Collect and extract**

```sh
python esx_scraper.py                  # profiles, filings, prices
python -I esx_extract.py               # text and tables from PDFs
.venv-ocr/Scripts/python -I esx_ocr.py # OCR scanned pages
python esx_fundamentals.py             # LLM extraction + screen
```

Extraction uses a local Ollama model by default. To use Claude instead, set `ANTHROPIC_API_KEY`.
To build the bundled text-only model, point the `FROM` line in `models/qwen3.5-2b-text.Modelfile` at your own model blob, then run:

```sh
ollama create qwen3.5-2b-text -f models/qwen3.5-2b-text.Modelfile
```

**3. Run**

```sh
cd desktop && flutter run -d windows   # desktop app (starts the API for you)
```

Or run the API and web app on their own:

```sh
uvicorn api.server:app --port 8000     # from the repo root
npm --prefix web install
npm --prefix web run dev               # http://localhost:5173
```

## Project layout

| Path | What it does |
| --- | --- |
| `esx_scraper.py` | Collects profiles, filings and prices into `data/` |
| `esx_bot.py` | Daily collector (`--full` also fetches filings and closing prices) |
| `esx_extract.py` | Text and tables from the downloaded PDFs |
| `esx_ocr.py` | OCR for pages without a text layer |
| `esx_fundamentals.py` | LLM figure extraction and the valuation screen |
| `api/` | FastAPI server, analyst agent, value lens |
| `desktop/` | Flutter desktop app |
| `web/` | React + Vite web app |
| `models/` | Ollama Modelfile for the local extraction model |

`data/` is not in the repo. The scripts create it on first run.

## Contributing

Issues and pull requests are welcome. Good first areas: more data sources, more valuation methods,
macOS and Linux builds of the desktop app, and tests.

## Disclaimer

Vector is a research tool, not investment advice. It ranks what the numbers say. Always read the
filings yourself before you put money in.

## License

[MIT](LICENSE) © 2026 Yabets Mebratu
