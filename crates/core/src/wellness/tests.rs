use super::*;
use crate::state::{Command, Core, Input, Persisted};

// Monday 2026-11-16 09:00 UTC.
const T0: u64 = 1_794_787_200_000 + 9 * 3_600_000;
const MIN: u64 = 60_000;
const WEEK_BACK: u64 = T0 - 7 * 86_400_000;

fn cmd(c: &mut Core, command: Command, now: u64) {
    c.apply(Input::Command(command), now);
}

fn set(c: &mut Core, now: u64, f: impl FnOnce(&mut crate::state::Settings)) {
    let mut settings = Box::new(c.settings().clone());
    f(&mut settings);
    cmd(c, Command::SetSettings { settings }, now);
}

fn on() -> Core {
    let mut c = Core::default();
    set(&mut c, T0, |s| s.wellness.enabled = true);
    c
}

fn front(c: &mut Core, app: &str, now: u64) {
    let bundle_id = Some(app.into());
    cmd(
        c,
        Command::FrontApp {
            bundle_id,
            tty: None,
            window: None,
        },
        now,
    );
}

/// `metric` of today and of yesterday.
fn numbers(c: &Core, metric: &str, now: u64) -> (Option<f64>, Option<f64>) {
    let series = c.view(now).wellness.unwrap().series;
    let v = &series.iter().find(|s| s.metric == metric).unwrap().values;
    assert_eq!(v.len(), SERIES_DAYS as usize);
    (v[13], v[12])
}

fn today(c: &Core, metric: &str, now: u64) -> Option<f64> {
    numbers(c, metric, now).0
}

fn event(key: u64, session: u64, ts_ms: u64, kind: EventKind) -> SessionEvent {
    SessionEvent {
        ts_ms,
        key,
        session,
        kind,
    }
}

fn work(from: u64, to: u64) -> EventKind {
    EventKind::Work {
        from_ms: T0 + from * MIN,
        to_ms: T0 + to * MIN,
    }
}

#[test]
fn off_nothing_is_counted_shown_or_saved() {
    let mut c = Core::default();
    front(&mut c, "com.apple.Terminal", T0);
    c.apply(
        Input::AgentRescan {
            since_ms: WEEK_BACK,
        },
        T0,
    );
    let events = vec![event(1, 0, T0, EventKind::Prompt)];
    c.apply(Input::AgentEvents(events), T0);
    c.apply(Input::Tick, T0 + 60 * MIN);
    let v = c.view(T0 + 60 * MIN);
    assert_eq!((v.wellness, v.wellness_kept), (None, 0));
    assert_eq!(c.persisted().wellness, None);
}

#[test]
fn screen_time_counts_presence_only_and_wakes_at_three_am() {
    let mut c = on();
    let v = c.view(T0);
    c.apply(Input::Tick, T0 + 30 * MIN);
    assert_eq!(c.view(T0 + 30 * MIN), v, "time alone changes nothing");
    let three = T0 + 18 * 60 * MIN;
    assert_eq!(c.next_deadline(), Some(three));
    cmd(&mut c, Command::ScreenAway { away: true }, T0 + 60 * MIN);
    c.apply(Input::Tick, T0 + 90 * MIN);
    let w = c.view(T0 + 90 * MIN).wellness.unwrap();
    assert_eq!((w.screen_ms, w.screen_since_ms), (60 * MIN, None));
    // Back until past 03:00: split between the days.
    let back = three - 20 * MIN;
    cmd(&mut c, Command::ScreenAway { away: false }, back);
    c.apply(Input::Tick, three + 5 * MIN);
    let w = c.view(three + 5 * MIN).wellness.unwrap();
    assert_eq!((w.screen_ms, w.screen_since_ms), (0, Some(three)));
    assert_eq!(w.day_ms, three);
    assert_eq!(numbers(&c, "screen", three + 5 * MIN).1, Some(80.0));
}

#[test]
fn a_restart_keeps_the_day_and_an_unseen_day_has_no_data() {
    let mut c = on();
    front(&mut c, "com.apple.Terminal", T0);
    c.apply(Input::Tick, T0 + 40 * MIN);
    let json = serde_json::to_string(&c.persisted()).unwrap();
    assert!(!json.contains("Terminal"), "no app names on disk");
    // Opened again two days later: what was saved counts to the last tick.
    let saved: Persisted = serde_json::from_str(&json).unwrap();
    assert_eq!(saved.wellness.as_ref().unwrap().days.len(), 1);
    let mut c = Core::new(saved);
    let later = T0 + 2 * 86_400_000;
    c.apply(Input::Tick, later);
    let series = c.view(later).wellness.unwrap().series;
    let screen = &series.iter().find(|s| s.metric == "screen").unwrap().values;
    assert_eq!(screen[11..], [Some(40.0), None, Some(0.0)]);
    let switches = &series.iter().find(|s| s.metric == "switches").unwrap();
    assert_eq!(switches.values[11..], [Some(1.0), None, Some(0.0)]);
}

#[test]
fn breaks_refills_and_app_switches_are_counted() {
    let mut c = on();
    set(&mut c, T0, |s| {
        s.body.water_mins = 90;
        s.body.stretch_mins = 60;
        s.pomodoro.focus_secs = 60;
        s.pomodoro.short_break_secs = 60;
    });
    cmd(&mut c, Command::BodyDrink, T0 + 1);
    cmd(&mut c, Command::BodyStretch, T0 + 2);
    for app in [
        "com.apple.Terminal",
        "com.apple.Terminal",
        "com.apple.Safari",
    ] {
        front(&mut c, app, T0 + 3);
    }
    assert_eq!(today(&c, "water", T0 + 3), Some(1.0));
    assert_eq!(today(&c, "stretch", T0 + 3), Some(1.0));
    assert_eq!(today(&c, "switches", T0 + 3), Some(2.0));
    let mut t = T0 + 4;
    while today(&c, "breaks", t) == Some(0.0) && t < T0 + 10 * MIN {
        if c.view(t).pomodoro.run_state != crate::pomodoro::RunState::Running {
            cmd(&mut c, Command::PomodoroToggle, t);
        }
        t = c.next_deadline().unwrap_or(t).max(t + 1);
        c.apply(Input::Tick, t);
    }
    assert_eq!(today(&c, "breaks", t), Some(1.0));
}

#[test]
fn agent_events_count_once_and_reading_afresh_starts_over() {
    let mut c = on();
    let events = vec![
        event(1, 0, T0, EventKind::Prompt),
        event(1, 0, T0, EventKind::Prompt),
        event(2, 0, T0 + 20 * MIN, work(0, 20)),
        // A subagent beside it and past its end: one run of 30.
        event(3, 0, T0 + 30 * MIN, work(10, 30)),
        // Another session at the same time adds to the time, not the run.
        event(4, 1, T0 + 25 * MIN, work(5, 25)),
        event(5, 0, T0, EventKind::Commit),
        event(6, 0, T0, EventKind::Tokens { output: 7 }),
        event(6, 0, T0, EventKind::Tokens { output: 7 }),
    ];
    let of = |c: &Core| {
        [
            "decisions",
            "agent_run",
            "agent_time",
            "agent_output",
            "agent_commits",
            "agent_alone",
        ]
        .map(|m| today(c, m, T0).unwrap())
    };
    c.apply(Input::AgentEvents(events.clone()), T0);
    let want = [1.0, 30.0, 50.0, 7.0, 1.0, 100.0];
    assert_eq!(of(&c), want);
    // A new day, or a restart: the same lines, the same numbers.
    let mut c = Core::new(c.persisted());
    c.apply(
        Input::AgentRescan {
            since_ms: WEEK_BACK,
        },
        T0,
    );
    c.apply(Input::AgentEvents(events), T0);
    assert_eq!(of(&c), want);
    // A touch read later cuts the run.
    let touch = event(7, 0, T0 + 12 * MIN, EventKind::Decision);
    c.apply(Input::AgentEvents(vec![touch]), T0);
    assert_eq!(of(&c)[..2], [2.0, 20.0], "18 here, 20 in the other session");
    // The day the reading starts in was not read in full: it keeps its own.
    let old = event(8, 0, WEEK_BACK, EventKind::Prompt);
    c.apply(Input::AgentEvents(vec![old]), T0);
    assert_eq!(c.persisted().wellness.unwrap().days.len(), 1);
}

#[test]
fn turning_it_off_keeps_the_history_and_only_delete_clears_it() {
    let mut c = on();
    c.apply(Input::Tick, T0 + MIN);
    set(&mut c, T0 + 2 * MIN, |s| s.wellness.enabled = false);
    let v = c.view(T0 + 2 * MIN);
    assert_eq!((v.wellness, v.wellness_kept), (None, 1));
    c.take_dirty();
    cmd(&mut c, Command::WellnessClear, T0 + 3 * MIN);
    assert!(c.take_dirty());
    assert_eq!(c.view(T0 + 3 * MIN).wellness_kept, 0);
    // The transcripts are still there: read again, even after a restart,
    // what came before the delete stays deleted.
    let mut c = Core::new(c.persisted());
    let later = T0 + 5 * MIN;
    set(&mut c, later, |s| s.wellness.enabled = true);
    c.apply(
        Input::AgentRescan {
            since_ms: WEEK_BACK,
        },
        later,
    );
    let before = event(1, 0, T0, EventKind::Prompt);
    let tokens = event(2, 0, T0, EventKind::Tokens { output: 9 });
    c.apply(Input::AgentEvents(vec![before, tokens]), later);
    assert_eq!(today(&c, "decisions", later), Some(0.0));
    let after = event(3, 0, T0 + 4 * MIN, EventKind::Prompt);
    c.apply(Input::AgentEvents(vec![after]), later);
    assert_eq!(today(&c, "decisions", later), Some(1.0));
}

#[test]
fn ninety_days_are_kept() {
    let mut w = Wellness::default();
    w.set_config(WellnessConfig { enabled: true }, 0, 0);
    for day in [100, 150, 189] {
        w.break_done(day::day_start_ms(day, 0), 0);
    }
    assert_eq!(w.days_kept(), 3, "89 days back is kept");
    w.break_done(day::day_start_ms(190, 0), 0);
    assert_eq!(w.days_kept(), 3, "90 days back is gone");
}

#[test]
fn a_history_with_fields_we_do_not_know_still_loads() {
    // An unreadable section would cost the user the whole saved file.
    let json = r#"{"wellness":{"bag":[3],"presence":{"1":[]},
        "days":{"20000":{"screen_ms":60000,"mood_am":4,"agents":{"prompts":3,"commits":2}}}}}"#;
    let saved: Persisted = serde_json::from_str(json).unwrap();
    let day = &saved.wellness.unwrap().days[&20_000];
    assert_eq!((day.screen_ms, day.agents.commits), (60_000, 2));
}

#[test]
fn wanders_day_has_the_times_away_and_ends_unknown_when_saved() {
    let levels = |c: &Core, now: u64| -> Vec<(u64, Presence, Option<u8>)> {
        let points = c.view(now).wellness.unwrap().presence;
        (points.iter())
            .map(|p| ((p.at_ms - T0) / MIN, p.state, p.level_pct))
            .collect()
    };
    let mut c = on();
    c.apply(Input::Tick, T0 + MIN);
    assert_eq!(levels(&c, T0 + MIN), [], "wander is off");
    set(&mut c, T0 + MIN, |s| s.body.wander = true);
    cmd(&mut c, Command::ScreenAway { away: true }, T0 + 25 * MIN);
    cmd(&mut c, Command::ScreenAway { away: false }, T0 + 30 * MIN);
    let day = [
        (1, Presence::Here, Some(50)),
        (25, Presence::Away, Some(30)),
        (30, Presence::Here, Some(50)),
    ];
    assert_eq!(levels(&c, T0 + 30 * MIN), day);
    // Restarted an hour later: the time between is not known.
    c.apply(Input::Tick, T0 + 42 * MIN);
    let mut c = Core::new(c.persisted());
    c.apply(Input::Tick, T0 + 102 * MIN);
    assert_eq!(
        levels(&c, T0 + 102 * MIN)[3..],
        [
            (42, Presence::Unknown, Some(40)),
            (102, Presence::Here, Some(40))
        ]
    );
}

#[test]
fn drink_and_stretch_count_apart_and_an_old_refills_key_is_dropped() {
    let mut c = on();
    set(&mut c, T0, |s| {
        s.body.water_mins = 90;
        s.body.stretch_mins = 0;
    });
    cmd(&mut c, Command::BodyDrink, T0 + 1);
    cmd(&mut c, Command::BodyDrink, T0 + 2);
    // Stretch is off: its tap counts nowhere.
    cmd(&mut c, Command::BodyStretch, T0 + 3);
    assert_eq!(today(&c, "water", T0 + 3), Some(2.0));
    assert_eq!(today(&c, "stretch", T0 + 3), Some(0.0));
    let old: WellnessDay = serde_json::from_str(r#"{"refills":5,"breaks":1}"#).unwrap();
    assert_eq!((old.drinks, old.stretches, old.breaks), (0, 0, 1));
}
