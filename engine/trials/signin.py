"""Sign-ins for the trials: a refresh-proof copy of FERB's Codex sign-in, and Claude's access token held in memory.

Codex (`codex_copy`). FERB's `codex-home/auth.json` is read once into memory and never written. It must be a ChatGPT
sign-in as FERB accepts one (`ferb-runtimes/src/codex/mod.rs` `chatgpt_login`: a JSON object, no non-empty
`OPENAI_API_KEY`, `auth_mode` not `apikey`, a `tokens` object) with a `tokens.access_token` JWT. The access token's
`exp` (from its base64url payload; the signature is not checked, nothing here trusts it) must be later than now +
the session + 2 hours, or the copy is refused. If `last_refresh` is present, Codex's own refresh schedule (8 days
after the last refresh, as remembered from Codex's source, not verified against the pinned binary) must also fall
after the session, else Codex would try to refresh. The copy has `tokens.refresh_token` replaced by
`"trial-refresh-placeholder"`, so a refresh that slips through carries nothing usable (and the relay refuses it and
stops the trial). It is written to `<dest>/auth.json` 0600 in a 0700 folder; the return value carries the SHA-256 of
the source bytes, so `unchanged(source, digest)` proves after the trial that FERB's file was not touched.

Claude (`claude_service`, `claude_access_token`). Claude Code keeps FERB's sign-in in the Keychain under a service
named from FERB's claude-home (`ferb-daemon/src/areas_b/runtimes/sign_in.rs` `keychain_service`, reproduced exactly).
`claude_access_token` reads that item through `reader(service) -> bytes`; the default reader runs
`/usr/bin/security find-generic-password -s <service> -w` with its output captured in memory, and refuses to run
unless `FERB_TRIALS_REAL=1` is set (this phase never sets it). Only `claudeAiOauth.accessToken` and `expiresAt` are
kept; the parsed object, the refresh token among it, is dropped before returning. The token must outlive now + the
session + 30 minutes. `Token` hides its value from `repr`, `str` and formatting; `.env()` gives
`{"FERB_TRIAL_CLAUDE_TOKEN": value}` for the daemon's environment.

Errors name the field that failed, never a value.
"""

import base64
import datetime
import hashlib
import json
import os
import subprocess
import tempfile
import time

PLACEHOLDER = "trial-refresh-placeholder"
CODEX_MARGIN = 2 * 3600
CLAUDE_MARGIN = 30 * 60
CODEX_REFRESH_DAYS = 8  # inferred from Codex's source (auth refresh interval); not verified on the pinned binary
REAL_ENV = "FERB_TRIALS_REAL"


class SignInError(Exception):
    pass


def _jwt_exp(token, field):
    parts = token.split(".") if isinstance(token, str) else []
    if len(parts) != 3:
        raise SignInError(f"{field} is not a JWT")
    payload = parts[1] + "=" * (-len(parts[1]) % 4)
    try:
        claims = json.loads(base64.urlsafe_b64decode(payload.encode("ascii")))
    except (ValueError, UnicodeError):
        raise SignInError(f"{field} has an unreadable payload") from None
    exp = claims.get("exp") if isinstance(claims, dict) else None
    if isinstance(exp, bool) or not isinstance(exp, (int, float)):
        raise SignInError(f"{field} has no exp")
    return exp


def _last_refresh(value):
    """Seconds since the epoch of Codex's `last_refresh` (RFC 3339), or None when absent or unreadable."""
    if not isinstance(value, str):
        return None
    text = value.strip()
    if text.endswith("Z"):
        text = text[:-1] + "+00:00"
    # Python 3.9's fromisoformat takes at most 6 fraction digits.
    if "." in text:
        head, rest = text.split(".", 1)
        digits = ""
        while rest and rest[0].isdigit():
            digits, rest = digits + rest[0], rest[1:]
        text = head + ("." + digits[:6] if digits else "") + rest
    try:
        when = datetime.datetime.fromisoformat(text)
    except ValueError:
        return None
    if when.tzinfo is None:
        when = when.replace(tzinfo=datetime.timezone.utc)
    return when.timestamp()


def _owner_folder(folder):
    os.makedirs(folder, mode=0o700, exist_ok=True)
    os.chmod(folder, 0o700)


def codex_copy(source, dest_folder, session_hours, now=None):
    """Copy FERB's Codex sign-in to `dest_folder/auth.json` with the refresh token replaced; see the module doc."""
    now = time.time() if now is None else now
    with open(source, "rb") as f:
        raw = f.read()
    digest = hashlib.sha256(raw).hexdigest()
    try:
        login = json.loads(raw.decode("utf-8"))
    except (ValueError, UnicodeDecodeError):
        raise SignInError("auth.json is not JSON") from None
    if not isinstance(login, dict):
        raise SignInError("auth.json is not a JSON object")
    key = login.get("OPENAI_API_KEY")
    if isinstance(key, str) and key:
        raise SignInError("auth.json has OPENAI_API_KEY set: not a ChatGPT sign-in")
    mode = login.get("auth_mode")
    if isinstance(mode, str) and mode.lower() == "apikey":
        raise SignInError("auth.json auth_mode is apikey: not a ChatGPT sign-in")
    tokens = login.get("tokens")
    if not isinstance(tokens, dict):
        raise SignInError("auth.json has no tokens object")
    access = tokens.get("access_token")
    if not isinstance(access, str) or not access:
        raise SignInError("tokens.access_token is missing")
    exp = _jwt_exp(access, "tokens.access_token")
    need = now + session_hours * 3600 + CODEX_MARGIN
    if exp < need:
        raise SignInError(
            f"tokens.access_token expires in {(exp - now) / 3600:.1f} h, needs {(need - now) / 3600:.1f} h")
    refreshed = _last_refresh(login.get("last_refresh"))
    refresh_due = refreshed + CODEX_REFRESH_DAYS * 86400 if refreshed is not None else None
    if refresh_due is not None and refresh_due < now + session_hours * 3600:
        raise SignInError(
            f"last_refresh is {(now - refreshed) / 86400:.1f} days old: Codex would refresh during the session")
    tokens["refresh_token"] = PLACEHOLDER
    out = (json.dumps(login, indent=2) + "\n").encode("utf-8")
    del login, tokens, access
    dest_folder = os.path.abspath(dest_folder)
    _owner_folder(dest_folder)
    fd, tmp = tempfile.mkstemp(dir=dest_folder, prefix=".auth-")
    try:
        os.fchmod(fd, 0o600)
        with os.fdopen(fd, "wb") as f:
            f.write(out)
        os.replace(tmp, os.path.join(dest_folder, "auth.json"))
    except BaseException:
        try:
            os.remove(tmp)
        except FileNotFoundError:
            pass
        raise
    return {"digest": digest, "expires_at": exp, "refresh_due_at": refresh_due}


def unchanged(source, digest):
    """True when `source` still has the SHA-256 `digest`."""
    with open(source, "rb") as f:
        return hashlib.sha256(f.read()).hexdigest() == digest


def claude_service(ferb_home):
    """The Keychain service Claude Code uses for FERB's claude-home (sign_in.rs keychain_service)."""
    # Rust: ferb_home.join("claude-home").to_string_lossy(); os.path.join joins the same way (no normalising).
    home = os.path.join(os.fspath(ferb_home), "claude-home")
    return "Claude Code-credentials-" + hashlib.sha256(home.encode("utf-8")).hexdigest()[:8]


class Token:
    """An access token whose value never shows in repr, str or formatting."""

    __slots__ = ("_value", "expires_at")

    def __init__(self, value, expires_at):
        self._value = value
        self.expires_at = expires_at

    def __repr__(self):
        return f"Token(<hidden>, expires_at={self.expires_at:.0f})"

    __str__ = __repr__

    def __format__(self, spec):
        return repr(self)

    def __reduce__(self):
        raise TypeError("a Token is not pickled")

    def env(self):
        return {"FERB_TRIAL_CLAUDE_TOKEN": self._value}


def _security_reader(service):
    if os.environ.get(REAL_ENV) != "1":
        raise SignInError(f"the Keychain is read only when {REAL_ENV}=1")
    done = subprocess.run(["/usr/bin/security", "find-generic-password", "-s", service, "-w"],
                          capture_output=True)
    if done.returncode != 0:
        raise SignInError(f"security find-generic-password failed with status {done.returncode}")
    return done.stdout


def claude_access_token(service, session_hours, reader=None, now=None):
    """Claude Code's access token for `service`, held as a Token; see the module doc."""
    now = time.time() if now is None else now
    raw = (reader or _security_reader)(service)
    try:
        data = json.loads(raw.decode("utf-8").strip())
    except (ValueError, UnicodeDecodeError, AttributeError):
        raise SignInError("the Keychain item is not JSON") from None
    oauth = data.get("claudeAiOauth") if isinstance(data, dict) else None
    value = oauth.get("accessToken") if isinstance(oauth, dict) else None
    expires_ms = oauth.get("expiresAt") if isinstance(oauth, dict) else None
    del data, oauth, raw
    if not isinstance(value, str) or not value:
        raise SignInError("claudeAiOauth.accessToken is missing")
    if isinstance(expires_ms, bool) or not isinstance(expires_ms, (int, float)):
        raise SignInError("claudeAiOauth.expiresAt is missing")
    expires_at = expires_ms / 1000.0
    need = now + session_hours * 3600 + CLAUDE_MARGIN
    if expires_at < need:
        raise SignInError(
            f"claudeAiOauth.accessToken expires in {(expires_at - now) / 3600:.2f} h, "
            f"needs {(need - now) / 3600:.2f} h")
    return Token(value, expires_at)
