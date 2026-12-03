# Vector

Equity research terminal for the Ethiopian Securities Exchange (ESX).

Vector collects public data on ESX-listed stocks, extracts the numbers from their filings,
and ranks them on a valuation screen with a value-investing lens and an analyst agent.

- **Collector**: scrapes company profiles, filings, announcements and prices from public pages
  (esx.et, stockmarket.et, aksion.et). Re-runnable; existing files are kept.
- **Extraction**: pulls text and tables from the PDFs, OCRs scanned pages, then asks an LLM
  (local Ollama model or Claude) for a fixed set of figures, each with page and quote as evidence.
- **Screen**: P/B vs ROE, P/E, dividend yield, NPL for every listed stock.
- **Value lens**: Graham number, justified P/B and dividend discount; margin of safety and
  value-trap checks, with your own assumptions.
- **Analyst agent**: answers questions using only the app's own data as tools
  (opencode / agy over ACP, or a local Ollama model).
- **Apps**: Flutter desktop app (`desktop/`) and React web app (`web/`), both over one FastAPI server (`api/`).

> This is a research screen, not investment advice.

## Layout

| Path | What |
| --- | --- |
| `esx_scraper.py` | Collect profiles, filings and prices into `data/` |
| `esx_bot.py` | Daily collector (`--full` also fetches filings and closing prices) |
| `esx_extract.py` | Text and tables from downloaded PDFs |
| `esx_ocr.py` | OCR for pages without a text layer |
| `esx_fundamentals.py` | Figure extraction and the valuation screen |
| `api/` | FastAPI server, analyst agent, value lens |
| `desktop/` | Flutter desktop app (Windows) |
| `web/` | React + Vite web app |
| `models/` | Ollama Modelfile for the local extraction model |

`data/` is not in the repo. The scripts create it on first run.

## Setup

Requirements: Python 3.11+, Node 20+, Flutter (for the desktop app), optionally
[Ollama](https://ollama.com) for local extraction.

```sh
python -m venv .venv
.venv/Scripts/activate            # Linux/macOS: source .venv/bin/activate
pip install -r requirements.txt

# OCR lives in its own venv
python -m venv .venv-ocr
.venv-ocr/Scripts/pip install -r requirements-ocr.txt
```

### Collect and extract

```sh
python esx_scraper.py
python -I esx_extract.py
.venv-ocr/Scripts/python -I esx_ocr.py
python esx_fundamentals.py
```

Extraction uses a local Ollama model by default. To use Claude instead, set `ANTHROPIC_API_KEY`.
`models/qwen3.5-2b-text.Modelfile` builds the text-only local model; edit its `FROM` line to
point at your own model blob, then run `ollama create qwen3.5-2b-text -f models/qwen3.5-2b-text.Modelfile`.

### Run

```sh
uvicorn api.server:app --port 8000      # from the repo root

npm --prefix web install
npm --prefix web run dev                # web app on http://localhost:5173

cd desktop && flutter run -d windows    # desktop app
```

## License

[MIT](LICENSE)
