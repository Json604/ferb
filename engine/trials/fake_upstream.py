"""A fake Anthropic Messages API for the runner's end-to-end check with the REAL Claude Code program and zero model
calls (runner mode `fake-upstream`): the relay forwards to this server instead of api.anthropic.com.

It plays FERB's roles from what each request carries, never from its prompt's words: a request whose
`StructuredOutput` tool asks for a worker report (a `status` property) gets the scripted tool calls first (one per
step, by the count of tool results the conversation already holds), then a report `done`; one whose form asks for a
check (a `next` property) accepts; anything else gets a short text. Every answer is streamed as Anthropic's SSE.

It records, per request, only: the path, whether `authorization` was the expected bearer token (a boolean), the
tool names offered and which role it played (`requests()`), so the check can show the token reached the upstream and
nothing else leaked. Binds 127.0.0.1 only. Standard library only.
"""

import http.server
import json
import socketserver
import threading


def fill(schema, path=()):
    """A value of a JSON schema's shape: required properties filled, the first enum value, empty strings and lists."""
    if not isinstance(schema, dict):
        return None
    t = schema.get("type")
    if "enum" in schema:
        return schema["enum"][0]
    if isinstance(t, list):
        t = [x for x in t if x != "null"][0] if [x for x in t if x != "null"] else "null"
    for key in ("anyOf", "oneOf"):
        if key in schema:
            options = [s for s in schema[key] if s.get("type") != "null"]
            return fill(options[0], path) if options else None
    if t == "object":
        props = schema.get("properties", {})
        return {k: fill(v, path + (k,)) for k, v in props.items() if k in schema.get("required", props.keys())}
    if t == "array":
        return []
    if t == "string":
        return ""
    if t in ("integer", "number"):
        return 0
    if t == "boolean":
        return False
    return None


def worker_report(schema, answer):
    v = fill(schema) or {}
    v.update({"status": "done", "answer": answer})
    return v


def check_verdict(schema):
    v = fill(schema) or {}
    item = fill(((schema.get("properties") or {}).get("results") or {}).get("items") or {}) or {}
    item.update({"index": 0, "met": True, "applies": True, "evidence": "Seen in the recorded calls."})
    v.update({"results": [item], "next": "accept"})
    return v


class Fake:
    def __init__(self, tool_steps, answer, token):
        self.tool_steps = tool_steps
        self.answer = answer
        self.token = token
        self.lock = threading.Lock()
        self.seen = []
        fake = self

        class H(http.server.BaseHTTPRequestHandler):
            protocol_version = "HTTP/1.1"

            def log_message(self, *a):
                pass

            def do_GET(self):
                self._reply(404, {"type": "error", "error": {"type": "not_found_error", "message": "fake"}})

            def do_POST(self):
                n = int(self.headers.get("content-length") or 0)
                body = json.loads(self.rfile.read(n) or b"{}")
                auth = self.headers.get("authorization") or ""
                if self.path.startswith("/backend-api/codex/"):
                    role, items = fake.codex_answer_for(body)
                    with fake.lock:
                        fake.seen.append({"path": self.path.split("?")[0],
                                          "bearer_ok": auth == "Bearer " + fake.token,
                                          "tools": sorted(t.get("name", "") for t in body.get("tools") or []),
                                          "role": role})
                    self._responses(items)
                    return
                role, blocks = fake.answer_for(body)
                with fake.lock:
                    fake.seen.append({"path": self.path.split("?")[0], "bearer_ok": auth == "Bearer " + fake.token,
                                      "tools": sorted(t.get("name", "") for t in body.get("tools") or []),
                                      "role": role})
                if body.get("stream"):
                    self._stream(blocks)
                else:
                    self._reply(200, {"id": "msg_fake", "type": "message", "role": "assistant", "model":
                                      body.get("model", "fake"), "content": blocks, "stop_reason": stop(blocks),
                                      "stop_sequence": None, "usage": {"input_tokens": 100, "output_tokens": 10}})

            def _reply(self, status, obj):
                data = json.dumps(obj).encode()
                self.send_response(status)
                self.send_header("content-type", "application/json")
                self.send_header("content-length", str(len(data)))
                self.send_header("connection", "close")
                self.end_headers()
                self.wfile.write(data)

            def _responses(self, items):
                """OpenAI Responses SSE: created, each item added and done, completed with usage."""
                self.send_response(200)
                self.send_header("content-type", "text/event-stream")
                self.send_header("connection", "close")
                self.end_headers()

                def ev(data):
                    self.wfile.write(("event: %s\ndata: %s\n\n" % (data["type"], json.dumps(data))).encode())
                    self.wfile.flush()

                ev({"type": "response.created", "response": {"id": "resp_fake", "status": "in_progress"}})
                for i, item in enumerate(items):
                    ev({"type": "response.output_item.added", "output_index": i, "item": item})
                    if item["type"] == "message":
                        ev({"type": "response.output_text.delta", "output_index": i, "item_id": item["id"],
                            "content_index": 0, "delta": item["content"][0]["text"]})
                    ev({"type": "response.output_item.done", "output_index": i, "item": item})
                ev({"type": "response.completed", "response": {
                    "id": "resp_fake", "status": "completed", "output": items,
                    "usage": {"input_tokens": 100, "input_tokens_details": {"cached_tokens": 0},
                              "output_tokens": 10, "output_tokens_details": {"reasoning_tokens": 0},
                              "total_tokens": 110}}})

            def _stream(self, blocks):
                self.send_response(200)
                self.send_header("content-type", "text/event-stream")
                self.send_header("connection", "close")
                self.end_headers()

                def ev(kind, data):
                    self.wfile.write(("event: %s\ndata: %s\n\n" % (kind, json.dumps(data))).encode())
                    self.wfile.flush()

                ev("message_start", {"type": "message_start", "message": {
                    "id": "msg_fake", "type": "message", "role": "assistant", "model": "fake", "content": [],
                    "stop_reason": None, "stop_sequence": None,
                    "usage": {"input_tokens": 100, "output_tokens": 1, "cache_read_input_tokens": 0,
                              "cache_creation_input_tokens": 0}}})
                for i, b in enumerate(blocks):
                    if b["type"] == "text":
                        ev("content_block_start", {"type": "content_block_start", "index": i,
                                                   "content_block": {"type": "text", "text": ""}})
                        ev("content_block_delta", {"type": "content_block_delta", "index": i,
                                                   "delta": {"type": "text_delta", "text": b["text"]}})
                    else:
                        ev("content_block_start", {"type": "content_block_start", "index": i, "content_block": {
                            "type": "tool_use", "id": b["id"], "name": b["name"], "input": {}}})
                        ev("content_block_delta", {"type": "content_block_delta", "index": i, "delta": {
                            "type": "input_json_delta", "partial_json": json.dumps(b["input"])}})
                    ev("content_block_stop", {"type": "content_block_stop", "index": i})
                ev("message_delta", {"type": "message_delta", "delta": {"stop_reason": stop(blocks),
                                     "stop_sequence": None}, "usage": {"output_tokens": 10}})
                ev("message_stop", {"type": "message_stop"})

        class S(socketserver.ThreadingMixIn, http.server.HTTPServer):
            daemon_threads = True
            allow_reuse_address = True

        self.server = S(("127.0.0.1", 0), H)
        self.url = "http://127.0.0.1:%d" % self.server.server_address[1]
        threading.Thread(target=self.server.serve_forever, daemon=True).start()

    def answer_for(self, body):
        tools = {t.get("name"): t for t in body.get("tools") or []}
        form = (tools.get("StructuredOutput") or {}).get("input_schema") or {}
        props = form.get("properties") or {}
        results = sum(1 for m in body.get("messages") or [] if isinstance(m.get("content"), list)
                      for b in m["content"] if isinstance(b, dict) and b.get("type") == "tool_result")
        if "status" in props:
            if results < len(self.tool_steps):
                name, args = self.tool_steps[results]
                return "worker", [{"type": "tool_use", "id": "toolu_fake%d" % results, "name": name,
                                   "input": args}]
            return "worker", [{"type": "tool_use", "id": "toolu_report", "name": "StructuredOutput",
                               "input": worker_report(form, self.answer)}]
        if "next" in props:
            return "checker", [{"type": "tool_use", "id": "toolu_check", "name": "StructuredOutput",
                                "input": check_verdict(form)}]
        return "other", [{"type": "text", "text": "ok"}]

    def codex_answer_for(self, body):
        """Codex's request: the answer form is `text.format.schema`; the worker's scripted calls are function calls to
        the offered tool whose name ends with the scripted one's (Codex names FERB's tools itself)."""
        fmt = ((body.get("text") or {}).get("format") or {})
        form = fmt.get("schema") or {}
        props = form.get("properties") or {}
        done = sum(1 for it in body.get("input") or [] if isinstance(it, dict)
                   and it.get("type") == "function_call_output")
        offered = [t.get("name") or "" for t in body.get("tools") or []]

        def message(obj):
            return {"type": "message", "role": "assistant", "id": "msg_fake%d" % done, "status": "completed",
                    "content": [{"type": "output_text", "text": json.dumps(obj), "annotations": []}]}

        if "status" in props:
            if done < len(self.tool_steps):
                want, args = self.tool_steps[done]
                tail = want.split("__")[-1]
                name = next((n for n in offered if n.endswith(tail)), want)
                return "worker", [{"type": "function_call", "id": "fc_fake%d" % done, "call_id": "call_fake%d" % done,
                                   "name": name, "arguments": json.dumps(args), "status": "completed"}]
            return "worker", [message(worker_report(form, self.answer))]
        if "next" in props:
            return "checker", [message(check_verdict(form))]
        return "other", [message({})]

    def requests(self):
        with self.lock:
            return list(self.seen)

    def stop(self):
        self.server.shutdown()
        self.server.server_close()


def stop(blocks):
    return "tool_use" if any(b["type"] == "tool_use" for b in blocks) else "end_turn"
