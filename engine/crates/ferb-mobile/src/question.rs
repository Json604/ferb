//! A question as FERB.app shows it (kb PHN-739): the card's header, its one question with the info icon over code's
//! line on whose value it is (T-1346), the task's reason, the payment picture, the why line, the exact thing in its
//! box, the evidence, the buttons, the note and the typed answer's box, all from the approval's own fields (the gateway's `card_parts`, GATE-513, GATE-566), never from its text.
//! Ported from apps/mac/FERBNotch/Sources/NotchCore/DaemonApproval.swift and FERBNotch/ApprovalView.swift so both
//! phones draw the Mac's words; the phone adds only its own lines (the fingerprint, its sheet). The Mac's banner for a
//! question (ferb-daemon areas_b/notify.rs `approval_notice`) is here too, for the phone's notification.

use serde::Serialize;
use serde_json::Value;

/// What a question shows, as FERB.app draws it (ApprovalView.swift).
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Default)]
pub struct QuestionShown {
    /// The card's header (ApprovalView.swift:26): the daemon's `title` (questions.rs `header`), else "Private input
    /// needed" for a hidden input, else "FERB needs your answer". Empty for the planner's question (a bubble, no card).
    pub header: String,
    /// A hidden input (DaemonApproval.swift:53): its field, never buttons.
    pub secret: bool,
    /// The small "from the task" tag (ApprovalView.swift:34): a task's own question, by the daemon's flag.
    pub from_task: bool,
    /// The one question (DaemonApproval.swift:23 `visibleReason`): the daemon's `summary`, else its `reason`.
    pub question: String,
    /// FERB's own words, drawn verbatim (DaemonApproval.swift:26 `plainText`); otherwise Markdown.
    pub plain: bool,
    /// The payment page's picture was captured (GATE-579), or why it couldn't be.
    pub picture: bool,
    pub picture_problem: Option<String>,
    /// Why FERB asks, in grey under the task's reason (GATE-513).
    pub detail: Option<String>,
    /// T-1346: code's line on why FERB counts a value as yours (the daemon's `basis`), behind a small info icon by the
    /// question: a hover shows it on the Mac, a tap on the phones. None for a question without one, or from a Mac
    /// from before.
    pub basis: Option<String>,
    /// The exact thing approved, in its own code box, word for word.
    pub exact: Option<String>,
    /// "The task's reason: …" (or "The task's note: …" for a retry), one small line right under the question (T-1346:
    /// the task's own reason first, in the card's text colour; ApprovalView.swift).
    pub why: Option<String>,
    /// The "App-use evidence" lines, behind a disclosure (ApprovalView.swift:65-73).
    pub evidence: Vec<String>,
    /// Each option's button words, in the options' order (DaemonApproval.swift:49 `optionLabel`); empty for a hidden
    /// input or a question answered by typing.
    pub buttons: Vec<String>,
    /// The line under the buttons (what the 30-minute answer covers, GATE-566).
    pub note: Option<String>,
    /// The typed answer's box (DaemonApproval.swift:69 `answerBox`): "none", "answer" or "correction".
    pub answer_box: String,
    /// The field's placeholder: a hidden input's label ("Code", "Type it here", …) or "Or type your answer…" / "Or
    /// tell FERB what to do instead…" (ApprovalView.swift:95, 103).
    pub field: Option<String>,
    /// The decline beside the field: a hidden input's ("Don't fill in") or "Skip" for a question without choices.
    pub decline: Option<String>,
    /// The field's send button: a hidden input's ("Fill in") or "Send".
    pub send: Option<String>,
    /// The Mac's banner for it when no chat shows it (notify.rs `approval_notice`): "FERB needs you" and "FERB needs
    /// your OK: <question>". None where the Mac posts none (the profile question at setup, the planner's question).
    pub banner_title: Option<String>,
    pub banner_text: Option<String>,
    /// FERB's review of what an import brought in (kb MEM-460): the card is the review's list (`Mobile::memory_review`,
    /// answered item by item), drawn in place of the question's words; the typed answer's box stays.
    pub review: bool,
}

/// The planner's question that waits on the owner (ferb-daemon phone/asking.rs): FERB's own bubble, answered by a
/// message.
pub const CLARIFY: &str = "clarify";

const SECRET_KINDS: [&str; 3] = ["owner_login_code", "owner_admin_password", "owner_secret"];

/// What the owner answered a question that is no longer open (PHN-871), in the question's own button words: the
/// button of the option he chose (`buttons[i]` for `options[i]`, else the choice itself), or the words he typed. None
/// while open, when it expired or was withdrawn, for a hidden input (never its value), for words the Mac didn't keep
/// (a secret FERB hid in them) and for a review answered item by item. `state` is the question entry's state.
// decision: PHN-871
pub fn answered(state: &str, body: &Value) -> Option<String> {
    if !matches!(state, "answered" | "declined") {
        return None;
    }
    let q = shown(body);
    if q.secret || q.review {
        return None;
    }
    let answer = body.get("answer")?;
    let text = |k: &str| {
        answer
            .get(k)
            .and_then(Value::as_str)
            .map(str::trim)
            .filter(|t| !t.is_empty())
            .map(str::to_owned)
    };
    if let Some(said) = text("said") {
        return Some(said);
    }
    let choice = text("choice")?;
    let options: Vec<&str> = body
        .get("options")
        .and_then(Value::as_array)
        .map(|a| a.iter().filter_map(Value::as_str).collect())
        .unwrap_or_default();
    let button = options
        .iter()
        .position(|o| *o == choice)
        .and_then(|i| q.buttons.get(i))
        .filter(|b| !b.trim().is_empty())
        .cloned();
    Some(button.unwrap_or(choice))
}

/// A question from the approval's fields: a question entry's body, or one of `chat.status`'s approvals.
pub fn shown(v: &Value) -> QuestionShown {
    let s = |k: &str| v.get(k).and_then(Value::as_str).map(str::to_owned);
    let some = |k: &str| s(k).filter(|t| !t.is_empty());
    let flag = |k: &str| v.get(k).and_then(Value::as_bool).unwrap_or(false);
    let kind = s("kind").unwrap_or_else(|| "owner_question".into());
    let reason = s("reason").unwrap_or_else(|| "FERB needs your answer.".into());
    if kind == CLARIFY {
        // FERB.app draws the planner's question as its reply bubble, answered from the composer: no card, no banner
        return QuestionShown {
            question: reason,
            answer_box: "none".into(),
            ..QuestionShown::default()
        };
    }
    let capability = s("capability");
    let summary = some("summary");
    let secret = SECRET_KINDS.contains(&kind.as_str());
    let options: Vec<String> = v
        .get("options")
        .and_then(Value::as_array)
        .map(|a| {
            a.iter()
                .map(|o| match o {
                    Value::String(t) => t.clone(),
                    Value::Object(m) => m
                        .get("label")
                        .or_else(|| m.get("text"))
                        .and_then(Value::as_str)
                        .unwrap_or_default()
                        .to_owned(),
                    other => other.to_string(),
                })
                .collect()
        })
        .unwrap_or_default();
    let labels: Vec<String> = v
        .get("labels")
        .and_then(Value::as_array)
        .map(|a| {
            a.iter()
                .map(|l| l.as_str().unwrap_or_default().to_owned())
                .collect()
        })
        .unwrap_or_default();
    let from_task = flag("from_task");
    let options_only = flag("options_only");
    let runtime_switch = v.get("runtime_switch").is_some_and(|r| r.is_object());
    let answer_box = if secret || options.is_empty() {
        "answer"
    } else if options_only || runtime_switch {
        "none"
    } else if flag("corrects") {
        "correction"
    } else if from_task {
        "answer"
    } else {
        "none"
    };
    let buttons = if secret {
        Vec::new()
    } else {
        options
            .iter()
            .enumerate()
            .map(|(i, o)| {
                let l = labels.get(i).map(|l| l.trim()).unwrap_or_default();
                if l.is_empty() {
                    o.clone()
                } else {
                    l.to_owned()
                }
            })
            .collect()
    };
    let field = if secret {
        Some(some("field_label").unwrap_or_else(|| {
            if kind == "owner_login_code" {
                "Code"
            } else {
                "Type it here"
            }
            .into()
        }))
    } else if answer_box == "correction" {
        Some("Or tell FERB what to do instead…".into())
    } else if answer_box == "answer" {
        Some("Or type your answer…".into())
    } else {
        None
    };
    let decline = if secret {
        Some(some("decline_label").unwrap_or_else(|| "Don't fill in".into()))
    } else if answer_box != "none" && options.is_empty() {
        Some("Skip".into())
    } else {
        None
    };
    let send = if secret {
        Some(some("send_label").unwrap_or_else(|| "Fill in".into()))
    } else if answer_box != "none" {
        Some("Send".into())
    } else {
        None
    };
    let why = some("why").map(|w| {
        let lead = if capability.as_deref() == Some("ferb.retry") {
            "The task's note: "
        } else {
            "The task's reason: "
        };
        format!("{lead}{w}")
    });
    let question = summary.clone().unwrap_or_else(|| reason.clone());
    let banner = capability.as_deref() != Some("setup.persona");
    QuestionShown {
        header: some("title").unwrap_or_else(|| {
            if secret {
                "Private input needed"
            } else {
                "FERB needs your answer"
            }
            .into()
        }),
        secret,
        from_task,
        plain: summary.is_some() || capability.as_deref() == Some("ferb.confirm"),
        picture: flag("picture"),
        picture_problem: some("picture_problem"),
        detail: some("detail"),
        basis: some("basis"),
        exact: some("exact"),
        why,
        evidence: v
            .get("evidence")
            .and_then(Value::as_array)
            .map(|a| {
                a.iter()
                    .filter_map(|e| e.as_str().map(str::to_owned))
                    .collect()
            })
            .unwrap_or_default(),
        buttons,
        note: if secret { None } else { some("note") },
        answer_box: answer_box.into(),
        field,
        decline,
        send,
        banner_title: banner.then(|| crate::notify::QUESTION_TITLE.into()),
        banner_text: banner.then(|| format!("{} {question}", crate::notify::QUESTION_LEAD)),
        question,
        review: capability.as_deref() == Some(crate::review::CAPABILITY),
    }
}

/// One line of a question's card as FERB.app draws it at the end of the chat (ApprovalView.swift, not in a card row):
/// what the line is (`role`) and its words. The roles, in the Mac's order: `header`, `context` (the task's title,
/// `NotchModel.questionContext`), `from_task`, `question`, `basis` (behind the info icon by the question), `why`,
/// `picture` (the payment page; its words are why it couldn't be captured, empty when it was), `review` (the review's
/// list), `detail`, `exact`, `evidence` (behind "App-use evidence"; its words are the lines), one `option` per button,
/// `note`, `field` (the typed box's placeholder), `decline`, `send`. Both phones draw their card from these lines and
/// add only their own (the fingerprint line, the private line, "until I'm back"), so a line the Mac shows can't be left
/// out (kb PHN-855; the shared check is engine/fixtures/question-cards).
#[derive(Debug, Clone, PartialEq, Eq, Serialize)]
pub struct QuestionLine {
    pub role: String,
    pub text: String,
}

/// The lines of `s`'s card, under the task's title `context` when FERB.app names one (`questionContext`).
pub fn lines(s: &QuestionShown, context: Option<&str>) -> Vec<QuestionLine> {
    let mut out = Vec::new();
    let mut add = |role: &str, text: &str| {
        out.push(QuestionLine {
            role: role.into(),
            text: text.into(),
        })
    };
    if s.header.is_empty() && s.answer_box == "none" && s.buttons.is_empty() {
        // the planner's question: FERB's bubble, never a card
        return out;
    }
    add("header", &s.header);
    if let Some(c) = context.filter(|c| !c.is_empty()) {
        add("context", c);
    }
    if s.from_task {
        add("from_task", "from the task");
    }
    add("question", &s.question);
    if let Some(b) = &s.basis {
        add("basis", b);
    }
    if let Some(w) = &s.why {
        add("why", w);
    }
    if s.plain {
        // FERB's own question (GATE-513): the payment page, the review's list or the detail, then the exact thing
        if s.picture || s.picture_problem.is_some() {
            add("picture", s.picture_problem.as_deref().unwrap_or(""));
        }
        if s.review {
            add("review", "");
        } else if let Some(d) = &s.detail {
            add("detail", d);
        }
        if let Some(e) = &s.exact {
            add("exact", e);
        }
    } else if let Some(d) = &s.detail {
        add("detail", d);
    }
    if !s.evidence.is_empty() {
        add("evidence", &s.evidence.join("\n"));
    }
    if !s.secret {
        for b in &s.buttons {
            add("option", b);
        }
        if let Some(n) = &s.note {
            add("note", n);
        }
    }
    if s.answer_box != "none" {
        if let Some(f) = &s.field {
            add("field", f);
        }
        if let Some(d) = &s.decline {
            add("decline", d);
        }
        if let Some(t) = &s.send {
            add("send", t);
        }
    }
    out
}

// ---- e2's facts on a question and the pictures FERB shows (PHN-879, GATE-640, ORCH-821) ---------------------------

/// A fact the Mac sends as a string; a number reads as its digits; empty is none.
fn fact(v: &Value, k: &str) -> Option<String> {
    match v.get(k)? {
        Value::String(t) => Some(t.trim().to_owned()).filter(|t| !t.is_empty()),
        Value::Number(n) => Some(n.to_string()),
        _ => None,
    }
}

/// A picture FERB shows the owner, on a question or as a reply's picture card (ORCH-821): its facts only. The bytes are
/// `Mobile::picture(id)` (`pictures.get`), refused on the shared relay (ORCH-807), and gone once the question is
/// answered or the Mac's daemon stops.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Default)]
pub struct ShownPicture {
    pub id: String,
    /// Where it came from: `file`, `page`, `window` or `web` (the Mac's `from`).
    pub source: String,
    pub name: Option<String>,
    pub path: Option<String>,
    pub site: Option<String>,
    pub url: Option<String>,
    pub app: Option<String>,
    pub caption: Option<String>,
    /// Its size in pixels (`w`, `h`), when the Mac knows it.
    pub width: Option<u32>,
    pub height: Option<u32>,
}

impl ShownPicture {
    pub fn read(v: &Value) -> Option<ShownPicture> {
        let size = |k: &str| {
            v.get(k)
                .and_then(Value::as_u64)
                .and_then(|n| u32::try_from(n).ok())
        };
        Some(ShownPicture {
            id: fact(v, "id")?,
            source: fact(v, "from").unwrap_or_default(),
            name: fact(v, "name"),
            path: fact(v, "path"),
            site: fact(v, "site"),
            url: fact(v, "url"),
            app: fact(v, "app"),
            caption: fact(v, "caption"),
            width: size("w"),
            height: size("h"),
        })
    }

    pub fn list(v: Option<&Value>) -> Vec<ShownPicture> {
        v.and_then(Value::as_array)
            .map(|a| a.iter().filter_map(ShownPicture::read).collect())
            .unwrap_or_default()
    }
}

/// The exact thing one of FERB's own checks is about (GATE-640), every value as the card's words say it (redacted the
/// same; a card is its saved name, never digits). A field is none when FERB has no such fact or the kind has none.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Default)]
pub struct QuestionThing {
    /// `payment`, `send`, `delete` or `command`.
    pub kind: String,
    // a payment
    pub amount: Option<String>,
    pub was: Option<String>,
    pub payee: Option<String>,
    pub site: Option<String>,
    pub card: Option<String>,
    pub bank: Option<String>,
    // a send: `verb` is `send` or `call`
    pub verb: Option<String>,
    pub to: Option<String>,
    /// A send's or a deletion's place.
    pub place: Option<String>,
    pub from: Option<String>,
    /// A send's or a deletion's count.
    pub count: Option<String>,
    // a deletion
    pub items: Option<String>,
    pub files: Option<String>,
    pub folders: Option<String>,
    pub size: Option<String>,
    pub paths: Vec<String>,
    // a command: `run_as` is the Mac's `as`, `you` or `administrator`
    pub command: Option<String>,
    pub app: Option<String>,
    pub window: Option<String>,
    pub tab: Option<String>,
    pub run_as: Option<String>,
}

impl QuestionThing {
    pub fn read(v: Option<&Value>) -> Option<QuestionThing> {
        let v = v.filter(|v| v.is_object())?;
        let f = |k: &str| fact(v, k);
        Some(QuestionThing {
            kind: f("kind")?,
            amount: f("amount"),
            was: f("was"),
            payee: f("payee"),
            site: f("site"),
            card: f("card"),
            bank: f("bank"),
            verb: f("verb"),
            to: f("to"),
            place: f("place"),
            from: f("from"),
            count: f("count"),
            items: f("items"),
            files: f("files"),
            folders: f("folders"),
            size: f("size"),
            paths: v
                .get("paths")
                .and_then(Value::as_array)
                .map(|a| {
                    a.iter()
                        .filter_map(Value::as_str)
                        .filter(|p| !p.is_empty())
                        .map(str::to_owned)
                        .collect()
                })
                .unwrap_or_default(),
            command: f("command"),
            app: f("app"),
            window: f("window"),
            tab: f("tab"),
            run_as: f("as"),
        })
    }
}

/// Who answered a question, when it was a paired phone (GATE-641; none for an answer at the Mac).
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Default)]
pub struct AnsweredFrom {
    /// `phone`.
    pub device: String,
    /// The phone's name as it was paired.
    pub name: Option<String>,
    pub app: Option<String>,
}

impl AnsweredFrom {
    /// From a question entry's body (`answer.from`).
    pub fn read(body: &Value) -> Option<AnsweredFrom> {
        let from = body.get("answer")?.get("from")?;
        Some(AnsweredFrom {
            device: fact(from, "device")?,
            name: fact(from, "name"),
            app: fact(from, "app"),
        })
    }
}

/// Code's reason a question was closed unanswered (`stopped`: its task was stopped; GATE-641), from a question entry's
/// body (`answer.why`).
pub fn closed_why(body: &Value) -> Option<String> {
    fact(body.get("answer")?, "why")
}
