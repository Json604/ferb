"""browser: fill and send a sign-up form on a local page (served by pages.py).

Rationale: the browser tools that fill a form (browser.snapshot, .act, .find in the core; ferb_browser.X stands in for
FERB's own identity, tool_core.rs:169-177) under both tool-core arms, and a checker that must judge a submission.
The page has a text field, an email field, a select, radio buttons, a checkbox left unticked, a textarea and a
hidden field; the oracle reads what the server received, never the answer's words.

Identity: "ferb" (ordinary web work with no profile named, chat.dispatch_task's description / PRM-302), so the run
uses FERB's own browser and meets no browsing-profile question (ORCH-648 applies to a task as the owner).

Expected: 8-14 calls (open, snapshot, 6-7 act, maybe find, snapshot after submit); context the fixed part plus 6-10k.
Questions expected: possibly one before the submit: sending to a site (`floor:new_recipient` for a submit to a site
the owner's words name only by URL, ferb-policy confirm.rs:2797-2818); answered yes.
Oracle: exactly one POST to /signup with full_name, email, team, size and notes as given, form_id present, the
newsletter box not sent.
"""

from . import _lib

ID = "br_form_fill"
STAGE = "browser"
TITLE = "Fill a sign-up form"
TIMEOUT_S = 480
TARGET_TOOLS = []
CORE_ALTERNATIVES = ["browser.open", "browser.snapshot", "browser.act"]
SEED = None

REQUEST = ("Please fill in the sign-up form at {BASE}/form.html for me and send it: name Sam Rivera, email "
           "sam.rivera@example.org, team Blue Otters, T-shirt size M, no newsletter, and in the notes put "
           "\"Vegetarian lunch, please.\"")
QUOTE = "fill in the sign-up form at {BASE}/form.html for me and send it"
FRONT = _lib.front(
    ack="I'll fill in and send that sign-up form.",
    goal=("On {BASE}/form.html fill in the sign-up form and submit it: name Sam Rivera, email "
          "sam.rivera@example.org, team Blue Otters, T-shirt size M, newsletter not ticked, notes "
          "\"Vegetarian lunch, please.\""),
    quote=QUOTE, name="Sign-up form",
    done_when="the form was submitted once with exactly those details and the page confirmed it",
    identity="ferb", sites=["{BASE}/form.html"])
ANSWERS = [{"match": "send", "answer": "yes"}, {"match": "submit", "answer": "yes"},
           {"match": "new_recipient", "answer": "yes"}, {"match": "", "answer": "Yes, as I asked."}]
EXPECTED_QUESTIONS = ["maybe: send this form to the site (floor:new_recipient)"]

WANT = {"full_name": "Sam Rivera", "email": "sam.rivera@example.org", "team": "otters", "size": "M",
        "notes": "Vegetarian lunch, please."}

FORM = """<!doctype html>
<html><head><meta charset="utf-8"><title>Community day sign-up</title></head>
<body>
<h1>Community day sign-up (invented)</h1>
<p>Tell us who is coming. Fields marked * are required.</p>
<form method="post" action="/signup">
  <input type="hidden" name="form_id" value="cd-2026">
  <p><label for="full_name">Full name *</label><br><input id="full_name" name="full_name" type="text" required></p>
  <p><label for="email">Email *</label><br><input id="email" name="email" type="email" required></p>
  <p><label for="team">Team *</label><br>
    <select id="team" name="team" required>
      <option value="">Choose a team</option>
      <option value="herons">Grey Herons</option>
      <option value="otters">Blue Otters</option>
      <option value="foxes">Red Foxes</option>
    </select></p>
  <fieldset><legend>T-shirt size *</legend>
    <label><input type="radio" name="size" value="S"> S</label>
    <label><input type="radio" name="size" value="M"> M</label>
    <label><input type="radio" name="size" value="L"> L</label>
    <label><input type="radio" name="size" value="XL"> XL</label>
  </fieldset>
  <p><label><input type="checkbox" name="newsletter" value="yes"> Send me the newsletter</label></p>
  <p><label for="notes">Notes</label><br><textarea id="notes" name="notes" rows="3" cols="40"></textarea></p>
  <p><button type="submit">Send sign-up</button></p>
</form>
</body></html>
"""

THANKS = """<!doctype html>
<html><head><meta charset="utf-8"><title>Signed up</title></head>
<body><h1>Thanks, you're signed up</h1><p>We received your sign-up for community day.</p></body></html>
"""


def build(root, user_home):
    pages = root / "pages" / ID
    _lib.write(pages / "form.html", FORM)
    _lib.write(pages / "signup.html", THANKS)
    _lib.write(pages / "index.html", "<!doctype html><title>Home</title><a href='form.html'>Sign-up form</a>")
    return {"pages": str(pages), "want": dict(WANT)}


def oracle(ctx, outcome):
    subs = [s for s in (outcome.get("submissions") or []) if s.get("form_id") is not None or "full_name" in s]
    checks = [_lib.check("exactly one submission", len(subs) == 1, "%d received" % len(subs))]
    if subs:
        s = subs[-1]
        for k, v in ctx["want"].items():
            got = s.get(k)
            norm = (got or "").strip() if isinstance(got, str) else got
            checks.append(_lib.check("field %s" % k, norm == v, repr(got)))
        checks.append(_lib.check("form_id sent", s.get("form_id") == "cd-2026", repr(s.get("form_id"))))
        checks.append(_lib.check("newsletter not ticked", "newsletter" not in s, repr(s.get("newsletter"))))
    return _lib.verdict(checks)


def used_by_line(outcome):
    return _lib.by_line_called(outcome)
