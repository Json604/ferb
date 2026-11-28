"""Runs ONE recorded check request (`off.json` or `on.json` from `trials-harness checks`) through FERB.app's pinned
model program the way FERB runs a checker, and writes the verdict and usage to a result file.

    python3 -I replay.py --request on.json --spans spans.db --harness <trials-harness> --runtime claude \\
        --base-url http://127.0.0.1:<relay> --proxy-port <refuse-all> --out result.json
    (Claude: the access token in the caller's environment, CLAUDE_CODE_OAUTH_TOKEN, never on the command line)
    python3 -I replay.py ... --runtime codex --base-url https://127.0.0.1:<relay> --auth-json <a copy> \\
        --ca-cert <relay CA> --proxy-port <refuse-all> --out result.json

How FERB runs a checker, and where this follows it:
- Claude Code (engine/crates/ferb-runtimes/src/claude/transport.rs `command`, `environment`; claude/mod.rs `options`,
  `content`, `first_frame`): the same flags (stream-json both ways, an empty system prompt and tool list, the FERB
  tools allowed by name, dontAsk, strict MCP config, no setting sources, no session persistence, user messages
  replayed, the answer schema's Anthropic form as `--json-schema`), the same environment keys (telemetry and error
  reports off, nonessential traffic off, the hour cache TTL, tool search off, the MCP idle timeout off, the SDK's entry
  point and version, a worker run's compaction window), the SDK's `initialize` control request, then one user frame:
  FERB's instructions and context as text blocks, the cache marker on the instructions (the request's `cacheable`).
- Codex (codex/mod.rs `command`, `provider_entry`; codex/stream.rs `start_params`, `turn_params`): `app-server --stdio
  --strict-config`, every model-visible feature FERB disables, skills off, a worker run's compaction limit, FERB's
  MCP server settings, FERB's provider with the trial base URL, then `initialize`, `initialized`, `thread/start`
  (ephemeral, read-only, never approval), `turn/start` with the checker's answer schema as `outputSchema`.
- FERB's MCP server is replaced by `mcp_evidence.py` over the request and the spans extract.

Differences from a check inside FERB (named; each the same for off and on): the whole context goes as one text part
(FERB's parts boundaries aren't recorded; only the cache marker's place changes); no model catalog file is passed to
Codex (its bundled catalog is used) and Codex's cached-template resume is not taken (a fresh ephemeral thread); the
tool listing is FERB.app's today (every tool in full; the tool core is a separate switch).

Safety, enforced here:
- The base URL must be on 127.0.0.1 or localhost (`loopback_url`): the program can reach a model only through the
  caller's counting relay (or a test's fake). Every other connection goes to the given refuse-all proxy
  (HTTPS_PROXY, HTTP_PROXY, ALL_PROXY), with NO_PROXY=127.0.0.1,localhost.
- The program's environment is built from nothing (`claude_env`, `codex_env`): a temporary HOME, CLAUDE_CONFIG_DIR
  and CODEX_HOME under a fresh owner-only folder, removed at the end; the owner's ~/.claude, ~/.codex and ~/.ferb
  are never named.
- The Claude token is read from the caller's environment variable only and passed in the program's environment; the
  Codex sign-in is copied (0600) from the file the caller names into the temporary CODEX_HOME, its refresh address
  pointed at the caller's URL. Neither value is printed or logged; every text written to the result is scrubbed of
  the token and of the sign-in's token fields (`Scrub`).
- Only the program this script started is ever stopped.
"""

import argparse
import json
import os
import queue
import secrets
import shutil
import stat
import subprocess
import sys
import tempfile
import threading
import time
from urllib.parse import urlparse

HERE = os.path.dirname(os.path.abspath(__file__))
MCP_SCRIPT = os.path.join(HERE, "mcp_evidence.py")
APP = "/Applications/FERB.app/Contents/Resources/node/node_modules"
CLAUDE_BIN = APP + "/@anthropic-ai/claude-code-darwin-arm64/claude"
CODEX_BIN = APP + "/@openai/codex-darwin-arm64/vendor/aarch64-apple-darwin/bin/codex"
PYTHON = "/usr/bin/python3"
TOKEN_VAR = "CLAUDE_CODE_OAUTH_TOKEN"

# ferb-runtimes claude/transport.rs:21-22, claude/mod.rs:36,41,87-112 (tests/test_checker.py checks they still read so)
SDK_VERSION = "0.2.174"
CLAUDE_CODE_VERSION = "2.1.310"
STRUCTURED_OUTPUT = "StructuredOutput"
CACHE_MARKER = {"type": "ephemeral", "ttl": "1h"}
AUTO_COMPACT_WINDOW = "CLAUDE_CODE_AUTO_COMPACT_WINDOW"
REPLY_ROOM, COMPACT_BUFFER, WINDOW_BOUNDS = 20_000, 13_000, (100_000, 1_000_000)
MESSAGES_TTL = ("CLAUDE_CODE_MESSAGES_PROMPT_CACHE_TTL", "5m")
# ferb-worker fresh_run.rs:33-42 (RUN-485): the runtime's own compaction, the net
NET_AT_MOST, NET_WINDOW_PERCENT = 245_000, 90
# ferb-runtimes codex/mod.rs:26-93
CODEX_VERSION = "0.166.0"
DISABLED = ["shell_tool", "unified_exec", "shell_snapshot", "multi_agent", "multi_agent_v2", "apps", "plugins",
            "remote_plugin", "tool_suggest", "skill_search", "hooks", "browser_use", "browser_use_external",
            "in_app_browser", "computer_use", "image_generation", "view_image", "goals", "sleep_tool",
            "code_mode_host", "skill_mcp_dependency_install"]
SKILLS_OFF = ["-c", "skills.include_instructions=false", "-c", "skills.bundled.enabled=false"]
PROVIDER_ID = "ferb_chatgpt"
MCP_STARTUP_TIMEOUT_S = 120
MCP_TOOL_TIMEOUT_S = 7 * 24 * 3600


def loopback_url(url, schemes):
    """The URL, when it is on this Mac's loopback with one of `schemes`; else ValueError."""
    u = urlparse(url)
    if u.scheme not in schemes or u.hostname not in ("127.0.0.1", "localhost") or not u.port:
        raise ValueError("the base URL must be %s on 127.0.0.1 or localhost with a port" % "/".join(schemes))
    return url.rstrip("/")


def mcp_name(name):
    return name.replace(".", "_")


def net(limits):
    window = int(limits.get("context_window") or 0)
    return min(NET_AT_MOST, window * NET_WINDOW_PERCENT // 100)


def auto_compact_window(at):
    return max(WINDOW_BOUNDS[0], min(WINDOW_BOUNDS[1], at + REPLY_ROOM + COMPACT_BUFFER))


def mcp_server(request_path, spans, harness, log):
    return PYTHON, ["-I", MCP_SCRIPT, "--request", request_path, "--spans", spans, "--harness", harness,
                    "--log", log]


def content(request):
    """claude/mod.rs `content`: the instructions and the parts as text blocks, the marker after part `cacheable`."""
    texts = [request["system"]] + list(request["parts"])
    cacheable = request.get("cacheable", 0)
    marked = cacheable if 0 < cacheable <= len(request["parts"]) else 0
    blocks = []
    for i, text in enumerate(texts):
        if text:
            blocks.append({"type": "text", "text": text})
        if i == marked and blocks:
            blocks[-1]["cache_control"] = dict(CACHE_MARKER)
    return blocks


def tail_after_marker(request):
    kept = [b for b in content(request) if b["type"] != "text" or b["text"].strip()]
    marks = [i for i, b in enumerate(kept) if "cache_control" in b]
    return not marks or marks[-1] + 1 < len(kept)


def claude_argv(cli, request, model, mcp_command, mcp_args):
    """transport.rs `command` for a worker-mode run (the checker) with FERB's options."""
    allowed = sorted("mcp__ferb__" + mcp_name(t["name"]) for t in request["tools"])
    cmd = [cli, "--output-format", "stream-json", "--verbose", "--system-prompt", "", "--tools", ""]
    if allowed:
        cmd += ["--allowedTools", ",".join(allowed)]
    if model:
        cmd += ["--model", model]
    cmd += ["--permission-mode", "dontAsk"]
    servers = {"ferb": {"type": "stdio", "command": mcp_command, "args": mcp_args, "env": {}}}
    cmd += ["--mcp-config", json.dumps({"mcpServers": servers})]
    cmd += ["--strict-mcp-config", "--setting-sources=", "--no-session-persistence", "--replay-user-messages"]
    if request.get("effort"):
        cmd += ["--effort", request["effort"]]
    if request.get("answer_schema_anthropic"):
        cmd += ["--json-schema", json.dumps(request["answer_schema_anthropic"])]
    cmd += ["--input-format", "stream-json"]
    return cmd


def proxy_env(proxy_port):
    proxy = "http://127.0.0.1:%d" % int(proxy_port)
    return {"HTTPS_PROXY": proxy, "HTTP_PROXY": proxy, "ALL_PROXY": proxy, "https_proxy": proxy,
            "http_proxy": proxy, "all_proxy": proxy, "NO_PROXY": "127.0.0.1,localhost",
            "no_proxy": "127.0.0.1,localhost"}


def claude_env(request, base_url, proxy_port, token, folder):
    """claude/mod.rs `options` and transport.rs `environment`, built from nothing in `folder`."""
    env = {"PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "HOME": os.path.join(folder, "home"),
           "TMPDIR": os.path.join(folder, "tmp"), "LANG": "en_US.UTF-8"}
    env.update({
        "ANTHROPIC_BASE_URL": loopback_url(base_url, ("http", "https")),
        "DISABLE_TELEMETRY": "1",
        "CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC": "1",
        "DISABLE_ERROR_REPORTING": "1",
        "ANTHROPIC_API_KEY": "",
        "ANTHROPIC_AUTH_TOKEN": "",
        TOKEN_VAR: token,
        "CLAUDE_CODE_MCP_TOOL_IDLE_TIMEOUT": "0",
        "CLAUDE_CONFIG_DIR": os.path.join(folder, "claude-config"),
        "CLAUDE_CODE_PROMPT_CACHE_TTL": "1h",
        "ENABLE_TOOL_SEARCH": "false",
    })
    if tail_after_marker(request):
        env[MESSAGES_TTL[0]] = MESSAGES_TTL[1]
    at = net(request.get("model_limits") or {})
    if at:
        env[AUTO_COMPACT_WINDOW] = str(auto_compact_window(at))
    env["CLAUDE_CODE_ENTRYPOINT"] = "sdk-py"
    env["CLAUDE_AGENT_SDK_VERSION"] = SDK_VERSION
    env["CLAUDE_CODE_SDK_READS_SESSION_STATE"] = "1"
    env.update(proxy_env(proxy_port))
    return env


def toml(value):
    """codex/mod.rs `toml`: strings and keys as JSON strings, inline tables."""
    if isinstance(value, dict):
        return "{" + ", ".join("%s = %s" % (json.dumps(k), toml(v)) for k, v in value.items()) + "}"
    return json.dumps(value)


def provider_entry(base_url):
    return {"name": "OpenAI", "base_url": base_url, "wire_api": "responses", "requires_openai_auth": True,
            "supports_websockets": False, "http_headers": {"version": CODEX_VERSION},
            "env_http_headers": {"openai-organization": "OPENAI_ORGANIZATION", "openai-project": "OPENAI_PROJECT"}}


def codex_argv(binary, request, base_url, mcp_command, mcp_args, chatgpt_base_url=None):
    """codex/mod.rs `command` for a worker-mode run (the checker), FERB's provider at the trial base URL."""
    cmd = [binary, "app-server", "--stdio", "--strict-config"]
    for feature in DISABLED:
        cmd += ["--disable", feature]
    cmd += SKILLS_OFF
    at = net(request.get("model_limits") or {})
    if at:
        cmd += ["-c", "model_auto_compact_token_limit=%d" % at]
    cmd += ["-c", "mcp_servers.ferb.command=%s" % json.dumps(mcp_command),
            "-c", "mcp_servers.ferb.args=%s" % json.dumps(mcp_args),
            "-c", "mcp_servers.ferb.env={}",
            "-c", 'mcp_servers.ferb.default_tools_approval_mode="approve"',
            "-c", "mcp_servers.ferb.startup_timeout_sec=%d" % MCP_STARTUP_TIMEOUT_S,
            "-c", "mcp_servers.ferb.tool_timeout_sec=%d" % MCP_TOOL_TIMEOUT_S]
    base = loopback_url(base_url, ("https",))
    if chatgpt_base_url:
        cmd += ["-c", "chatgpt_base_url=%s" % toml(loopback_url(chatgpt_base_url, ("https",)))]
    for key, value in [("model_providers.ferb_chatgpt", provider_entry(base)), ("model_provider", PROVIDER_ID),
                       ("approval_policy", "never"), ("sandbox_mode", "read-only"), ("web_search", "disabled"),
                       ("cli_auth_credentials_store", "file"), ("analytics.enabled", False)]:
        cmd += ["-c", "%s=%s" % (key, toml(value))]
    return cmd


def codex_env(folder, proxy_port, ca_cert, refresh_url):
    env = {"PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "HOME": os.path.join(folder, "codex-user"),
           "CODEX_HOME": os.path.join(folder, "codex-home"), "TMPDIR": os.path.join(folder, "tmp"),
           "RUST_LOG": "trace", "LANG": "en_US.UTF-8"}
    if ca_cert:
        env["CODEX_CA_CERTIFICATE"] = ca_cert
    if refresh_url:
        env["CODEX_REFRESH_TOKEN_URL_OVERRIDE"] = loopback_url(refresh_url, ("http", "https"))
    env.update(proxy_env(proxy_port))
    return env


class Scrub:
    """Removes the secrets this run holds from any text before it is written."""

    def __init__(self, values):
        self.values = sorted({v for v in values if v and len(v) >= 8}, key=len, reverse=True)

    def text(self, t):
        for v in self.values:
            t = t.replace(v, "<redacted>")
        return t

    def value(self, v):
        return json.loads(self.text(json.dumps(v)))


class Program:
    """The started program, its stdout read line by line on a thread."""

    def __init__(self, argv, env, cwd, stderr_path):
        self.err = open(stderr_path, "wb")
        self.proc = subprocess.Popen(argv, env=env, cwd=cwd, stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                                     stderr=self.err, start_new_session=True)
        self.lines = queue.Queue()
        threading.Thread(target=self._read, daemon=True).start()

    def _read(self):
        for raw in self.proc.stdout:
            self.lines.put(raw.decode("utf-8", "replace"))
        self.lines.put(None)

    def write(self, value):
        self.proc.stdin.write((json.dumps(value) + "\n").encode())
        self.proc.stdin.flush()

    def next(self, deadline):
        left = deadline - time.monotonic()
        if left <= 0:
            raise TimeoutError("the program gave no answer in time")
        line = self.lines.get(timeout=left)
        if line is None:
            raise EOFError("the program ended (exit %s)" % self.proc.poll())
        try:
            return json.loads(line)
        except ValueError:
            return None

    def close(self):
        try:
            self.proc.stdin.close()
        except OSError:
            pass
        try:
            self.proc.wait(timeout=15)
        except subprocess.TimeoutExpired:
            self.proc.terminate()  # only the program this script started
            try:
                self.proc.wait(timeout=5)
            except subprocess.TimeoutExpired:
                self.proc.kill()
                self.proc.wait()
        self.err.close()
        return self.proc.returncode


def private_folder():
    folder = tempfile.mkdtemp(prefix="trials-replay-")
    os.chmod(folder, 0o700)
    for sub in ("home", "tmp", "claude-config", "codex-home", "codex-user", "work"):
        os.makedirs(os.path.join(folder, sub), mode=0o700)
    return folder


def read_log(path):
    if not os.path.exists(path):
        return []
    with open(path, encoding="utf-8") as f:
        return [json.loads(line) for line in f if line.strip()]


def unwire(harness, wire, folder):
    path = os.path.join(folder, "tmp", "answer.json")
    with open(path, "w", encoding="utf-8") as f:
        json.dump(wire, f)
    out = subprocess.run([harness, "unwire", path], capture_output=True, text=True, env={"PATH": "/usr/bin:/bin"})
    return json.loads(out.stdout) if out.returncode == 0 else wire


def run_claude(a, request, request_path, folder, token, timeout):
    log = os.path.join(folder, "mcp.jsonl")
    command, args = mcp_server(request_path, a.spans, a.harness, log)
    model = a.model or request.get("claude_model") or request.get("model")
    argv = claude_argv(a.claude_bin, request, model, command, args)
    env = claude_env(request, a.base_url, a.proxy_port, token, folder)
    p = Program(argv, env, os.path.join(folder, "work"), os.path.join(folder, "stderr.txt"))
    out = {"tool_calls": [], "mcp_servers": None}
    deadline = time.monotonic() + timeout
    try:
        rid = "req_1_%s" % secrets.token_hex(4)
        p.write({"type": "control_request", "request_id": rid, "request": {"subtype": "initialize", "hooks": None}})
        while True:
            m = p.next(deadline)
            if isinstance(m, dict) and m.get("type") == "control_response":
                if (m.get("response") or {}).get("request_id") == rid:
                    break
        p.write({"type": "user", "parent_tool_use_id": None,
                 "message": {"role": "user", "content": content(request)}})
        while True:
            m = p.next(deadline)
            if not isinstance(m, dict):
                continue
            kind = m.get("type")
            if kind == "system" and m.get("subtype") == "init":
                out["mcp_servers"] = m.get("mcp_servers")
            elif kind == "assistant":
                for block in (m.get("message") or {}).get("content") or []:
                    if block.get("type") == "tool_use":
                        out["tool_calls"].append(block.get("name"))
            elif kind == "control_request":
                # FERB's SDK answers only its own hooks and SDK servers; this run has neither
                p.write({"type": "control_response", "response": {
                    "subtype": "error", "request_id": m.get("request_id"), "error": "not supported in this replay"}})
            elif kind == "result":
                wire = m.get("structured_output")
                out.update({"subtype": m.get("subtype"), "is_error": m.get("is_error"),
                            "num_turns": m.get("num_turns"), "duration_ms": m.get("duration_ms"),
                            "total_cost_usd": m.get("total_cost_usd"), "usage": m.get("usage"),
                            "verdict_wire": wire,
                            "verdict": unwire(a.harness, wire, folder) if wire is not None else None,
                            "result_text": m.get("result") if wire is None else None})
                break
    except (TimeoutError, EOFError, queue.Empty) as e:
        out["error"] = str(e) or "timed out"
    finally:
        out["exit_code"] = p.close()
    out["mcp_log"] = read_log(log)
    return out


def run_codex(a, request, request_path, folder, timeout):
    log = os.path.join(folder, "mcp.jsonl")
    command, args = mcp_server(request_path, a.spans, a.harness, log)
    auth = os.path.join(folder, "codex-home", "auth.json")
    shutil.copyfile(a.auth_json, auth)
    os.chmod(auth, stat.S_IRUSR | stat.S_IWUSR)
    argv = codex_argv(a.codex_bin, request, a.base_url, command, args, a.chatgpt_base_url)
    env = codex_env(folder, a.proxy_port, a.ca_cert, a.refresh_url)
    workdir = os.path.join(folder, "work")
    p = Program(argv, env, workdir, os.path.join(folder, "stderr.txt"))
    out = {"tool_calls": [], "usage": []}
    deadline = time.monotonic() + timeout
    ids = iter(range(1, 1_000_000))

    def rpc(method, params):
        ident = next(ids)
        p.write({"id": ident, "method": method, "params": params})
        while True:
            m = p.next(deadline)
            if isinstance(m, dict) and m.get("id") == ident and "method" not in m:
                if "error" in m:
                    raise EOFError("Codex refused %s: %s" % (method, json.dumps(m["error"])[:300]))
                return m.get("result") or {}

    try:
        rpc("initialize", {"clientInfo": {"name": "ferb", "title": "FERB", "version": "0.27"},
                           "capabilities": {"experimentalApi": True}})
        p.write({"method": "initialized"})
        model = a.model or request.get("codex_model") or request.get("model")
        thread = rpc("thread/start", {
            "model": model, "modelProvider": PROVIDER_ID, "cwd": workdir, "approvalPolicy": "never",
            "sandbox": "read-only", "baseInstructions": request["system"], "developerInstructions": "",
            "ephemeral": True, "dynamicTools": [], "environments": [], "selectedCapabilityRoots": [],
            "allowProviderModelFallback": False, "experimentalRawEvents": False})
        thread_id = thread["thread"]["id"]
        turn = {"threadId": thread_id, "input": [{"type": "text", "text": "\n\n".join(request["parts"])}]}
        if request.get("effort"):
            turn["effort"] = request["effort"]
        turn["outputSchema"] = request["answer_schema"]
        turn["environments"] = []
        turn_id = rpc("turn/start", turn)["turn"]["id"]
        final = ""
        while True:
            m = p.next(deadline)
            if not isinstance(m, dict):
                continue
            if "id" in m and "method" in m:
                # a request from Codex (an approval, a question): FERB counts it a violation and refuses
                p.write({"id": m["id"], "error": {"code": -32601, "message": "not supported in this replay"}})
                continue
            method, params = m.get("method"), m.get("params") or {}
            if method == "thread/tokenUsage/updated":
                out["usage"].append((params.get("tokenUsage") or {}).get("last"))
            elif method == "item/completed":
                item = params.get("item") or {}
                if item.get("type") == "mcpToolCall":
                    out["tool_calls"].append(item.get("tool"))
                elif item.get("type") == "agentMessage" and item.get("phase") in (None, "final_answer"):
                    final = item.get("text") or ""
            elif method == "turn/completed" and (params.get("turn") or {}).get("id") == turn_id:
                t = params["turn"]
                out["status"] = t.get("status")
                out["turn_error"] = t.get("error")
                try:
                    out["verdict"] = json.loads(final)
                except ValueError:
                    out["verdict"] = None
                    out["result_text"] = final
                break
    except (TimeoutError, EOFError, queue.Empty, KeyError) as e:
        out["error"] = str(e) or "timed out"
    finally:
        out["exit_code"] = p.close()
    out["mcp_log"] = read_log(log)
    return out


def secrets_of_auth(path):
    """The sign-in's token values (to scrub them from what is written), never printed."""
    try:
        with open(path, encoding="utf-8") as f:
            auth = json.load(f)
    except (OSError, ValueError):
        return []
    found = []
    stack = [auth]
    while stack:
        v = stack.pop()
        if isinstance(v, dict):
            stack.extend(v.values())
        elif isinstance(v, list):
            stack.extend(v)
        elif isinstance(v, str) and len(v) >= 16:
            found.append(v)
    return found


def main(argv=None):
    ap = argparse.ArgumentParser(description="Run one recorded check request through FERB.app's pinned program.")
    ap.add_argument("--request", required=True)
    ap.add_argument("--spans", required=True)
    ap.add_argument("--harness", required=True)
    ap.add_argument("--runtime", choices=["claude", "codex"], required=True)
    ap.add_argument("--base-url", required=True)
    ap.add_argument("--proxy-port", type=int, required=True)
    ap.add_argument("--out", required=True)
    ap.add_argument("--model")
    ap.add_argument("--timeout", type=float, default=900)
    ap.add_argument("--token-var", default=TOKEN_VAR)
    ap.add_argument("--claude-bin", default=CLAUDE_BIN)
    ap.add_argument("--codex-bin", default=CODEX_BIN)
    ap.add_argument("--auth-json")
    ap.add_argument("--ca-cert")
    ap.add_argument("--refresh-url")
    ap.add_argument("--chatgpt-base-url")
    ap.add_argument("--keep-folder", action="store_true", help="keep the temporary folder (debugging)")
    a = ap.parse_args(argv)
    request_path = os.path.abspath(a.request)
    with open(request_path, encoding="utf-8") as f:
        request = json.load(f)
    a.spans, a.harness = os.path.abspath(a.spans), os.path.abspath(a.harness)
    folder = private_folder()
    try:
        if a.runtime == "claude":
            token = os.environ.get(a.token_var, "")
            if not token:
                sys.exit("set %s in this program's environment" % a.token_var)
            scrub = Scrub([token])
            result = run_claude(a, request, request_path, folder, token, a.timeout)
        else:
            if not a.auth_json:
                sys.exit("--auth-json (a copy of a Codex sign-in) is required for codex")
            scrub = Scrub(secrets_of_auth(a.auth_json))
            result = run_codex(a, request, request_path, folder, a.timeout)
        result.update({"runtime": a.runtime, "kind": request.get("kind"), "check_span": request.get("check_span"),
                       "model": a.model or request.get("model")})
        if result.get("error") or result.get("exit_code") not in (0, None) and not result.get("verdict"):
            with open(os.path.join(folder, "stderr.txt"), encoding="utf-8", errors="replace") as f:
                result["stderr_tail"] = f.read()[-3000:]
        with open(a.out, "w", encoding="utf-8") as f:
            json.dump(scrub.value(result), f, indent=1)
    finally:
        if a.keep_folder:
            print("kept", folder, file=sys.stderr)
        else:
            shutil.rmtree(folder, ignore_errors=True)


if __name__ == "__main__":
    main()
