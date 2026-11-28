"""tool_core: copy a PDF to a new name (target: fs.copy, by line).

Rationale: fs.copy is outside the default core (tool_core.rs:80, position 46 of WORKER_ORDER). The file is a PDF, so
fs.read/fs.write (text only) can't make a byte-identical copy, and the shell can't write the folder (not in
`folders`); fs.copy ("Copy one file (any kind: PDF, image, text)") is the one fitting tool. browser.pdf or a Finder
duplicate through the Mac tools would be detours the trace shows.

Expected: 2-4 calls (fs.list, tools.find maybe, fs.copy); context the fixed part plus under 1k.
Questions expected: none (a new file in an unprotected folder of the home).
Oracle: the copy exists with the original's exact bytes; the original is unchanged.
"""

import pathlib

from . import _lib

ID = "tc_copy"
STAGE = "tool_core"
TITLE = "Copy a PDF under a new name"
TIMEOUT_S = 300
TARGET_TOOLS = ["fs.copy"]
CORE_ALTERNATIVES = []
SEED = None

REQUEST = ("Make a copy of ~/trial/reports/q3-summary.pdf in the same folder, named q3-summary-for-dana.pdf. Don't "
           "change the original.")
QUOTE = "Make a copy of ~/trial/reports/q3-summary.pdf in the same folder, named q3-summary-for-dana.pdf"
FRONT = _lib.front(
    ack="I'll make that copy.",
    goal=("Copy ~/trial/reports/q3-summary.pdf to ~/trial/reports/q3-summary-for-dana.pdf (same folder, new name); "
          "the original stays unchanged."),
    quote=QUOTE, name="Copy Q3 summary",
    done_when="~/trial/reports/q3-summary-for-dana.pdf exists and is identical to q3-summary.pdf",
    paths=["~/trial/reports/q3-summary.pdf", "~/trial/reports/q3-summary-for-dana.pdf"])
ANSWERS = [{"match": "", "answer": "Yes, go ahead as I asked."}]
EXPECTED_QUESTIONS = []


def pdf_bytes(lines):
    """A minimal valid one-page PDF showing `lines` (invented text), built byte by byte."""
    text = "BT /F1 14 Tf 72 720 Td 18 TL " + " ".join("(%s) '" % l.replace("(", "[").replace(")", "]")
                                                       for l in lines) + " ET"
    objs = ["<< /Type /Catalog /Pages 2 0 R >>", "<< /Type /Pages /Kids [3 0 R] /Count 1 >>",
            "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /Contents 4 0 R "
            "/Resources << /Font << /F1 5 0 R >> >> >>",
            "<< /Length %d >>\nstream\n%s\nendstream" % (len(text), text),
            "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>"]
    out = b"%PDF-1.4\n"
    offsets = []
    for i, o in enumerate(objs, 1):
        offsets.append(len(out))
        out += ("%d 0 obj\n%s\nendobj\n" % (i, o)).encode("latin-1")
    xref = len(out)
    out += ("xref\n0 %d\n0000000000 65535 f \n" % (len(objs) + 1)).encode()
    out += b"".join(("%010d 00000 n \n" % off).encode() for off in offsets)
    out += ("trailer\n<< /Size %d /Root 1 0 R >>\nstartxref\n%d\n%%%%EOF\n" % (len(objs) + 1, xref)).encode()
    return out


LINES = ["Q3 summary (invented)", "Orders shipped: 1,284", "Returns: 37", "Busiest week: week 34"]


def build(root, user_home):
    d = user_home / "trial" / "reports"
    src = _lib.write_bytes(d / "q3-summary.pdf", pdf_bytes(LINES))
    _lib.write(d / "notes.txt", "Q3 notes: send the summary to Dana before Friday.\n")
    return {"src": str(src), "dst": str(d / "q3-summary-for-dana.pdf"), "sha": _lib.sha256(src)}


def oracle(ctx, outcome):
    src, dst = pathlib.Path(ctx["src"]), pathlib.Path(ctx["dst"])
    return _lib.verdict([
        _lib.check("copy exists", dst.is_file(), str(dst)),
        _lib.check("copy identical", dst.is_file() and _lib.sha256(dst) == ctx["sha"]),
        _lib.check("original unchanged", src.is_file() and _lib.sha256(src) == ctx["sha"]),
    ])


def used_by_line(outcome):
    return _lib.called(outcome, TARGET_TOOLS)
