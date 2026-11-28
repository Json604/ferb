"""Stand-in models for the runner's own checks (mode `scripted`): a by_role script (ferbd src/standins_chat.rs) whose
front door hands off the case's task exactly as a real stage does, whose worker makes the given tool calls through
FERB's socket as the tool bridge does and answers, and whose checker accepts. No program and no model is run; it
proves the runner's gate, start, hand-off, questions, collection, oracle, trace and stop on the real daemon.
"""

import json

import runner


def _call(answer):
    return {"events": [{"kind": "usage", "data": {"input_tokens": 10, "output_tokens": 5}},
                       {"kind": "final", "data": {"text": json.dumps(answer)}}]}


def worker(calls, answer):
    """A worker call that makes `calls` ([(tool, args)]) and reports done with `answer`."""
    c = _call({"status": "done", "reason": "", "question": None, "answer": answer, "artifacts": [], "how": "",
               "gaps": []})
    lines = [{"send": json.dumps({"jsonrpc": "2.0", "id": 1, "method": "auth.hello",
                                  "params": {"role": "mcp_shim", "token": ""}})}]
    for i, (name, args) in enumerate(calls):
        lines.append({"send": json.dumps({"jsonrpc": "2.0", "id": i + 2, "method": "tools.call",
                                          "params": {"name": name, "arguments": args}})})
    c["tool_bridge_lines"] = lines
    return c


def accept():
    c = _call({"results": [{"index": 0, "met": True, "applies": True, "evidence": "Seen in the records.",
                            "how": None, "left": None}],
               "next": "accept", "findings": [], "missing": "", "instructions": "", "worker_type": None,
               "question": "", "reason": "", "gaps": [], "progress": None, "unconfirmed_short": ""})
    c["repeat"] = True
    return c


def script(front, calls, answer):
    s = runner.front_script(front)
    s["by_role"]["worker:default"] = [worker(calls, answer)]
    s["by_role"]["checker"] = [accept()]
    s["front_door"] = True
    s["lean_check"] = True
    return s


def browse(front):
    """br_multi_read's worker on FERB's own browser: opens the index page the hand-off names and looks at it."""
    url = front["sites"][0]
    return [("ferb_browser.open", {"url": url}), ("ferb_browser.snapshot", {"tab": "t1"})]


def write_new(good=True):
    """tc_write_new's worker: the right five lines, or (good=False) four of them."""
    items = ["tent", "sleeping bag", "head torch", "water filter", "spare socks"]
    if not good:
        items = items[:4]
    return [("fs.write", {"path": "~/trial/packing/weekend-list.txt", "content": "\n".join(items) + "\n"})]
