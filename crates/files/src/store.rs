//! Saved state: one JSON file, written atomically and readable only by the user.

use std::fs;
use std::io::Write;
use std::path::{Path, PathBuf};

use litenotch_core::state::Persisted;
use serde_json::Value;

pub const STATE_FILE: &str = "state.json";

pub fn state_path(dir: &Path) -> PathBuf {
    dir.join(STATE_FILE)
}

/// Creates the data directory, private to the user.
pub fn ensure_dir(dir: &Path) -> std::io::Result<()> {
    fs::create_dir_all(dir)?;
    set_mode(dir, 0o700)
}

/// Keys this version reads no more and that serde ignores: a save must not
/// carry them on. Keys it still reads (a `skip_serializing` field such as
/// `peek.move_mins`) are consumed on load and never kept anyway.
pub const RETIRED_KEYS: &[&str] = &[
    "settings.peek.move_counts",
    "settings.caffeine.lid_battery_floor_pct",
    "settings.caffeine.lid_requires_ac",
    "wellness.days.*.refills",
];

fn retired(keys: &[String]) -> bool {
    RETIRED_KEYS.iter().any(|r| {
        let parts: Vec<&str> = r.split('.').collect();
        parts.len() == keys.len() && parts.iter().zip(keys).all(|(p, k)| *p == "*" || p == k)
    })
}

/// Loads saved state. A missing file gives defaults; an unreadable one is
/// moved aside (so it can be inspected) and also gives defaults.
pub fn load(dir: &Path) -> Persisted {
    load_keeping(dir).0
}

/// Loads saved state and, beside it, the keys this version does not know
/// (written by a newer one), for `save_keeping`. They stay in the runtime
/// and never reach the core.
pub fn load_keeping(dir: &Path) -> (Persisted, Unknown) {
    let empty = || (Persisted::default(), Unknown::new());
    let path = state_path(dir);
    let Ok(text) = fs::read_to_string(&path) else {
        return empty();
    };
    let original: Value = match serde_json::from_str(&text) {
        Ok(v) => v,
        Err(_) => return corrupt(dir, &path, empty),
    };
    let mut unknown = Vec::new();
    let parsed = serde_ignored::deserialize(&original, |p| {
        if let Some(keys) = keys_of(&p) {
            unknown.push(keys);
        }
    });
    match parsed {
        Ok(state) => (state, kept(&original, &unknown)),
        Err(_) => corrupt(dir, &path, empty),
    }
}

fn corrupt(
    dir: &Path,
    path: &Path,
    empty: impl Fn() -> (Persisted, Unknown),
) -> (Persisted, Unknown) {
    let _ = fs::rename(path, dir.join(format!("{STATE_FILE}.corrupt")));
    empty()
}

/// The object keys down to an ignored field, or `None` for one inside an
/// array (arrays are written whole, so nothing in them is kept).
fn keys_of(path: &serde_ignored::Path) -> Option<Vec<String>> {
    use serde_ignored::Path as P;
    match path {
        P::Root => Some(Vec::new()),
        P::Map { parent, key } => keys_of(parent).map(|mut k| {
            k.push(key.clone());
            k
        }),
        P::Some { parent } | P::NewtypeStruct { parent } => keys_of(parent),
        P::Seq { .. } | P::NewtypeVariant { .. } => None,
    }
}

/// Keys of the state file this version does not know, each with its value.
pub type Unknown = Vec<(Vec<String>, Value)>;

fn kept(original: &Value, unknown: &[Vec<String>]) -> Unknown {
    unknown
        .iter()
        .filter(|keys| !keys.is_empty() && !retired(keys))
        .filter_map(|keys| {
            let value = keys.iter().try_fold(original, |v, k| v.get(k))?;
            Some((keys.clone(), value.clone()))
        })
        .collect()
}

/// Puts each unknown key back where its parent object is still written and
/// the key itself is not: the current state wins, and a section or entry
/// the state dropped is not brought back around it.
fn merge(into: &mut Value, unknown: &Unknown) {
    for (keys, value) in unknown {
        let Some((last, parents)) = keys.split_last() else {
            continue;
        };
        let parent = parents.iter().try_fold(&mut *into, |v, k| v.get_mut(k));
        if let Some(Value::Object(m)) = parent {
            m.entry(last.clone()).or_insert_with(|| value.clone());
        }
    }
}

pub fn save(dir: &Path, state: &Persisted) -> std::io::Result<()> {
    save_keeping(dir, state, &Unknown::new())
}

/// Saves `state` with the unknown keys `load_keeping` found, so an older
/// build does not erase what a newer one wrote.
pub fn save_keeping(dir: &Path, state: &Persisted, unknown: &Unknown) -> std::io::Result<()> {
    let mut value = serde_json::to_value(state)?;
    merge(&mut value, unknown);
    let json = serde_json::to_vec_pretty(&value)?;
    write_atomic(&state_path(dir), &json)
}

/// Writes `bytes` to a temporary file beside `path` and renames it into
/// place, so a crash never leaves a half-written file.
pub fn write_atomic(path: &Path, bytes: &[u8]) -> std::io::Result<()> {
    let tmp = path.with_extension(format!("tmp-{}", std::process::id()));
    let result = (|| {
        let mut file = open_private(&tmp)?;
        file.write_all(bytes)?;
        file.sync_all()?;
        fs::rename(&tmp, path)
    })();
    if result.is_err() {
        let _ = fs::remove_file(&tmp);
    }
    result
}

#[cfg(unix)]
fn open_private(path: &Path) -> std::io::Result<fs::File> {
    use std::os::unix::fs::OpenOptionsExt;
    fs::OpenOptions::new()
        .write(true)
        .create(true)
        .truncate(true)
        .mode(0o600)
        .open(path)
}

#[cfg(not(unix))]
fn open_private(path: &Path) -> std::io::Result<fs::File> {
    fs::File::create(path)
}

#[cfg(unix)]
pub fn set_mode(path: &Path, mode: u32) -> std::io::Result<()> {
    use std::os::unix::fs::PermissionsExt;
    fs::set_permissions(path, fs::Permissions::from_mode(mode))
}

#[cfg(not(unix))]
pub fn set_mode(_path: &Path, _mode: u32) -> std::io::Result<()> {
    Ok(())
}

/// A fresh, empty directory for a test. The path is short because Unix
/// socket paths are limited to about 100 bytes.
pub fn temp_dir(name: &str) -> PathBuf {
    use std::sync::atomic::{AtomicU32, Ordering};
    static NEXT: AtomicU32 = AtomicU32::new(0);
    let dir = PathBuf::from(format!(
        "/tmp/ln-{}-{}-{}",
        name,
        std::process::id(),
        NEXT.fetch_add(1, Ordering::Relaxed)
    ));
    let _ = fs::remove_dir_all(&dir);
    let _ = fs::create_dir_all(&dir);
    dir
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::os::unix::fs::PermissionsExt;

    #[test]
    fn missing_file_gives_defaults() {
        let dir = temp_dir("store-missing");
        assert_eq!(load(&dir), Persisted::default());
    }

    #[test]
    fn save_then_load_round_trips_and_is_private() {
        let dir = temp_dir("store-rt");
        ensure_dir(&dir).unwrap();
        let mut state = Persisted::default();
        state.settings.pomodoro.focus_secs = 900;
        state.version = 1;
        save(&dir, &state).unwrap();
        assert_eq!(load(&dir), state);
        let file_mode = fs::metadata(state_path(&dir)).unwrap().permissions().mode() & 0o777;
        assert_eq!(file_mode, 0o600);
        let dir_mode = fs::metadata(&dir).unwrap().permissions().mode() & 0o777;
        assert_eq!(dir_mode, 0o700);
        let leftovers: Vec<_> = fs::read_dir(&dir)
            .unwrap()
            .flatten()
            .map(|e| e.file_name())
            .collect();
        assert_eq!(
            leftovers,
            [std::ffi::OsString::from(STATE_FILE)],
            "no temp file remains"
        );
    }

    #[test]
    fn corrupt_file_is_moved_aside() {
        let dir = temp_dir("store-corrupt");
        fs::write(state_path(&dir), b"{ not json").unwrap();
        assert_eq!(load(&dir), Persisted::default());
        assert!(!state_path(&dir).exists());
        assert_eq!(
            fs::read(dir.join("state.json.corrupt")).unwrap(),
            b"{ not json"
        );
    }

    #[test]
    fn saving_over_an_existing_file_replaces_it() {
        let dir = temp_dir("store-replace");
        save(&dir, &Persisted::default()).unwrap();
        let mut state = Persisted::default();
        state.settings.general.hover_to_expand = false;
        save(&dir, &state).unwrap();
        assert!(!load(&dir).settings.general.hover_to_expand);
    }

    #[test]
    fn a_failed_write_reports_the_error_and_leaves_no_temp_file() {
        let dir = temp_dir("store-fail");
        let target = dir.join("missing-subdir").join("state.json");
        assert!(write_atomic(&target, b"x").is_err());
        // Renaming onto a directory fails after the temp file was written.
        let blocked = dir.join("blocked");
        fs::create_dir_all(blocked.join("child")).unwrap();
        assert!(write_atomic(&blocked, b"x").is_err());
        let names: Vec<String> = fs::read_dir(&dir)
            .unwrap()
            .flatten()
            .map(|e| e.file_name().to_string_lossy().into_owned())
            .collect();
        assert_eq!(names, ["blocked"], "{names:?}");
    }

    use litenotch_core::state::{Command, Core, Input};
    use serde_json::json;

    fn saved_json(dir: &Path) -> Value {
        serde_json::from_slice(&fs::read(state_path(dir)).unwrap()).unwrap()
    }

    /// What a newer build wrote: a top-level section, a settings section, a
    /// key inside a known section, and one deeper still.
    fn newer_file() -> Value {
        json!({
            "version": 1,
            "future_top": {"a": [1, 2], "b": "x"},
            "settings": {
                "future_section": {"on": true},
                "pomodoro": {"focus_secs": 900, "future_knob": 7},
                "notch": {"future": {"deep": {"x": 1}}},
                "peek": {"move_counts": "focus", "move_mins": 20},
                "caffeine": {"lid_battery_floor_pct": 25, "lid_requires_ac": true},
                "eq": {"enabled": true, "preset": "vocal"}
            },
            "colors": ["#111111", "#222222"],
            "wellness": {"days": {"20000": {"drinks": 2, "refills": 5, "future_count": 3}}}
        })
    }

    #[test]
    fn unknown_keys_survive_a_save_and_known_values_update() {
        let dir = temp_dir("store-keep");
        fs::write(state_path(&dir), newer_file().to_string()).unwrap();
        let (mut state, unknown) = load_keeping(&dir);
        assert_eq!(state.settings.pomodoro.focus_secs, 900);
        state.settings.pomodoro.focus_secs = 1500;
        state.colors = vec!["#333333".into()];
        save_keeping(&dir, &state, &unknown).unwrap();
        let out = saved_json(&dir);
        assert_eq!(out["future_top"], json!({"a": [1, 2], "b": "x"}));
        assert_eq!(out["settings"]["future_section"], json!({"on": true}));
        assert_eq!(out["settings"]["pomodoro"]["future_knob"], 7);
        assert_eq!(out["settings"]["pomodoro"]["focus_secs"], 1500);
        assert_eq!(
            out["settings"]["notch"]["future"],
            json!({"deep": {"x": 1}})
        );
        assert_eq!(out["wellness"]["days"]["20000"]["future_count"], 3);
        // Arrays are the current state's, whole.
        assert_eq!(out["colors"], json!(["#333333"]));
        // A second round keeps them too.
        let (again, unknown) = load_keeping(&dir);
        save_keeping(&dir, &again, &unknown).unwrap();
        assert_eq!(saved_json(&dir), out);
    }

    #[test]
    fn retired_keys_are_not_resurrected() {
        let dir = temp_dir("store-retired");
        fs::write(state_path(&dir), newer_file().to_string()).unwrap();
        let (state, unknown) = load_keeping(&dir);
        save_keeping(&dir, &state, &unknown).unwrap();
        let out = saved_json(&dir);
        let peek = &out["settings"]["peek"];
        assert!(peek.get("move_counts").is_none() && peek.get("move_mins").is_none());
        let caffeine = &out["settings"]["caffeine"];
        assert!(caffeine.get("lid_battery_floor_pct").is_none());
        assert!(caffeine.get("lid_requires_ac").is_none());
        let eq = &out["settings"]["eq"];
        assert!(eq.get("enabled").is_none() && eq.get("preset").is_none());
        assert!(out["wellness"]["days"]["20000"].get("refills").is_none());
        assert!(retired(&[
            "wellness".into(),
            "days".into(),
            "1".into(),
            "refills".into()
        ]));
        assert!(!retired(&["wellness".into(), "days".into(), "1".into()]));
    }

    #[test]
    fn removed_known_entries_stay_removed() {
        // A wellness day the current state dropped is a known key: not kept.
        let dir = temp_dir("store-dropped");
        fs::write(state_path(&dir), newer_file().to_string()).unwrap();
        let (mut state, unknown) = load_keeping(&dir);
        state.wellness = None;
        save_keeping(&dir, &state, &unknown).unwrap();
        let out = saved_json(&dir);
        assert!(out.get("wellness").is_none(), "{out}");
    }

    #[test]
    fn a_file_without_unknown_keys_round_trips_unchanged() {
        let dir = temp_dir("store-plain");
        let mut state = Persisted::default();
        state.settings.pomodoro.focus_secs = 900;
        save(&dir, &state).unwrap();
        let before = fs::read(state_path(&dir)).unwrap();
        let (loaded, unknown) = load_keeping(&dir);
        assert!(unknown.is_empty());
        save_keeping(&dir, &loaded, &unknown).unwrap();
        assert_eq!(fs::read(state_path(&dir)).unwrap(), before);
    }

    #[test]
    fn odd_files_load_as_before() {
        for (i, text) in ["[]", "null", "42", "{\"settings\": 3}"].iter().enumerate() {
            let dir = temp_dir(&format!("store-odd{i}"));
            fs::write(state_path(&dir), text).unwrap();
            let (state, unknown) = load_keeping(&dir);
            assert_eq!(state, Persisted::default(), "{text}");
            assert_eq!(unknown, Unknown::new(), "{text}");
        }
        let dir = temp_dir("store-empty-obj");
        fs::write(state_path(&dir), "{}").unwrap();
        assert_eq!(load_keeping(&dir), (Persisted::default(), Unknown::new()));
    }

    #[test]
    fn unknown_keys_never_reach_the_core() {
        let dir = temp_dir("store-core");
        fs::write(state_path(&dir), newer_file().to_string()).unwrap();
        let (state, _) = load_keeping(&dir);
        let mut core = Core::new(state);
        let settings = core.settings().clone();
        core.apply(
            Input::Command(Command::SetSettings {
                settings: Box::new(settings),
            }),
            1,
        );
        let texts = [
            serde_json::to_string(core.settings()).unwrap(),
            serde_json::to_string(&core.view(1)).unwrap(),
            serde_json::to_string(&core.persisted()).unwrap(),
        ];
        for text in texts {
            assert!(!text.contains("future"), "{text}");
        }
    }
}
