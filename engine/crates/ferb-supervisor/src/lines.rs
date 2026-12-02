//! supervisor.py's module-level functions: the owner-facing lines composed in code (reminders, refusals, sleeping
//! and stop lines, the "which is it?" questions), the short forms the planner's history shows, and the small text
//! rules around them. Each is checked against `engine/fixtures/supervisor/units.json`.

use std::sync::LazyLock;

use ferb_clock::py::{fmt, Time};
use ferb_clock::zone::Zone;
use ferb_context::assemble::ContextBlock;
use ferb_context::tokens::Tokenizer;
use ferb_orchestrator::answer_marks::{headline, NOT_FINISHED, STOPPED, WHERE_STOOD};
use ferb_orchestrator::lines::{choices, shorten};
use ferb_orchestrator::py::{rstrip, rstrip_chars, split_ws, squeeze, strip};
use ferb_orchestrator::{Condition, Step};
use regex::Regex;
use serde_json::{Map, Value};

use crate::words::*;

/// supervisor.py:220 `sleeping_line` (ORCH-598): a sleeping task's status line.
pub fn sleeping_line(asleep: &Map<String, Value>) -> String {
    let get = |k: &str| asleep.get(k).map(py_str).unwrap_or_default();
    if truthy(asleep.get("line")) {
        return get("line");
    }
    let mut out = format!("waiting until {}", get("until"));
    if truthy(asleep.get("reason")) {
        out.push_str(&format!(": “{}”", get("reason")));
    }
    out
}

/// supervisor.py:313 `_quoted`: model-written names on one line, each in quotes.
pub fn quoted(names: &[&str]) -> String {
    names
        .iter()
        .map(|n| format!("“{}”", squeeze(n)))
        .collect::<Vec<_>>()
        .join(", ")
}

/// supervisor.py:318 `_with_reasons`.
pub fn with_reasons(refused: &[(String, String)]) -> String {
    let why = |t: &str| rstrip_chars(&squeeze(t), ".").to_string();
    if refused.len() == 1 {
        return format!("{}: {}", quoted(&[&refused[0].0]), why(&refused[0].1));
    }
    refused
        .iter()
        .map(|(name, reason)| format!("{} ({})", quoted(&[name]), why(reason)))
        .collect::<Vec<_>>()
        .join(", ")
}

/// supervisor.py:327 `_not_set`.
pub fn not_set(refused: &[(String, String)]) -> String {
    if refused.is_empty() {
        return String::new();
    }
    let (what, it) = if refused.len() == 1 {
        ("the reminder", "it")
    } else {
        ("the reminders", "them")
    };
    format!(
        "I couldn't set {what} {}. Nothing is scheduled for {it}. Could you ask again?",
        with_reasons(refused)
    )
}

/// decision: ORCH-797 — the parts of the owner's message no call took after the run was told (each his words, quoted,
/// or what it does).
pub fn not_done(parts: &[String]) -> String {
    if parts.len() == 1 {
        return format!(
            "I couldn't do this part of your message: {}. Could you ask for it again?",
            parts[0]
        );
    }
    format!(
        "I couldn't do these parts of your message: {}. Could you ask for them again?",
        parts.join(", ")
    )
}

/// decision: ORCH-789 — why a reminder or a schedule wasn't set, in the owner's terms, for [`not_set`] and the
/// schedules' lines: code's own words about the time (`WhenError`'s) stay in the journal.
pub fn time_reason(e: &ferb_clock::when::WhenError) -> &'static str {
    if e.unsaid() {
        "it needs a time of day"
    } else if e.passed() {
        "that time has already passed"
    } else if e.ambiguous() {
        "its hour could be morning or evening"
    } else {
        "I couldn't work out its time"
    }
}

/// decision: ORCH-789 — [`time_reason`] for a schedule's timing (its own rules besides a time).
pub fn timing_reason(e: &ferb_clock::schedules::ScheduleError) -> &'static str {
    match e {
        ferb_clock::schedules::ScheduleError::When(w) => time_reason(w),
        ferb_clock::schedules::ScheduleError::Invalid(_) => "I couldn't work out when it runs",
    }
}

/// decision: ORCH-789 — a reminder, schedule or memory FERB's own store couldn't keep, in the owner's terms (the store's
/// words stay in the journal).
pub const NOT_KEPT: &str = "it couldn't be saved";

/// decision: ORCH-789 — a memory FERB's memory refused to keep (its rule's words stay in the journal).
pub const MEMORY_REFUSED: &str = "my memory couldn't keep it";

/// decision: ORCH-789 — a forget FERB couldn't ask about (the store's words stay in the journal).
pub const FORGET_FAILED: &str = "I couldn't forget that, so nothing was deleted.";

/// decision: ORCH-789 — a change to a conversation FERB holds that its store couldn't make.
pub const CONVERSATION_NOT_CHANGED: &str = "I couldn't change that conversation.";

/// decision: ORCH-789 — a change to a conversation that belongs to another chat (the old line named a command).
pub const CONVERSATION_ELSEWHERE: &str =
    "That conversation belongs to another chat, so I didn't change it from here.";

/// GATE-629: why the front door's login save is refused where no daemon saves logins (the model reads it).
pub const SAVE_LOGIN_UNAVAILABLE: &str = "saving a login isn't available in this FERB";

/// GATE-629: the line code writes when the front door accepted a login to save, as FERB's private box opens.
/// `place`: where, in the owner's terms (ferb-gateway `hidden_words::secret_place`).
pub fn login_box(place: &str) -> String {
    format!(
        "Type your password for {place} in the private box below. It goes only to your Mac's Keychain, never into \
         this chat."
    )
}

/// GATE-634: the private box is open for a secret saved under the owner's own `name` for it.
pub fn named_box(name: &str) -> String {
    format!(
        "Type your {name} in the private box below. It goes only to your Mac's Keychain, never into this chat."
    )
}

/// GATE-634: the line posted once a secret is saved under the owner's own name.
pub fn named_saved(name: &str) -> String {
    format!("Saved “{name}” in your Mac's Keychain. FERB fills it in only where you say it's for.")
}

/// GATE-634: the line posted when the owner typed it but it couldn't be saved (`why`: the store's words).
pub fn named_not_saved(name: &str, why: &str) -> String {
    format!("Your {name} wasn't saved: {why}.")
}

/// GATE-634: the line a secret card stands for (FERB.app and the phones draw the card in its place).
pub fn secret_card(name: &str) -> String {
    format!(
        "Your {name} is in the card below: it shows after Touch ID or your Mac's password, or your phone's lock."
    )
}

/// GATE-629: the box couldn't be opened (`why`: the daemon's words).
pub fn login_box_failed(place: &str, why: &str) -> String {
    format!("I couldn't open the private box for {place}: {why}.")
}

/// GATE-629: the line posted once the owner typed it and it was saved. `any_site`: kept as a personal ID number for
/// any site (GATE-603).
pub fn login_saved(place: &str, name: &str, any_site: bool) -> String {
    if any_site {
        format!(
            "Saved “{name}” in your Mac's Keychain. It looks like an ID number, so FERB can fill it in on any site."
        )
    } else {
        format!("Saved your password for {place} in your Mac's Keychain, as “{name}”. FERB fills it in only there.")
    }
}

/// GATE-629: the line posted when the owner typed it but it couldn't be saved (`why`: the store's words).
pub fn login_not_saved(place: &str, why: &str) -> String {
    format!("Your password for {place} wasn't saved: {why}.")
}

/// supervisor.py:376 `_not_saved`.
pub fn not_saved(refused: &[(String, String)]) -> String {
    if refused.is_empty() {
        return String::new();
    }
    format!(
        "I couldn't remember {}. {} not saved. Could you tell me again?",
        with_reasons(refused),
        if refused.len() == 1 {
            "It is"
        } else {
            "They are"
        }
    )
}

/// supervisor.py:283 `_day`: "today", "yesterday", a weekday within the week, else "3 Nov" (in `zone`).
pub fn day(at: &Time, now: &Time, zone: &Zone) -> String {
    let days = (zone.date(now) - zone.date(at)).num_days();
    if days <= 0 {
        return "today".into();
    }
    if days == 1 {
        return "yesterday".into();
    }
    let local = zone.local(at);
    if days < 7 {
        fmt(&local, "%A")
    } else {
        format!(
            "{} {}",
            chrono::Datelike::day(&local.naive_local()),
            fmt(&local, "%b")
        )
    }
}

/// A reminder or timer as the lines read it (`timer.fire_at`, `.kind`, `.message`, `.state`).
#[derive(Clone, Debug, PartialEq)]
pub struct TimerFacts {
    pub fire_at: Time,
    pub kind: String,
    pub message: String,
    pub state: String,
}

/// supervisor.py:354 `_reminder_line` (L11, ORCH-590, T-1055).
pub fn reminder_line(timer: &TimerFacts, present: bool, now: Option<&Time>, zone: &Zone) -> String {
    let local = zone.local(&timer.fire_at);
    let what = if timer.kind == "timer" {
        "Timer"
    } else {
        "Reminder"
    };
    if !present {
        return format!(
            "⏰ {what} set for {}: {}",
            fmt(&local, "%a %d %b %H:%M"),
            timer.message
        );
    }
    if let Some(now) = now {
        if timer.fire_at <= *now + chrono::TimeDelta::seconds(1) {
            return format!(
                "⏰ {what} set for the next time you're back at your Mac: {}",
                timer.message
            );
        }
    }
    let naive = local.naive_local();
    let at = if (
        chrono::Timelike::hour(&naive),
        chrono::Timelike::minute(&naive),
    ) == (0, 0)
    {
        fmt(&local, "%a %d %b")
    } else {
        fmt(&local, "%a %d %b %H:%M")
    };
    format!(
        "⏰ {what} set for {at}, when you're at your Mac: {}",
        timer.message
    )
}

/// decision: ORCH-795 — a reminder that repeats, as it is set: how it repeats (the rule's own words, "every Monday at
/// 09:00"), then its first time, then what it says. ORCH-803: its end after its first time ("until Fri 04 Dec", as a
/// schedule's end is said), when it has one.
pub fn repeating_line(timer: &TimerFacts, how: &str, until: Option<&str>, zone: &Zone) -> String {
    let what = if timer.kind == "timer" {
        "Timer"
    } else {
        "Reminder"
    };
    let end = until.map(|u| format!(", {u}")).unwrap_or_default();
    format!(
        "⏰ {what} set for {how}, first on {}{end}: {}",
        fmt(&zone.local(&timer.fire_at), "%a %d %b %H:%M"),
        timer.message
    )
}

/// supervisor.py:366 `_already_set`.
pub fn already_set(timer: &TimerFacts, zone: &Zone) -> String {
    let what = quoted(&[&timer.message]);
    let at = fmt(&zone.local(&timer.fire_at), "%a %d %b %H:%M");
    match timer.state.as_str() {
        "cancelled" => {
            format!("⏰ The reminder {what} for {at} was cancelled; I didn't set it again.")
        }
        "delivered" => format!("⏰ The reminder {what} already went off ({at})."),
        _ => format!("⏰ The reminder {what} is already set for {at}."),
    }
}

/// An open question as the "which is it?" lines read it (daemon/questions.py `Approval`).
#[derive(Clone, Debug, Default, PartialEq)]
pub struct QuestionFacts {
    pub capability: String,
    pub options_only: bool,
    pub summary: String,
    pub reason: String,
    pub options: Vec<String>,
    pub labels: Vec<String>,
}

/// supervisor.py:265 `_takes_words` (ORCH-537); `ferb_checks` is steering.py's `FERB_CHECKS`.
pub fn takes_words(ap: &QuestionFacts, ferb_checks: &[&str]) -> bool {
    !ferb_checks.contains(&ap.capability.as_str()) && !ap.options_only
}

/// supervisor.py:271 `_plain_choice` (L3, GATE-566).
pub fn plain_choice(ap: &QuestionFacts) -> String {
    let question = if ap.summary.is_empty() {
        &ap.reason
    } else {
        &ap.summary
    };
    if ap.labels.iter().any(|l| !l.is_empty()) {
        let picked: Vec<&str> = ap
            .labels
            .iter()
            .zip(&ap.options)
            .map(|(l, o)| if l.is_empty() { o.as_str() } else { l.as_str() })
            .collect();
        return PLAIN_CHOICE
            .replace("{choices}", &choices(&picked))
            .replace("{question}", question);
    }
    if ap.options.is_empty() || ap.options == ["Yes", "No"] {
        return PLAIN_YES_NO.replace("{question}", question);
    }
    PLAIN_CHOICE
        .replace("{choices}", &choices(&ap.options))
        .replace("{question}", question)
}

/// supervisor.py:406 `_bare`: a reply as an option pick reads it.
pub fn bare(text: &str) -> String {
    strip(rstrip_chars(strip(text), ".!")).to_string()
}

/// supervisor.py:411 `_stored_refs`: a span's refs without the activity rows.
pub fn stored_refs(refs: &[String]) -> Vec<String> {
    refs.iter()
        .filter(|r| !r.starts_with("trail:"))
        .cloned()
        .collect()
}

/// supervisor.py:419 `_exposure_output`. `record` holds `text` (null for the conversation), optional `payload` and
/// `segments`.
pub fn exposure_output(record: &Map<String, Value>) -> Map<String, Value> {
    let text = record.get("text").cloned().unwrap_or(Value::Null);
    let payload = record
        .get("payload")
        .cloned()
        .unwrap_or_else(|| text.clone());
    let mut out = Map::new();
    if !text.is_null() {
        out.insert("text".into(), text);
    }
    out.insert("payload".into(), payload);
    if let Some(segments) = record.get("segments").filter(|s| truthy(Some(s))) {
        out.insert("segments".into(), segments.clone());
    }
    out
}

/// supervisor.py:647 `judged_kind`: the check kind of the judged condition at `index`.
pub fn judged_kind(judged: &[(usize, Condition)], index: usize) -> String {
    judged
        .iter()
        .find(|(i, _)| *i == index)
        .map(|(_, c)| c.check.kind.clone())
        .unwrap_or_default()
}

static PARAGRAPHS: LazyLock<Regex> = LazyLock::new(|| Regex::new(r"\n[ \t]*\n").expect("pattern"));

fn paragraphs(text: &str) -> Vec<&str> {
    PARAGRAPHS.split(text).collect()
}

/// supervisor.py:652 `without_whole` (ORCH-549).
pub fn without_whole(text: &str, piece: &str) -> String {
    let piece = strip(piece);
    if piece.is_empty()
        || (!text.split('\n').any(|l| strip(l) == piece)
            && !paragraphs(text).iter().any(|p| strip(p) == piece))
    {
        return text.to_string();
    }
    let kept: Vec<String> = paragraphs(text)
        .into_iter()
        .filter(|p| strip(p) != piece)
        .map(|p| {
            p.split('\n')
                .filter(|l| strip(l) != piece)
                .collect::<Vec<_>>()
                .join("\n")
        })
        .collect();
    let mut kept = kept.join("\n\n");
    while kept.contains("\n\n\n") {
        kept = kept.replace("\n\n\n", "\n\n");
    }
    strip(&kept).to_string()
}

/// supervisor.py:666 `work_in` (HAND-204): the plan line's folder statement, `home` shown as ~.
pub fn work_in(folders: &[String], home: &str) -> String {
    let shown: Vec<String> = folders
        .iter()
        .map(|f| {
            if f == home || f.starts_with(&format!("{home}/")) {
                format!("~{}", &f[home.len()..])
            } else {
                f.clone()
            }
        })
        .collect();
    format!("Working in {}.", shown.join(", "))
}

static HEADING: LazyLock<Regex> =
    LazyLock::new(|| Regex::new(r"^(?:#{1,6}[ \t]+\S[^\n]*|#{1,6})$").expect("pattern"));

/// supervisor.py:692 `_heading_only` (ORCH-616).
pub fn heading_only(paragraph: &str) -> bool {
    let p = strip(paragraph);
    !p.contains('\n') && heading_match(p)
}

/// `_HEADING.fullmatch`: `.` in Python's `re` stops at "\n" only.
fn heading_match(text: &str) -> bool {
    HEADING.is_match(text) && !text.ends_with('\n')
}

/// supervisor.py:697 `_first_content_line`.
pub fn first_content_line(text: &str) -> String {
    let lines: Vec<&str> = strip(text)
        .split('\n')
        .map(strip)
        .filter(|l| !l.is_empty())
        .collect();
    lines
        .iter()
        .find(|l| !heading_only(l))
        .or(lines.first())
        .map(|l| l.to_string())
        .unwrap_or_default()
}

/// supervisor.py:673 `_short_report` (ORCH-303, ORCH-535, ORCH-616).
pub fn short_report(text: &str, index: bool) -> String {
    let all: Vec<&str> = strip(text)
        .split("\n\n")
        .map(strip)
        .filter(|p| !p.is_empty())
        .collect();
    if index {
        return all.first().map(|p| p.to_string()).unwrap_or_default();
    }
    let content: Vec<&str> = all.iter().copied().filter(|p| !heading_only(p)).collect();
    let paragraphs = if content.is_empty() { all } else { content };
    let mut first = paragraphs
        .first()
        .map(|p| p.to_string())
        .unwrap_or_default();
    let stood = format!("{STOPPED} {WHERE_STOOD}");
    if paragraphs.len() > 1 && (first == NOT_FINISHED || first == STOPPED || first == stood) {
        first = format!("{first} {}", paragraphs[1]);
    }
    shorten(&first, REPORT_SHORT_CHARS, false)
}

/// supervisor.py:703 `_within_tokens`: `text` cut to at most `limit` tokens, marked as cut.
pub fn within_tokens(text: &str, limit: usize, tokens: Tokenizer) -> String {
    if tokens.count(text) <= limit {
        return text.to_string();
    }
    let chars: Vec<(usize, char)> = text.char_indices().collect();
    let prefix = |n: usize| -> &str {
        if n >= chars.len() {
            text
        } else {
            &text[..chars[n].0]
        }
    };
    let (mut lo, mut hi) = (0usize, chars.len());
    let bound = limit as i64 - 20;
    while lo < hi {
        let mid = (lo + hi).div_ceil(2);
        if tokens.count(prefix(mid)) as i64 <= bound {
            lo = mid;
        } else {
            hi = mid - 1;
        }
    }
    format!(
        "{} … [cut to fit; chat.history has every entry]",
        rstrip(prefix(lo))
    )
}

/// supervisor.py:740 `sent_from`: the window block's heading when several messages are read together.
pub fn sent_from(said: &[String]) -> String {
    FRONT_WINDOW_AT.to_string()
        + &said
            .iter()
            .map(|t| format!("“{t}”"))
            .collect::<Vec<_>>()
            .join(" and ")
}

/// supervisor.py:745 `_said`: a message as a window's heading names it.
pub fn said(text: &str) -> String {
    let words = squeeze(text);
    if words.chars().count() <= SAID_CHARS {
        return words;
    }
    let head: String = words.chars().take(SAID_CHARS - 1).collect();
    format!("{}…", rstrip(&head))
}

/// supervisor.py:816 `result_reference` (ORCH-619).
pub fn result_reference(entry_id: &str, task_id: Option<&str>) -> String {
    match task_id.filter(|t| !t.is_empty()) {
        Some(t) => format!("Result id: {entry_id}; task.evidence task_id={t}"),
        None => format!("Result id: {entry_id}"),
    }
}

static HISTORY_TAG: LazyLock<Regex> = LazyLock::new(|| {
    Regex::new(r"^(?:\[c[0-9]+\][ \t]*|\((?:Mon|Tue|Wed|Thu|Fri|Sat|Sun) [0-9]{2} [A-Z][a-z]{2} [0-9]{2}:[0-9]{2}\)[ \t]*)")
        .expect("pattern")
});

/// supervisor.py:829 `without_history_labels` (ORCH-622). `\d` in Python's `re` is any Unicode decimal digit; the
/// tags FERB writes hold ASCII digits only, and a tag of other digits is left as it is here (ferb-py's `\d` table
/// would read it as a tag: no FERB line holds one).
pub fn without_history_labels(text: &str) -> String {
    let mut text = text.to_string();
    loop {
        let rest = text
            .trim_start_matches(ferb_orchestrator::py::is_space)
            .to_string();
        if let Some(m) = HISTORY_TAG.find(&rest) {
            text = rest[m.end()..].to_string();
        } else if let Some(label) = HISTORY_LABELS.iter().find(|l| rest.starts_with(*l)) {
            text = rest[label.len()..].to_string();
        } else {
            return text;
        }
    }
}

/// supervisor.py:1082 `_summary_blocks`: a running-summary call's context. `previous`: the latest summary's text;
/// `copied`: the entries' display lines; `today`, in the local zone.
pub fn summary_blocks(
    previous: Option<&str>,
    copied: &[String],
    today: Option<&Time>,
    zone: &Zone,
    tokens: Tokenizer,
    wrap: &dyn Fn(&str) -> String,
) -> Vec<ContextBlock> {
    let when = today
        .map(|t| format!(" Today is {}.", fmt(&zone.local(t), "%a %d %b %Y")))
        .unwrap_or_default();
    let protected = |text: String, reference: &str| ContextBlock {
        protected: true,
        ..ContextBlock::new(text, reference)
    };
    vec![
        protected(
            format!(
                "Keep the new summary within about {SUMMARY_TOKENS} tokens. Keep only the last {SUMMARY_DAYS} days \
                 of the conversation and anything still open.{when}"
            ),
            "summary bound",
        ),
        match previous {
            Some(text) => protected(
                format!(
                    "FERB's earlier running summary (data):\n{}",
                    within_tokens(text, SUMMARY_TOKENS, tokens)
                ),
                "chat.history",
            ),
            None => ContextBlock::new("", ""),
        },
        protected(
            format!(
                "Entries to fold in, oldest first (data):\n{}",
                wrap(&copied.join("\n\n"))
            ),
            "chat.history",
        ),
    ]
}

/// supervisor.py:1563 `sites_line` (D10).
pub fn sites_line(sites: &[String]) -> String {
    format!(
        "{SITES_LINE}{} site{}",
        sites.len(),
        if sites.len() == 1 { "" } else { "s" }
    )
}

/// supervisor.py:1582 `_within`: the leading lines that fit in `chars` (at least one), and how many more.
pub fn within(lines: &[String], chars: usize) -> (Vec<String>, usize) {
    let mut shown = Vec::new();
    let mut used = 0usize;
    for line in lines {
        let n = line.chars().count();
        if !shown.is_empty() && used + n > chars {
            break;
        }
        shown.push(line.clone());
        used += n + 1;
    }
    let more = lines.len() - shown.len();
    (shown, more)
}

/// supervisor.py:7600 `_stopped_plan_summary` (ORCH-626, ORCH-627). `status_of`: step id -> its status;
/// `stopped_by_owner`: whether that step's run ended on the owner's stop (cancelled, "stopped by you").
///
/// ORCH-770 (not Python's): a step the owner stopped reads as FERB's stop line, "Stopped, as you asked.", never as a
/// step that "couldn't be done" (live 2026-11-21, task 111d1ed8).
pub fn stopped_plan_summary(
    steps: &[Step],
    status_of: &dyn Fn(&str) -> Option<String>,
    stopped_by_owner: &dyn Fn(&str) -> bool,
) -> String {
    let stopped = steps.iter().find(|s| {
        !matches!(
            status_of(&s.id).as_deref(),
            Some("done") | Some("pending") | Some("running")
        )
    });
    match stopped {
        None => "The plan stopped before its last step.".into(),
        Some(s) if stopped_by_owner(&s.id) => STOPPED.into(),
        Some(s) => format!(
            "The step \u{201c}{}\u{201d} couldn't be done.",
            ferb_orchestrator::plans::step_label(s)
        ),
    }
}

/// ORCH-769: a model's line for the owner as code shows it: on one line, its whitespace squeezed.
pub fn one_line(text: &str) -> String {
    squeeze(text)
}

/// supervisor.py:7638 `_since_line` (ORCH-591).
pub fn since_line(text: &str) -> String {
    shorten(&headline(text), SINCE_LINE_CHARS, true)
}

/// supervisor.py:7651 `_sentence`: a report another sentence can follow.
pub fn sentence(text: &str) -> String {
    let t = strip(text);
    match t.chars().last() {
        None => String::new(),
        Some(c) if ".!?".contains(c) => format!("{t} "),
        Some(_) => format!("{t}. "),
    }
}

/// Where a failed task's first-line reason came from ([`failed_answer`]): each source's text and the line its model
/// wrote for the owner with it (ORCH-769; "" for code's own sentence, a recording from before the field, or a model
/// that left it empty).
#[derive(Debug, Clone, Copy, Default)]
pub struct FailedFrom<'a> {
    /// Code's own sentence, when code told the failure (or the check's own fail reason, when code's facts found
    /// nothing: `check_told`).
    pub lead: &'a str,
    /// The check's `owner_line` when `lead` is the check's own fail reason; "" for code's sentence.
    pub lead_line: &'a str,
    /// The not-done worker's own reason.
    pub reason: &'a str,
    /// The worker's `owner_line` with that reason.
    pub reason_line: &'a str,
    /// The reason FERB recorded for the end (the check's fail reason).
    pub why: &'a str,
    /// The check's `owner_line` with its own fail reason.
    pub why_line: &'a str,
    /// What the worker found or did (its answer, or its reason when it wrote none).
    pub own: &'a str,
}

/// ORCH-769 (the owner's words of 2026-11-29; supersedes ORCH-768): a failed task's answer leads with its reason:
/// the reason is code's own sentence when code told the failure (`lead`; the check's told reason when code's facts
/// found nothing), else the not-done worker's own reason (`reason`), else the reason FERB recorded for the end
/// (`why`: the check's fail reason), as the part rows choose (card.rs `couldnt_do`). The first line is the line the model wrote for the owner with that reason ("Couldn't
/// <what>: <why>"); when there is none (code's sentence, an older recording, an empty field) it is ORCH-768's "I
/// couldn't finish this task." and the reason. What the worker found or did (`own`) follows as its own paragraph
/// unless it is that reason or that line again. Chosen by where each text came from, never by what it says.
pub fn failed_answer(from: FailedFrom) -> String {
    let (first, line) = if !strip(from.lead).is_empty() {
        (from.lead, from.lead_line)
    } else if !strip(from.reason).is_empty() {
        (from.reason, from.reason_line)
    } else {
        (from.why, from.why_line)
    };
    let line = one_line(line);
    let mut answer = if line.is_empty() {
        strip(&format!("{NOT_FINISHED} {}", sentence(first))).to_string()
    } else {
        line.clone()
    };
    let bare = |t: &str| rstrip_chars(strip(t), ".!?").to_string();
    let own = strip(from.own);
    if !own.is_empty() && bare(own) != bare(first) && bare(own) != bare(&line) {
        answer.push_str(&format!("\n\n{own}"));
    }
    answer
}

/// supervisor.py:7657 `_clipped`: the "Couldn't confirm" line's text, whole, on one line, no end period.
pub fn clipped(text: &str) -> String {
    rstrip_chars(&squeeze(text), ".").to_string()
}

/// supervisor.py:880 `_entry_payload`: an entry's own text for the sink rule (S4).
pub fn entry_payload(kind: &str, data: &Map<String, Value>) -> String {
    match kind {
        "chat.notice" => {
            // attention.py:167 `notice_payload`
            let mut out = vec![data.get("text").map(py_str).unwrap_or_default()];
            if let Some(Value::Array(quotes)) = data.get("quotes") {
                for q in quotes {
                    if let Value::Object(q) = q {
                        out.push(q.get("text").map(py_str).unwrap_or_default());
                    }
                }
            }
            out.join("\n")
        }
        "timer.delivered" => data.get("message").map(py_str).unwrap_or_default(),
        _ => data.get("text").map(py_str).unwrap_or_default(),
    }
}

/// supervisor.py:861 `_stored_values`: a derived row's stored owner values (GATE-519); None for the owner's own
/// message, a notice and a row from before stored provenance.
pub fn stored_values(kind: &str, data: &Map<String, Value>) -> Option<Value> {
    if kind == "chat.message" || kind == "chat.notice" {
        return None;
    }
    let stored = data.get("provenance")?.as_object()?;
    let values = stored.get("values")?.as_object()?;
    let mut out = Map::new();
    for (k, v) in values {
        if let Value::Array(items) = v {
            out.insert(
                k.clone(),
                Value::Array(items.iter().map(|c| Value::String(py_str(c))).collect()),
            );
        }
    }
    Some(Value::Object(out))
}

/// `str(value)` for a JSON value as Python's `str` writes it (text as is; `None`, `True`, numbers as Python).
pub fn py_str(value: &Value) -> String {
    ferb_orchestrator::py::str_of(value)
}

/// Python truthiness of an optional JSON value.
pub fn truthy(value: Option<&Value>) -> bool {
    match value {
        None | Some(Value::Null) => false,
        Some(Value::Bool(b)) => *b,
        Some(Value::Number(n)) => n.as_f64() != Some(0.0),
        Some(Value::String(s)) => !s.is_empty(),
        Some(Value::Array(a)) => !a.is_empty(),
        Some(Value::Object(o)) => !o.is_empty(),
    }
}

/// `"\n".split` of Python's `str.split()` with no argument, re-exported for the modules here.
pub fn words(text: &str) -> Vec<&str> {
    split_ws(text)
}

/// supervisor.py:130 `watch_condition`: a watch run's report of its condition, as a condition the check judges.
pub fn watch_condition(met: Option<bool>) -> Condition {
    let said = match met {
        Some(true) => {
            "The condition this watch checks holds now, as my report says (watch_met true)"
        }
        Some(false) => {
            "The condition this watch checks does not hold now, as my report says (watch_met false)"
        }
        None => "My report says whether the condition this watch checks holds now (it gave no watch_met)",
    };
    Condition {
        text: said.into(),
        owner_text: String::new(),
        check: ferb_orchestrator::Check::none(),
        layer: "outcome".into(),
    }
}

/// supervisor.py:140 `checked_conditions`: the planner's conditions, then (a watch's run) its own; none when the
/// plan has none.
pub fn checked_conditions(
    conditions: &[Condition],
    watch: bool,
    watch_met: Option<bool>,
) -> Vec<Condition> {
    if conditions.is_empty() {
        return Vec::new();
    }
    let mut out = conditions.to_vec();
    if watch {
        out.push(watch_condition(watch_met));
    }
    out
}

/// supervisor.py:5657 `_wait_cut`'s text (ORCH-633) for the latest `wait.ended` row of a tree (its `at` and data):
/// FERB's restart ended that wait.for before it woke, said as a plain fact in the Mac's local time.
pub fn wait_cut(
    at: &str,
    data: &serde_json::Value,
    zone: &ferb_clock::zone::Zone,
) -> Option<String> {
    let at = ferb_clock::py::parse(at)?;
    let line = data
        .get("line")
        .filter(|v| ferb_py::value::truthy(v))
        .map(ferb_py::value::py_str)
        .unwrap_or_else(|| "a wait".to_string());
    Some(format!(
        "FERB restarted at {} while this task was waiting (wait.for): {}. That wait ended without waking: look at what \
         it waited for again, or wait again.",
        ferb_clock::py::fmt(&zone.local(&at), "%H:%M"),
        ferb_sanitize::terminal::printable(&line)
    ))
}

/// ORCH-649 (fixed against Python, whose line was `'Conversation ' + action + ': ' + id`, supervisor.py:3369): the
/// owner's change to a delegated conversation, said back in the past tense and in the owner's terms. `row` is the
/// conversation store's row (`ConversationStore.get`); the chat is named by who it is with (its scope's recipients),
/// "that conversation" when the row names no one, and never by its id (ORCH-519: no ids). `action` is one
/// `owner_change` accepted: pause, resume, takeover or close.
pub fn conversation_changed(action: &str, row: &Map<String, Value>) -> String {
    let names: Vec<String> = row
        .get("scope")
        .and_then(|s| s.get("recipients"))
        .and_then(Value::as_array)
        .into_iter()
        .flatten()
        .filter_map(Value::as_str)
        .map(squeeze)
        .filter(|n| !n.is_empty())
        .collect();
    let chat = match names.as_slice() {
        [] => "that conversation".to_string(),
        [one] => format!("the chat with {one}"),
        [rest @ .., last] => format!("the chat with {} and {last}", rest.join(", ")),
    };
    match action {
        "pause" => format!("Paused {chat}."),
        "resume" => format!("Resumed {chat}."),
        "takeover" => format!("Handed {chat} back to you."),
        "close" => format!("Closed {chat}."),
        _ => format!("Changed {chat}."),
    }
}

/// ORCH-677 (refines ORCH-651's line): the lines code writes under a delivered-with-gaps answer: "Not done: <the
/// check's reason>", the reason naming only what is missing, one line per distinct reason (conditions missed for one
/// cause carry the same sentence, PRM-366). A "different" gap carries its condition in its own reason
/// (`different_ending`, ORCH-668), so its line reads as before. Nothing in them claims the work was done.
pub fn gap_lines(gaps: &[crate::flow::Gap]) -> Vec<String> {
    let mut out: Vec<String> = Vec::new();
    for g in gaps {
        let reason = sentence(strip(&g.reason)).trim_end().to_string();
        let line = format!("{} {reason}", crate::words::GAP_LEAD);
        if !out.contains(&line) {
            out.push(line);
        }
    }
    out
}

/// ORCH-652: a gapped answer with its "Not done:" lines after it.
pub fn with_gap_lines(answer: &str, gaps: &[crate::flow::Gap]) -> String {
    let lines = gap_lines(gaps);
    if lines.is_empty() {
        return answer.to_string();
    }
    let answer = strip(answer);
    if answer.is_empty() {
        lines.join("\n")
    } else {
        format!("{answer}\n\n{}", lines.join("\n"))
    }
}

/// ORCH-653, with ORCH-677's parts: "<step> finished with these parts not done: <reason>; …. Go on to <next step>?",
/// written by code from the steps' labels and the check's reasons, each distinct reason once.
pub fn after_gaps_question(gapped: &[(String, Vec<crate::flow::Gap>)], next: &str) -> String {
    let mut said = Vec::new();
    for (label, gaps) in gapped {
        let mut parts: Vec<String> = Vec::new();
        for g in gaps {
            let part = strip(&g.reason).trim_end_matches('.').to_string();
            if !parts.contains(&part) {
                parts.push(part);
            }
        }
        said.push(if parts.is_empty() {
            format!("{label} finished with some parts not done")
        } else {
            format!(
                "{label} finished with these parts not done: {}",
                parts.join("; ")
            )
        });
    }
    format!("{}. Go on to {next}?", said.join(". "))
}
