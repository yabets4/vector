"""ESX stock tools for CLI agents. Runs inside data/agent_work via esx.py.

  python esx.py <tool> [args]       e.g.  python esx.py prices WGBX --days 60

Stdlib only: posts to the running API, which does the work and logs the call to the agent run.
"""
import json
import os
import sys
import urllib.request

API = os.environ.get("ESX_API", "http://127.0.0.1:8000")


def main():
    if len(sys.argv) < 2 or sys.argv[1] in ("-h", "--help", "help"):
        name, argv = "help", []
    else:
        name, argv = sys.argv[1], sys.argv[2:]
    body = json.dumps({"name": name, "argv": argv, "run_id": os.environ.get("ESX_RUN_ID")}).encode()
    req = urllib.request.Request(API + "/api/agent/tool", body, {"Content-Type": "application/json"})
    try:
        with urllib.request.urlopen(req, timeout=120) as r:
            text = json.loads(r.read())["text"]
    except Exception as e:
        print(f"error: cannot reach the ESX API at {API}: {e}")
        sys.exit(1)
    sys.stdout.reconfigure(encoding="utf-8")
    print(text)


if __name__ == "__main__":
    main()
