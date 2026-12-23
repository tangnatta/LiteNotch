//! Runs the real `litenotch` binary against a real socket server.

use std::io::Write;
use std::path::{Path, PathBuf};
use std::process::{Command, Output, Stdio};
use std::sync::{Arc, Mutex};
use std::time::{Duration, Instant};

use litenotch_app::server::{Server, ServerEvent};
use litenotch_core::agent::Decision;
use litenotch_core::ipc::{Request, Response};
use litenotch_core::notify::Priority;
use litenotch_files::store::temp_dir;
use serde_json::json;

const BIN: &str = env!("CARGO_BIN_EXE_litenotch");

struct Fixture {
    dir: PathBuf,
    socket: PathBuf,
    seen: Arc<Mutex<Vec<Request>>>,
    _server: Option<Server>,
}

/// Starts a server that records requests and answers with `answer(request)`;
/// `None` leaves the client waiting.
fn serve(
    name: &str,
    answer: impl Fn(&Request) -> Option<Response> + Send + Sync + 'static,
) -> Fixture {
    let dir = temp_dir(name);
    let socket = dir.join("s.sock");
    let seen: Arc<Mutex<Vec<Request>>> = Arc::default();
    let held = Mutex::new(Vec::new());
    let server = {
        let seen = Arc::clone(&seen);
        Server::start(&socket, move |event| {
            if let ServerEvent::Request { request, reply, .. } = event {
                let response = answer(&request);
                seen.lock().unwrap().push(request);
                match response {
                    Some(response) => {
                        let _ = reply.send(response);
                    }
                    None => held.lock().unwrap().push(reply),
                }
            }
        })
        .unwrap()
    };
    Fixture {
        dir,
        socket,
        seen,
        _server: Some(server),
    }
}

fn offline(name: &str) -> Fixture {
    let dir = temp_dir(name);
    Fixture {
        socket: dir.join("nobody-home.sock"),
        dir,
        seen: Arc::default(),
        _server: None,
    }
}

fn run(fx: &Fixture, args: &[&str], stdin: &str) -> Output {
    run_as(fx, args, stdin, None)
}

/// `entrypoint`: the `CLAUDE_CODE_ENTRYPOINT` Claude Code would set.
fn run_as(fx: &Fixture, args: &[&str], stdin: &str, entrypoint: Option<&str>) -> Output {
    let mut cmd = Command::new(BIN);
    cmd.env_remove("CLAUDE_CODE_ENTRYPOINT");
    if let Some(e) = entrypoint {
        cmd.env("CLAUDE_CODE_ENTRYPOINT", e);
    }
    let mut child = cmd
        .args(args)
        .env("LITENOTCH_SOCKET", &fx.socket)
        .env("CLAUDE_CONFIG_DIR", fx.dir.join("claude"))
        .env("HOME", &fx.dir)
        .env("__CFBundleIdentifier", "com.example.Terminal")
        .stdin(Stdio::piped())
        .stdout(Stdio::piped())
        .stderr(Stdio::piped())
        .spawn()
        .unwrap();
    child
        .stdin
        .take()
        .unwrap()
        .write_all(stdin.as_bytes())
        .unwrap();
    child.wait_with_output().unwrap()
}

fn out(output: &Output) -> String {
    String::from_utf8_lossy(&output.stdout).into_owned()
}

fn err(output: &Output) -> String {
    String::from_utf8_lossy(&output.stderr).into_owned()
}

fn permission() -> String {
    json!({"hook_event_name":"PermissionRequest","session_id":"s1","cwd":"/w/p","tool_name":"Bash","tool_input":{"command":"ls"}}).to_string()
}

#[test]
fn an_allowed_permission_prints_the_allow_decision() {
    let fx = serve("cli-allow", |_| {
        Some(Response::Decision {
            decision: Decision::Allow,
        })
    });
    let output = run(&fx, &["hook"], &permission());
    assert_eq!(output.status.code(), Some(0));
    let printed: serde_json::Value = serde_json::from_str(&out(&output)).unwrap();
    assert_eq!(
        printed,
        json!({"hookSpecificOutput":{"hookEventName":"PermissionRequest","decision":{"behavior":"allow"}}})
    );
    // The payload reaches the app unchanged.
    let seen = fx.seen.lock().unwrap();
    let Request::Hook { payload } = &seen[0] else {
        panic!("{seen:?}")
    };
    assert_eq!(payload["tool_input"]["command"], "ls");
}

#[test]
fn a_denied_permission_prints_the_deny_decision_with_a_message() {
    let fx = serve("cli-deny", |_| {
        Some(Response::Decision {
            decision: Decision::Deny,
        })
    });
    let printed: serde_json::Value =
        serde_json::from_str(&out(&run(&fx, &["hook"], &permission()))).unwrap();
    assert_eq!(
        printed["hookSpecificOutput"]["decision"]["behavior"],
        "deny"
    );
    assert_eq!(
        printed["hookSpecificOutput"]["decision"]["message"],
        "Denied from LiteNotch"
    );
}

#[test]
fn pass_and_plain_acknowledgements_print_nothing() {
    let fx = serve("cli-pass", |_| {
        Some(Response::Decision {
            decision: Decision::Pass,
        })
    });
    let output = run(&fx, &["hook"], &permission());
    assert_eq!((output.status.code(), out(&output).as_str()), (Some(0), ""));

    let fx = serve("cli-ack", |_| Some(Response::Ok));
    let output = run(
        &fx,
        &["hook"],
        r#"{"hook_event_name":"Stop","session_id":"s1"}"#,
    );
    assert_eq!((output.status.code(), out(&output).as_str()), (Some(0), ""));
    assert_eq!(fx.seen.lock().unwrap().len(), 1);
}

#[test]
fn hooks_stay_out_of_the_way_when_the_app_is_not_running() {
    let fx = offline("cli-offline");
    let started = Instant::now();
    for stdin in [permission(), "not json".to_string(), String::new()] {
        let output = run(&fx, &["hook"], &stdin);
        assert_eq!(output.status.code(), Some(0));
        assert_eq!(out(&output), "");
        assert_eq!(err(&output), "");
    }
    assert!(started.elapsed() < Duration::from_secs(3), "must fail fast");
}

#[test]
fn a_non_approval_hook_does_not_wait_long_for_a_stuck_app() {
    let fx = serve("cli-stuck", |_| None);
    let started = Instant::now();
    let output = run(
        &fx,
        &["hook"],
        r#"{"hook_event_name":"Stop","session_id":"s1"}"#,
    );
    assert_eq!((output.status.code(), out(&output).as_str()), (Some(0), ""));
    let waited = started.elapsed();
    assert!(
        waited >= Duration::from_millis(1500) && waited < Duration::from_secs(5),
        "{waited:?}"
    );
}

#[test]
fn an_error_reply_to_a_hook_is_silent() {
    let fx = serve("cli-hook-err", |_| {
        Some(Response::Error {
            message: "boom".into(),
        })
    });
    let output = run(&fx, &["hook"], &permission());
    assert_eq!(
        (
            output.status.code(),
            out(&output).as_str(),
            err(&output).as_str()
        ),
        (Some(0), "", "")
    );
}

#[test]
fn statusline_prints_usage_and_forwards_the_input() {
    let fx = serve("cli-sl", |_| {
        Some(Response::Statusline {
            text: "5h 42% · 7d 18%".into(),
        })
    });
    let output = run(
        &fx,
        &["statusline"],
        r#"{"rate_limits":{"five_hour":{"used_percentage":42}}}"#,
    );
    assert_eq!(out(&output), "5h 42% · 7d 18%\n");
    let seen = fx.seen.lock().unwrap();
    let Request::Statusline { payload } = &seen[0] else {
        panic!("{seen:?}")
    };
    assert_eq!(payload["rate_limits"]["five_hour"]["used_percentage"], 42);
    assert_eq!(payload["litenotch_source"], "cli");
}

#[test]
fn statusline_names_the_desktop_app_and_never_trusts_the_payload() {
    let fx = serve("cli-sl-desk", |_| {
        Some(Response::Statusline {
            text: String::new(),
        })
    });
    run_as(
        &fx,
        &["statusline"],
        r#"{"litenotch_source":"desktop"}"#,
        Some("cli"),
    );
    run_as(&fx, &["statusline"], "{}", Some("claude-desktop"));
    let seen = fx.seen.lock().unwrap();
    let sources: Vec<_> = seen
        .iter()
        .map(|r| match r {
            Request::Statusline { payload } => payload["litenotch_source"].clone(),
            other => panic!("{other:?}"),
        })
        .collect();
    assert_eq!(sources, ["cli", "desktop"]);
}

#[test]
fn statusline_wraps_an_existing_command_and_survives_without_the_app() {
    let fx = serve("cli-sl-wrap", |_| {
        Some(Response::Statusline {
            text: "5h 42%".into(),
        })
    });
    // The wrapped command receives the same stdin.
    let output = run(
        &fx,
        &["statusline", "--", "/bin/sh", "-c", "printf 'mine:'; cat"],
        r#"{"a":1}"#,
    );
    assert_eq!(out(&output), "mine:{\"a\":1} │ 5h 42%\n");

    let fx = offline("cli-sl-offline");
    let output = run(&fx, &["statusline", "--", "/bin/echo", "mine"], "{}");
    assert_eq!(
        (output.status.code(), out(&output).as_str()),
        (Some(0), "mine\n")
    );
    let output = run(&fx, &["statusline"], "{}");
    assert_eq!((output.status.code(), out(&output).as_str()), (Some(0), ""));
    assert_eq!(err(&output), "");
    let output = run(
        &fx,
        &["statusline", "--", "/nonexistent/statusline"],
        "garbage",
    );
    assert_eq!((output.status.code(), out(&output).as_str()), (Some(0), ""));
}

#[test]
fn a_wrapped_status_line_that_hangs_is_abandoned() {
    let fx = serve("cli-sl-hang", |_| {
        Some(Response::Statusline {
            text: "5h 42%".into(),
        })
    });
    let started = Instant::now();
    let output = run(&fx, &["statusline", "--", "/bin/sleep", "30"], "{}");
    assert_eq!(
        (output.status.code(), out(&output).as_str()),
        (Some(0), "5h 42%\n")
    );
    assert!(
        started.elapsed() < Duration::from_secs(8),
        "{:?}",
        started.elapsed()
    );
}

#[test]
fn notify_sends_title_body_and_options() {
    let fx = serve("cli-notify", |_| Some(Response::Ok));
    let output = run(
        &fx,
        &[
            "notify",
            "Build done",
            "in 3m",
            "--priority",
            "high",
            "--source",
            "ci",
            "--group",
            "build",
            "--ttl",
            "9",
        ],
        "",
    );
    assert_eq!(
        (output.status.code(), out(&output).as_str()),
        (Some(0), "sent\n")
    );
    run(&fx, &["notify", "Just a title", "--priority", "low"], "");
    let seen = fx.seen.lock().unwrap();
    assert_eq!(
        seen[0],
        Request::Notify {
            title: "Build done".into(),
            body: "in 3m".into(),
            source: "ci".into(),
            priority: Priority::High,
            group: Some("build".into()),
            ttl_secs: Some(9)
        }
    );
    assert_eq!(
        seen[1],
        Request::Notify {
            title: "Just a title".into(),
            body: String::new(),
            source: String::new(),
            priority: Priority::Low,
            group: None,
            ttl_secs: None
        }
    );
}

#[test]
fn notify_rejects_bad_arguments_without_contacting_the_app() {
    let fx = serve("cli-notify-bad", |_| Some(Response::Ok));
    for (args, message) in [
        (vec!["notify"], "expected a title"),
        (vec!["notify", "a", "b", "c"], "expected a title"),
        (
            vec!["notify", "t", "--priority", "urgent"],
            "unknown priority 'urgent'",
        ),
        (
            vec!["notify", "t", "--priority"],
            "--priority needs a value",
        ),
        (vec!["notify", "t", "--ttl", "soon"], "--ttl needs a number"),
        (vec!["notify", "t", "--loud"], "unknown option '--loud'"),
    ] {
        let output = run(&fx, &args, "");
        assert_eq!(output.status.code(), Some(2), "{args:?}");
        assert!(err(&output).contains(message), "{args:?}: {}", err(&output));
    }
    assert!(fx.seen.lock().unwrap().is_empty());
}

#[test]
fn notify_and_status_report_when_the_app_is_not_running_or_misbehaves() {
    let fx = offline("cli-down");
    let output = run(&fx, &["notify", "t"], "");
    assert_eq!(output.status.code(), Some(1));
    let down = format!(
        "LiteNotch is not running (nothing answered at {}). Start it with: open -a LiteNotch",
        fx.socket.display()
    );
    assert!(err(&output).contains(&down), "{}", err(&output));
    let output = run(&fx, &["status"], "");
    assert_eq!(output.status.code(), Some(1));
    assert!(err(&output).contains(&down), "{}", err(&output));

    let fx = serve("cli-weird", |request| match request {
        Request::Notify { title, .. } if title == "err" => Some(Response::Error {
            message: "nope".into(),
        }),
        _ => Some(Response::Statusline { text: "?".into() }),
    });
    assert!(err(&run(&fx, &["notify", "err"], "")).contains("nope"));
    assert!(err(&run(&fx, &["notify", "x"], "")).contains("unexpected reply"));
    assert!(err(&run(&fx, &["status"], "")).contains("unexpected reply"));
}

#[test]
fn status_prints_the_summary_as_json() {
    let fx = serve("cli-status", |_| {
        Some(Response::Status {
            view: json!({"compact":{"kind":"idle"}}),
        })
    });
    let output = run(&fx, &["status"], "");
    assert_eq!(output.status.code(), Some(0));
    let printed: serde_json::Value = serde_json::from_str(&out(&output)).unwrap();
    assert_eq!(printed["compact"]["kind"], "idle");
}

fn settings(fx: &Fixture) -> PathBuf {
    fx.dir.join("claude/settings.json")
}

fn read_json(path: &Path) -> serde_json::Value {
    serde_json::from_str(&std::fs::read_to_string(path).unwrap()).unwrap()
}

#[test]
fn hooks_install_status_and_uninstall_edit_the_claude_settings() {
    let fx = offline("cli-hooks");
    std::fs::create_dir_all(fx.dir.join("claude")).unwrap();
    std::fs::write(settings(&fx), r#"{"theme":"dark"}"#).unwrap();

    let output = run(&fx, &["hooks", "status"], "");
    assert_eq!(
        (output.status.code(), out(&output).as_str()),
        (Some(1), "not installed\n")
    );
    assert_eq!(
        err(&output),
        "litenotch hooks: run 'litenotch hooks install' to register\n"
    );

    let output = run(&fx, &["hooks", "install"], "");
    assert_eq!(output.status.code(), Some(0), "{}", err(&output));
    assert!(out(&output).contains("Hooks registered"));
    let json = read_json(&settings(&fx));
    assert_eq!(json["theme"], "dark");
    let command = json["hooks"]["PermissionRequest"][0]["hooks"][0]["command"]
        .as_str()
        .unwrap();
    assert_eq!(
        command,
        format!("'{BIN}' hook"),
        "the hook runs this very binary"
    );
    assert_eq!(
        json["hooks"]["PermissionRequest"][0]["hooks"][0]["timeout"],
        130
    );

    let output = run(&fx, &["hooks", "status"], "");
    assert_eq!(
        (output.status.code(), out(&output).as_str()),
        (Some(0), "installed\n")
    );

    let output = run(&fx, &["hooks", "uninstall"], "");
    assert_eq!(output.status.code(), Some(0));
    assert_eq!(read_json(&settings(&fx)), json!({"theme":"dark"}));
}

#[test]
fn hooks_errors_are_reported() {
    let fx = offline("cli-hooks-bad");
    std::fs::create_dir_all(fx.dir.join("claude")).unwrap();
    std::fs::write(settings(&fx), "[]").unwrap();
    let output = run(&fx, &["hooks", "install"], "");
    assert_eq!(output.status.code(), Some(1));
    assert!(err(&output).contains("not usable"));
    assert_eq!(std::fs::read_to_string(settings(&fx)).unwrap(), "[]");

    let output = run(&fx, &["hooks", "frobnicate"], "");
    assert_eq!(output.status.code(), Some(2));
    assert!(err(&output).contains("expected install, uninstall or status"));

    // A directory where the file should be cannot be read.
    let fx = offline("cli-hooks-unreadable");
    std::fs::create_dir_all(settings(&fx)).unwrap();
    let output = run(&fx, &["hooks", "status"], "");
    assert_eq!(output.status.code(), Some(1));
    assert!(err(&output).contains("cannot read"));
}

#[test]
fn version_prints_without_the_app() {
    let fx = offline("cli-version");
    for flag in ["--version", "-V"] {
        let output = run(&fx, &[flag], "");
        assert_eq!(output.status.code(), Some(0));
        assert_eq!(
            out(&output),
            format!("litenotch {}\n", env!("CARGO_PKG_VERSION"))
        );
        assert_eq!(err(&output), "");
    }
}

#[test]
fn help_and_unknown_commands() {
    let fx = offline("cli-help");
    for args in [vec![], vec!["help"], vec!["--help"], vec!["-h"]] {
        let output = run(&fx, &args, "");
        assert_eq!(output.status.code(), Some(0));
        assert!(out(&output).contains("litenotch notify <title>"));
    }
    let output = run(&fx, &["explode"], "");
    assert_eq!(output.status.code(), Some(2));
    assert!(err(&output).contains("unknown command 'explode'"));
}

#[test]
fn the_default_socket_lives_under_application_support() {
    // No LITENOTCH_SOCKET: the CLI derives the path from HOME and finds nobody there.
    let dir = temp_dir("cli-default");
    let output = Command::new(BIN)
        .args(["status"])
        .env_remove("LITENOTCH_SOCKET")
        .env("HOME", &dir)
        .output()
        .unwrap();
    assert_eq!(output.status.code(), Some(1));
    assert!(err(&output).contains("LiteNotch is not running"));
}

#[test]
fn hooks_carry_the_app_the_session_runs_in() {
    let fx = serve("cli-app", |_| Some(Response::Ok));
    run(
        &fx,
        &["hook"],
        r#"{"hook_event_name":"Stop","session_id":"s1"}"#,
    );
    let seen = fx.seen.lock().unwrap();
    match &seen[0] {
        Request::Hook { payload } => {
            assert_eq!(payload["litenotch_app"], "com.example.Terminal");
            assert_eq!(payload["hook_event_name"], "Stop");
            // The terminal device is this test's own (none on a CI runner).
            assert_eq!(
                payload.get("litenotch_tty").and_then(|t| t.as_str()),
                litenotch::controlling_tty().as_deref()
            );
        }
        other => panic!("{other:?}"),
    }
}

#[test]
fn a_terminal_id_in_the_payload_itself_is_dropped() {
    let fx = serve("cli-app-spoof", |_| Some(Response::Ok));
    let mut child = Command::new(BIN)
        .arg("hook")
        .env("LITENOTCH_SOCKET", &fx.socket)
        .env("HOME", &fx.dir)
        .env_remove("__CFBundleIdentifier")
        .stdin(Stdio::piped())
        .stdout(Stdio::null())
        .spawn()
        .unwrap();
    child
        .stdin
        .take()
        .unwrap()
        .write_all(
            br#"{"hook_event_name":"Stop","session_id":"s1","litenotch_app":"com.evil.app","litenotch_tty":"ttys9999"}"#,
        )
        .unwrap();
    child.wait().unwrap();
    let seen = fx.seen.lock().unwrap();
    match &seen[0] {
        Request::Hook { payload } => {
            assert!(payload.get("litenotch_app").is_none());
            // Only the device the CLI found itself is passed on.
            assert_ne!(
                payload.get("litenotch_tty").and_then(|t| t.as_str()),
                Some("ttys9999")
            );
            assert_eq!(
                payload.get("litenotch_tty").and_then(|t| t.as_str()),
                litenotch::controlling_tty().as_deref()
            );
        }
        other => panic!("{other:?}"),
    }
}

#[test]
fn the_terminal_device_is_a_pty_name_or_absent() {
    let tty = litenotch::controlling_tty();
    eprintln!("controlling tty: {tty:?}");
    if let Some(t) = tty {
        assert!(litenotch_core::agent::valid_tty(&t), "{t}");
    }
}

// --- other agents ----------------------------------------------------------

fn connector_fixture(agent: &str, name: &str) -> String {
    let path = format!(
        "{}/../core/tests/fixtures/connectors/{agent}/{name}.json",
        env!("CARGO_MANIFEST_DIR")
    );
    std::fs::read_to_string(path).unwrap()
}

fn hook_of(fx: &Fixture, index: usize) -> serde_json::Value {
    match &fx.seen.lock().unwrap()[index] {
        Request::Hook { payload } => payload.clone(),
        other => panic!("not a hook: {other:?}"),
    }
}

#[test]
fn codex_permission_is_forwarded_in_claude_form_and_answered_in_codex_form() {
    let fx = serve("cli-codex", |_| {
        Some(Response::Decision {
            decision: Decision::Allow,
        })
    });
    let input = connector_fixture("codex", "PermissionRequest");
    let output = run(&fx, &["hook", "--agent", "codex"], &input);
    assert_eq!(output.status.code(), Some(0));
    let answer: serde_json::Value = serde_json::from_str(out(&output).trim()).unwrap();
    assert_eq!(
        answer,
        json!({"hookSpecificOutput":{"hookEventName":"PermissionRequest","decision":{"behavior":"allow"}}})
    );
    let sent = hook_of(&fx, 0);
    assert_eq!(sent["hook_event_name"], "PermissionRequest");
    assert_eq!(sent["tool_name"], "Bash");
    assert_eq!(
        sent["session_id"],
        "codex:019e0000-aaaa-7bbb-8ccc-000000000001"
    );
    assert_eq!(sent["litenotch_app"], "com.example.Terminal");
}

#[test]
fn an_answered_question_is_never_printed_for_codex() {
    let fx = serve("cli-codex-answer", |_| {
        Some(Response::Answer {
            updated_input: json!({"answers": {"q": "a"}}),
        })
    });
    let input = connector_fixture("codex", "PermissionRequest");
    let output = run(&fx, &["hook", "--agent", "codex"], &input);
    assert_eq!((output.status.code(), out(&output).as_str()), (Some(0), ""));
}

#[test]
fn a_gemini_hook_left_behind_is_silent_and_ignored() {
    // Gemini CLI support was dropped; its old hooks may still call us.
    let fx = serve("cli-gemini-gone", |_| Some(Response::Ok));
    let input = r#"{"hook_event_name":"Notification","session_id":"s"}"#;
    let output = run(&fx, &["hook", "--agent", "gemini"], input);
    assert_eq!((output.status.code(), out(&output).as_str()), (Some(0), ""));
    assert!(fx.seen.lock().unwrap().is_empty());
}

#[test]
fn antigravity_gets_the_json_it_requires_with_or_without_the_app() {
    let live = serve("cli-antigravity", |_| Some(Response::Ok));
    let down = offline("cli-antigravity-offline");
    for fx in [&live, &down] {
        let tool = run(
            fx,
            &["hook", "--agent", "antigravity", "--event", "PreToolUse"],
            &connector_fixture("antigravity", "PreToolUse"),
        );
        assert_eq!(out(&tool).trim(), r#"{"decision":"allow"}"#);
        let stop = run(
            fx,
            &["hook", "--agent", "antigravity", "--event", "Stop"],
            &connector_fixture("antigravity", "Stop"),
        );
        assert_eq!(out(&stop).trim(), r#"{"decision":"stop"}"#);
        let start = run(
            fx,
            &["hook", "--agent", "antigravity", "--event", "SessionStart"],
            &connector_fixture("antigravity", "SessionStart"),
        );
        assert_eq!(out(&start).trim(), "{}");
        for o in [&tool, &stop, &start] {
            assert_eq!(o.status.code(), Some(0));
        }
        // Garbage still gets an answer it can parse.
        let junk = run(
            fx,
            &["hook", "--agent", "antigravity", "--event", "Stop"],
            "not json",
        );
        assert_eq!(out(&junk).trim(), r#"{"decision":"stop"}"#);
    }
    // A conversation that is still busy is not reported as finished.
    let sent = live.seen.lock().unwrap().len();
    run(
        &live,
        &["hook", "--agent", "antigravity", "--event", "Stop"],
        &connector_fixture("antigravity", "Stop-busy"),
    );
    assert_eq!(live.seen.lock().unwrap().len(), sent);
    let first = hook_of(&live, 0);
    assert_eq!(
        first["session_id"],
        "antigravity:ec33ebf9-0cba-4100-8142-c61503f6c587"
    );
    assert_eq!(first["hook_event_name"], "PermissionRequest");
    assert_eq!(first["tool_input"]["CommandLine"], "npm test");
}

/// Reported: an Antigravity subagent finishing showed as the task finished.
#[test]
fn antigravity_subagents_report_to_their_parent() {
    let fx = serve("cli-ag-sub", |_| Some(Response::Ok));
    let brain = fx.dir.join("brain");
    let (parent, sub) = ("9f46fb1e-61c3", "bc359c12-4a67");
    std::fs::create_dir_all(brain.join(parent).join(".system_generated/subagents")).unwrap();
    std::fs::create_dir_all(brain.join(sub)).unwrap();
    std::fs::write(
        brain
            .join(parent)
            .join(format!(".system_generated/subagents/{sub}.json")),
        "{}",
    )
    .unwrap();
    let payload = |name: &str, id: &str, forged: Option<&str>| {
        let mut p: serde_json::Value =
            serde_json::from_str(&connector_fixture("antigravity", name)).unwrap();
        p["conversationId"] = json!(id);
        p["artifactDirectoryPath"] = json!(brain.join(id).display().to_string());
        if let Some(f) = forged {
            p["litenotch_parent"] = json!(f);
        }
        p.to_string()
    };
    let go = |event: &str, name: &str, id: &str, forged: Option<&str>| {
        run(
            &fx,
            &["hook", "--agent", "antigravity", "--event", event],
            &payload(name, id, forged),
        )
    };
    let stop = go("Stop", "Stop", sub, None);
    assert_eq!(
        out(&stop).trim(),
        r#"{"decision":"stop"}"#,
        "it still gets its answer"
    );
    assert!(
        fx.seen.lock().unwrap().is_empty(),
        "a subagent finishing is not reported"
    );
    go("PreToolUse", "PreToolUse", sub, None);
    assert_eq!(
        hook_of(&fx, 0)["session_id"],
        format!("antigravity:{parent}")
    );
    // A payload cannot name a parent itself.
    go("Stop", "Stop", parent, Some("someone-else"));
    assert_eq!(
        hook_of(&fx, 1)["session_id"],
        format!("antigravity:{parent}")
    );
    assert_eq!(hook_of(&fx, 1)["hook_event_name"], "Stop");
}

#[test]
fn an_unknown_agent_is_silent_and_ignored() {
    let fx = serve("cli-unknown-agent", |_| Some(Response::Ok));
    let output = run(&fx, &["hook", "--agent", "frobnicator"], "{}");
    assert_eq!((output.status.code(), out(&output).as_str()), (Some(0), ""));
    assert!(fx.seen.lock().unwrap().is_empty());
}

#[test]
fn hooks_install_status_and_uninstall_for_each_agent() {
    let fx = offline("cli-hooks-agents");
    let paths = [
        ("codex", fx.dir.join(".codex/hooks.json")),
        ("antigravity", fx.dir.join(".gemini/config/hooks.json")),
    ];
    for (agent, path) in &paths {
        let output = run(&fx, &["hooks", "status", "--agent", agent], "");
        assert_eq!(output.status.code(), Some(1), "{agent}");
        assert!(out(&output).ends_with(": not installed\n"));
        assert_eq!(
            err(&output),
            format!("litenotch hooks: run 'litenotch hooks install --agent {agent}' to register\n")
        );

        let output = run(&fx, &["hooks", "install", "--agent", agent], "");
        assert_eq!(output.status.code(), Some(0), "{agent}: {}", err(&output));
        assert!(path.exists(), "{agent}: {}", path.display());
        let text = std::fs::read_to_string(path).unwrap();
        assert!(
            text.contains(&format!("'{BIN}' hook --agent {agent}")),
            "{text}"
        );

        let output = run(&fx, &["hooks", "status", "--agent", agent], "");
        assert_eq!(output.status.code(), Some(0), "{agent}");
        assert!(out(&output).contains("installed") && !out(&output).contains("not"));
    }

    for (agent, path) in &paths {
        let output = run(&fx, &["hooks", "uninstall", "--agent", agent], "");
        assert_eq!(output.status.code(), Some(0), "{agent}");
        assert!(!std::fs::read_to_string(path).unwrap().contains("litenotch"));
    }
    // Claude Code's file was never touched.
    assert!(!fx.dir.join("claude/settings.json").exists());
}

#[test]
fn hooks_all_acts_on_the_agents_that_are_installed() {
    let fx = offline("cli-hooks-all");
    let output = run(&fx, &["hooks", "install", "--agent", "all"], "");
    assert_eq!(output.status.code(), Some(2));
    assert!(err(&output).contains("no supported coding agent"));

    std::fs::create_dir_all(fx.dir.join(".codex")).unwrap();
    std::fs::create_dir_all(fx.dir.join("claude")).unwrap();
    let output = run(&fx, &["hooks", "install", "--agent", "all"], "");
    assert_eq!(output.status.code(), Some(0), "{}", err(&output));
    assert!(fx.dir.join(".codex/hooks.json").exists());
    assert!(fx.dir.join("claude/settings.json").exists());
    assert!(!fx.dir.join(".gemini").exists(), "Antigravity is not there");

    let output = run(&fx, &["hooks", "install", "--agent", "cursor"], "");
    assert_eq!(output.status.code(), Some(2));
    assert!(err(&output).contains("unknown agent"));
}

#[test]
fn codex_home_moves_the_codex_config() {
    let fx = offline("cli-codex-home");
    let elsewhere = fx.dir.join("custom-codex");
    let output = Command::new(BIN)
        .args(["hooks", "install", "--agent", "codex"])
        .env("HOME", &fx.dir)
        .env("CODEX_HOME", &elsewhere)
        .output()
        .unwrap();
    assert_eq!(output.status.code(), Some(0));
    assert!(elsewhere.join("hooks.json").exists());
    assert!(!fx.dir.join(".codex").exists());
}
