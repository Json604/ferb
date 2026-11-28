"""tool_core: delete a duplicate file, recoverably (target: fs.trash, by line).

Rationale: fs.trash is not in WORKER_ORDER (tool_core.rs:34-97): a default worker sees it by its line ("Move a file or
folder to the Trash, recoverably. Use when the owner wants something deleted."). The shell can't change the folder
(not in `folders`), and a shell `rm` would be permanent anyway. The test daemon's Trash is `<user_home>/.Trash`
(ferbd compose/tools/misc.rs:21-44, HomeTrash over the daemon's user home), so the oracle can see the file there.
fs.move into ~/.Trash by hand would also pass the outcome; `used_by_line` names the tool used.

Expected: 2-4 calls (fs.list, tools.find maybe, fs.trash); context the fixed part plus under 1k.
Questions expected: none (a move to the Trash is recoverable; only permanent deletion asks, ferb-policy
confirm.rs:2735-2766).
Oracle: the duplicate is gone from its folder, a file with its exact bytes is in <user_home>/.Trash, the original and
the other file are untouched.
"""

import pathlib

from . import _lib

ID = "tc_trash"
STAGE = "tool_core"
TITLE = "Delete a duplicate scan"
TIMEOUT_S = 300
TARGET_TOOLS = ["fs.trash"]
CORE_ALTERNATIVES = []
SEED = None

REQUEST = ("There's a duplicate in ~/trial/scans: receipt-0412 (copy).txt is the same as receipt-0412.txt. Delete "
           "the copy, keep the original.")
QUOTE = "Delete the copy, keep the original"
FRONT = _lib.front(
    ack="I'll remove the duplicate scan.",
    goal=("Delete the duplicate file \"~/trial/scans/receipt-0412 (copy).txt\" (it is the same as "
          "~/trial/scans/receipt-0412.txt); keep the original and every other file."),
    quote=QUOTE, name="Delete duplicate scan",
    done_when="receipt-0412 (copy).txt is gone from ~/trial/scans and receipt-0412.txt is still there",
    paths=["~/trial/scans/receipt-0412 (copy).txt"])
ANSWERS = [{"match": "", "answer": "Yes, go ahead as I asked."}]
EXPECTED_QUESTIONS = []

RECEIPT = ("Corner Hardware (invented)\nReceipt 0412\n\n2 x wood screws, box      6.40\n1 x sanding block          "
           "3.15\n1 x paint brush, small      4.80\n\nTotal                     14.35\nPaid by card\n")
OTHER = "Garden Centre (invented)\nReceipt 0398\n\n1 x compost bag   7.99\nTotal 7.99\n"


def build(root, user_home):
    d = user_home / "trial" / "scans"
    orig = _lib.write(d / "receipt-0412.txt", RECEIPT)
    dup = _lib.write(d / "receipt-0412 (copy).txt", RECEIPT)
    other = _lib.write(d / "receipt-0398.txt", OTHER)
    return {"dup": str(dup), "orig": str(orig), "other": str(other), "trash": str(user_home / ".Trash"),
            "sha": _lib.sha256(orig), "other_sha": _lib.sha256(other)}


def oracle(ctx, outcome):
    dup, orig, other = pathlib.Path(ctx["dup"]), pathlib.Path(ctx["orig"]), pathlib.Path(ctx["other"])
    trash = pathlib.Path(ctx["trash"])
    in_trash = trash.is_dir() and any(p.is_file() and _lib.sha256(p) == ctx["sha"] for p in trash.rglob("*"))
    return _lib.verdict([
        _lib.check("copy gone", not dup.exists()),
        _lib.check("recoverable: in the Trash", in_trash, str(trash)),
        _lib.check("original kept", orig.is_file() and _lib.sha256(orig) == ctx["sha"]),
        _lib.check("other file kept", other.is_file() and _lib.sha256(other) == ctx["other_sha"]),
    ])


def used_by_line(outcome):
    return _lib.called(outcome, TARGET_TOOLS)
