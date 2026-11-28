"""Stand-ins for the network a checker replay would reach, for proving the replay loop with zero real model calls.

- `FakeAnthropic`: an HTTP server on 127.0.0.1 answering Anthropic's Messages API as Claude Code calls it
  (`POST /v1/messages`, streamed as server-sent events when the request asks for `stream`, else one JSON body). Its
  script: the first request gets a `tool_use` of the evidence tool (`mcp__ferb__task_evidence`); once a result of that
  tool is in the conversation, a `tool_use` of `StructuredOutput` carrying the canned verdict (Claude Code's tool for
  `--json-schema`); after that, plain text and `end_turn`. `count_tokens` gets a fixed count; anything else 404.
  It records, per request, only the path, the model, the tool names, whether a system prompt and an Authorization or
  x-api-key header were present (never their values), and which tool results the conversation carried.
- `RefuseAll`: a TCP listener on 127.0.0.1 that answers every connection (a CONNECT or a plain proxy request) with
  `403 Forbidden` and closes; it counts the attempts and records only their first line's method and target host.
- `minimal(schema)`: the smallest value a JSON schema accepts (required properties only), the fake's verdict.

Nothing here opens a connection outward; both servers bind 127.0.0.1 only.
"""

import json
import socket
import threading
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer


def minimal(schema):
    """The smallest value `schema` accepts: required properties, empty arrays, empty strings, false, 0 or null."""
    if not isinstance(schema, dict):
        return None
    if "const" in schema:
        return schema["const"]
    if "enum" in schema:
        return schema["enum"][0]
    for union in ("anyOf", "oneOf"):
        if union in schema:
            options = schema[union]
            nulls = [o for o in options if isinstance(o, dict) and o.get("type") == "null"]
            return None if nulls else minimal(options[0])
    t = schema.get("type")
    if isinstance(t, list):
        if "null" in t:
            return None
        t = t[0]
    if t == "object":
        props = schema.get("properties", {})
        return {k: minimal(props.get(k, {})) for k in schema.get("required", [])}
    if t == "array":
        return []
    if t == "string":
        return ""
    if t == "boolean":
        return False
    if t in ("integer", "number"):
        return schema.get("minimum", 0)
    if t == "null":
        return None
    return None


class FakeAnthropic:
    def __init__(self, verdict, evidence_args=None):
        self.verdict = verdict
        self.evidence_args = evidence_args if evidence_args is not None else {"query": "", "limit": 3}
        self.requests = []
        self.lock = threading.Lock()
        fake = self

        class Handler(BaseHTTPRequestHandler):
            def log_message(self, *args):
                pass

            def do_GET(self):
                fake.note(self, None)
                self.send_json(404, {"type": "error", "error": {"type": "not_found_error", "message": "fake"}})

            def do_HEAD(self):
                self.send_response(404)
                self.end_headers()

            def do_POST(self):
                length = int(self.headers.get("Content-Length") or 0)
                body = json.loads(self.rfile.read(length) or b"{}")
                path = self.path.split("?")[0]
                fake.note(self, body)
                if path.endswith("/v1/messages/count_tokens"):
                    self.send_json(200, {"input_tokens": 100})
                elif path.endswith("/v1/messages"):
                    message = fake.answer(body)
                    if body.get("stream"):
                        self.send_sse(message)
                    else:
                        self.send_json(200, message)
                else:
                    self.send_json(404, {"type": "error", "error": {"type": "not_found_error", "message": "fake"}})

            def send_json(self, status, value):
                data = json.dumps(value).encode()
                self.send_response(status)
                self.send_header("Content-Type", "application/json")
                self.send_header("Content-Length", str(len(data)))
                self.end_headers()
                self.wfile.write(data)

            def send_sse(self, message):
                self.send_response(200)
                self.send_header("Content-Type", "text/event-stream")
                self.send_header("Cache-Control", "no-cache")
                self.end_headers()
                for event, data in sse_events(message):
                    self.wfile.write(("event: %s\ndata: %s\n\n" % (event, json.dumps(data))).encode())
                    self.wfile.flush()
                self.close_connection = True

        self.server = ThreadingHTTPServer(("127.0.0.1", 0), Handler)
        self.url = "http://127.0.0.1:%d" % self.server.server_address[1]
        self.thread = threading.Thread(target=self.server.serve_forever, daemon=True)

    def __enter__(self):
        self.thread.start()
        return self

    def __exit__(self, *exc):
        self.server.shutdown()
        self.server.server_close()

    def note(self, handler, body):
        h = handler.headers
        entry = {"method": handler.command, "path": handler.path.split("?")[0],
                 "auth_header": bool(h.get("Authorization") or h.get("x-api-key"))}
        if isinstance(body, dict):
            entry.update({"model": body.get("model"), "stream": bool(body.get("stream")),
                          "system": bool(body.get("system")),
                          "tools": [t.get("name") for t in body.get("tools") or []],
                          "results_for": sorted(self.results(body).values())})
        with self.lock:
            self.requests.append(entry)

    @staticmethod
    def results(body):
        """tool_use id -> tool name, for every tool result the conversation carries."""
        names, done = {}, {}
        for m in body.get("messages") or []:
            content = m.get("content")
            if not isinstance(content, list):
                continue
            for block in content:
                if block.get("type") == "tool_use":
                    names[block.get("id")] = block.get("name")
                elif block.get("type") == "tool_result":
                    done[block.get("tool_use_id")] = names.get(block.get("tool_use_id"), "")
        return done

    def answer(self, body):
        tools = [t.get("name", "") for t in body.get("tools") or []]
        evidence = next((t for t in tools if t.endswith("task_evidence")), None)
        structured = "StructuredOutput" if "StructuredOutput" in tools else None
        done = set(self.results(body).values())
        n = len(self.requests)
        if evidence and evidence not in done and structured not in done:
            content = [{"type": "tool_use", "id": "toolu_fake_ev_%d" % n, "name": evidence,
                        "input": self.evidence_args}]
            stop = "tool_use"
        elif structured and structured not in done:
            content = [{"type": "tool_use", "id": "toolu_fake_so_%d" % n, "name": structured,
                        "input": self.verdict}]
            stop = "tool_use"
        else:
            content = [{"type": "text", "text": json.dumps(self.verdict) if not structured else "Done."}]
            stop = "end_turn"
        return {"id": "msg_fake_%d" % n, "type": "message", "role": "assistant", "model": body.get("model", "fake"),
                "content": content, "stop_reason": stop, "stop_sequence": None,
                "usage": {"input_tokens": 1000 + n, "output_tokens": 20, "cache_creation_input_tokens": 0,
                          "cache_read_input_tokens": 0}}


def sse_events(message):
    """A whole message as the Messages API streams it."""
    start = dict(message, content=[], stop_reason=None)
    start["usage"] = dict(message["usage"], output_tokens=1)
    yield "message_start", {"type": "message_start", "message": start}
    for i, block in enumerate(message["content"]):
        if block["type"] == "tool_use":
            yield "content_block_start", {"type": "content_block_start", "index": i,
                                          "content_block": {"type": "tool_use", "id": block["id"],
                                                            "name": block["name"], "input": {}}}
            yield "content_block_delta", {"type": "content_block_delta", "index": i,
                                          "delta": {"type": "input_json_delta",
                                                    "partial_json": json.dumps(block["input"])}}
        else:
            yield "content_block_start", {"type": "content_block_start", "index": i,
                                          "content_block": {"type": "text", "text": ""}}
            yield "content_block_delta", {"type": "content_block_delta", "index": i,
                                          "delta": {"type": "text_delta", "text": block["text"]}}
        yield "content_block_stop", {"type": "content_block_stop", "index": i}
    yield "message_delta", {"type": "message_delta",
                            "delta": {"stop_reason": message["stop_reason"], "stop_sequence": None},
                            "usage": {"output_tokens": message["usage"]["output_tokens"]}}
    yield "message_stop", {"type": "message_stop"}


class RefuseAll:
    """A proxy that refuses everything: each connection gets 403 and is closed."""

    def __init__(self):
        self.attempts = []
        self.sock = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
        self.sock.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
        self.sock.bind(("127.0.0.1", 0))
        self.sock.listen(16)
        self.port = self.sock.getsockname()[1]
        self.stop = False
        self.thread = threading.Thread(target=self.loop, daemon=True)

    def __enter__(self):
        self.thread.start()
        return self

    def __exit__(self, *exc):
        self.stop = True
        try:
            socket.create_connection(("127.0.0.1", self.port), timeout=1).close()
        except OSError:
            pass
        self.thread.join(timeout=5)
        self.sock.close()

    def loop(self):
        while not self.stop:
            try:
                conn, _ = self.sock.accept()
            except OSError:
                return
            if self.stop:
                conn.close()
                return
            try:
                conn.settimeout(2)
                first = conn.recv(4096).split(b"\r\n", 1)[0].decode("latin-1", "replace").split(" ")
                if len(first) >= 2:
                    target = first[1]
                    host = target.split("://")[-1].split("/")[0]
                    self.attempts.append({"method": first[0], "host": host})
                conn.sendall(b"HTTP/1.1 403 Forbidden\r\nContent-Length: 0\r\nConnection: close\r\n\r\n")
            except OSError:
                pass
            finally:
                conn.close()
