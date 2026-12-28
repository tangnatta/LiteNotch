//! End to end: the real `litenotch` binary over the real socket to the real
//! runtime (as `examples/headless.rs` starts it), with the operating system
//! replaced by a do-nothing `Ports`. `cli.rs` covers the CLI against a
//! scripted server; the runtime's own tests cover it against hand-made
//! requests. These check that the two agree.

use std::io::Write;
use std::os::unix::fs::PermissionsExt;
use std::path::PathBuf;
use std::process::{Child, Command, Output, Stdio};
use std::sync::{Arc, Condvar, Mutex};
use std::time::{Duration, Instant};

use litenotch_app::ports::{Ports, UpdateDone};
use litenotch_app::runtime::{Config, Runtime};
use litenotch_core::caffeine::{AwakeMode, PowerStatus};
use litenotch_core::clipboard::ClipCapture;
use litenotch_files::store::temp_dir;
use litenotch_platform::display::Clamshell;
use serde_json::{json, Value};

const BIN: &str = env!("CARGO_BIN_EXE_litenotch");

/// Never touches the Mac: no pasteboard, no power, no helpers.
struct NullPorts;

impl Ports for NullPorts {
    fn set_assertion(&mut self, _: AwakeMode) {}
    fn enable_lid(&mut self, done: Box<dyn FnOnce(bool) + Send>) {
        done(false)
    }
    fn disable_lid(&mut self) {}
    fn lid_active(&mut self) -> bool {
        false
    }
    fn write_clipboard(&mut self, _: &str) {}
    fn now_playing(&mut self, _: Option<Box<dyn Fn(String) + Send>>) {}
    fn media_command(&mut self, _: u32) {}
    fn media_seek(&mut self, _: u64) {}
    fn power(&mut self) -> Option<PowerStatus> {
        None
    }
    fn poll_clipboard(&mut self, _: &dyn Fn(&ClipCapture) -> bool) -> Option<ClipCapture> {
        None
    }
    fn write_clipboard_image(&mut self, _: &str) {}
    fn write_clipboard_rich(&mut self, _: &str, _: &str) {}
    fn prune_clip_files(&mut self, _: &[String]) {}
    fn watch_lid(&mut self, _: Option<Box<dyn Fn(Clamshell) + Send>>) {}
    fn sleep_display(&mut self) {}
    fn play_sound(&mut self, _: &str) {}
    fn check_update(&mut self, _: bool, done: UpdateDone) {
        done(Err("offline".into()))
    }
    fn input_idle_secs(&mut self) -> Option<u32> {
        None
    }
}

type Views = Arc<(Mutex<Vec<Value>>, Condvar)>;

struct App {
    runtime: Runtime,
    views: Views,
    dir: PathBuf,
    socket: PathBuf,
}

impl App {
    fn start(name: &str) -> App {
        let dir = temp_dir(name);
        let config = Config {
            dir: dir.join("data"),
            claude_dir: dir.join("claude"),
            codex_dir: dir.join("codex"),
            gemini_dir: dir.join("gemini"),
            cli_path: BIN.into(),
            serve_socket: true,
            clipboard_poll_ms: 500,
        };
        let socket = config.socket_path();
        let views: Views = Arc::default();
        let sink = Arc::clone(&views);
        let runtime = Runtime::start(
            config,
            Box::new(NullPorts),
            Box::new(move |json| {
                sink.0
                    .lock()
                    .unwrap()
                    .push(serde_json::from_str(json).unwrap());
                sink.1.notify_all();
            }),
        )
        .expect("runtime starts");
        App {
            runtime,
            views,
            dir,
            socket,
        }
    }

    /// Waits (up to 60 s, for slow CI) until the newest view satisfies `pred`.
    fn wait(&self, what: &str, pred: impl Fn(&Value) -> bool) -> Value {
        let (lock, cond) = &*self.views;
        let deadline = Instant::now() + Duration::from_secs(60);
        let mut views = lock.lock().unwrap();
        loop {
            if let Some(v) = views.last().filter(|v| pred(v)) {
                return v.clone();
            }
            let left = deadline.saturating_duration_since(Instant::now());
            assert!(
                !left.is_zero(),
                "timed out waiting for {what}: {:?}",
                views.last()
            );
            views = cond.wait_timeout(views, left).unwrap().0;
        }
    }

    fn all_views(&self) -> Vec<Value> {
        self.views.0.lock().unwrap().clone()
    }

    /// The shell's path: what Allow/Deny/answer buttons send through `ln_send`.
    fn send(&self, command: Value) {
        self.runtime.send(&command.to_string()).unwrap();
    }

    fn spawn(&self, args: &[&str], stdin: &str, entrypoint: Option<&str>) -> Child {
        let mut cmd = Command::new(BIN);
        cmd.env_remove("CLAUDE_CODE_ENTRYPOINT");
        if let Some(e) = entrypoint {
            cmd.env("CLAUDE_CODE_ENTRYPOINT", e);
        }
        let mut child = cmd
            .args(args)
            .env("LITENOTCH_SOCKET", &self.socket)
            .env("HOME", &self.dir)
            .env("CLAUDE_CONFIG_DIR", self.dir.join("claude"))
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
        child
    }

    fn run(&self, args: &[&str], stdin: &str) -> Output {
        self.spawn(args, stdin, None).wait_with_output().unwrap()
    }

    /// Starts a hook and waits until its approval is pending; returns its id.
    fn pending_hook(&self, payload: &Value) -> (Child, String) {
        let child = self.spawn(&["hook"], &payload.to_string(), None);
        let view = self.wait("approval pending", |v| {
            v["agents"]["pending"]
                .as_array()
                .is_some_and(|p| !p.is_empty())
        });
        let id = view["agents"]["pending"][0]["id"]
            .as_str()
            .unwrap()
            .to_string();
        (child, id)
    }
}

fn permission(session: &str) -> Value {
    json!({"hook_event_name":"PermissionRequest","session_id":session,"cwd":"/w/p",
           "tool_name":"Bash","tool_input":{"command":"ls"}})
}

fn stdout(output: &Output) -> Value {
    assert_eq!(output.status.code(), Some(0), "{output:?}");
    serde_json::from_slice(&output.stdout).unwrap()
}

#[test]
fn allow_and_deny_from_the_shell_reach_the_waiting_hook() {
    let app = App::start("e2e-decide");
    for decision in ["allow", "deny"] {
        let (child, id) = app.pending_hook(&permission(decision));
        app.send(json!({"cmd":"agent_decide","request_id":id,"decision":decision}));
        let printed = stdout(&child.wait_with_output().unwrap());
        let output = &printed["hookSpecificOutput"];
        assert_eq!(output["hookEventName"], "PermissionRequest");
        assert_eq!(output["decision"]["behavior"], decision);
        app.wait("approval cleared", |v| v["agents"]["pending"] == json!([]));
    }
}

#[test]
fn a_hook_that_disconnects_takes_its_approval_with_it() {
    let app = App::start("e2e-gone");
    let (mut child, _) = app.pending_hook(&permission("s1"));
    child.kill().unwrap();
    child.wait().unwrap();
    app.wait("approval withdrawn", |v| {
        v["agents"]["pending"] == json!([])
    });
    // The runtime still serves the next hook normally.
    let (child, id) = app.pending_hook(&permission("s2"));
    app.send(json!({"cmd":"agent_decide","request_id":id,"decision":"allow"}));
    stdout(&child.wait_with_output().unwrap());
}

#[test]
fn an_answered_question_prints_allow_with_the_answers() {
    let app = App::start("e2e-ask");
    let input = json!({"questions":[{"question":"Which DB?","header":"DB","multiSelect":false,
        "options":[{"label":"Postgres","description":""},{"label":"SQLite","description":""}]}]});
    let (child, id) = app.pending_hook(&json!({"hook_event_name":"PermissionRequest",
        "session_id":"s1","cwd":"/w/p","tool_name":"AskUserQuestion","tool_input":input}));
    app.send(json!({"cmd":"agent_answer","request_id":id,"answers":[["SQLite"]]}));
    let printed = stdout(&child.wait_with_output().unwrap());
    let decision = &printed["hookSpecificOutput"]["decision"];
    assert_eq!(decision["behavior"], "allow");
    assert_eq!(decision["updatedInput"]["answers"]["Which DB?"], "SQLite");
    assert_eq!(decision["updatedInput"]["questions"], input["questions"]);
}

#[test]
fn the_status_line_reaches_the_terminal_usage_and_keeps_the_desktop_apart() {
    let app = App::start("e2e-sl");
    let desktop = r#"{"rate_limits":{"five_hour":{"used_percentage":77.0}}}"#;
    app.spawn(&["statusline"], desktop, Some("claude-desktop"))
        .wait_with_output()
        .unwrap();
    let cli = r#"{"rate_limits":{"five_hour":{"used_percentage":42.0},"seven_day":{"used_percentage":18.0}}}"#;
    let output = app
        .spawn(&["statusline"], cli, Some("cli"))
        .wait_with_output()
        .unwrap();
    let text = String::from_utf8_lossy(&output.stdout);
    assert!(text.contains("42") && text.contains("18"), "{text}");
    app.wait("terminal usage", |v| {
        v["usage"]["five_hour"]["used_pct"] == 42.0
    });
    assert!(
        app.all_views()
            .iter()
            .all(|v| v["usage"]["five_hour"]["used_pct"] != 77.0),
        "the desktop app's limits never showed as the terminal's"
    );
}

#[test]
fn notify_is_capped_and_cannot_pose_as_litenotch_and_status_shows_no_text() {
    let app = App::start("e2e-notify");
    let long = "x".repeat(400);
    let output = app.run(&["notify", &long, "secret body", "--source", "agent"], "");
    assert_eq!(output.status.code(), Some(0), "{output:?}");
    let view = app.wait("banner", |v| v["inbox"]["banner"].is_object());
    let banner = &view["inbox"]["banner"];
    assert_eq!(banner["source"], "agent (script)");
    assert_eq!(banner["title"].as_str().unwrap().chars().count(), 120);

    let status = stdout(&app.run(&["status"], ""));
    assert_eq!(status["compact"]["kind"], "banner");
    let text = status.to_string();
    assert!(
        !text.contains("xxx") && !text.contains("secret body"),
        "{text}"
    );
}

#[test]
fn the_socket_is_private_to_the_user() {
    let app = App::start("e2e-perm");
    let mode = |p: &PathBuf| std::fs::metadata(p).unwrap().permissions().mode() & 0o777;
    assert_eq!(mode(&app.socket), 0o600);
    assert_eq!(mode(&app.socket.parent().unwrap().to_path_buf()), 0o700);
}
