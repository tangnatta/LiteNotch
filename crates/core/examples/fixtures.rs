//! Writes sample view models for the shell's previews and tests:
//! `cargo run -p litenotch-core --example fixtures -- macos/Fixtures`

use litenotch_core::caffeine::AwakeMode;
use litenotch_core::clipboard::{ClipCapture, ClipKind};
use litenotch_core::media::NowPlaying;
use litenotch_core::notify::{NotificationInput, Priority};
use litenotch_core::state::{Command, Core, Input, LevelKind, ThermalLevel, ViewModel, PEEK_MS};
use litenotch_core::usage::{local_day_start_ms, UsageAgent, UsageRecord};
use serde_json::json;

const T0: u64 = 1_794_400_000_000;

fn clip(core: &mut Core, text: &str, app: &str, kind: ClipKind, at: u64) {
    core.apply(
        Input::ClipCaptured(ClipCapture {
            kind,
            text: text.into(),
            source_app: Some(app.into()),
            concealed: false,
            image_path: (kind == ClipKind::Image).then(|| "/tmp/litenotch-fixture/clip.png".into()),
            rich_path: text
                .starts_with("https://")
                .then(|| "/tmp/litenotch-fixture/rich.html".into()),
        }),
        at,
    );
}

/// Thirty days of token usage ending today, across a few models and projects.
fn usage_week(c: &mut Core) {
    let day_start = local_day_start_ms(T0, 0);
    let rows: [(u64, &str, &str, u64); 16] = [
        (25, "gpt-6-sol", "scripts", 300_000),
        (18, "sonnet-5-5", "website", 400_000),
        (12, "fable-5-2", "website", 700_000),
        (6, "fable-5-2", "litenotch", 410_000),
        (5, "fable-5-2", "litenotch", 690_000),
        (4, "sonnet-5-5", "api-gateway", 240_000),
        (3, "fable-5-2", "litenotch", 880_000),
        (2, "fable-5-2", "docs", 150_000),
        (1, "fable-5-2", "litenotch", 520_000),
        (0, "fable-5-2", "litenotch", 610_000),
        (0, "sonnet-5-5", "api-gateway", 180_000),
        (0, "haiku-5-5", "docs", 42_000),
        (4, "gpt-6-sol", "api-gateway", 300_000),
        (1, "gpt-6-sol", "api-gateway", 260_000),
        (0, "gpt-6-sol", "api-gateway", 220_000),
        (0, "gemini-3-pro", "", 140_000),
    ];
    for (i, (days_ago, model, project, tokens)) in rows.into_iter().enumerate() {
        c.apply(
            Input::UsageRecord {
                record: UsageRecord {
                    agent: if model.starts_with("gpt") {
                        UsageAgent::Codex
                    } else if model.starts_with("gemini") {
                        UsageAgent::Antigravity
                    } else {
                        UsageAgent::Claude
                    },
                    ts_ms: day_start - days_ago * 86_400_000 + 3_600_000,
                    key: Some(i as u64),
                    model: model.into(),
                    project: project.into(),
                    input: tokens / 10,
                    output: tokens - tokens / 10,
                    cache_read: tokens * 6,
                    cache_write: tokens / 2,
                },
                day_start_ms: day_start,
                day_end_ms: day_start + 86_400_000,
            },
            T0,
        );
    }
}

/// Wellness on: two weeks of days (one of them never seen), both gauges and
/// Claude Code connected.
fn wellness(wander: bool) -> Core {
    use litenotch_core::wellness::agents::{AgentDay, DayWork};
    use litenotch_core::wellness::WellnessDay;
    const MIN: u64 = 60_000;
    let today = litenotch_core::day::day_of(T0, 0);
    // Minutes of screen time, breaks, drinks (stretches one fewer), app switches, touches,
    // minutes of agent work, the longest run, handed off, ran alone, commits.
    let rows: [[u32; 10]; 14] = [
        [410, 3, 4, 190, 42, 160, 21, 30, 6, 5],
        [380, 4, 5, 170, 38, 150, 18, 28, 5, 4],
        [120, 0, 1, 40, 0, 0, 0, 0, 0, 0],
        [0; 10],
        [440, 2, 3, 230, 55, 170, 16, 40, 5, 6],
        [420, 3, 6, 210, 47, 190, 24, 33, 8, 7],
        [395, 4, 5, 180, 40, 175, 22, 29, 7, 5],
        [450, 3, 4, 220, 52, 180, 19, 37, 6, 6],
        [400, 4, 6, 175, 36, 200, 28, 26, 7, 8],
        [150, 1, 2, 60, 4, 30, 12, 3, 1, 0],
        [110, 0, 1, 35, 0, 0, 0, 0, 0, 0],
        [430, 3, 5, 205, 44, 210, 31, 31, 9, 7],
        [390, 5, 6, 160, 33, 220, 34, 24, 8, 9],
        [0, 4, 7, 95, 18, 205, 46, 14, 7, 6],
    ];
    let days = (0u32..).zip(rows).map(|(i, r)| {
        let day = WellnessDay {
            screen_ms: u64::from(r[0]) * MIN,
            breaks: r[1],
            drinks: r[2],
            stretches: r[2].saturating_sub(1),
            app_switches: r[3],
            agents: AgentDay {
                touches: r[4],
                commits: r[9],
                output_tokens: u64::from(r[5]) * 2_400,
                work: DayWork {
                    ms: u64::from(r[5]) * MIN,
                    longest_run_ms: u64::from(r[6]) * MIN,
                    handoffs: r[7],
                    ran_alone: r[8],
                },
            },
        };
        (today - 13 + i, day)
    });
    let mut saved = litenotch_core::state::Persisted {
        wellness: Some(litenotch_core::wellness::SavedWellness {
            days: days.collect(),
            ..Default::default()
        }),
        ..Default::default()
    };
    saved.settings.wellness.enabled = true;
    saved.settings.body.water_mins = 90;
    saved.settings.body.stretch_mins = 60;
    saved.settings.body.wander = wander;
    let mut c = Core::new(saved);
    // At the screen for five hours today, away twice.
    let (hours, away) = (T0 - 300 * MIN, |away| {
        Input::Command(Command::ScreenAway { away })
    });
    c.apply(Input::Tick, hours);
    for (from, to) in [(75, 87), (200, 222)] {
        c.apply(away(true), hours + from * MIN);
        c.apply(away(false), hours + to * MIN);
    }
    c.apply(Input::HooksInstalled(Some(true)), T0);
    c
}

fn populated() -> Core {
    let mut c = Core::default();
    c.apply(Input::HooksInstalled(Some(true)), T0);
    usage_week(&mut c);
    clip(
        &mut c,
        "cargo llvm-cov --workspace --fail-under-lines 90",
        "Ghostty",
        ClipKind::Text,
        T0,
    );
    clip(
        &mut c,
        "https://code.claude.com/docs/en/hooks",
        "Safari",
        ClipKind::Text,
        T0 + 1,
    );
    clip(
        &mut c,
        "/Users/me/Desktop/notch-mock.png\n/Users/me/Desktop/notch-mock@2x.png",
        "Finder",
        ClipKind::Files,
        T0 + 2,
    );
    clip(
        &mut c,
        "fn next_deadline(&self) -> Option<u64> {\n    self.until_ms\n}",
        "Zed",
        ClipKind::Text,
        T0 + 3,
    );
    clip(&mut c, "Image", "Preview", ClipKind::Image, T0 + 4);
    let pinned = c.view(T0).clipboard.items.last().map(|i| i.id).unwrap_or(1);
    c.apply(
        Input::Command(Command::ClipPin {
            id: pinned,
            pinned: true,
        }),
        T0 + 5,
    );
    c.apply(
        Input::Statusline(
            json!({"rate_limits":{"five_hour":{"used_percentage":42.0,"resets_at":(T0/1000)+7200},
                   "seven_day":{"used_percentage":18.5,"resets_at":(T0/1000)+400000}},
                   "cost":{"total_cost_usd":3.42},"context_window":{"used_percentage":37.0},
                   "model":{"display_name":"Fable 5.2"}})
            .to_string(),
        ),
        T0,
    );
    c.hook(&json!({"hook_event_name":"UserPromptSubmit","session_id":"s1","cwd":"/Users/me/Github/LiteNotch","prompt":"add tests"}).to_string(), T0);
    c.hook(&json!({"hook_event_name":"Stop","session_id":"s2","cwd":"/Users/me/Github/api-server","last_assistant_message":"All 42 tests pass."}).to_string(), T0 + 1);
    // Both connected.
    c.apply(
        Input::Connectors(
            [("codex", true, true), ("antigravity", true, true)]
                .into_iter()
                .map(|(agent, present, installed)| {
                    litenotch_core::agent::connector::ConnectorState {
                        agent: agent.into(),
                        present,
                        installed: Some(installed),
                    }
                })
                .collect(),
        ),
        T0,
    );
    // A Codex session (ids arrive scoped by the CLI's connector) and its limits.
    c.hook(&json!({"hook_event_name":"UserPromptSubmit","session_id":"codex:c1","cwd":"/Users/me/Github/web","prompt":"fix the login form"}).to_string(), T0 + 1);
    c.apply(
        Input::CodexLimits(
            litenotch_core::usage::parse_codex_limits(
                &json!({"timestamp":"2026-11-14T00:00:00Z","payload":{"type":"token_count","rate_limits":{
                    "primary":{"used_percent":64.0,"window_minutes":300,"resets_at":(T0/1000)+5400},
                    "secondary":{"used_percent":23.0,"window_minutes":10080,"resets_at":(T0/1000)+300000}}}})
                .to_string(),
            )
            .unwrap_or_default(),
        ),
        T0,
    );
    // Antigravity's limits, two model groups.
    let mut settings = c.settings().clone();
    settings.agent.antigravity_usage = true;
    c.apply(
        Input::Command(Command::SetSettings {
            settings: Box::new(settings),
        }),
        T0,
    );
    // T0 plus 2.5 h, 2 h, 5.8 and 5.6 days.
    let bucket = |w: &str, left: f64, at: &str| json!({"window": w, "remainingFraction": left, "resetTime": at});
    c.apply(
        Input::Command(Command::AntigravityQuota {
            body: json!({"response":{"groups":[
                {"displayName":"Gemini Models","buckets":[bucket("5h",0.85,"2026-11-11T14:56:40Z"),bucket("weekly",0.95,"2026-11-17T07:20:00Z")]},
                {"displayName":"Claude and GPT models","buckets":[bucket("5h",0.1,"2026-11-11T14:23:20Z"),bucket("weekly",0.5,"2026-11-17T01:46:40Z")]}]}})
            .to_string(),
        }),
        T0,
    );
    c.apply(Input::Command(Command::NotifyDismissBanner), T0 + 2);
    c.apply(
        Input::ExternalNotify(NotificationInput {
            source: "ci".into(),
            title: "Deploy finished".into(),
            body: "main → production in 3m 12s".into(),
            priority: Priority::Normal,
            group: None,
            ttl_secs: None,
        }),
        T0 + 3,
    );
    c.apply(Input::Command(Command::NotifyDismissBanner), T0 + 4);
    c.apply(Input::Command(Command::PanelOpened), T0);
    c
}

fn media(c: &mut Core) {
    c.apply(
        Input::NowPlaying(Some(NowPlaying {
            app: "Spotify".into(),
            title: "Weightless".into(),
            artist: "Marconi Union".into(),
            album: "Ambient Transmissions".into(),
            playing: true,
            duration_ms: Some(480_000),
            position_ms: Some(95_000),
            updated_ms: T0,
            artwork_path: None,
        })),
        T0,
    );
}

/// Lets the track-change peek end, so a fixture shows the activity.
fn after_peek(c: &mut Core) {
    c.apply(Input::Tick, T0 + PEEK_MS);
}

/// Steps and last replies as a transcript read would give them.
fn activity(c: &mut Core) {
    use litenotch_core::agent::activity::parse_tail;
    let line = |v: serde_json::Value| v.to_string() + "\n";
    let tool = |name: &str, input: serde_json::Value, s: u64| {
        line(
            json!({"type":"assistant","timestamp":format!("2026-11-11T12:{:02}:{:02}Z", 20 + s / 60, s % 60),
            "message":{"content":[{"type":"tool_use","name":name,"input":input}]}}),
        )
    };
    let text = |t: &str| {
        line(
            json!({"type":"assistant","timestamp":"2026-11-11T12:19:00Z","message":{"content":[{"type":"text","text":t}]}}),
        )
    };
    let prompt = |t: &str| {
        line(json!({"type":"user","timestamp":"2026-11-11T12:19:30Z","message":{"content":t}}))
    };
    let s1 = [
        text("## Summary\nAdded the **activity** reader.\n\n- reads the tail\n- keeps it in memory\n\n```sh\ncargo test --workspace\n```\nSee [the docs](https://example.com)."),
        prompt("add tests"),
        tool("Read", json!({"file_path":"/Users/me/Github/LiteNotch/crates/core/src/state.rs"}), 40),
        tool("Grep", json!({"pattern":"gauge_agent"}), 70),
        tool("Edit", json!({"file_path":"/Users/me/Github/LiteNotch/crates/core/src/state.rs"}), 95),
        tool("Bash", json!({"command":"cargo test -p litenotch-core"}), 130),
    ]
    .concat();
    let s2 = [
        tool("Bash", json!({"command":"npm test"}), 20),
        text("All 42 tests pass. The flaky `login` test now waits for the form."),
    ]
    .concat();
    for (id, tail) in [("s1", s1), ("s2", s2)] {
        c.apply(
            Input::AgentActivity {
                session_id: id.into(),
                activity: Some(parse_tail(&tail, false, T0)),
            },
            T0,
        );
    }
}

fn main() {
    let dir = std::env::args().nth(1).unwrap_or_else(|| ".".into());
    let mut out: Vec<(&str, Core)> = Vec::new();

    out.push(("idle", Core::default()));

    let mut c = populated();
    c.apply(Input::Command(Command::PomodoroToggle), T0);
    out.push(("pomodoro", c));

    let mut c = populated();
    activity(&mut c);
    out.push(("agent-activity", c));

    // The session page open on s2, its conversation read.
    let mut c = populated();
    c.apply(
        Input::Command(Command::AgentActivity {
            session_id: Some("s2".into()),
        }),
        T0,
    );
    c.apply(
        Input::AgentActivity {
            session_id: "s2".into(),
            activity: Some(litenotch_core::agent::activity::parse_history(
                include_str!("../tests/fixtures/transcripts/claude-session.jsonl"),
                true,
                T0,
            )),
        },
        T0,
    );
    out.push(("agent-history", c));

    let mut c = populated();
    c.apply(Input::Command(Command::PomodoroToggle), T0);
    c.apply(Input::Command(Command::PomodoroToggle), T0 + 10);
    out.push(("pomodoro-paused", c));

    let mut c = populated();
    media(&mut c);
    after_peek(&mut c);
    out.push(("media", c));

    let mut c = populated();
    media(&mut c);
    out.push(("peek-track", c));

    // The Music page's lyrics view: off, synced (a minute in), plain.
    for (name, body) in [
        ("lyrics-off", None),
        (
            "lyrics",
            Some(
                r#"{"syncedLyrics":"[02:40.00]The river runs below the hill\n[02:46.50]And carries what the morning brings\n[02:53.00]I count the stones, I hold them still\n[02:59.20]While somewhere far a blackbird sings\n[03:05.80]\n[03:12.00]So let the water find its way\n[03:18.40]Past every gate we thought we'd keep\n[03:24.90]And if you ask me why I stay\n[03:31.30]It's for the quiet, not the sleep"}"#,
            ),
        ),
        (
            "lyrics-plain",
            Some(
                r#"{"syncedLyrics":null,"plainLyrics":"The river runs below the hill\nAnd carries what the morning brings\n\nI count the stones, I hold them still\nWhile somewhere far a blackbird sings"}"#,
            ),
        ),
    ] {
        let mut c = populated();
        media(&mut c);
        after_peek(&mut c);
        let mut s = c.settings().clone();
        s.media.lyrics = body.is_some();
        c.apply(
            Input::Command(Command::SetSettings {
                settings: Box::new(s),
            }),
            T0 + 1,
        );
        let fx = c.apply(Input::Command(Command::LyricsShow { on: true }), T0 + 1);
        if let (Some(body), Some(litenotch_core::state::Effect::FetchLyrics(track))) =
            (body, fx.first())
        {
            let answer = litenotch_core::lyrics::Answer::Body(body.to_string());
            c.apply(
                Input::LyricsFetched {
                    track: track.clone(),
                    answer,
                },
                T0 + 1,
            );
        }
        out.push((name, c));
    }

    let mut c = populated();
    media(&mut c);
    c.apply(Input::Command(Command::PomodoroToggle), T0);
    c.apply(
        Input::Command(Command::CaffeineActivate {
            mode: AwakeMode::Display,
            duration_secs: Some(3600),
        }),
        T0,
    );
    c.hook(&json!({"hook_event_name":"PermissionRequest","session_id":"s1","cwd":"/Users/me/Github/LiteNotch",
        "tool_name":"Bash","tool_input":{"command":"cargo test --workspace && git push origin feature/notch-ui"}}).to_string(), T0 + 10);
    out.push(("approval", c));

    let mut c = populated();
    c.apply(
        Input::ExternalNotify(NotificationInput {
            source: "ci".into(),
            title: "Build failed on main".into(),
            body: "2 tests failed in crates/core".into(),
            priority: Priority::High,
            group: None,
            ttl_secs: None,
        }),
        T0 + 10,
    );
    out.push(("banner", c));

    // The countdown has just ended: its banner offers to run it again.
    let mut c = populated();
    c.apply(Input::Command(Command::TimerSet { secs: 90 }), T0);
    c.apply(Input::Command(Command::TimerToggle), T0);
    c.apply(Input::Tick, T0 + 90_000);
    out.push(("banner-timer-again", c));

    let mut c = populated();
    c.apply(Input::Command(Command::CaffeineLid { on: true }), T0);
    c.apply(Input::Command(Command::CaffeineToggle), T0);
    c.apply(Input::LidResult { ok: true }, T0 + 1);
    out.push(("caffeine", c));

    let mut c = populated();
    let mut settings = c.settings().clone();
    settings.calendar.enabled = true;
    c.apply(
        Input::Command(Command::SetSettings {
            settings: Box::new(settings),
        }),
        T0,
    );
    let event = |id: &str,
                 title: &str,
                 calendar: &str,
                 color: &str,
                 location: &str,
                 mins: u64,
                 len: u64| {
        litenotch_core::calendar::EventInput {
            id: id.into(),
            title: title.into(),
            start_ms: T0 + mins * 60_000,
            end_ms: T0 + (mins + len) * 60_000,
            all_day: false,
            calendar: calendar.into(),
            color: Some(color.into()),
            location: location.into(),
        }
    };
    c.apply(
        Input::Command(Command::CalendarEvents {
            events: vec![
                event("e1", "Design review", "Work", "#1BADF8", "Room 3", 4, 30),
                event("e2", "1:1 with Sam", "Work", "#1BADF8", "", 90, 25),
                event(
                    "e3",
                    "Dentist",
                    "Home",
                    "#FF2968",
                    "12 High Street",
                    300,
                    45,
                ),
            ],
        }),
        T0,
    );
    c.apply(Input::Command(Command::NotifyDismissBanner), T0 + 10);
    // The same moment with a focus session running: two things to show.
    let mut pair = Core::new(c.persisted());
    pair.apply(Input::Command(Command::PomodoroToggle), T0);
    pair.apply(
        Input::Command(Command::CalendarEvents {
            events: vec![event(
                "e1",
                "Design review",
                "Work",
                "#1BADF8",
                "Room 3",
                4,
                30,
            )],
        }),
        T0,
    );
    pair.apply(Input::Command(Command::NotifyDismissBanner), T0 + 10);
    pair.hook(
        &json!({"hook_event_name":"Notification","session_id":"s9","cwd":"/Users/me/Github/api",
            "notification_type":"idle_prompt","message":"Claude is waiting for your input"})
        .to_string(),
        T0 + 11,
    );
    // The Calendar tab with the first event open in full.
    let mut detail = Core::new(c.persisted());
    detail.apply(
        Input::Command(Command::CalendarEvents {
            events: vec![
                event("e1", "Design review", "Work", "#1BADF8", "Room 3", 4, 30),
                event("e2", "1:1 with Sam", "Work", "#1BADF8", "", 90, 25),
            ],
        }),
        T0,
    );
    detail.apply(Input::Command(Command::NotifyDismissBanner), T0 + 10);
    let attendee = |name: &str, status, me| litenotch_core::calendar::AttendeeInput {
        name: name.into(),
        status,
        me,
    };
    use litenotch_core::calendar::AttendeeStatus as A;
    detail.apply(
        Input::Command(Command::CalendarDetail {
            detail: Box::new(litenotch_core::calendar::EventDetailInput {
                id: "e1".into(),
                title: "Design review".into(),
                start_ms: T0 + 4 * 60_000,
                end_ms: T0 + 34 * 60_000,
                calendar: "Work".into(),
                color: Some("#1BADF8".into()),
                location: "Room 3".into(),
                notes: "Walk through the new onboarding flow.\n\n- Sign-up screens\n- Empty states"
                    .into(),
                url: "https://meet.example.com/abc-defg-hij".into(),
                organizer: "Sam Lee".into(),
                attendees: vec![
                    attendee("Sam Lee", A::Accepted, false),
                    attendee("Jordan Park", A::Accepted, true),
                    attendee("Alex Kim", A::Tentative, false),
                    attendee("Priya Shah", A::Pending, false),
                ],
                recurring: true,
                can_edit: true,
            }),
        }),
        T0 + 11,
    );
    out.push(("calendar", c));
    out.push(("calendar-detail", detail));
    out.push(("pair", pair));

    // Office hours on, nothing else running: the closed notch shows how far
    // through the day it is.
    let mut c = Core::default();
    let mut settings = c.settings().clone();
    settings.day.enabled = true;
    c.apply(
        Input::Command(Command::SetSettings {
            settings: Box::new(settings),
        }),
        T0,
    );
    out.push(("day", c));
    out.push(("wellness", wellness(false)));
    out.push(("wellness-wander", wellness(true)));

    // The Claude desktop app in front with limits reported: two gauges.
    let mut c = Core::default();
    let mut settings = c.settings().clone();
    settings.agent.usage_gauges = true;
    c.apply(
        Input::Command(Command::SetSettings {
            settings: Box::new(settings),
        }),
        T0,
    );
    c.apply(
        Input::Statusline(
            json!({"litenotch_source":"desktop","rate_limits":{
                "five_hour":{"used_percentage":42.0,"resets_at":T0 / 1000 + 7_200},
                "seven_day":{"used_percentage":72.0,"resets_at":T0 / 1000 + 300_000}}})
            .to_string(),
        ),
        T0,
    );
    c.apply(
        Input::Command(Command::FrontApp {
            bundle_id: Some("com.anthropic.claudefordesktop".into()),
            tty: None,
            window: None,
        }),
        T0,
    );
    // Bars, the accent and then coloured by usage (5h behind its reset
    // line: green; the week past it: orange).
    let gauges = |colors: litenotch_core::agent::GaugeColors| {
        let mut core = Core::default();
        let mut settings = core.settings().clone();
        settings.agent.gauge_style = litenotch_core::agent::GaugeStyle::Bar;
        settings.agent.gauge_colors = colors;
        settings.agent.usage_gauges = true;
        core.apply(
            Input::Command(Command::SetSettings {
                settings: Box::new(settings),
            }),
            T0,
        );
        for input in [
            Input::Statusline(
                json!({"litenotch_source":"desktop","rate_limits":{
                    "five_hour":{"used_percentage":42.0,"resets_at":T0 / 1000 + 7_200},
                    "seven_day":{"used_percentage":72.0,"resets_at":T0 / 1000 + 300_000}}})
                .to_string(),
            ),
            Input::Command(Command::FrontApp {
                bundle_id: Some("com.anthropic.claudefordesktop".into()),
                tty: None,
                window: None,
            }),
        ] {
            core.apply(input, T0);
        }
        core
    };
    out.push(("usage-gauges", c));
    out.push((
        "usage-gauges-bar",
        gauges(litenotch_core::agent::GaugeColors::Accent),
    ));
    out.push((
        "usage-gauges-colors",
        gauges(litenotch_core::agent::GaugeColors::Usage),
    ));

    // Antigravity in front: one gauge per model group (`populated` read them).
    let mut c = populated();
    let mut settings = c.settings().clone();
    settings.agent.usage_gauges = true;
    c.apply(
        Input::Command(Command::SetSettings {
            settings: Box::new(settings),
        }),
        T0,
    );
    c.apply(
        Input::Command(Command::FrontApp {
            bundle_id: Some("com.google.antigravity".into()),
            tty: None,
            window: None,
        }),
        T0,
    );
    out.push(("usage-gauges-groups", c));

    let mut views: Vec<(&str, ViewModel)> = out
        .into_iter()
        .map(|(name, core)| (name, core.view(T0 + 20)))
        .collect();

    // The same prompt with the countdown ring round its dot.
    if let Some((_, approval)) = views.iter().find(|(name, _)| *name == "approval") {
        let mut ringed = approval.clone();
        ringed.settings.agent.approval_ring = true;
        views.push(("approval-ring", ringed));
    }
    // Two agents waiting beside a countdown, with the count after the dot.
    if let Some((_, pomodoro)) = views.iter().find(|(name, _)| *name == "pomodoro") {
        let mut counted = pomodoro.clone();
        counted.settings.notch.waiting_count = true;
        counted.waiting = true;
        counted.waiting_count = 2;
        views.push(("waiting-count", counted));
    }

    // A focus phase five minutes from its end: the warning peek.
    let mut c = populated();
    c.apply(Input::Command(Command::PomodoroToggle), T0);
    let warn_at = T0 + 20 * 60_000;
    c.apply(Input::Tick, warn_at);
    views.push(("peek-warning", c.view(warn_at + 20)));

    // With the stretch gauge on, the same moment shows it running empty
    // first.
    let mut m = populated();
    let mut s = m.settings().clone();
    // Starting at half, 40 minutes empty at 20.
    s.body.stretch_mins = 40;
    m.apply(
        Input::Command(Command::SetSettings {
            settings: Box::new(s),
        }),
        T0,
    );
    m.apply(Input::Command(Command::PomodoroToggle), T0);
    m.apply(Input::Tick, warn_at);
    views.push(("peek-move", m.view(warn_at + 20)));

    // The water and stretch gauges on Home's big card, part way down, a cup
    // just drunk. `body-water` shows water alone.
    for (name, show) in [
        ("body", litenotch_core::body::BodyShow::Both),
        ("body-water", litenotch_core::body::BodyShow::Water),
    ] {
        let mut b = populated();
        let mut s = b.settings().clone();
        s.body.water_mins = 60;
        s.body.stretch_mins = 45;
        s.body.show = show;
        s.day.home_card = litenotch_core::day::HomeCard::Body;
        b.apply(
            Input::Command(Command::SetSettings {
                settings: Box::new(s),
            }),
            T0,
        );
        let at = T0 + 40 * 60_000;
        b.apply(Input::Tick, at);
        b.apply(Input::Command(Command::BodyDrink), at);
        for _ in 0..2 {
            b.apply(Input::Command(Command::BodyStretch), at + 1_000);
        }
        views.push((name, b.view(at + 5 * 60_000)));
    }

    // Water beside wander, which ten minutes away filled.
    {
        let mut b = populated();
        let mut s = b.settings().clone();
        s.body.water_mins = 60;
        s.body.wander = true;
        s.day.home_card = litenotch_core::day::HomeCard::Body;
        b.apply(
            Input::Command(Command::SetSettings {
                settings: Box::new(s),
            }),
            T0,
        );
        let at = T0 + 40 * 60_000;
        b.apply(Input::Tick, at);
        b.apply(Input::Command(Command::ScreenAway { away: true }), at);
        let back = at + 10 * 60_000;
        b.apply(Input::Command(Command::ScreenAway { away: false }), back);
        b.apply(Input::Command(Command::BodyDrink), back);
        views.push(("body-wander", b.view(back + 5 * 60_000)));
    }

    // The eye break, five minutes of screen time in.
    let mut e = populated();
    let mut s = e.settings().clone();
    s.peek.eye_break_mins = 5;
    e.apply(
        Input::Command(Command::SetSettings {
            settings: Box::new(s),
        }),
        T0,
    );
    e.apply(Input::Tick, T0 + 5 * 60_000);
    views.push(("peek-eye-break", e.view(T0 + 5 * 60_000 + 20)));

    // The short break has ended and its banner gone: the line after it.
    let end = T0 + 30 * 60_000 + 5_000;
    while let Some(t) = c.next_deadline().filter(|&t| t <= end) {
        c.apply(Input::Tick, t);
    }
    views.push(("peek-quote", c.view(end + 20)));

    // Still at the keyboard during the short break: the first check gives
    // a peek, the third a banner offering to skip the break.
    let mut w = populated();
    w.apply(Input::Command(Command::PomodoroToggle), T0);
    fn nag(w: &mut Core, at: u64) {
        while let Some(t) = w.next_deadline().filter(|&t| t <= at) {
            w.apply(Input::Tick, t);
        }
        w.apply(Input::InputIdle { secs: 0 }, at);
    }
    let first = T0 + 26 * 60_000;
    nag(&mut w, first);
    views.push(("peek-still-working", w.view(first + 20)));

    // On battery and down to 20 %.
    let mut b = Core::default();
    let mut s = b.settings().clone();
    s.peek.battery = true;
    b.apply(
        Input::Command(Command::SetSettings {
            settings: Box::new(s),
        }),
        T0,
    );
    b.apply(
        Input::Command(Command::PowerStatus {
            percent: 21,
            plugged: false,
        }),
        T0,
    );
    b.apply(
        Input::Command(Command::PowerStatus {
            percent: 20,
            plugged: false,
        }),
        T0 + 60_000,
    );
    views.push(("peek-battery", b.view(T0 + 60_020)));

    // The Utilities tab on, every part of it shown (its readings are the shell's own stand-ins).
    let mut u = Core::default();
    let mut s = u.settings().clone();
    s.mac.enabled = true;
    s.mac.brew = true;
    s.mac.battery_health = true;
    s.mac.build_folders = true;
    s.mac.build_root = "/Users/me/code".into();
    u.apply(
        Input::Command(Command::SetSettings {
            settings: Box::new(s),
        }),
        T0,
    );
    views.push(("utilities", u.view(T0)));

    // The Mac running warm.
    let mut h = Core::default();
    let mut s = h.settings().clone();
    s.peek.thermal = true;
    h.apply(
        Input::Command(Command::SetSettings {
            settings: Box::new(s),
        }),
        T0,
    );
    for (level, at) in [
        (ThermalLevel::Nominal, T0),
        (ThermalLevel::Serious, T0 + 60_000),
    ] {
        h.apply(Input::Command(Command::Thermal { level }), at);
    }
    views.push(("peek-thermal", h.view(T0 + 60_020)));

    // AirPods connected.
    let mut a = Core::default();
    let mut s = a.settings().clone();
    s.peek.sound_output = true;
    a.apply(
        Input::Command(Command::SetSettings {
            settings: Box::new(s),
        }),
        T0,
    );
    a.apply(
        Input::Command(Command::AudioOutput {
            name: "MacBook Pro Speakers".into(),
        }),
        T0,
    );
    a.apply(
        Input::Command(Command::AudioOutput {
            name: "AirPods Pro".into(),
        }),
        T0 + 60_000,
    );
    views.push(("peek-sound", a.view(T0 + 60_020)));

    // Volume and brightness keys: the widest level, muted, and brightness.
    for (name, kind, pct, muted) in [
        ("peek-level", LevelKind::Volume, 100, false),
        ("peek-level-muted", LevelKind::Volume, 40, true),
        ("peek-level-brightness", LevelKind::Brightness, 7, false),
    ] {
        let mut l = Core::default();
        let mut s = l.settings().clone();
        s.peek.level_hud = true;
        l.apply(
            Input::Command(Command::SetSettings {
                settings: Box::new(s),
            }),
            T0,
        );
        l.apply(Input::Command(Command::Level { kind, pct, muted }), T0);
        views.push((name, l.view(T0 + 20)));
    }

    // A microphone in use, alone and beside a countdown.
    let mut m = Core::default();
    let mut s = m.settings().clone();
    s.notch.mic_in_use = true;
    m.apply(
        Input::Command(Command::SetSettings {
            settings: Box::new(s),
        }),
        T0,
    );
    m.apply(Input::Command(Command::MicInUse { on: true }), T0);
    views.push(("mic", m.view(T0 + 20)));
    m.apply(Input::Command(Command::TimerSet { secs: 600 }), T0);
    m.apply(Input::Command(Command::TimerToggle), T0);
    views.push(("mic-pair", m.view(T0 + 20)));

    // A camera in use, alone and on a call with the microphone (one place).
    let mut v = Core::default();
    let mut s = v.settings().clone();
    s.notch.camera_in_use = true;
    s.notch.mic_in_use = true;
    v.apply(
        Input::Command(Command::SetSettings {
            settings: Box::new(s),
        }),
        T0,
    );
    v.apply(Input::Command(Command::CameraInUse { on: true }), T0);
    views.push(("camera", v.view(T0 + 20)));
    v.apply(Input::Command(Command::MicInUse { on: true }), T0);
    views.push(("mic-camera", v.view(T0 + 20)));
    nag(&mut w, first + 90_000);
    nag(&mut w, first + 180_000);
    views.push(("banner-skip-break", w.view(first + 180_020)));

    let schema = serde_json::to_string_pretty(&litenotch_core::schema::schema()).expect("schema");
    std::fs::write(format!("{dir}/schema.json"), schema).expect("schema written");
    println!("{dir}/schema.json");

    // The check for a newer version: asking, one found, and none.
    let release = |version: &str| litenotch_core::update::Release {
        version: version.into(),
        url: format!("{}/tag/v{version}", litenotch_core::update::RELEASES_PAGE),
    };
    let mut c = populated();
    c.apply(Input::Command(Command::UpdateCheck), T0);
    views.push(("update-checking", c.view(T0 + 1)));
    // A release of this build's own channel (a stable build is never shown a
    // beta), newer than any real version: "0.3.0-beta" stopped being newer
    // once the build itself was 0.3.0-beta.
    let found =
        if litenotch_core::update::Channel::current() == litenotch_core::update::Channel::Beta {
            "9.9.0-beta"
        } else {
            "9.9.0"
        };
    c.apply(Input::UpdateChecked(Ok(release(found))), T0 + 2);
    views.push(("update-available", c.view(T0 + 3)));
    let mut c = populated();
    c.apply(Input::Command(Command::UpdateCheck), T0);
    c.apply(
        Input::UpdateChecked(Ok(release(litenotch_core::update::VERSION))),
        T0 + 2,
    );
    views.push(("update-current", c.view(T0 + 3)));

    for (name, view) in views {
        let json = serde_json::to_string_pretty(&view).expect("view model serializes");
        let path = format!("{dir}/{name}.json");
        std::fs::write(&path, json).expect("fixture written");
        println!("{path}");
    }
}
