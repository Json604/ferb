//! What the apps read, as UniFFI records: the transcript (ferb-mobile `fold`), what is live (`live`), the outbox, the
//! conversations and the link's state, each a field-for-field copy of the core's type.
//!
//! Every conversion destructures the core's struct completely, so a field added to the core is a compile error here
//! until it is carried (the mapping is total). Each record also serializes exactly as its core type does (the same
//! serde attributes), which is how `tests/golden.rs` holds the transcript as the apps receive it to
//! `transcripts.json`. The one value that stays JSON text is a question's `body` (`body_json`): the engine's question
//! body has no fixed shape (ENG-8: kinds and fields are added, never renamed), so a typed copy could not be total.

use std::collections::{BTreeMap, HashMap};

use serde::Serialize;
use serde_json::{Map, Value};

use ferb_mobile::fold::model as fm;
use ferb_mobile::fold::{self as ff};
use ferb_mobile::live as fl;

/// A total conversion from a core type to its record (implemented by `mirror!` and for the containers).
pub(crate) trait Conv<U> {
    fn conv(self) -> U;
}

macro_rules! same {
    ($($t:ty),*) => {$(
        impl Conv<$t> for $t {
            fn conv(self) -> $t {
                self
            }
        }
    )*};
}
same!(String, bool, i64, i32, u8, u32, u64, f64);

impl<T: Conv<U>, U> Conv<Option<U>> for Option<T> {
    fn conv(self) -> Option<U> {
        self.map(Conv::conv)
    }
}

impl<T: Conv<U>, U> Conv<Vec<U>> for Vec<T> {
    fn conv(self) -> Vec<U> {
        self.into_iter().map(Conv::conv).collect()
    }
}

impl Conv<BTreeMap<String, String>> for HashMap<String, String> {
    fn conv(self) -> BTreeMap<String, String> {
        self.into_iter().collect()
    }
}

impl Conv<HashMap<String, String>> for BTreeMap<String, String> {
    fn conv(self) -> HashMap<String, String> {
        self.into_iter().collect()
    }
}

/// A record with the core type's fields, serialized as the core serializes it, and its total conversion.
macro_rules! mirror {
    (
        $(#[$m:meta])*
        $name:ident from $core:path {
            $( $(#[$fm:meta])* $f:ident : $t:ty ),* $(,)?
        }
    ) => {
        $(#[$m])*
        #[derive(Debug, Clone, PartialEq, Serialize, uniffi::Record)]
        pub struct $name {
            $( $(#[$fm])* pub $f: $t ),*
        }

        impl Conv<$name> for $core {
            fn conv(self) -> $name {
                let $core { $($f),* } = self;
                $name { $($f: Conv::conv($f)),* }
            }
        }

        impl From<$core> for $name {
            fn from(c: $core) -> $name {
                c.conv()
            }
        }

        /// Back to the core's type (what the app hands in again, `shown`): as total as the way out.
        impl Conv<$core> for $name {
            fn conv(self) -> $core {
                let $name { $($f),* } = self;
                $core { $($f: Conv::conv($f)),* }
            }
        }
    };
}

// ---- the fold's types (engine/fixtures/chat-entries/README.md, "The phone's transcript") ---------------------------

mirror! {
    /// One of the schedules on a `schedules` card.
    ScheduleRow from fm::ScheduleRow {
        id: String,
        name: String,
        repeat_rule: String,
        state: String,
        #[serde(skip_serializing_if = "Option::is_none")]
        next_run: Option<String>,
        #[serde(skip_serializing_if = "Option::is_none")]
        until: Option<String>,
        #[serde(skip_serializing_if = "Option::is_none")]
        watch: Option<String>,
    }
}

mirror! {
    /// PHN-874: one memory FERB had in hand for a request: `origin` `owner_stated` is his own words ("Because you
    /// said"); `inferred`, `observed`, `third_party` are not.
    UsedMemory from fm::UsedMemory {
        id: String,
        words: String,
        origin: Option<String>,
        kept_at: Option<String>,
    }
}

mirror! {
    /// PHN-873: one folder files went to, on a `moves` card: its name, path, how many and the first three names.
    MovedFolder from fm::MovedFolder {
        name: String,
        path: String,
        count: i64,
        names: Vec<String>,
    }
}

mirror! {
    /// A typed result card built from FERB's own records; `kind_of` is the daemon's `type` (reminder, schedule,
    /// payment, …), and which other fields are set depends on it.
    ResultCard from fm::ResultCard {
        #[serde(rename = "type")]
        kind_of: String,
        #[serde(skip_serializing_if = "Option::is_none")]
        line: Option<String>,
        #[serde(skip_serializing_if = "Option::is_none")]
        title: Option<String>,
        #[serde(skip_serializing_if = "Option::is_none")]
        due: Option<String>,
        #[serde(skip_serializing_if = "Option::is_none")]
        repeat_rule: Option<String>,
        #[serde(skip_serializing_if = "Option::is_none")]
        next_run: Option<String>,
        #[serde(skip_serializing_if = "Option::is_none")]
        schedule_id: Option<String>,
        #[serde(skip_serializing_if = "Option::is_none")]
        until: Option<String>,
        #[serde(skip_serializing_if = "Option::is_none")]
        kind: Option<String>,
        #[serde(skip_serializing_if = "Option::is_none")]
        id: Option<String>,
        #[serde(skip_serializing_if = "Option::is_none")]
        what: Option<String>,
        #[serde(skip_serializing_if = "Option::is_none")]
        when: Option<String>,
        #[serde(skip_serializing_if = "Option::is_none")]
        watch: Option<String>,
        #[serde(skip_serializing_if = "Option::is_none")]
        started: Option<String>,
        #[serde(skip_serializing_if = "Option::is_none")]
        timer_id: Option<String>,
        #[serde(skip_serializing_if = "Option::is_none")]
        repeat_of: Option<String>,
        #[serde(skip_serializing_if = "Option::is_none")]
        item_id: Option<String>,
        #[serde(skip_serializing_if = "Option::is_none")]
        text: Option<String>,
        #[serde(skip_serializing_if = "Option::is_none")]
        state: Option<String>,
        #[serde(skip_serializing_if = "Option::is_none")]
        amount: Option<String>,
        #[serde(skip_serializing_if = "Option::is_none")]
        merchant: Option<String>,
        #[serde(skip_serializing_if = "Option::is_none")]
        site: Option<String>,
        #[serde(skip_serializing_if = "Option::is_none")]
        saved_card: Option<String>,
        #[serde(skip_serializing_if = "Option::is_none")]
        recipient: Option<String>,
        #[serde(skip_serializing_if = "Option::is_none")]
        app: Option<String>,
        #[serde(skip_serializing_if = "Option::is_none")]
        account: Option<String>,
        #[serde(skip_serializing_if = "Option::is_none")]
        host: Option<String>,
        #[serde(skip_serializing_if = "Option::is_none")]
        path: Option<String>,
        #[serde(skip_serializing_if = "Option::is_none")]
        name: Option<String>,
        #[serde(skip_serializing_if = "Option::is_none")]
        page: Option<String>,
        #[serde(skip_serializing_if = "Option::is_none")]
        imported_from: Option<String>,
        changed: bool,
        #[serde(skip_serializing_if = "Option::is_none")]
        was_repeat: Option<String>,
        #[serde(skip_serializing_if = "Option::is_none")]
        was_request: Option<String>,
        #[serde(skip_serializing_if = "Option::is_none")]
        request: Option<String>,
        #[serde(skip_serializing_if = "Option::is_none")]
        count: Option<i64>,
        #[serde(skip_serializing_if = "Option::is_none")]
        schedules: Option<Vec<ScheduleRow>>,
        #[serde(skip_serializing_if = "Option::is_none")]
        place: Option<String>,
        #[serde(skip_serializing_if = "Option::is_none")]
        shown_place: Option<String>,
        #[serde(skip_serializing)]
        #[uniffi(default = None)]
        url: Option<String>,
        #[serde(skip_serializing)]
        #[uniffi(default = None)]
        days: Option<Vec<bool>>,
        #[serde(skip_serializing)]
        #[uniffi(default = None)]
        at_time: Option<String>,
        #[serde(skip_serializing)]
        #[uniffi(default = None)]
        size: Option<i64>,
        #[serde(skip_serializing)]
        #[uniffi(default = None)]
        folder: Option<String>,
        #[serde(skip_serializing)]
        #[uniffi(default = None)]
        source: Option<String>,
        #[serde(skip_serializing)]
        #[uniffi(default = None)]
        from_path: Option<String>,
        #[serde(skip_serializing)]
        #[uniffi(default = [])]
        folders: Vec<MovedFolder>,
        #[serde(skip_serializing)]
        #[uniffi(default = None)]
        kept: Option<String>,
        /// PHN-874: a `used_memory` card's memories.
        #[serde(skip_serializing)]
        #[uniffi(default = [])]
        items: Vec<UsedMemory>,
        /// PHN-876: the part of a request in parts this link, payment or file card belongs to (`parts[].id`).
        #[serde(skip_serializing)]
        #[uniffi(default = None)]
        part: Option<String>,
        /// PHN-881: a `picture` card's caption and size in pixels (its `id` gives the bytes by `Mobile.picture`,
        /// `source` where it came from: file, page, window or web).
        #[serde(skip_serializing)]
        #[uniffi(default = None)]
        caption: Option<String>,
        #[serde(skip_serializing)]
        #[uniffi(default = None)]
        width: Option<i64>,
        #[serde(skip_serializing)]
        #[uniffi(default = None)]
        height: Option<i64>,
        /// PHN-885: `worker` on a card from the worker's own report (its word, not FERB's record).
        #[serde(skip_serializing)]
        #[uniffi(default = None)]
        by: Option<String>,
        /// PHN-885: a booking's, refund's or calendar event's line, a file's caption.
        #[serde(skip_serializing)]
        #[uniffi(default = None)]
        detail: Option<String>,
        /// PHN-885: a booking's foot ("Under Sam") and address.
        #[serde(skip_serializing)]
        #[uniffi(default = None)]
        foot: Option<String>,
        #[serde(skip_serializing)]
        #[uniffi(default = None)]
        address: Option<String>,
        /// PHN-885: a calendar event's end (ISO with offset) and calendar.
        #[serde(skip_serializing)]
        #[uniffi(default = None)]
        end_time: Option<String>,
        #[serde(skip_serializing)]
        #[uniffi(default = None)]
        calendar: Option<String>,
        /// PHN-885: a call's outcome and what was said.
        #[serde(skip_serializing)]
        #[uniffi(default = None)]
        outcome: Option<String>,
        #[serde(skip_serializing)]
        #[uniffi(default = None)]
        said: Option<String>,
        /// PHN-885: a refund's or a pick's reason; the comparison's pick (the table column or row to light).
        #[serde(skip_serializing)]
        #[uniffi(default = None)]
        reason: Option<String>,
        #[serde(skip_serializing)]
        #[uniffi(default = None)]
        pick: Option<String>,
        /// PHN-885: a `list` card's items.
        #[serde(skip_serializing)]
        #[uniffi(default = [])]
        list_items: Vec<String>,
        /// PHN-890: the card's Undo, when FERB can take the thing back whole (none: no verb).
        #[serde(skip_serializing)]
        #[uniffi(default = None)]
        undo: Option<CardUndo>,
    }
}

mirror! {
    /// The offer of another AI service when an account problem ended the work.
    RuntimeSwitch from fm::RuntimeSwitch {
        runtime: String,
        problem: String,
        role: String,
        choices: Vec<String>,
    }
}

mirror! {
    /// What FERB offers to do about an answer that says something failed or is blocked (APP-1165): `kind` is one of
    /// retry, open_pane, sign_in, use_runtime_and_continue, add_key, open_ferb_settings, open_extension,
    /// restart_ferb, unlock, pair_again, choose; a kind this app doesn't know draws nothing. `label` is the button's
    /// words; `labels` each choice's (use_runtime_and_continue, choose); `retry` also offers Try again.
    Fix from fm::Fix {
        kind: String,
        label: String,
        retry: bool,
        pane: Option<String>,
        app: Option<String>,
        runtime: Option<String>,
        role: Option<String>,
        choices: Vec<String>,
        labels: Vec<String>,
        tab: Option<String>,
        page: Option<String>,
        browser: Option<String>,
        folder: Option<String>,
        pair: bool,
    }
}

mirror! {
    /// A question FERB asks inside a card row.
    RowQuestion from fm::RowQuestion {
        approval_id: String,
        text: String,
        options: Vec<String>,
    }
}

mirror! {
    /// One part of the owner's request in a card.
    CardRow from fm::CardRow {
        task_id: String,
        part: String,
        label: String,
        state: String,
        #[serde(skip_serializing_if = "Option::is_none")]
        text: Option<String>,
        #[serde(skip_serializing_if = "Option::is_none")]
        note: Option<String>,
        #[serde(skip_serializing_if = "Option::is_none")]
        why: Option<String>,
        #[serde(skip_serializing_if = "Option::is_none")]
        chosen: Option<String>,
        #[serde(skip_serializing_if = "Option::is_none")]
        verified: Option<bool>,
        direct: bool,
        #[serde(skip_serializing_if = "Option::is_none")]
        step: Option<String>,
        #[serde(skip_serializing_if = "Option::is_none")]
        step_task_id: Option<String>,
        #[serde(skip_serializing_if = "Option::is_none")]
        seq: Option<String>,
        #[serde(skip_serializing_if = "Option::is_none")]
        question: Option<RowQuestion>,
        #[serde(skip_serializing_if = "Option::is_none")]
        card_request_id: Option<String>,
    }
}

mirror! {
    /// One plan step as the daemon names it; `repeats` is the step's `loop`.
    PlanStep from fm::PlanStep {
        id: String,
        label: String,
        kind: String,
        depends_on: Vec<String>,
        step_task_id: String,
        #[serde(rename = "loop")]
        repeats: bool,
    }
}

mirror! {
    /// What one card row shows once read from history.
    Shows from fm::Shows {
        kind: String,
        words: Option<String>,
    }
}

mirror! {
    /// One checklist line as history shows it.
    ChecklistLine from fm::ChecklistLine {
        step: String,
        kind: String,
        words: Option<String>,
    }
}

mirror! {
    /// An identifier FERB kept sealed from a message: its kind and saved name, never a value.
    Sealed from fm::Sealed {
        kind: String,
        name: String,
    }
}

mirror! {
    /// Outside text a notice quotes, with where it came from (data, shown as a quote).
    Quote from fm::Quote {
        text: String,
        origin: String,
    }
}

mirror! {
    /// The owner's words of a turn (absent for FERB's own turn).
    OwnerWords from ff::OwnerWords {
        text: String,
        files: Vec<String>,
        hidden: Vec<String>,
        sealed: Vec<Sealed>,
        hidden_notice: Option<String>,
        /// PHN-882: what each thing he gave is: files first, then each paste and web address in `text` (UTF-16
        /// offsets). Not in the transcript bytes.
        #[serde(skip_serializing)]
        #[uniffi(default = [])]
        given: Vec<GivenItem>,
    }
}

mirror! {
    /// One thing the owner gave with his message (PHN-882, APP-1197): `kind` file, paste or link. A file's `path`,
    /// `name`, `file_kind` (folder, picture, video, audio, document), `ext`, `size` (bytes), a folder's `children`,
    /// `gone`; a paste's or address's `start` and `end` (UTF-16 offsets into `OwnerWords.text`, end exclusive), a
    /// paste's `lines`, an address's `site` and `url`.
    GivenItem from fm::GivenItem {
        kind: String,
        path: Option<String>,
        name: Option<String>,
        file_kind: Option<String>,
        ext: Option<String>,
        size: Option<i64>,
        children: Option<i64>,
        gone: bool,
        start: Option<u32>,
        end: Option<u32>,
        lines: Option<u32>,
        site: Option<String>,
        url: Option<String>,
    }
}

mirror! {
    /// FERB's first bubble.
    FirstReply from ff::FirstReply {
        says: bool,
        direct: Vec<String>,
        receipts: Vec<String>,
        receipt_cards: Option<Vec<ResultCard>>,
        plan_line: Option<String>,
        plan_lines: Vec<String>,
        plan: Option<String>,
        /// `receipts` without those a receipt card stands for: what FERB.app's first bubble says. Not serialised.
        #[serde(skip_serializing)]
        #[uniffi(default = [])]
        receipts_shown: Vec<String>,
    }
}

mirror! {
    /// A turn's answer, or a later answer's own words (with its `status`).
    AnswerView from ff::AnswerView {
        text: String,
        display_text: Option<String>,
        #[serde(skip_serializing_if = "Option::is_none")]
        status: Option<String>,
        verified: bool,
        artifacts: Vec<String>,
        note: Option<String>,
        lines: Option<Vec<String>>,
        cards: Option<Vec<ResultCard>>,
        runtime_switch: Option<RuntimeSwitch>,
        #[serde(skip_serializing_if = "Option::is_none")]
        fix: Option<Fix>,
    }
}

mirror! {
    /// A card row and what it shows.
    RowView from ff::RowView {
        #[serde(flatten)]
        row: CardRow,
        shows: Shows,
    }
}

mirror! {
    /// The card of a multi-part request.
    CardView from ff::CardView {
        task_id: String,
        request_id: String,
        rows: Vec<RowView>,
        done: i64,
        total: i64,
        #[serde(skip_serializing_if = "Option::is_none")]
        line: Option<String>,
        lines: Vec<String>,
        #[serde(skip_serializing_if = "Option::is_none")]
        headline: Option<String>,
        plan: Vec<PlanStep>,
        /// The footer's lines without those the turn's cards stand for. Not serialised.
        #[serde(skip_serializing)]
        #[uniffi(default = [])]
        lines_shown: Vec<String>,
    }
}

mirror! {
    /// A task's checklist; `ended` maps a step id to how it ended.
    ChecklistView from ff::ChecklistView {
        task_id: String,
        steps: Vec<PlanStep>,
        ended: HashMap<String, String>,
        finished: bool,
        lines: Vec<ChecklistLine>,
        collapsed: Option<String>,
    }
}

mirror! {
    /// A turn: the owner's words (or FERB's own goal), FERB's first bubble, the card or checklist, the answer.
    TurnItem from ff::TurnItem {
        entry: String,
        /// When the entry was made, seconds since 2001-01-01 (Foundation's reference date); not serialised (kb PHN-627).
        #[serde(skip_serializing)]
        at: f64,
        legacy: bool,
        client_id: Option<String>,
        request_id: Option<String>,
        task_id: Option<String>,
        from: String,
        task_name: Option<String>,
        status: String,
        status_inferred: bool,
        notice: Option<String>,
        merged_into: Option<String>,
        question: Option<String>,
        answered_below: bool,
        answer: Option<AnswerView>,
        card: Option<CardView>,
        checklist: Option<ChecklistView>,
        first_reply: Option<FirstReply>,
        parts: Vec<String>,
        #[serde(skip_serializing_if = "Option::is_none")]
        goal: Option<String>,
        #[serde(flatten)]
        words: Option<OwnerWords>,
        /// When its plan was stored (seconds since 2001), for the work row's time. Not serialised.
        #[serde(skip_serializing)]
        #[uniffi(default = None)]
        plan_at: Option<f64>,
        /// The words under its answer when it didn't end done ("Delivered, with parts not done", "Failed"). Not
        /// serialised.
        #[serde(skip_serializing)]
        #[uniffi(default = None)]
        status_words: Option<String>,
        /// The boxes (timers, reminders, schedules) a later item draws. Not serialised.
        #[serde(skip_serializing)]
        #[uniffi(default = [])]
        hidden: Vec<String>,
        /// What the owner's message quotes, as the engine kept it (APP-1146): drawn above his bubble. Not serialised.
        #[serde(skip_serializing)]
        #[uniffi(default = None)]
        reply_to: Option<ReplyQuote>,
        /// What a reply to each bubble quotes (APP-1146): the owner's message, FERB's first reply, the answer drawn
        /// here (none when answered below: the reply item has it). None: that bubble offers no reply. Not serialised.
        #[serde(skip_serializing)]
        #[uniffi(default = None)]
        message_quote: Option<ReplyQuote>,
        #[serde(skip_serializing)]
        #[uniffi(default = None)]
        first_reply_quote: Option<ReplyQuote>,
        #[serde(skip_serializing)]
        #[uniffi(default = None)]
        answer_quote: Option<ReplyQuote>,
        /// PHN-875: "Picking up “…” from 27 Nov.", a grey line before the slip. Not serialised.
        #[serde(skip_serializing)]
        #[uniffi(default = None)]
        picking_up: Option<String>,
    }
}

mirror! {
    /// An answer drawn below, quoting the turn it answers (`quote`: the answer it shows, for a reply to it).
    ReplyItem from ff::ReplyItem {
        entry: String,
        /// When the entry was made, seconds since 2001-01-01 (Foundation's reference date); not serialised (kb PHN-627).
        #[serde(skip_serializing)]
        at: f64,
        legacy: bool,
        answers: String,
        after: String,
        part: Option<String>,
        quotes_request: bool,
        said: Option<AnswerView>,
        /// The boxes a later item draws. Not serialised.
        #[serde(skip_serializing)]
        #[uniffi(default = [])]
        hidden: Vec<String>,
        /// What a reply to it quotes (APP-1146): the engine entry it shows, its kind, whose words, their opening;
        /// none when it offers no reply. Not serialised.
        #[serde(skip_serializing)]
        #[uniffi(default = None)]
        quote: Option<ReplyQuote>,
    }
}

mirror! {
    /// FERB's own line in the chat (a notice or a reminder); `reference` is the item it belongs to.
    NoticeItem from ff::NoticeItem {
        entry: String,
        /// When the entry was made, seconds since 2001-01-01 (Foundation's reference date); not serialised (kb PHN-627).
        #[serde(skip_serializing)]
        at: f64,
        legacy: bool,
        #[serde(rename = "ref")]
        reference: String,
        after: Option<String>,
        text: String,
        quotes: Vec<Quote>,
        cards: Option<Vec<ResultCard>>,
        /// The boxes a later item draws. Not serialised.
        #[serde(skip_serializing)]
        #[uniffi(default = [])]
        hidden: Vec<String>,
        /// What a reply to it quotes (APP-1146): the engine entry it shows, its kind, whose words, their opening;
        /// none when it offers no reply. Not serialised.
        #[serde(skip_serializing)]
        #[uniffi(default = None)]
        quote: Option<ReplyQuote>,
    }
}

/// One item of the chat, top to bottom.
#[allow(clippy::large_enum_variant)]
#[derive(Debug, Clone, PartialEq, uniffi::Enum)]
pub enum Item {
    Turn { turn: TurnItem },
    Reply { reply: ReplyItem },
    Notice { notice: NoticeItem },
    Reminder { notice: NoticeItem },
}

impl Conv<Item> for ff::Item {
    fn conv(self) -> Item {
        match self {
            ff::Item::Turn(t) => Item::Turn { turn: t.conv() },
            ff::Item::Reply(r) => Item::Reply { reply: r.conv() },
            ff::Item::Notice(n) => Item::Notice { notice: n.conv() },
            ff::Item::Reminder(n) => Item::Reminder { notice: n.conv() },
        }
    }
}

impl Item {
    /// The item as the golden writes it (`{"item": kind, ...fields}`), the core `Item`'s serialization.
    pub fn to_json(&self) -> Value {
        let (kind, fields) = match self {
            Item::Turn { turn } => ("turn", serde_json::to_value(turn)),
            Item::Reply { reply } => ("reply", serde_json::to_value(reply)),
            Item::Notice { notice } => ("notice", serde_json::to_value(notice)),
            Item::Reminder { notice } => ("reminder", serde_json::to_value(notice)),
        };
        let mut out = Map::new();
        out.insert("item".into(), Value::String(kind.into()));
        if let Ok(Value::Object(m)) = fields {
            out.extend(m);
        }
        Value::Object(out)
    }
}

mirror! {
    /// A card row a question belongs to.
    RowRef from ff::RowRef {
        turn: String,
        part: String,
    }
}

/// A question entry and where the Mac draws it. `body_json` is the entry's body as JSON text (its shape has no fixed
/// set of fields); `shown` is `card_row`, `end_of_chat`, or none (no longer open).
#[derive(Debug, Clone, PartialEq, Serialize, uniffi::Record)]
pub struct QuestionItem {
    pub entry: String,
    pub approval_id: Option<String>,
    pub request_id: Option<String>,
    pub task_id: Option<String>,
    pub state: String,
    pub open: bool,
    #[serde(rename = "body", serialize_with = "as_json_value")]
    pub body_json: String,
    pub shown: Option<String>,
    pub row: Option<RowRef>,
    /// What FERB.app's card shows for it (kb PHN-739); none only in a record an app made itself.
    #[serde(skip_serializing)]
    #[uniffi(default = None)]
    pub words: Option<QuestionShown>,
    /// PHN-871: what the owner answered it, in its own button words or his typed words; none while open, expired,
    /// for a hidden input and a review. Not in the transcript bytes.
    #[serde(skip_serializing)]
    #[uniffi(default = None)]
    pub answered: Option<String>,
    /// PHN-880: the paired phone that answered it (none for an answer at the Mac). Not in the transcript bytes.
    #[serde(skip_serializing)]
    #[uniffi(default = None)]
    pub answered_from: Option<AnsweredFrom>,
    /// PHN-880: code's reason it was closed unanswered (`stopped`: its task was stopped).
    #[serde(skip_serializing)]
    #[uniffi(default = None)]
    pub closed_why: Option<String>,
}

fn as_json_value<S: serde::Serializer>(text: &str, s: S) -> Result<S::Ok, S::Error> {
    serde_json::from_str::<Value>(text)
        .unwrap_or(Value::Null)
        .serialize(s)
}

impl Conv<QuestionItem> for ff::QuestionItem {
    fn conv(self) -> QuestionItem {
        let ff::QuestionItem {
            entry,
            approval_id,
            request_id,
            task_id,
            state,
            open,
            body,
            shown,
            row,
            words,
            answered,
            answered_from,
            closed_why,
        } = self;
        QuestionItem {
            entry,
            approval_id,
            request_id,
            task_id,
            state,
            open,
            body_json: body.to_string(),
            shown,
            row: row.conv(),
            words: words.conv(),
            answered,
            answered_from: answered_from.conv(),
            closed_why,
        }
    }
}

// ---- what is live ------------------------------------------------------------------------------------------------

mirror! {
    /// A live line: its words and when the step it describes started (ISO text).
    LiveLine from fl::LiveLine {
        text: String,
        started_at: Option<String>,
        /// A line from before the task exists: FERB's waiting words, a lookup's or a hand-off's planning line
        /// (PHN-852: drawn in the typing dots' row).
        #[uniffi(default = false)]
        planning: bool,
    }
}

mirror! {
    /// A card row's or checklist line's live look; `until` when it waits for a time (the app writes the time in the
    /// phone's own format).
    LiveRow from fl::LiveRow {
        id: String,
        kind: String,
        words: Option<String>,
        spinner: bool,
        until: Option<String>,
    }
}

mirror! {
    /// What a phone draws live for one turn: `state` is running, paused, sleeping or needs_you; `typing` the typing
    /// dots; `open_questions` the approval ids of its open questions.
    LiveView from fl::LiveView {
        entry: String,
        request_id: Option<String>,
        state: String,
        typing: bool,
        streaming_plan: Option<String>,
        streaming_reply: Option<String>,
        reply_notice: Option<String>,
        line: Option<LiveLine>,
        activity: Option<String>,
        rows: Vec<LiveRow>,
        checklist: Vec<LiveRow>,
        open_questions: Vec<String>,
        /// What the task is doing now (FERB.app's work row and short view); none for a turn that is no task.
        #[uniffi(default = None)]
        current: Option<String>,
        /// A running card's status line ("1 of 4 done · 2 running").
        #[uniffi(default = None)]
        card_line: Option<String>,
        /// The steps each waiting row waits on that no row answers, with their lines (APP-895).
        #[uniffi(default = [])]
        feeders: Vec<LiveFeeder>,
        /// PHN-873: the sites the request reached so far (`task.site`).
        #[serde(skip_serializing)]
        #[uniffi(default = [])]
        sites: Vec<String>,
    }
}

mirror! {
    /// One step a waiting card row waits on that no row answers (APP-895): the row it shows under, the step, its line.
    LiveFeeder from fl::LiveFeeder {
        part: String,
        step: String,
        label: String,
        step_task_id: String,
        line: LiveRow,
    }
}

// ---- the core's own records ---------------------------------------------------------------------------------------

mirror! {
    /// A message in the outbox: `state` waiting (for the link, or the phone's unlock: `waiting_for`), sending, or
    /// failed (`reason`). `tried`: an earlier try's outcome was unknown, so the Mac may already have it.
    OutboxItem from ferb_mobile::OutboxItem {
        id: String,
        text: String,
        created_at: String,
        state: String,
        waiting_for: Option<String>,
        reason: Option<String>,
        tried: bool,
        attachments: Vec<Attachment>,
        /// The message it quotes (APP-1146), drawn above its bubble.
        #[uniffi(default = None)]
        reply_to: Option<ReplyQuote>,
    }
}

mirror! {
    /// A quote of one message of the chat (APP-1146): the engine's entry id of the quoted message, its kind (`message`,
    /// `plan`, `answer`, `error`, `notice`, `post`), whether the words were the owner's (else FERB's), and their opening
    /// on one line without Markdown's marks (what the quote line shows; at most 160 characters for one made here).
    ReplyQuote from ferb_mobile::reply::ReplyQuote {
        entry_id: String,
        kind: String,
        by_owner: bool,
        excerpt: String,
    }
}

mirror! {
    /// One of this phone's finished uploads on the Mac, sent with a message by its id (PHN-127).
    Attachment from ferb_mobile::store::Attachment {
        upload_id: String,
        name: String,
    }
}

impl From<Attachment> for ferb_mobile::store::Attachment {
    fn from(a: Attachment) -> Self {
        let Attachment { upload_id, name } = a;
        ferb_mobile::store::Attachment { upload_id, name }
    }
}

// ---- what FERB has waiting (`chat.status` as the phone gate shapes it) ---------------------------------------

mirror! {
    /// What answering one question needs from the phone: `can_answer` false: only on the Mac (`problem` says why);
    /// `needs_unlock` false (and not `hidden`): routine, answered from the notification with no prompt (PHN-417);
    /// else signed by the phone's key over `challenge`, the fingerprint-only key where `fingerprint`.
    QuestionNeeds from ferb_mobile::status::QuestionNeeds {
        can_answer: bool,
        needs_unlock: bool,
        hidden: bool,
        fingerprint: bool,
        challenge: Option<String>,
        problem: Option<String>,
        /// The screen-use question may be answered here "until I'm back at my Mac" (GATE-615): offer that button only
        /// when true, answered with `AnswerInput::UntilBack`.
        until_back: bool,
    }
}

mirror! {
    /// FERB using the Mac's screen on a phone's "until I'm back at my Mac" (GATE-615): `active` since `since`, said by
    /// the phone `phone` (its endpoint id) named `phone_name` on the Mac; `can_offer`: the Mac offers it on a phone now.
    ScreenUse from ferb_mobile::status::ScreenUse {
        active: bool,
        since: Option<String>,
        phone: Option<String>,
        phone_name: Option<String>,
        can_offer: bool,
    }
}

mirror! {
    /// What `Mobile.end_screen_use` did: `ended` (one was in force), `by` ("mac" or a phone's endpoint id), and what
    /// is in force after it.
    ScreenUseEnd from ferb_mobile::remote::ScreenUseEnd {
        ended: bool,
        by: String,
        screen_use: ScreenUse,
    }
}

mirror! {
    /// One open question; while `held` (a locked phone) its words are only which kind of question it is.
    StatusQuestion from ferb_mobile::status::StatusQuestion {
        approval_id: String,
        kind: String,
        capability: Option<String>,
        task_id: Option<String>,
        reason: String,
        options: Vec<String>,
        held: bool,
        needs: QuestionNeeds,
        /// What FERB.app's card shows for it (kb PHN-739); none only in a record an app made itself.
        #[uniffi(default = None)]
        words: Option<QuestionShown>,
        /// A question of the temporary chat's task: shown only in the temporary chat, never stored.
        #[uniffi(default = false)]
        temporary: bool,
        /// PHN-879: the pictures shown on it, FERB's own capture first (`Mobile.picture(id)` gives the bytes).
        #[uniffi(default = [])]
        pictures: Vec<ShownPicture>,
        /// PHN-879: which of FERB's own checks asked it (money, deletion, account_security, sending, terminal,
        /// certificates, publish, files, browser_page, pair, link, locked, screen, other).
        #[uniffi(default = None)]
        topic: Option<String>,
        /// PHN-879: its Yes is hard to undo (false only for screen and locked).
        #[uniffi(default = None)]
        hard: Option<bool>,
        /// PHN-879: the index of the answer that deletes for good.
        #[uniffi(default = None)]
        destructive: Option<u32>,
        /// PHN-879: the exact thing it is about, as facts.
        #[uniffi(default = None)]
        thing: Option<QuestionThing>,
        /// PHN-879: what each answer is doing once pressed, in the options' order ("Paying", "").
        #[uniffi(default = [])]
        progress_labels: Vec<String>,
    }
}

mirror! {
    /// A picture FERB shows the owner, on a question or as a reply's picture card (PHN-879, ORCH-821): its facts;
    /// `source` is file, page, window or web. The bytes: `Mobile.picture(id)`, never over the shared relay.
    ShownPicture from ferb_mobile::question::ShownPicture {
        id: String,
        source: String,
        name: Option<String>,
        path: Option<String>,
        site: Option<String>,
        url: Option<String>,
        app: Option<String>,
        caption: Option<String>,
        width: Option<u32>,
        height: Option<u32>,
    }
}

mirror! {
    /// The exact thing one of FERB's own checks is about (PHN-879, GATE-640): `kind` payment, send, delete or command;
    /// every value as the card's words say it; none when FERB has no such fact.
    QuestionThing from ferb_mobile::question::QuestionThing {
        kind: String,
        amount: Option<String>,
        was: Option<String>,
        payee: Option<String>,
        site: Option<String>,
        card: Option<String>,
        bank: Option<String>,
        verb: Option<String>,
        to: Option<String>,
        place: Option<String>,
        from: Option<String>,
        count: Option<String>,
        items: Option<String>,
        files: Option<String>,
        folders: Option<String>,
        size: Option<String>,
        paths: Vec<String>,
        command: Option<String>,
        app: Option<String>,
        window: Option<String>,
        tab: Option<String>,
        run_as: Option<String>,
    }
}

mirror! {
    /// The paired phone that answered a question (PHN-880, GATE-641): `device` is phone.
    AnsweredFrom from ferb_mobile::question::AnsweredFrom {
        device: String,
        name: Option<String>,
        app: Option<String>,
    }
}

mirror! {
    /// A question as FERB.app shows it (ferb-mobile `question`, kb PHN-739): header, the one question, the why line,
    /// the exact thing, the task's reason, evidence, the buttons' words, the note, the typed answer's box and words,
    /// and the Mac's banner.
    QuestionShown from ferb_mobile::question::QuestionShown {
        header: String,
        secret: bool,
        from_task: bool,
        question: String,
        plain: bool,
        picture: bool,
        picture_problem: Option<String>,
        detail: Option<String>,
        exact: Option<String>,
        why: Option<String>,
        evidence: Vec<String>,
        buttons: Vec<String>,
        note: Option<String>,
        answer_box: String,
        field: Option<String>,
        decline: Option<String>,
        send: Option<String>,
        banner_title: Option<String>,
        banner_text: Option<String>,
        /// FERB's review of what an import brought in (MEM-460): drawn as the review's list (`Mobile.memory_review`).
        #[uniffi(default = false)]
        review: bool,
        /// T-1346: code's line on why FERB counts a value as yours, behind the info icon by the question (a tap shows
        /// it); none for a question without one.
        #[uniffi(default = None)]
        basis: Option<String>,
    }
}

mirror! {
    /// One line of a question's card as FERB.app draws it (ferb-mobile `question::lines`, kb PHN-855): its role
    /// (`header`, `context`, `from_task`, `question`, `basis`, `why`, `picture`, `review`, `detail`, `exact`,
    /// `evidence`, `option`, `note`, `field`, `decline`, `send`) and its words.
    QuestionLine from ferb_mobile::question::QuestionLine {
        role: String,
        text: String,
    }
}

mirror! {
    /// A notification's title and text in FERB.app's words (ferb-mobile `notify`, kb PHN-795).
    NotificationWords from ferb_mobile::notify::NotificationWords {
        title: String,
        text: String,
    }
}

mirror! {
    /// A task that runs now.
    StatusTask from ferb_mobile::status::StatusTask {
        task_id: String,
        name: String,
        goal: String,
        started_at: Option<String>,
        held: bool,
        /// A task of the temporary chat: shown only in the temporary chat, never stored.
        #[uniffi(default = false)]
        temporary: bool,
        /// PHN-876: the live line FERB shows for it now (code's words); none when it has none.
        #[uniffi(default = None)]
        line: Option<String>,
        /// PHN-876: its checklist's count, when it has one.
        #[uniffi(default = None)]
        steps_done: Option<u32>,
        #[uniffi(default = None)]
        steps_total: Option<u32>,
    }
}

mirror! {
    /// A task that finished since the Mac last showed it.
    StatusResult from ferb_mobile::status::StatusResult {
        task_id: String,
        request_id: Option<String>,
        at: Option<String>,
        status: String,
        name: String,
        answer: String,
        held: bool,
    }
}

mirror! {
    /// What FERB has waiting, as this phone may see it now (PHN-125, PHN-126): `locked` (no unlock window on the Mac),
    /// `words` (given: unlocked, or a locked phone that proved its device key), `stopped` (Stop everything is on).
    PhoneStatus from ferb_mobile::status::PhoneStatus {
        locked: bool,
        words: bool,
        stopped: bool,
        questions: Vec<StatusQuestion>,
        running: Vec<StatusTask>,
        results: Vec<StatusResult>,
        /// FERB using the screen "until I'm back" (none from a Mac that doesn't say).
        screen_use: Option<ScreenUse>,
        /// Insomnia mode (APP-980..APP-985); none from a Mac that doesn't say (an older FERB).
        #[uniffi(default = None)]
        insomnia: Option<Insomnia>,
        /// FERB's alerts not yet put away (APP-1106, PHN-791): shown above the chat, never in it; empty while held.
        #[uniffi(default = [])]
        alerts: Vec<StatusAlert>,
        /// The memory import's live card (MEM-456), drawn at the end of today's chat; none while nothing goes on, while
        /// the words are held back, or from an older Mac.
        #[uniffi(default = None)]
        memory_import: Option<ImportCard>,
        /// The temporary chat while one is on (its id, rev and start); none while none is on or from an older Mac.
        /// When it appears or goes, `Change.Temporary` says so: read `last_temporary_chat`.
        #[uniffi(default = None)]
        temporary: Option<TemporaryState>,
    }
}

mirror! {
    /// The temporary chat as `chat.status` names it while one is on: its id, its change number and its start.
    TemporaryState from ferb_mobile::status::TemporaryState {
        id: String,
        rev: i64,
        started_at: Option<String>,
    }
}

mirror! {
    /// One source on the memory import's card: a bar from `done` of `total` (none while `total` is 0) with `count`
    /// beside it, `found_line` under it, `detail` quieter, `note` set apart. `key` is stable while the row lives.
    ImportRow from ferb_mobile::status::ImportRow {
        key: String,
        source: String,
        name: String,
        stage: String,
        line: String,
        detail: String,
        done: u32,
        total: u32,
        count: String,
        found: u32,
        found_line: String,
        note: String,
    }
}

mirror! {
    /// The memory import's live card (MEM-456), in the Mac's words; each row names its source only when there are
    /// more than one.
    ImportCard from ferb_mobile::status::ImportCard {
        title: String,
        rows: Vec<ImportRow>,
    }
}

mirror! {
    /// One of FERB's alerts (APP-1105, APP-1106): the Mac's words, shown above the chat until put away on any device
    /// (`Mobile::dismiss_alert`).
    StatusAlert from ferb_mobile::status::StatusAlert {
        id: String,
        text: String,
        at: Option<String>,
    }
}

// ---- insomnia mode (APP-980..APP-985) ----------------------------------------------------------------------------

mirror! {
    /// The Mac's power in insomnia mode (APP-981); any part may be unknown. `thermal`: nominal, fair, serious, critical.
    InsomniaPower from ferb_mobile::status::InsomniaPower {
        battery: Option<u32>,
        on_battery: Option<bool>,
        lid_closed: Option<bool>,
        thermal: Option<String>,
    }
}

mirror! {
    /// The camera in insomnia mode: on only while a phone pulls frames; `state` allowed, denied, not_asked, unknown.
    InsomniaCamera from ferb_mobile::status::InsomniaCamera {
        on: bool,
        state: String,
    }
}

mirror! {
    /// A warning while the mode is on (APP-981): `kind` battery_low, battery_urgent, hot, shield_down; `text` the Mac's.
    /// A notification of its own until it is gone from the status.
    InsomniaWarning from ferb_mobile::status::InsomniaWarning {
        id: String,
        kind: String,
        text: String,
        at: Option<String>,
    }
}

mirror! {
    /// Someone at the Mac (APP-983): `kind` touched or activation (`app` names it); `count` times in this episode.
    /// Answered by Show me (`watch_camera`), Lock my Mac (`lock_mac`) or It's fine (`dismiss_insomnia_notice`).
    InsomniaNotice from ferb_mobile::status::InsomniaNotice {
        id: String,
        kind: String,
        at: Option<String>,
        text: String,
        app: Option<String>,
        count: u32,
    }
}

mirror! {
    /// How the mode last ended (kept by the Mac 10 minutes): said once, quietly.
    InsomniaLastEnd from ferb_mobile::status::InsomniaLastEnd {
        id: String,
        why: String,
        text: String,
        at: Option<String>,
    }
}

mirror! {
    /// FERB's lid helper on the Mac: its `state`, a failed set-up's `error`, and `problem`: plain words for why it
    /// isn't on (shown under the lid line), none when nothing is wrong.
    InsomniaHelper from ferb_mobile::status::InsomniaHelper {
        state: String,
        error: Option<String>,
        problem: Option<String>,
        /// What FERB offers beside `problem` (APP-1165): Login Items, opened on the Mac (`setup.open_place`).
        #[uniffi(default = None)]
        fix: Option<Fix>,
    }
}

mirror! {
    /// Insomnia mode: FERB keeps the Mac working while the owner is away (APP-980). `line` is the Mac's own status line
    /// (empty while off); `notice` someone at the Mac; `warnings` battery, heat, the cover; `last_end` how it ended.
    Insomnia from ferb_mobile::status::Insomnia {
        on: bool,
        variant: Option<String>,
        since: Option<String>,
        by: Option<String>,
        screen_yes: bool,
        grace_minutes: Option<u32>,
        working: u32,
        ends_at: Option<String>,
        shield_up: bool,
        mac_locked: bool,
        camera: InsomniaCamera,
        power: InsomniaPower,
        warnings: Vec<InsomniaWarning>,
        notice: Option<InsomniaNotice>,
        line: String,
        task_awake: bool,
        last_end: Option<InsomniaLastEnd>,
        /// The Mac's own words for closing the lid on battery (true to its helper's state); none from an older Mac.
        #[uniffi(default = None)]
        lid_line: Option<String>,
        /// What FERB offers beside `lid_line` while the helper isn't ready (APP-1165).
        #[uniffi(default = None)]
        lid_fix: Option<Fix>,
        /// ready, absent or unknown: whether FERB can keep working with the lid closed on battery.
        #[uniffi(default = None)]
        closed_lid: Option<String>,
        /// FERB's lid helper on the Mac; none from an older Mac.
        #[uniffi(default = None)]
        helper: Option<InsomniaHelper>,
        /// The Mac is asleep and only briefly awake now (a Power Nap wake): replies are slow, screen work waits.
        #[uniffi(default = false)]
        asleep: bool,
        /// The Mac's own words for that while it is so; none otherwise or from an older Mac.
        #[uniffi(default = None)]
        asleep_line: Option<String>,
    }
}

mirror! {
    /// What `Mobile.start_insomnia` did: `already` (it was on: nothing changed) and the mode as it stands.
    InsomniaStarted from ferb_mobile::remote::InsomniaStarted {
        already: bool,
        insomnia: Insomnia,
    }
}

mirror! {
    /// What `Mobile.end_insomnia` did: `ended` (it was on), `by` (who ended it), and the mode after it.
    InsomniaEnded from ferb_mobile::remote::InsomniaEnded {
        ended: bool,
        by: Option<String>,
        insomnia: Insomnia,
    }
}

mirror! {
    /// What Lock my Mac did (`Mobile.lock_mac`): `locked`, the Mac's words, and the mode after it when the Mac gave it.
    MacLocked from ferb_mobile::remote::MacLocked {
        locked: bool,
        text: String,
        insomnia: Option<Insomnia>,
    }
}

/// One answer of the Mac's camera in insomnia mode (APP-983): the frame (JPEG, in memory only) when the Mac sent a
/// new one, its number, the state (starting, live, off, denied, failed) and the Mac's words for it.
#[derive(Debug, Clone, PartialEq, uniffi::Record)]
pub struct CameraFrame {
    pub jpeg: Option<Vec<u8>>,
    pub seq: Option<i64>,
    pub state: String,
    pub text: Option<String>,
}

impl Conv<CameraFrame> for ferb_mobile::remote::CameraFrame {
    fn conv(self) -> CameraFrame {
        let ferb_mobile::remote::CameraFrame {
            jpeg,
            seq,
            state,
            text,
        } = self;
        CameraFrame {
            jpeg,
            seq,
            state,
            text,
        }
    }
}

// ---- files, the preview, settings, tasks, the Mac ------------------------------------------------------------

mirror! {
    /// One entry of a folder on the Mac. `locked`: a key place: each access needs a fresh fingerprint (PHN-121).
    FileEntry from ferb_mobile::remote::FileEntry {
        name: String,
        path: String,
        dir: bool,
        link: bool,
        size: u64,
        modified: i64,
        locked: bool,
    }
}

mirror! {
    /// One page of a folder's listing (`total` entries; this page starts at index `from`). `cut`: more remain, and
    /// `next` is the marker `Mobile.files` takes as `after` for the next page ("load more", PHN-589).
    Folder from ferb_mobile::remote::Folder {
        path: String,
        parent: Option<String>,
        locked: bool,
        entries: Vec<FileEntry>,
        total: u64,
        cut: bool,
        from: u64,
        next: Option<String>,
    }
}

mirror! {
    TreeFile from ferb_mobile::remote::TreeFile {
        rel: String,
        size: u64,
    }
}

mirror! {
    /// Every file under a folder, to fetch it whole; `skipped` files (key places, FERB's own data) ask by themselves.
    Tree from ferb_mobile::remote::Tree {
        path: String,
        name: String,
        files: Vec<TreeFile>,
        bytes: u64,
        skipped: u64,
        cut: bool,
    }
}

mirror! {
    /// A file fetched into `saved_to` (or the part so far: `received` of `total` after its offset).
    Fetched from ferb_mobile::remote::Fetched {
        name: String,
        saved_to: String,
        received: u64,
        total: u64,
    }
}

mirror! {
    /// A file sent to the Mac: `upload_id` rides with a message (`send_with`); `saved_in` the folder it landed in,
    /// said plainly ("Downloads › FERB from phone", PHN-581).
    Uploaded from ferb_mobile::remote::Uploaded {
        upload_id: String,
        saved: String,
        size: u64,
        saved_in: Option<String>,
    }
}

mirror! {
    /// A folder sent from the phone, begun (`Mobile.begin_group`): `group` its files carry, `saved_in` where it lands.
    GroupStarted from ferb_mobile::remote::GroupStarted {
        group: String,
        saved_in: Option<String>,
    }
}

mirror! {
    /// Where files sent from the phone land on the Mac (PHN-580): `path`, `shown` (said plainly), `is_default` (FERB's
    /// own folder). Changed only in FERB.app on the Mac.
    UploadFolder from ferb_mobile::remote::UploadFolder {
        path: String,
        shown: String,
        is_default: bool,
    }
}

mirror! {
    /// One of FERB's settings: its key and value as JSON text.
    SettingValue from ferb_mobile::remote::SettingValue {
        key: String,
        value_json: String,
    }
}

mirror! {
    /// One of the Mac's tasks.
    TaskRow from ferb_mobile::remote::TaskRow {
        task_id: String,
        name: String,
        goal: String,
        status: String,
        created_at: Option<String>,
        updated_at: Option<String>,
        answer: String,
        steps_done: Option<u32>,
        steps_total: Option<u32>,
        /// PHN-869: the sites its result's cards name, in order, each once; empty from an older Mac.
        #[uniffi(default = [])]
        sites: Vec<String>,
        /// PHN-869: the thing it came to (the Mac's rule, APP-1183); none from an older Mac.
        #[uniffi(default = None)]
        thing: Option<Thing>,
        /// PHN-873: a request not yet ended: its running step's live line, else why it waits.
        #[uniffi(default = None)]
        line: Option<String>,
    }
}

mirror! {
    /// PHN-873: one step of a request's trail: `state` done, failed, running, waiting, asks, stopped or pending; `site`
    /// the site it used most, `sites` all it reached; `line` a running step's live line or a failed one's; `took` what
    /// a done step reported; `seen` its newest picture (`seen.image`).
    TrailStep from ferb_mobile::request::TrailStep {
        id: String,
        title: String,
        state: String,
        site: Option<String>,
        sites: Vec<String>,
        line: Option<String>,
        took: Option<String>,
        seen: Option<String>,
    }
}

mirror! {
    /// PHN-873: one call FERB made on a site, in code's words; `approved` when he said yes to it.
    TrailCall from ferb_mobile::request::TrailCall {
        title: String,
        state: String,
        line: Option<String>,
        approved: bool,
    }
}

mirror! {
    /// PHN-873: one site a request reached: its page's name, what the step that used it most reported, `chosen` on
    /// the one site FERB acted on, and its calls.
    TrailSite from ferb_mobile::request::TrailSite {
        site: String,
        title: Option<String>,
        took: Option<String>,
        chosen: bool,
        calls: Vec<TrailCall>,
    }
}

mirror! {
    /// PHN-873: one part of a request in parts.
    RequestPart from ferb_mobile::request::RequestPart {
        label: String,
        state: Option<String>,
        text: String,
        note: String,
        verified: Option<bool>,
        direct: Option<bool>,
    }
}

mirror! {
    /// PHN-873: who stopped a request (`you` or `ferb`) and why.
    Stopped from ferb_mobile::request::Stopped {
        by: String,
        why: String,
    }
}

mirror! {
    /// PHN-873: one request read whole (History's request page, a slip's foot).
    RequestPage from ferb_mobile::request::RequestPage {
        row: TaskRow,
        asked: Option<String>,
        parts: Vec<RequestPart>,
        cards: Vec<ResultCard>,
        fix: Option<Fix>,
        stopped: Option<Stopped>,
        paused_why: Option<String>,
        trail: Vec<TrailStep>,
        trail_sites: Vec<TrailSite>,
        sites_so_far: Vec<String>,
        /// PHN-877: FERB can carry it on (Carry on / Do the rest / Finish it: `Mobile.carry_on`).
        #[uniffi(default = false)]
        can_carry_on: bool,
    }
}

mirror! {
    /// PHN-890: where a card's Undo stands: `state` can (offer Undo), undone (draw `words`, offer Put it back) or gone
    /// (draw `why` with no verb; no `why`: hide the verb).
    UndoState from ferb_mobile::request::UndoState {
        id: String,
        state: String,
        words: Option<String>,
        why: Option<String>,
    }
}

mirror! {
    /// PHN-890: a card's Undo as the outcome made it (`state` can); ask `Mobile.undos` for the state now.
    CardUndo from fm::CardUndo {
        id: String,
        state: String,
        /// PHN-891: Undo and Put it back need the phone's signature (draw the Face ID / fingerprint mark); false for a
        /// reminder's or timer's. The Mac's own table decides.
        #[uniffi(default = true)]
        signed: bool,
    }
}

mirror! {
    /// PHN-873: what forgetting a memory deletes and what stays (`confirmed` once it is gone).
    MemoryForget from ferb_mobile::request::MemoryForget {
        confirmed: bool,
        will_delete: Vec<String>,
        keeps: String,
    }
}

mirror! {
    /// PHN-869: what a finished request came to, as the redesign's `ThingFace` draws it: `kind` receipt (`amount`),
    /// booking (`at`, ISO 8601), letter, picture (`path` on the Mac), document (`doc_type`, its extension in capitals),
    /// reminder (`at`) or brief.
    Thing from ferb_mobile::thing::Thing {
        kind: String,
        #[serde(skip_serializing_if = "Option::is_none")]
        at: Option<String>,
        #[serde(skip_serializing_if = "Option::is_none")]
        amount: Option<String>,
        #[serde(skip_serializing_if = "Option::is_none")]
        path: Option<String>,
        #[serde(rename = "type", skip_serializing_if = "Option::is_none")]
        doc_type: Option<String>,
    }
}

mirror! {
    /// PHN-872: a task running now, for the Live Activity / Live Update: its count and live line when the chat follows
    /// it, the sites so far (none until the Mac sends them).
    ActivityTask from ferb_mobile::activity::ActivityTask {
        task_id: String,
        name: String,
        done: Option<u32>,
        total: Option<u32>,
        line: Option<String>,
        sites: Vec<String>,
    }
}

mirror! {
    /// PHN-872: a waiting question as the lock screen may show it: `words` none where it must not (a hidden input, held
    /// words, FERB's own checks with the switch on, PHN-422); `answers` only for a routine question with words.
    ActivityAsk from ferb_mobile::activity::ActivityAsk {
        approval_id: String,
        task_id: Option<String>,
        routine: bool,
        words: Option<String>,
        answers: Vec<String>,
        needs_fingerprint: bool,
    }
}

mirror! {
    /// PHN-872: what runs and what waits, for the surfaces outside the app.
    ActivityShown from ferb_mobile::activity::ActivityShown {
        running: Vec<ActivityTask>,
        asks: Vec<ActivityAsk>,
    }
}

mirror! {
    TaskPage from ferb_mobile::remote::TaskPage {
        tasks: Vec<TaskRow>,
        more: bool,
    }
}

mirror! {
    /// What the Mac says about itself and this phone: its name, this phone's pairing date (ISO 8601) and name there.
    MacInfo from ferb_mobile::remote::MacInfo {
        name: Option<String>,
        paired_at: Option<String>,
        phone_name: Option<String>,
        upload_folder: Option<UploadFolder>,
        lock_off: Option<bool>,
    }
}

/// One live preview answer: the frame (JPEG, in memory only, PHN-454) when the Mac sent a new one, its number, the
/// state and line FERB.app shows over it, and whether the last frame goes (`gone`).
#[derive(Debug, Clone, PartialEq, uniffi::Record)]
pub struct PreviewFrame {
    pub jpeg: Option<Vec<u8>>,
    pub seq: Option<i64>,
    pub state: String,
    pub line: Option<String>,
    pub fresh: bool,
    pub busy: bool,
    pub gone: bool,
    pub empty_text: Option<String>,
}

impl Conv<PreviewFrame> for ferb_mobile::remote::PreviewFrame {
    fn conv(self) -> PreviewFrame {
        let ferb_mobile::remote::PreviewFrame {
            jpeg,
            seq,
            state,
            line,
            fresh,
            busy,
            gone,
            empty_text,
        } = self;
        PreviewFrame {
            jpeg,
            seq,
            state,
            line,
            fresh,
            busy,
            gone,
            empty_text,
        }
    }
}

mirror! {
    /// What cancelling did: an earlier try's outcome was unknown, so the Mac may have the message already.
    Cancelled from ferb_mobile::Cancelled {
        may_have_arrived: bool,
    }
}

/// A conversation held on the phone.
#[derive(Debug, Clone, PartialEq, Serialize, uniffi::Record)]
pub struct ConversationInfo {
    pub id: String,
    pub current: bool,
    pub entries: i64,
    pub updated_at: String,
}

impl Conv<ConversationInfo> for ferb_mobile::ConversationInfo {
    fn conv(self) -> ConversationInfo {
        let ferb_mobile::ConversationInfo {
            id,
            current,
            entries,
            updated_at,
        } = self;
        ConversationInfo {
            id,
            current,
            entries,
            updated_at,
        }
    }
}

/// Whether older entries can be fetched.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Enum)]
pub enum OlderState {
    /// Nothing fetched yet.
    Unknown,
    /// Older entries exist: `load_older` fetches the next page.
    Available,
    /// Everything back to the conversation's start is here.
    Complete,
    /// The public relay refuses older pages: fetched by itself once the path carries them. `message` is the words.
    NeedsBetterPath { message: String },
}

impl Conv<OlderState> for ferb_mobile::OlderState {
    fn conv(self) -> OlderState {
        match self {
            ferb_mobile::OlderState::Unknown => OlderState::Unknown,
            ferb_mobile::OlderState::Available => OlderState::Available,
            ferb_mobile::OlderState::Complete => OlderState::Complete,
            ferb_mobile::OlderState::NeedsBetterPath { message } => {
                OlderState::NeedsBetterPath { message }
            }
        }
    }
}

/// A conversation as the app draws it: the folded transcript, its questions, what is live, the outbox (on the
/// current conversation) and whether older entries can be fetched.
#[derive(Debug, Clone, PartialEq, uniffi::Record)]
pub struct TranscriptView {
    pub conversation: String,
    pub items: Vec<Item>,
    pub questions: Vec<QuestionItem>,
    pub live: Vec<LiveView>,
    pub outbox: Vec<OutboxItem>,
    pub older: OlderState,
}

impl Conv<TranscriptView> for ferb_mobile::TranscriptView {
    fn conv(self) -> TranscriptView {
        let ferb_mobile::TranscriptView {
            conversation,
            items,
            questions,
            live,
            outbox,
            older,
        } = self;
        TranscriptView {
            conversation,
            items: items.conv(),
            questions: questions.conv(),
            live: live.conv(),
            outbox: outbox.conv(),
            older: older.conv(),
        }
    }
}

/// The temporary chat (memory only, never the phone's store): whether one is on, which, since when, its change
/// number, and its turns folded as any conversation (`transcript.conversation` is "temporary:<id>"; empty while off).
#[derive(Debug, Clone, PartialEq, uniffi::Record)]
pub struct TemporaryChat {
    pub on: bool,
    pub id: Option<String>,
    pub started_at: Option<String>,
    pub rev: i64,
    pub transcript: TranscriptView,
}

impl Conv<TemporaryChat> for ferb_mobile::TemporaryChat {
    fn conv(self) -> TemporaryChat {
        let ferb_mobile::TemporaryChat {
            on,
            id,
            started_at,
            rev,
            transcript,
        } = self;
        TemporaryChat {
            on,
            id,
            started_at,
            rev,
            transcript: transcript.conv(),
        }
    }
}

/// The path the link is on now.
#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Enum)]
pub enum LinkPath {
    Offline,
    Direct,
    OwnRelay,
    PublicRelay,
}

impl Conv<LinkPath> for ferb_mobile::LinkPath {
    fn conv(self) -> LinkPath {
        match self {
            ferb_mobile::LinkPath::Offline => LinkPath::Offline,
            ferb_mobile::LinkPath::Direct => LinkPath::Direct,
            ferb_mobile::LinkPath::OwnRelay => LinkPath::OwnRelay,
            ferb_mobile::LinkPath::PublicRelay => LinkPath::PublicRelay,
        }
    }
}

/// The chat's view of the link: its path, whether pictures, files and older pages cross it (false on the public
/// relay), the owner's relay's fallback words, and whether the watch runs.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct LinkState {
    pub path: LinkPath,
    pub bulk_allowed: bool,
    pub relay_note: Option<String>,
    pub watching: bool,
    /// The app locked (`Mobile.lock`): the conversation is not read until the next `unlock`.
    pub locked: bool,
}

impl Conv<LinkState> for ferb_mobile::LinkState {
    fn conv(self) -> LinkState {
        let ferb_mobile::LinkState {
            path,
            bulk_allowed,
            relay_note,
            watching,
            locked,
        } = self;
        LinkState {
            path: path.conv(),
            bulk_allowed,
            relay_note,
            watching,
            locked,
        }
    }
}

/// What changed, so the app reads it again.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Enum)]
pub enum Change {
    /// A conversation's stored entries changed: read its transcript again.
    Transcript {
        conversation: String,
    },
    /// Only what is live changed (typing, a streamed line, a step's state).
    Live {
        conversation: String,
    },
    /// The list of conversations or which one is current.
    Conversations,
    Outbox,
    Link,
    /// Whether older entries can be fetched changed.
    Older {
        conversation: String,
    },
    /// What FERB has waiting changed: read `last_status` again.
    Status,
    /// What the Mac told about itself changed: read `cached_mac_info` again.
    Mac,
    /// The Mac asks for one precise fix of this phone's location, after the owner said Yes to it for a task: read one
    /// (asking Android's permission then if needed) and answer with `answer_location`.
    LocationWanted {
        request_id: String,
    },
    /// The temporary chat moved: on or off (from any client), or its turns or what is live of them changed (its watch,
    /// as the chat's): read `last_temporary_chat` (memory, no call to the Mac); off, show the normal chat.
    Temporary,
    /// "Forget this Mac" ran or the core closed: every call now answers `closed`.
    Closed,
}

impl Conv<Change> for ferb_mobile::Change {
    fn conv(self) -> Change {
        match self {
            ferb_mobile::Change::Transcript { conversation } => Change::Transcript { conversation },
            ferb_mobile::Change::Live { conversation } => Change::Live { conversation },
            ferb_mobile::Change::Conversations => Change::Conversations,
            ferb_mobile::Change::Outbox => Change::Outbox,
            ferb_mobile::Change::Link => Change::Link,
            ferb_mobile::Change::Older { conversation } => Change::Older { conversation },
            ferb_mobile::Change::Status => Change::Status,
            ferb_mobile::Change::Mac => Change::Mac,
            ferb_mobile::Change::LocationWanted { request_id } => {
                Change::LocationWanted { request_id }
            }
            ferb_mobile::Change::Temporary => Change::Temporary,
            ferb_mobile::Change::Closed => Change::Closed,
        }
    }
}

// ---- the phone's own record and finding the Mac's files (T-1214, T-1211) ------------------------------------------

/// A coarse place as the phone's geocoder named it: city, region, country, ISO code. Never coordinates.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, uniffi::Record)]
pub struct DevicePlace {
    pub city: String,
    pub region: String,
    pub country: String,
    pub country_code: String,
}

/// What the phone tells FERB about itself (`Mobile.report_device`): what the app read from Android's own callbacks.
/// A field it could not read is empty or none. `location`: "on", "off", "denied" or "unavailable".
#[derive(Debug, Clone, PartialEq, Serialize, uniffi::Record)]
pub struct DeviceReport {
    pub name: String,
    pub model: String,
    pub os: String,
    pub time_zone: String,
    pub utc_offset_minutes: i32,
    pub location: String,
    pub place: Option<DevicePlace>,
    pub battery_percent: Option<u8>,
    pub charging: Option<bool>,
    pub power_saver: Option<bool>,
    pub network: String,
    pub locale: String,
    pub languages: Vec<String>,
    pub screen_on: Option<bool>,
    pub screen_locked: Option<bool>,
}

impl From<DeviceReport> for ferb_mobile::DeviceReport {
    fn from(r: DeviceReport) -> Self {
        let DeviceReport {
            name,
            model,
            os,
            time_zone,
            utc_offset_minutes,
            location,
            place,
            battery_percent,
            charging,
            power_saver,
            network,
            locale,
            languages,
            screen_on,
            screen_locked,
        } = r;
        ferb_mobile::DeviceReport {
            name,
            model,
            os,
            time_zone,
            utc_offset_minutes,
            location,
            place: place.map(|p| {
                let DevicePlace {
                    city,
                    region,
                    country,
                    country_code,
                } = p;
                ferb_mobile::Place {
                    city,
                    region,
                    country,
                    country_code,
                }
            }),
            battery_percent,
            charging,
            power_saver,
            network,
            locale,
            languages,
            screen_on,
            screen_locked,
        }
    }
}

/// One precise fix the app read for the Mac's request (`Mobile.answer_location`).
#[derive(Debug, Clone, Copy, PartialEq, Serialize, uniffi::Record)]
pub struct LocationFix {
    pub latitude: f64,
    pub longitude: f64,
    pub accuracy_m: f64,
}

mirror! {
    /// One file the Mac found: `source` "made" (a task's result), "fetched" or "sent" (by this phone) for recent
    /// files, "" for a search; `at` when; the task that made it.
    FoundFile from ferb_mobile::FoundFile {
        name: String,
        path: String,
        dir: bool,
        size: u64,
        modified: i64,
        source: String,
        at: Option<String>,
        task_id: Option<String>,
        task_name: Option<String>,
    }
}

mirror! {
    /// A picture FERB showed the owner (PHN-881, `pictures.get`): `mime` image/jpeg or image/png, and its bytes;
    /// `kept` when it is stored on the Mac with its chat, else one-time (ORCH-832).
    Picture from ferb_mobile::Picture {
        mime: String,
        #[serde(skip_serializing)]
        bytes: Vec<u8>,
        kept: bool,
    }
}

mirror! {
    /// The page at an address the owner pasted, as the Mac read it (PHN-883, `given.link`): `read` with its own
    /// `title` and `summary`, or `why` it wasn't (not_an_address, not_https, private_address, one_time, sign_in,
    /// not_found, not_a_page, too_slow, offline, failed), and the page's picture where the path carries pictures.
    LinkPage from ferb_mobile::LinkPage {
        url: String,
        site: Option<String>,
        read: bool,
        title: Option<String>,
        summary: Option<String>,
        why: Option<String>,
        /// The page's own picture (JPEG bytes); none on the shared relay or for a page without one.
        #[serde(skip_serializing)]
        picture: Option<Vec<u8>>,
    }
}

mirror! {
    /// What one of a message's files is on the Mac (APP-1189): `kind` "picture", "video", "folder" or "document" ("" when
    /// `closed`, a key place, or `gone`); a PDF's `pages`.
    GivenThing from ferb_mobile::GivenThing {
        path: String,
        name: String,
        kind: String,
        size: u64,
        pages: Option<u32>,
        closed: bool,
        gone: bool,
    }
}

mirror! {
    /// The Mac's recent files for this phone; `skipped`: key places and files gone, left out.
    RecentFiles from ferb_mobile::RecentFiles {
        files: Vec<FoundFile>,
        skipped: u64,
    }
}

mirror! {
    /// One page of a search of names under `path`: `looked` names looked at, `skipped` key places not looked into,
    /// `incomplete` the search stopped before it looked at every name; this page starts at match `from`, and `cut`:
    /// more remain, `next` the marker `Mobile.search_files` takes as `after` ("load more", PHN-589).
    FoundFiles from ferb_mobile::FoundFiles {
        path: String,
        query: String,
        files: Vec<FoundFile>,
        looked: u64,
        skipped: u64,
        cut: bool,
        incomplete: bool,
        from: u64,
        next: Option<String>,
    }
}

// ---- the owner's review of what an import brought in (kb MEM-460..457) --------------------------------------------------

mirror! {
    /// One answer a button of the review gives: what is sent and its words.
    ReviewButton from ferb_mobile::review::ReviewButton {
        answer: String,
        label: String,
    }
}

mirror! {
    /// One item of the review: the memory's id, the line in plain words, a small note under it, and its own buttons
    /// when they differ from its part's (already always on: Keep / Remove); empty: the part's `answers`.
    ReviewItem from ferb_mobile::review::ReviewItem {
        id: String,
        text: String,
        note: String,
        answers: Vec<ReviewButton>,
        /// PHN-878: an imported line's count of its assistant's chats ("From 4 chats"); none at 12 or more.
        #[uniffi(default = None)]
        chats: Option<u32>,
    }
}

mirror! {
    /// A group of the review's items under its title ("" for none), and its own buttons for all of them at once
    /// (Keep all / Remove all when all are already always on and the part has others); usually empty.
    ReviewGroup from ferb_mobile::review::ReviewGroup {
        title: String,
        items: Vec<ReviewItem>,
        all: Vec<ReviewButton>,
    }
}

mirror! {
    /// One part of the review (always_on, still_true, offers): its question, the line under it, its groups, the
    /// answers each item takes and those for all at once.
    ReviewPart from ferb_mobile::review::ReviewPart {
        part: String,
        title: String,
        hint: String,
        groups: Vec<ReviewGroup>,
        answers: Vec<ReviewButton>,
        all: Vec<ReviewButton>,
    }
}

mirror! {
    /// The review as it stands: its parts, how many items are left, and the whole list's buttons at its top (MEM-486):
    /// `all` (Approve all, Decline all), `some` ("Approve {n}" while some lines are unticked) and `hint`.
    MemoryReview from ferb_mobile::review::MemoryReview {
        parts: Vec<ReviewPart>,
        count: u64,
        all: Vec<ReviewButton>,
        some: String,
        hint: String,
        /// PHN-878: the one assistant every listed line came in from ("chatgpt"); none otherwise.
        #[uniffi(default = None)]
        source: Option<String>,
    }
}

// ---- terminal sessions (HAND-730, PHN-857; T-1366's protocol.md) ----------------------------------------------------

same!(u16);

/// A session's fit: Auto Fit (whoever types or resizes last), Fit Phone, Mac Width.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, uniffi::Enum)]
pub enum TerminalFit {
    Auto,
    Phone,
    Mac,
}

impl Conv<TerminalFit> for ferb_mobile::Fit {
    fn conv(self) -> TerminalFit {
        match self {
            ferb_mobile::Fit::Auto => TerminalFit::Auto,
            ferb_mobile::Fit::Phone => TerminalFit::Phone,
            ferb_mobile::Fit::Mac => TerminalFit::Mac,
        }
    }
}

impl Conv<ferb_mobile::Fit> for TerminalFit {
    fn conv(self) -> ferb_mobile::Fit {
        match self {
            TerminalFit::Auto => ferb_mobile::Fit::Auto,
            TerminalFit::Phone => ferb_mobile::Fit::Phone,
            TerminalFit::Mac => ferb_mobile::Fit::Mac,
        }
    }
}

mirror! {
    /// One live terminal session on the Mac (a Mac tab's, `started_by` "mac", or one a phone started).
    TerminalSession from ferb_mobile::TerminalSession {
        id: String,
        title: String,
        cwd: String,
        short_cwd: String,
        command: String,
        kind: String,
        started_by: String,
        app: Option<String>,
        tty: String,
        cols: u16,
        rows: u16,
        fit: TerminalFit,
        mac_attached: bool,
        phones: u32,
        alternate_screen: bool,
        bracketed_paste: bool,
        created_ms: i64,
        active_ms: i64,
    }
}

mirror! {
    /// A terminal opened on the Mac before the hook: reachable once reopened. Show the banner only when any exist.
    UnwrappedTerminal from ferb_mobile::UnwrappedTerminal {
        tty: String,
        pid: u32,
        command: String,
        kind: String,
        cwd: String,
        short_cwd: String,
        app: String,
    }
}

mirror! {
    /// The Terminal list: the live sessions (most recently active first), the unwrapped terminals, the hook's state.
    TerminalList from ferb_mobile::TerminalList {
        sessions: Vec<TerminalSession>,
        unwrapped: Vec<UnwrappedTerminal>,
        hook_installed: bool,
    }
}
