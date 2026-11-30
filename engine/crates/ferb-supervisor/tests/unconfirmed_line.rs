//! ORCH-738, ORCH-773: the line an answer with something unconfirmed ends with keeps code's fixed opening and always
//! says what in one short bracket on one line: what the check named, else the answer's own unconfirmed note, else a
//! fixed fallback; longer text is cut at a word with "…", never dropped.

use ferb_supervisor::words::{
    unconfirmed_line, unconfirmed_what, REPORT_UNCONFIRMED, UNCONFIRMED_SHORT_CHARS,
    UNCONFIRMED_SHORT_WORDS,
};

// decision: ORCH-738, ORCH-773
#[test]
fn the_line_always_has_its_bracket() {
    assert_eq!(
        unconfirmed_line("whether the form was submitted", "the form was submitted"),
        "I couldn't confirm part of this (whether the form was submitted)."
    );
    assert_eq!(
        unconfirmed_line("  the price (on the seller's page)\n[today].  ", ""),
        "I couldn't confirm part of this (the price on the seller's page today)."
    );
    // the check named nothing: the answer's own note says what
    assert_eq!(
        unconfirmed_line("", "the check couldn't run"),
        "I couldn't confirm part of this (the check couldn't run)."
    );
    assert_eq!(
        unconfirmed_line(" ( ) \n ", "the booking shows as refunded"),
        "I couldn't confirm part of this (the booking shows as refunded)."
    );
    // nothing at all: the fixed fallback, never a bare line
    assert_eq!(
        unconfirmed_line("", ""),
        format!("I couldn't confirm part of this ({REPORT_UNCONFIRMED}).")
    );
    // too long: cut at a word, never dropped
    let long = vec!["word"; UNCONFIRMED_SHORT_WORDS + 1].join(" ");
    let most = vec!["word"; UNCONFIRMED_SHORT_WORDS].join(" ");
    assert_eq!(unconfirmed_what(&long, ""), format!("{most}…"));
    assert_eq!(unconfirmed_what(&most, ""), most);
    let one = unconfirmed_what(&"x".repeat(200), "");
    assert!(one.ends_with('…') && one.chars().count() <= UNCONFIRMED_SHORT_CHARS);
    let wide = vec!["abcdefghij"; 14].join(" ");
    let cut = unconfirmed_what(&wide, "");
    assert!(
        cut.ends_with('…') && cut.chars().count() <= UNCONFIRMED_SHORT_CHARS,
        "{cut}"
    );
}
