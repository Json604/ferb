"""Proves the replay loop with zero real model calls: FERB.app's pinned program -> a fake upstream on 127.0.0.1 ->
the MCP stand-in (FERB's own task.evidence over the spans extract) -> a verdict in the result file.

    python3 -I fake_loop.py --request <on.json> --spans <spans.db> --harness <trials-harness> --out <result.json>

The fake upstream (`anthropic_fake.FakeAnthropic`) asks for one task_evidence call, then gives a verdict of the checker's
answer form (the smallest value it accepts); every other connection the program tries goes to a refuse-all proxy on
127.0.0.1 (`anthropic_fake.RefuseAll`). The token is an invented value set only in this process's environment. Prints what the
fake saw (paths, tool counts, which tool results came back), the refused connections, and the result's verdict keys
and MCP log; exits 1 unless the loop closed (an evidence call answered, a verdict back).
"""

import argparse
import json
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

import anthropic_fake as fakes  # noqa: E402
import replay  # noqa: E402


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--request", required=True)
    ap.add_argument("--spans", required=True)
    ap.add_argument("--harness", required=True)
    ap.add_argument("--out", required=True)
    ap.add_argument("--model", default="claude-sonnet-5-5")
    a = ap.parse_args()
    with open(a.request, encoding="utf-8") as f:
        request = json.load(f)
    verdict = fakes.minimal(request["answer_schema_anthropic"])
    os.environ[replay.TOKEN_VAR] = "trial-invented-token-not-a-secret"
    with fakes.FakeAnthropic(verdict) as upstream, fakes.RefuseAll() as proxy:
        replay.main(["--request", a.request, "--spans", a.spans, "--harness", a.harness, "--runtime", "claude",
                     "--base-url", upstream.url, "--proxy-port", str(proxy.port), "--out", a.out,
                     "--model", a.model, "--timeout", "180"])
        seen = list(upstream.requests)
        refused = list(proxy.attempts)
    with open(a.out, encoding="utf-8") as f:
        result = json.load(f)
    print("fake upstream saw %d requests:" % len(seen))
    for r in seen:
        print("  %s %s model=%s stream=%s system=%s auth=%s tools=%d results_for=%s" % (
            r["method"], r["path"], r.get("model"), r.get("stream"), r.get("system"), r["auth_header"],
            len(r.get("tools") or []), r.get("results_for")))
    print("refuse-all proxy: %d attempts %s" % (len(refused), sorted({x["host"] for x in refused})))
    print("result: subtype=%s is_error=%s turns=%s exit=%s error=%s" % (
        result.get("subtype"), result.get("is_error"), result.get("num_turns"), result.get("exit_code"),
        result.get("error")))
    print("  tool calls:", result.get("tool_calls"))
    print("  mcp servers:", result.get("mcp_servers"))
    print("  mcp log:", result.get("mcp_log"))
    print("  verdict keys:", sorted((result.get("verdict") or {}).keys()))
    if result.get("stderr_tail"):
        print("  stderr tail:", result["stderr_tail"][-800:])
    ok = (any(e.get("answered") == "evidence" and not e.get("is_error") for e in result.get("mcp_log") or [])
          and isinstance(result.get("verdict"), dict))
    sys.exit(0 if ok else 1)


if __name__ == "__main__":
    main()
