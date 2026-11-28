"""Offline tests of the trials' sign-in handling: invented sign-ins in temporary folders, no Keychain."""

import base64
import hashlib
import json
import os
import pickle
import shutil
import tempfile
import unittest
from unittest import mock

import signin

NOW = 1_800_000_000.0
FAKE_REFRESH = "fake-codex-refresh-value"
FAKE_ID = "fake-id-token-value"


def b64(obj):
    return base64.urlsafe_b64encode(json.dumps(obj).encode()).rstrip(b"=").decode()


def jwt(exp):
    # Built at run time from invented parts; not signed, as the copy never checks a signature.
    return f"{b64({'alg': 'none'})}.{b64({'exp': exp, 'sub': 'invented'})}.invented-signature"


class CodexCopyTest(unittest.TestCase):
    def setUp(self):
        self.dir = tempfile.mkdtemp(prefix="trial-signin-")
        self.source = os.path.join(self.dir, "codex-home", "auth.json")
        os.makedirs(os.path.dirname(self.source))
        self.dest = os.path.join(self.dir, "copy", "codex-home")

    def tearDown(self):
        shutil.rmtree(self.dir, ignore_errors=True)

    def write(self, login):
        with open(self.source, "w") as f:
            json.dump(login, f)
        with open(self.source, "rb") as f:
            return f.read()

    def login(self, exp, **extra):
        out = {"OPENAI_API_KEY": None, "tokens": {"id_token": FAKE_ID, "access_token": jwt(exp),
                                                   "refresh_token": FAKE_REFRESH, "account_id": "acct-invented"},
               "last_refresh": "2027-01-15T00:00:00.123456789Z"}
        out.update(extra)
        return out

    def test_copy_has_the_placeholder_and_owner_only_modes(self):
        login = self.login(NOW + 5 * 86400)
        raw = self.write(login)
        got = signin.codex_copy(self.source, self.dest, session_hours=4, now=NOW)
        self.assertEqual(got["digest"], hashlib.sha256(raw).hexdigest())
        self.assertEqual(got["expires_at"], NOW + 5 * 86400)
        out = os.path.join(self.dest, "auth.json")
        self.assertEqual(os.stat(out).st_mode & 0o777, 0o600)
        self.assertEqual(os.stat(self.dest).st_mode & 0o777, 0o700)
        with open(out) as f:
            text = f.read()
        copy = json.loads(text)
        self.assertEqual(copy["tokens"]["refresh_token"], "trial-refresh-placeholder")
        expected = json.loads(raw)
        expected["tokens"]["refresh_token"] = "trial-refresh-placeholder"
        self.assertEqual(copy, expected)
        self.assertNotIn(FAKE_REFRESH, text)
        self.assertEqual(os.listdir(self.dest), ["auth.json"])
        self.assertTrue(signin.unchanged(self.source, got["digest"]))
        with open(self.source, "rb") as f:
            self.assertEqual(f.read(), raw)
        self.write(self.login(NOW + 6 * 86400))
        self.assertFalse(signin.unchanged(self.source, got["digest"]))

    def test_refuses_a_token_that_expires_inside_the_session_plus_two_hours(self):
        self.write(self.login(NOW + 5 * 3600))
        with self.assertRaises(signin.SignInError) as caught:
            signin.codex_copy(self.source, self.dest, session_hours=4, now=NOW)
        self.assertIn("tokens.access_token expires", str(caught.exception))
        self.assertFalse(os.path.exists(self.dest))
        signin.codex_copy(self.source, self.dest, session_hours=2.9, now=NOW)

    def test_refuses_when_codex_would_refresh_during_the_session(self):
        self.write(self.login(NOW + 5 * 86400, last_refresh="2026-12-30T00:00:00Z"))  # NOW is 2027-01-15
        with self.assertRaises(signin.SignInError) as caught:
            signin.codex_copy(self.source, self.dest, session_hours=4, now=NOW)
        self.assertIn("last_refresh", str(caught.exception))

    def test_refuses_what_is_not_a_chatgpt_sign_in_and_names_fields_only(self):
        cases = [
            (self.login(NOW + 86400 * 5, OPENAI_API_KEY="invented-api-key-value"), "OPENAI_API_KEY"),
            (self.login(NOW + 86400 * 5, auth_mode="apikey"), "auth_mode"),
            ({"OPENAI_API_KEY": None}, "tokens"),
            ({"tokens": {"access_token": "not-a-jwt-invented", "refresh_token": FAKE_REFRESH}}, "JWT"),
            ({"tokens": {"access_token": f"{b64({})}.{b64({'sub': 'x'})}.s"}}, "exp"),
        ]
        for login, field in cases:
            self.write(login)
            with self.assertRaises(signin.SignInError) as caught:
                signin.codex_copy(self.source, self.dest, session_hours=1, now=NOW)
            text = str(caught.exception)
            self.assertIn(field, text)
            for value in (FAKE_REFRESH, "invented-api-key-value", "not-a-jwt-invented"):
                self.assertNotIn(value, text)


class ClaudeTest(unittest.TestCase):
    def test_service_name_matches_the_daemon(self):
        # By hand from sign_in.rs keychain_service: sha256("/FX/home" joined with "claude-home"), first 8 hex.
        # printf '%s' /FX/home/claude-home | shasum -a 256 -> bf5b1087bb3d...
        self.assertEqual(signin.claude_service("/FX/home"), "Claude Code-credentials-bf5b1087")
        # The Python-recorded fixture engine/fixtures/device/installer.json, scenario checkout_purge.
        self.assertEqual(signin.claude_service("/private/tmp/ferb-device-fx/checkout_purge/.ferb"),
                         "Claude Code-credentials-98675799")

    def item(self, expires_at):
        return json.dumps({"claudeAiOauth": {"accessToken": "fake-claude-access-value",
                                             "refreshToken": "fake-claude-refresh-value",
                                             "expiresAt": int(expires_at * 1000), "scopes": ["user:inference"]}
                           }).encode() + b"\n"

    def test_keeps_only_the_access_token_and_hides_it(self):
        asked = []

        def reader(service):
            asked.append(service)
            return self.item(NOW + 6 * 3600)

        tok = signin.claude_access_token("svc-invented", session_hours=5, reader=reader, now=NOW)
        self.assertEqual(asked, ["svc-invented"])
        self.assertEqual(tok.env(), {"FERB_TRIAL_CLAUDE_TOKEN": "fake-claude-access-value"})
        self.assertEqual(tok.expires_at, NOW + 6 * 3600)
        for shown in (repr(tok), str(tok), f"{tok}", "%s" % tok, f"{tok!r}"):
            self.assertNotIn("fake-claude-access-value", shown)
        held = [getattr(tok, s) for s in type(tok).__slots__]
        self.assertNotIn("fake-claude-refresh-value", repr(held))
        self.assertFalse(hasattr(tok, "__dict__"))
        with self.assertRaises(TypeError):
            pickle.dumps(tok)

    def test_refuses_a_token_that_expires_inside_the_session_plus_thirty_minutes(self):
        with self.assertRaises(signin.SignInError) as caught:
            signin.claude_access_token("svc", session_hours=5, reader=lambda s: self.item(NOW + 5.4 * 3600),
                                       now=NOW)
        self.assertNotIn("fake-claude", str(caught.exception))
        signin.claude_access_token("svc", session_hours=5, reader=lambda s: self.item(NOW + 5.6 * 3600), now=NOW)

    def test_refuses_an_item_without_the_fields(self):
        for raw in (b"not json", b'{"claudeAiOauth": {}}', b'{"claudeAiOauth": {"accessToken": "x"}}'):
            with self.assertRaises(signin.SignInError):
                signin.claude_access_token("svc", 1, reader=lambda s, raw=raw: raw, now=NOW)

    def test_the_default_reader_refuses_without_the_real_switch(self):
        env = {k: v for k, v in os.environ.items() if k != "FERB_TRIALS_REAL"}
        with mock.patch.dict(os.environ, env, clear=True), \
                mock.patch("subprocess.run", side_effect=AssertionError("security must not run")):
            with self.assertRaises(signin.SignInError) as caught:
                signin.claude_access_token("svc", 1, now=NOW)
        self.assertIn("FERB_TRIALS_REAL", str(caught.exception))


if __name__ == "__main__":
    unittest.main()
