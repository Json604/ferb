//! ORCH-794: a time and a date as people say them are read by code, in one place (when.rs), for every tool that takes
//! a `when` (reminders, schedules, an end): "5pm", "7:30 pm", "noon", "dec 24", "the 15th" (the next 15th, the owner's
//! choice of 2026-12-02). A bare hour ("at 7") is morning or evening, the owner's to say. A repeating schedule's first
//! run is on its own rule, and an interval with no start begins one interval from now (both fixed against Python).

use chrono::NaiveTime;
use ferb_clock::py::{self, Time};
use ferb_clock::schedules::{plan_new, Spec};
use ferb_clock::when::{clock, end_at, resolve, When, WhenError};
use ferb_clock::zone::Zone;

fn at(iso: &str) -> Time {
    py::parse(iso).expect("an ISO time")
}

fn hm(h: u32, m: u32) -> NaiveTime {
    NaiveTime::from_hms_opt(h, m, 0).unwrap()
}

fn when(date: Option<&str>, day: Option<&str>, time: Option<&str>) -> When {
    When {
        date: date.map(str::to_string),
        day: day.map(str::to_string),
        time: time.map(str::to_string),
        ..When::default()
    }
}

// decision: ORCH-794
#[test]
fn a_clock_time_as_people_say_it_is_read() {
    for (said, want) in [
        ("5pm", hm(17, 0)),
        ("5 pm", hm(17, 0)),
        ("7:30 pm", hm(19, 30)),
        ("7.30p.m.", hm(19, 30)),
        ("9am", hm(9, 0)),
        ("12am", hm(0, 0)),
        ("12pm", hm(12, 0)),
        ("noon", hm(12, 0)),
        ("midnight", hm(0, 0)),
        ("17", hm(17, 0)),
        ("17:30", hm(17, 30)),
    ] {
        assert_eq!(clock(said), Ok(want), "{said}");
    }
    // a bare hour is two clock times: Python's words, its own class
    let seven = clock("7").unwrap_err();
    assert!(seven.ambiguous(), "{seven:?}");
    assert_eq!(seven.message(), "time must be HH:MM (24-hour), not '7'");
    assert!(matches!(
        clock("first thing in the morning"),
        Err(WhenError::Invalid(_))
    ));
}

// decision: ORCH-799 (the owner, 2026-12-02: "Next 15th; repeats only remind")
#[test]
fn a_date_as_people_say_it_is_the_next_one() {
    let z = Zone::utc();
    let now = at("2026-12-02T09:00:00+00:00");
    let r = |w: When| resolve(&w, &now, &z).map(|t| py::iso(&t));
    assert_eq!(
        r(when(Some("dec 24"), None, Some("10 am"))),
        Ok("2026-12-24T10:00:00+00:00".into())
    );
    assert_eq!(
        r(when(Some("24 December"), None, Some("10:00"))),
        Ok("2026-12-24T10:00:00+00:00".into())
    );
    assert_eq!(
        r(when(Some("nov 30"), None, Some("4pm"))),
        Ok("2027-11-30T16:00:00+00:00".into()),
        "a month and day already past this year is next year's"
    );
    assert_eq!(
        r(when(Some("the 15th"), None, Some("10am"))),
        Ok("2026-12-15T10:00:00+00:00".into())
    );
    assert_eq!(
        r(when(None, Some("15th"), Some("10am"))),
        Ok("2026-12-15T10:00:00+00:00".into()),
        "a day of the month in `day` too"
    );
    assert_eq!(
        r(when(Some("1st"), None, Some("09:00"))),
        Ok("2027-01-01T09:00:00+00:00".into())
    );
    // the 2nd today at 08:00 is past: next month's 2nd
    assert_eq!(
        r(when(Some("2"), None, Some("08:00"))),
        Ok("2027-01-02T08:00:00+00:00".into())
    );
    // an end said the same way
    let end = end_at(&when(Some("dec 24"), None, None), &now, &z).map(|t| py::iso(&t));
    assert_eq!(end, Ok("2026-12-25T00:00:00+00:00".into()));
}

fn spec(when: When, repeat: &str, weekday: Option<&str>, every: Option<i64>) -> Spec {
    Spec {
        request: "check".into(),
        when,
        repeat: repeat.into(),
        weekday: weekday.map(str::to_string),
        every_minutes: every,
        ..Spec::default()
    }
}

// decision: ORCH-794 (live probe 2026-12-02 S09 and W11)
#[test]
fn a_repeating_schedule_starts_on_its_rule_and_an_interval_starts_one_interval_from_now() {
    let z = Zone::utc();
    let thursday = at("2026-12-03T06:00:00+00:00");
    let weekly = plan_new(
        &spec(
            when(None, None, Some("09:00")),
            "weekly",
            Some("monday"),
            None,
        ),
        &thursday,
        "s",
        &z,
    )
    .unwrap();
    assert_eq!(
        py::iso(&weekly.first),
        "2026-12-07T09:00:00+00:00",
        "Monday"
    );
    let every = plan_new(
        &spec(When::default(), "every", None, Some(120)),
        &thursday,
        "s",
        &z,
    )
    .unwrap();
    assert_eq!(py::iso(&every.first), "2026-12-03T08:00:00+00:00");
}

// decision: ORCH-804 (live probe 2026-12-02 S05, S17, W10: "every day at 9am …" given as times ["9:00 AM"] and no when
// was sent back to ask the owner a time he had given, then times ["6pm"] was refused as not HH:MM) — a schedule's
// times are read as people say them, and with no when its first run is the soonest of them still to come, on its rule
#[test]
fn a_schedules_times_as_people_say_them_set_its_first_run() {
    let z = Zone::utc();
    let wednesday = at("2026-12-02T10:00:00+00:00");
    let with_times = |times: &[&str], repeat: &str, weekday: Option<&str>| Spec {
        times: times.iter().map(|t| t.to_string()).collect(),
        ..spec(When::default(), repeat, weekday, None)
    };
    // 9:00 AM has passed today: tomorrow's
    let daily = plan_new(
        &with_times(&["9:00 AM"], "daily", None),
        &wednesday,
        "s",
        &z,
    )
    .unwrap();
    assert_eq!(py::iso(&daily.first), "2026-12-03T09:00:00+00:00");
    assert_eq!(daily.rule.at, "09:00");
    assert!(
        daily.timing.is_none(),
        "its own time only: {:?}",
        daily.timing
    );
    // 6pm is still to come today, and today is a weekday
    let weekdays = plan_new(&with_times(&["6pm"], "weekdays", None), &wednesday, "s", &z).unwrap();
    assert_eq!(py::iso(&weekdays.first), "2026-12-02T18:00:00+00:00");
    // the soonest of several, on the rule's own day
    let weekly = plan_new(
        &with_times(&["18:00", "7:30 am"], "weekly", Some("monday")),
        &wednesday,
        "s",
        &z,
    )
    .unwrap();
    assert_eq!(py::iso(&weekly.booked), "2026-12-07T07:30:00+00:00");
    // a bare hour stays the owner's to place
    let bare = plan_new(&with_times(&["7"], "daily", None), &wednesday, "s", &z).unwrap_err();
    assert!(
        matches!(&bare, ferb_clock::schedules::ScheduleError::When(w) if w.ambiguous()),
        "{bare:?}"
    );
}
