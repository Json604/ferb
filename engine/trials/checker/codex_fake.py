"""A fake OpenAI Responses backend over HTTPS on 127.0.0.1, for proving the Codex replay loop with zero real calls.

Codex needs an HTTPS backend origin, so the server uses the trial's throwaway CA (`engine/trials/ca.py`, trusted only
by the Codex program the replay starts through CODEX_CA_CERTIFICATE). Script: the first `POST .../responses` gets a
function call of the tool whose name holds `task_evidence`; once that call's output is in the input, a final
assistant message with the canned verdict as JSON text. Every other path gets 404, which is not enough: Codex
0.166.0 needs its account check (`wham/accounts/check`) answered before a turn (see fake_loop_codex.py's status).
Streamed as the Responses API's server-sent events.

Records per request only the method, the path, the tool names and how many function outputs the input carried.
`invented_auth()` writes a Codex sign-in made of invented values (JWT-shaped, unsigned) for the replay's CODEX_HOME;
nothing in it is a real credential and it is built at run time, never stored in the repository.
"""

import base64
import json
import ssl
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer


def _b64(value):
    return base64.urlsafe_b64encode(json.dumps(value).encode()).rstrip(b"=").decode()


def invented_jwt(claims):
    return "%s.%s.%s" % (_b64({"alg": "none", "typ": "JWT"}), _b64(claims), "invented")


def invented_auth(path):
    exp = int(time.time()) + 7 * 24 * 3600
    auth = {"OPENAI_API_KEY": None, "tokens": {
        "id_token": invented_jwt({"email": "trial@example.invalid", "exp": exp,
                                  "https://api.openai.com/auth": {"chatgpt_plan_type": "plus",
                                                                  "chatgpt_account_id": "acct-invented"}}),
        "access_token": invented_jwt({"exp": exp, "https://api.openai.com/auth": {
            "chatgpt_account_id": "acct-invented", "chatgpt_plan_type": "plus"}}),
        "refresh_token": "invented-refresh-placeholder", "account_id": "acct-invented"},
        "last_refresh": time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime())}
    with open(path, "w", encoding="utf-8") as f:
        json.dump(auth, f)
    return path


class FakeResponses:
    def __init__(self, verdict, cert, key):
        self.verdict = verdict
        self.requests = []
        fake = self

        class Handler(BaseHTTPRequestHandler):
            protocol_version = "HTTP/1.1"

            def log_message(self, *args):
                pass

            def do_GET(self):
                fake.requests.append({"method": "GET", "path": self.path.split("?")[0]})
                self.reply(404, b'{"error": "fake"}', "application/json")

            def do_POST(self):
                length = int(self.headers.get("Content-Length") or 0)
                raw = self.rfile.read(length)
                path = self.path.split("?")[0]
                try:
                    body = json.loads(raw or b"{}")
                except ValueError:
                    body = {}
                if not path.endswith("/responses"):
                    fake.requests.append({"method": "POST", "path": path})
                    self.reply(404, b'{"error": "fake"}', "application/json")
                    return
                tools = [t.get("name") or (t.get("function") or {}).get("name") for t in body.get("tools") or []]
                outputs = [i for i in body.get("input") or [] if i.get("type") == "function_call_output"]
                fake.requests.append({"method": "POST", "path": path, "tools": tools, "outputs": len(outputs)})
                events = fake.answer(body, tools, outputs, len(fake.requests))
                data = "".join("event: %s\ndata: %s\n\n" % (e["type"], json.dumps(e)) for e in events).encode()
                self.reply(200, data, "text/event-stream")

            def reply(self, status, data, ctype):
                self.send_response(status)
                self.send_header("Content-Type", ctype)
                self.send_header("Content-Length", str(len(data)))
                self.end_headers()
                self.wfile.write(data)

        self.server = ThreadingHTTPServer(("127.0.0.1", 0), Handler)
        context = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
        context.load_cert_chain(cert, key)
        self.server.socket = context.wrap_socket(self.server.socket, server_side=True)
        self.url = "https://127.0.0.1:%d" % self.server.server_address[1]
        self.thread = threading.Thread(target=self.server.serve_forever, daemon=True)

    def __enter__(self):
        self.thread.start()
        return self

    def __exit__(self, *exc):
        self.server.shutdown()
        self.server.server_close()

    def answer(self, body, tools, outputs, n):
        rid = "resp_fake_%d" % n
        evidence = next((t for t in tools if t and "task_evidence" in t), None)
        if evidence and not outputs:
            item = {"type": "function_call", "id": "fc_fake_%d" % n, "call_id": "call_fake_%d" % n,
                    "name": evidence, "arguments": json.dumps({"query": "", "limit": 3}), "status": "completed"}
        else:
            item = {"type": "message", "id": "msg_fake_%d" % n, "role": "assistant", "status": "completed",
                    "content": [{"type": "output_text", "text": json.dumps(self.verdict), "annotations": []}]}
        usage = {"input_tokens": 1000 + n, "input_tokens_details": {"cached_tokens": 0}, "output_tokens": 20,
                 "output_tokens_details": {"reasoning_tokens": 0}, "total_tokens": 1020 + n}
        response = {"id": rid, "object": "response", "status": "in_progress", "model": body.get("model"),
                    "output": []}
        done = dict(response, status="completed", output=[item], usage=usage)
        return [{"type": "response.created", "response": response},
                {"type": "response.output_item.added", "output_index": 0, "item": dict(item, status="in_progress")},
                {"type": "response.output_item.done", "output_index": 0, "item": item},
                {"type": "response.completed", "response": done}]
