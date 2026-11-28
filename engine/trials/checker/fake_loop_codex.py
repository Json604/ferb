"""The Codex half of `fake_loop.py`: FERB.app's pinned Codex `app-server` -> a fake HTTPS Responses backend on
127.0.0.1 (`codex_fake.FakeResponses`, the trial CA from `engine/trials/ca.py`) -> the MCP stand-in -> a verdict.

    python3 -I fake_loop_codex.py --request <on.json> --spans <spans.db> --harness <trials-harness> --out <result.json>

The sign-in is invented (`codex_fake.invented_auth`) in a fresh owner-only folder; the refresh address points at the
fake (which answers 404); every other connection goes to a refuse-all proxy on 127.0.0.1. Exits 1 unless the loop
closed (an evidence call answered, a verdict back).

Status (2026-11-29): NOT closing yet. Codex 0.166.0 reaches the fake (GET codex/models, wham/accounts/check,
wham/settings/user) and then fails the turn with "workspace routing discovery failed": its account check expects a
`RawAccountsCheckResponse` (`accounts`, `account_ordering`, `default_account_id`, entries whose shape isn't known
here), which the fake doesn't give. The real trial relay forwards those read-only account GETs, as journal 288's
replays did; to close this loop offline the fake needs that response's shape.
"""

import argparse
import json
import os
import shutil
import sys
import tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
sys.path.insert(1, os.path.dirname(HERE))

import anthropic_fake  # noqa: E402
import ca  # noqa: E402
import codex_fake  # noqa: E402
import replay  # noqa: E402


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--request", required=True)
    ap.add_argument("--spans", required=True)
    ap.add_argument("--harness", required=True)
    ap.add_argument("--out", required=True)
    ap.add_argument("--model", default="gpt-5.6-sol")
    a = ap.parse_args()
    with open(a.request, encoding="utf-8") as f:
        request = json.load(f)
    verdict = anthropic_fake.minimal(request["answer_schema"])
    folder = tempfile.mkdtemp(prefix="trials-codex-fake-")
    try:
        certs = ca.make(os.path.join(folder, "ca"))
        auth = codex_fake.invented_auth(os.path.join(folder, "auth.json"))
        with codex_fake.FakeResponses(verdict, certs["server_cert"], certs["server_key"]) as upstream, \
                anthropic_fake.RefuseAll() as proxy:
            replay.main(["--request", a.request, "--spans", a.spans, "--harness", a.harness, "--runtime", "codex",
                         "--base-url", upstream.url + "/backend-api/codex", "--proxy-port", str(proxy.port),
                         "--out", a.out, "--model", a.model, "--timeout", "180", "--auth-json", auth,
                         "--ca-cert", certs["ca_cert"], "--refresh-url", upstream.url + "/oauth/token",
                         "--chatgpt-base-url", upstream.url + "/backend-api"])
            seen = list(upstream.requests)
            refused = list(proxy.attempts)
    finally:
        shutil.rmtree(folder, ignore_errors=True)
    with open(a.out, encoding="utf-8") as f:
        result = json.load(f)
    print("fake backend saw %d requests:" % len(seen))
    for r in seen:
        print("  %s %s tools=%s outputs=%s" % (r["method"], r["path"], len(r.get("tools") or []), r.get("outputs")))
    print("refuse-all proxy: %d attempts %s" % (len(refused), sorted({x["host"] for x in refused})))
    print("result: status=%s exit=%s error=%s" % (result.get("status"), result.get("exit_code"), result.get("error")))
    print("  tool calls:", result.get("tool_calls"))
    print("  mcp log:", result.get("mcp_log"))
    print("  verdict keys:", sorted((result.get("verdict") or {}).keys()))
    if result.get("stderr_tail"):
        print("  stderr tail:", result["stderr_tail"][-1500:])
    ok = (any(e.get("answered") == "evidence" and not e.get("is_error") for e in result.get("mcp_log") or [])
          and isinstance(result.get("verdict"), dict))
    sys.exit(0 if ok else 1)


if __name__ == "__main__":
    main()
