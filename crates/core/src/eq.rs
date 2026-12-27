//! Utilities › Equalizer and the volume mixer's saved choices: a library of
//! presets (five built in, the user's own), what all apps play, and what
//! each app plays. The shell does the audio; the core keeps it all valid.

use serde::{Deserialize, Serialize};

/// Bands of the equalizer: 32, 64, 125, 250, 500 Hz, 1, 2, 4, 8, 16 kHz.
pub const EQ_BANDS: usize = 10;
/// Each band is −`EQ_MAX_DB`…+`EQ_MAX_DB` dB, in whole dB.
pub const EQ_MAX_DB: i32 = 12;
/// Most presets of the user's own.
pub const EQ_MAX_PRESETS: usize = 100;
/// Longest preset name, in characters.
pub const EQ_NAME_MAX: usize = 40;
/// Longest user preset id; ids are made by the shell.
pub const EQ_ID_MAX: usize = 40;
/// The built-in presets' ids (the shell holds their bands). Also the old
/// `eq.preset` values, so those load unchanged.
pub const EQ_BUILTINS: [&str; 5] = ["flat", "bass_boost", "vocal", "treble_boost", "loudness"];
/// An app's choice: follow all apps, or none at all.
pub const EQ_SAME: &str = "same";
pub const EQ_OFF: &str = "off";
/// The old one-preset EQ's own bands (an app's or all apps'), before the library.
pub const EQ_LEGACY_CUSTOM: &str = "custom";

/// One preset of the user's own.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct EqUserPreset {
    pub id: String,
    pub name: String,
    /// dB per band, exactly `EQ_BANDS`, each clamped.
    pub bands: Vec<i32>,
}

/// `settings.eq`.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(default)]
pub struct EqConfig {
    /// What every app plays: None is off, else a preset id.
    pub all: Option<String>,
    /// On (default): each preset is matched to Flat's loudness (BS.1770,
    /// computed in the shell). Off: lowered by its largest boost only.
    pub match_loudness: bool,
    /// The user's presets, at most `EQ_MAX_PRESETS`, names unique.
    #[serde(deserialize_with = "lenient")]
    pub presets: Vec<EqUserPreset>,
    // Before the library (Dec 2026): a switch, one preset, its bands. Read once, never written.
    #[serde(skip_serializing)]
    pub enabled: Option<bool>,
    #[serde(skip_serializing)]
    pub preset: Option<String>,
    #[serde(skip_serializing)]
    pub bands: Option<Vec<i32>>,
}

impl Default for EqConfig {
    fn default() -> Self {
        Self {
            all: None,
            match_loudness: true,
            presets: Vec::new(),
            enabled: None,
            preset: None,
            bands: None,
        }
    }
}

/// Most apps the volume mixer remembers; the oldest change goes first.
pub const MIXER_MAX_APPS: usize = 50;
/// An app's level goes past full, to +3 dB (the shell soft-clips what would overflow).
pub const MIXER_MAX_LEVEL: u8 = 120;

/// One app's own sound in the volume mixer, kept across its quitting and
/// LiteNotch restarting. Keyed by bundle id, never pid.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(default)]
pub struct MixerApp {
    pub bundle_id: String,
    /// 0…`MIXER_MAX_LEVEL` %.
    pub level: u8,
    pub muted: bool,
    /// `same` (all apps' choice), `off`, or a preset id. Saved as null or
    /// `custom` before the library; `flat` is the same sound as `off` and
    /// becomes it.
    #[serde(deserialize_with = "choice")]
    pub eq: String,
    /// Before the library: an app's own Custom bands. Read once, never written.
    #[serde(skip_serializing)]
    pub bands: Option<Vec<i32>>,
}

impl Default for MixerApp {
    fn default() -> Self {
        Self {
            bundle_id: String::new(),
            level: 100,
            muted: false,
            eq: EQ_SAME.into(),
            bands: None,
        }
    }
}

/// Utilities › Volume mixer: what each app was set to.
#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize, Deserialize)]
#[serde(default)]
pub struct MixerConfig {
    /// Oldest change first. A corrupt entry is dropped, not the whole list.
    #[serde(deserialize_with = "lenient")]
    pub apps: Vec<MixerApp>,
}

fn lenient<'de, D: serde::Deserializer<'de>, T: serde::de::DeserializeOwned>(
    d: D,
) -> Result<Vec<T>, D::Error> {
    let raw = Vec::<serde_json::Value>::deserialize(d).unwrap_or_default();
    Ok(raw
        .into_iter()
        .filter_map(|v| serde_json::from_value(v).ok())
        .collect())
}

/// null (the old "system EQ") reads as `same`.
fn choice<'de, D: serde::Deserializer<'de>>(d: D) -> Result<String, D::Error> {
    Ok(Option::<String>::deserialize(d)?.unwrap_or_else(|| EQ_SAME.into()))
}

fn clamp_bands(mut b: Vec<i32>) -> Vec<i32> {
    b.resize(EQ_BANDS, 0);
    for v in &mut b {
        *v = (*v).clamp(-EQ_MAX_DB, EQ_MAX_DB);
    }
    b
}

fn valid_id(id: &str) -> bool {
    !id.is_empty()
        && id.len() <= EQ_ID_MAX
        && id
            .chars()
            .all(|c| c.is_ascii_alphanumeric() || matches!(c, '-' | '_'))
        && !EQ_BUILTINS.contains(&id)
        && id != EQ_SAME
        && id != EQ_OFF
        && id != EQ_LEGACY_CUSTOM
}

/// Control characters become spaces, deceptive ones U+FFFD; trimmed, at
/// most `EQ_NAME_MAX`; empty is "Preset".
fn clean_name(name: &str) -> String {
    let spaced: String = name
        .chars()
        .map(|c| if c.is_control() { ' ' } else { c })
        .collect();
    let s = crate::agent::sanitize(spaced.trim());
    let s: String = s.chars().take(EQ_NAME_MAX).collect();
    match s.trim() {
        "" => "Preset".into(),
        t => t.to_owned(),
    }
}

/// `name`, or `name 2`, `name 3` … whichever no other preset has (case
/// ignored), still at most `EQ_NAME_MAX`.
fn unique_name(name: &str, taken: &[String]) -> String {
    let free = |n: &str| !taken.iter().any(|t| t.to_lowercase() == n.to_lowercase());
    if free(name) {
        return name.to_owned();
    }
    (2..)
        .map(|i| {
            let tail = format!(" {i}");
            let head: String = name
                .chars()
                .take(EQ_NAME_MAX - tail.chars().count())
                .collect();
            format!("{}{tail}", head.trim_end())
        })
        .find(|n| free(n))
        .unwrap_or_default()
}

/// A name for an app's old Custom bands: the bundle id's last part, or the
/// one before a generic last part (`com.spotify.client` → "Spotify").
fn app_name(bundle_id: &str) -> String {
    let parts: Vec<&str> = bundle_id.split('.').filter(|p| !p.is_empty()).collect();
    let generic = ["client", "app", "mac", "macos", "desktop", "osx"];
    let pick = match parts.as_slice() {
        [.., a, b] if generic.contains(&b.to_ascii_lowercase().as_str()) => *a,
        [.., b] => *b,
        [] => "App",
    };
    let mut c = pick.chars();
    c.next()
        .map(|f| f.to_uppercase().chain(c).collect())
        .unwrap_or_default()
}

/// A fresh id for a preset the core makes (migration only).
fn migrated_id(presets: &[EqUserPreset]) -> String {
    (1..)
        .map(|i| format!("m{i}"))
        .find(|id| !presets.iter().any(|p| &p.id == id))
        .unwrap_or_default()
}

fn is_builtin(id: &str) -> bool {
    EQ_BUILTINS.contains(&id)
}

/// Both together, since an app's choice names a preset of the library.
/// Old settings are migrated first; then presets are cleaned (valid unique
/// ids, clean unique names, 10 clamped bands, at most `EQ_MAX_PRESETS`), and
/// a choice naming an unknown preset falls back: Off for all apps, Same as
/// all apps for an app.
pub fn normalized(mut eq: EqConfig, mut mixer: MixerConfig) -> (EqConfig, MixerConfig) {
    // The old global EQ: its preset becomes All apps while it was on; Custom
    // (or one this build never knew) becomes a preset named "Custom".
    let (enabled, preset, bands) = (eq.enabled.take(), eq.preset.take(), eq.bands.take());
    if enabled.is_some() || preset.is_some() || bands.is_some() {
        let p = preset.unwrap_or_else(|| "flat".into());
        let id = if is_builtin(&p) {
            Some(p)
        } else if let Some(b) = bands {
            let id = migrated_id(&eq.presets);
            eq.presets.push(EqUserPreset {
                id: id.clone(),
                name: "Custom".into(),
                bands: b,
            });
            Some(id)
        } else {
            None
        };
        if eq.all.is_none() && enabled == Some(true) {
            eq.all = id;
        }
    }
    // An app's old Custom bands become a preset named after it.
    for a in &mut mixer.apps {
        if let Some(b) = a.bands.take() {
            if a.eq == EQ_LEGACY_CUSTOM {
                let id = migrated_id(&eq.presets);
                eq.presets.push(EqUserPreset {
                    id: id.clone(),
                    name: app_name(&a.bundle_id),
                    bands: b,
                });
                a.eq = id;
            }
        }
    }

    let mut kept: Vec<EqUserPreset> = Vec::new();
    for p in eq.presets.drain(..) {
        if kept.len() >= EQ_MAX_PRESETS || !valid_id(&p.id) || kept.iter().any(|k| k.id == p.id) {
            continue;
        }
        let taken: Vec<String> = kept.iter().map(|k| k.name.clone()).collect();
        kept.push(EqUserPreset {
            name: unique_name(&clean_name(&p.name), &taken),
            bands: clamp_bands(p.bands),
            id: p.id,
        });
    }
    eq.presets = kept;
    let known = |id: &str| is_builtin(id) || eq.presets.iter().any(|p| p.id == id);
    if eq.all.as_deref().is_some_and(|id| !known(id)) {
        eq.all = None;
    }
    for a in &mut mixer.apps {
        if a.eq == "flat" {
            a.eq = EQ_OFF.into();
        }
        if a.eq != EQ_SAME && a.eq != EQ_OFF && !known(&a.eq) {
            a.eq = EQ_SAME.into();
        }
    }
    (eq, mixer.normalized())
}

impl MixerConfig {
    /// Valid bundle ids only, one entry each (the latest), none left at the
    /// defaults, at most `MIXER_MAX_APPS` (the newest).
    fn normalized(mut self) -> Self {
        let mut kept: Vec<MixerApp> = Vec::new();
        for mut a in self.apps.drain(..).rev() {
            a.level = a.level.min(MIXER_MAX_LEVEL);
            a.bands = None;
            let id = &a.bundle_id;
            let valid = !id.is_empty()
                && id.len() <= 255
                && id
                    .chars()
                    .all(|c| c.is_ascii_alphanumeric() || matches!(c, '.' | '-' | '_'));
            let default = a.level == 100 && !a.muted && a.eq == EQ_SAME;
            if valid && !default && !kept.iter().any(|k| k.bundle_id == a.bundle_id) {
                kept.push(a);
            }
        }
        kept.truncate(MIXER_MAX_APPS);
        kept.reverse();
        self.apps = kept;
        self
    }
}

#[cfg(test)]
mod tests {

    /// The same string `EqualizerTests.testAThaiNameIsCutAsTheCoreCutsIt` expects.
    #[test]
    fn a_thai_name_is_cut_by_scalars_as_the_shell_cuts_it() {
        let thai = "\u{0E17}\u{0E35}\u{0E48}".repeat(15);
        let want = format!("{}\u{0E17}", "\u{0E17}\u{0E35}\u{0E48}".repeat(13));
        assert_eq!(clean_name(&thai), want);
        assert_eq!(
            clean_name(&want),
            want,
            "a name the shell sends survives unchanged"
        );
    }

    use super::*;

    fn app(id: &str, level: u8) -> MixerApp {
        MixerApp {
            bundle_id: id.into(),
            level,
            ..Default::default()
        }
    }
    fn on(id: &str, eq: &str) -> MixerApp {
        MixerApp {
            eq: eq.into(),
            ..app(id, 100)
        }
    }
    fn preset(id: &str, name: &str, bands: Vec<i32>) -> EqUserPreset {
        EqUserPreset {
            id: id.into(),
            name: name.into(),
            bands,
        }
    }
    fn norm(eq: EqConfig, apps: Vec<MixerApp>) -> (EqConfig, Vec<MixerApp>) {
        let (e, m) = normalized(eq, MixerConfig { apps });
        (e, m.apps)
    }
    fn lib(presets: Vec<EqUserPreset>) -> EqConfig {
        EqConfig {
            presets,
            ..Default::default()
        }
    }

    #[test]
    fn mixer_apps_are_clamped_deduplicated_and_validated() {
        let (_, apps) = norm(
            EqConfig::default(),
            vec![
                app("com.a", 200),
                app("com.loud", 150),
                app("", 10),
                app("pid:12", 10),
                app("com.b", 100),
                app("com.a", 40),
                MixerApp {
                    muted: true,
                    eq: "vocal".into(),
                    ..app("com.d", 100)
                },
            ],
        );
        assert_eq!(
            apps,
            vec![
                app("com.loud", 120),
                app("com.a", 40),
                MixerApp {
                    muted: true,
                    eq: "vocal".into(),
                    ..app("com.d", 100)
                },
            ],
            "the latest of a duplicate kept; 150 % clamped to 120; no bundle id, a pid key and defaults dropped"
        );
    }

    #[test]
    fn mixer_keeps_the_newest_fifty() {
        let apps = (0..60).map(|i| app(&format!("com.a{i}"), 50)).collect();
        let (_, apps) = norm(EqConfig::default(), apps);
        assert_eq!(apps.len(), MIXER_MAX_APPS);
        assert_eq!(apps[0].bundle_id, "com.a10");
    }

    #[test]
    fn presets_are_clamped_named_and_capped() {
        let (e, _) = norm(
            lib(vec![
                preset("u1", "Mine", vec![40, -40, 3]),
                preset("u2", "mine", vec![1; 12]),
                preset("u3", "  Evil\u{202E}\nname  ", vec![0; 10]),
                preset("u4", &"x".repeat(60), vec![0; 10]),
                preset("u5", &"x".repeat(60), vec![0; 10]),
                preset("u6", "   ", vec![0; 10]),
            ]),
            vec![],
        );
        assert_eq!(
            e.presets[0].bands,
            vec![12, -12, 3, 0, 0, 0, 0, 0, 0, 0],
            "padded and clamped"
        );
        assert_eq!(e.presets[1].bands, vec![1; 10], "cut to ten");
        assert_eq!(
            e.presets[1].name, "mine 2",
            "names are unique, case ignored"
        );
        assert_eq!(
            e.presets[2].name, "Evil\u{FFFD} name",
            "sanitized and trimmed"
        );
        assert_eq!(e.presets[3].name.chars().count(), EQ_NAME_MAX);
        assert_eq!(
            e.presets[4].name,
            format!("{} 2", "x".repeat(38)),
            "unique and still 40"
        );
        assert_eq!(e.presets[5].name, "Preset");

        let many = (0..120)
            .map(|i| preset(&format!("p{i}"), "P", vec![0; 10]))
            .collect();
        let (e, _) = norm(lib(many), vec![]);
        assert_eq!(e.presets.len(), EQ_MAX_PRESETS, "the first hundred");
        assert_eq!(e.presets[99].id, "p99");
    }

    #[test]
    fn bad_ids_are_dropped() {
        let (e, _) = norm(
            lib(vec![
                preset("", "a", vec![0; 10]),
                preset("has space", "b", vec![0; 10]),
                preset("../x", "c", vec![0; 10]),
                preset(&"a".repeat(41), "d", vec![0; 10]),
                preset("vocal", "e", vec![0; 10]),
                preset("off", "f", vec![0; 10]),
                preset("same", "g", vec![0; 10]),
                preset("ok-1_A", "h", vec![0; 10]),
                preset("ok-1_A", "i", vec![0; 10]),
            ]),
            vec![],
        );
        assert_eq!(
            e.presets
                .iter()
                .map(|p| p.name.as_str())
                .collect::<Vec<_>>(),
            vec!["h"]
        );
    }

    #[test]
    fn a_deleted_preset_falls_back() {
        let (e, apps) = norm(
            EqConfig {
                all: Some("gone".into()),
                presets: vec![preset("u1", "Mine", vec![1; 10])],
                ..Default::default()
            },
            vec![
                on("com.a", "gone"),
                on("com.b", "u1"),
                on("com.c", "off"),
                on("com.d", "flat"),
            ],
        );
        assert_eq!(e.all, None, "All apps: off");
        assert_eq!(
            apps,
            vec![on("com.b", "u1"), on("com.c", "off"), on("com.d", "off")],
            "an app: same as all apps (then default, so dropped); flat is off"
        );
        let (e, _) = norm(
            EqConfig {
                all: Some("bass_boost".into()),
                ..Default::default()
            },
            vec![],
        );
        assert_eq!(
            e.all.as_deref(),
            Some("bass_boost"),
            "a built-in is always known"
        );
    }

    fn load(json: &str) -> (EqConfig, Vec<MixerApp>) {
        #[derive(Deserialize)]
        struct S {
            eq: EqConfig,
            mixer: MixerConfig,
        }
        let s: S = serde_json::from_str(json).unwrap();
        norm(s.eq, s.mixer.apps)
    }

    #[test]
    fn one_corrupt_preset_goes_alone_and_its_references_fall_back() {
        let (e, apps) = load(
            r#"{"eq":{"all":"u-bad","presets":[
                  {"id":"u-good","name":"Good","bands":[1,2,3,4,5,6,7,8,9,10]},
                  {"id":"u-bad","name":"Bad","bands":"junk"}]},
                "mixer":{"apps":[{"bundle_id":"com.a","eq":"u-bad"},{"bundle_id":"com.b","eq":"u-good"}]}}"#,
        );
        assert_eq!(
            e.presets.iter().map(|p| p.id.as_str()).collect::<Vec<_>>(),
            ["u-good"]
        );
        assert_eq!(e.all, None, "all apps fall back to Off");
        let eq = |id: &str| {
            apps.iter()
                .find(|a| a.bundle_id == id)
                .map(|a| a.eq.clone())
        };
        // Back to Same as all apps, which with nothing else set is no entry at all.
        assert!(eq("com.a").is_none_or(|e| e == EQ_SAME), "{apps:?}");
        assert_eq!(eq("com.b").as_deref(), Some("u-good"));
    }

    #[test]
    fn old_global_eq_migrates() {
        let (e, _) = load(
            r#"{"eq":{"enabled":true,"preset":"vocal","bands":[1,2,3,4,5,6,7,8,9,10]},"mixer":{}}"#,
        );
        assert_eq!(e.all.as_deref(), Some("vocal"));
        assert!(e.presets.is_empty());
        let (e, _) = load(
            r#"{"eq":{"enabled":false,"preset":"loudness","bands":[0,0,0,0,0,0,0,0,0,0]},"mixer":{}}"#,
        );
        assert_eq!(e.all, None, "off stays off");
        let (e, _) = load(r#"{"eq":{"enabled":true,"preset":"custom","bands":[40,1]},"mixer":{}}"#);
        assert_eq!(
            e.presets,
            vec![preset("m1", "Custom", vec![12, 1, 0, 0, 0, 0, 0, 0, 0, 0])]
        );
        assert_eq!(e.all.as_deref(), Some("m1"));
        let (e, _) = load(
            r#"{"eq":{"enabled":false,"preset":"from_the_future","bands":[3,0,0,0,0,0,0,0,0,0]},"mixer":{}}"#,
        );
        assert_eq!(
            e.presets.len(),
            1,
            "an unknown preset is Custom, kept while off"
        );
        assert_eq!(e.all, None);
        let (e, _) = load(r#"{"eq":{"enabled":true,"preset":"custom"},"mixer":{}}"#);
        assert_eq!(
            (e.all.clone(), e.presets.len()),
            (None, 0),
            "custom without bands: nothing to keep"
        );
        let ser = serde_json::to_value(&e).unwrap();
        assert_eq!(
            ser,
            serde_json::json!({"all": null, "match_loudness": true, "presets": []}),
            "the old fields are never written; an old file matches loudness"
        );
        let off: EqConfig = serde_json::from_str(r#"{"match_loudness":false}"#).unwrap();
        let back: EqConfig = serde_json::from_str(&serde_json::to_string(&off).unwrap()).unwrap();
        assert!(!back.match_loudness, "the switch round-trips");
    }

    #[test]
    fn old_app_choices_migrate() {
        let (e, apps) = load(
            r#"{"eq":{"enabled":true,"preset":"custom","bands":[5,0,0,0,0,0,0,0,0,0]},
                "mixer":{"apps":[
                  {"bundle_id":"com.spotify.client","eq":"custom","bands":[1,2,3,4,5,6,7,8,9,10]},
                  {"bundle_id":"com.other.Spotify","eq":"custom","bands":[2,2,2,2,2,2,2,2,2,2]},
                  {"bundle_id":"com.apple.Music","eq":"flat"},
                  {"bundle_id":"com.b","eq":"bass_boost"},
                  {"bundle_id":"com.c","eq":null,"level":50},
                  {"bundle_id":"com.d","eq":"custom","level":40},
                  {"bundle_id":"com.e","eq":"custom","bands":"loud"}
                ]}}"#,
        );
        let names: Vec<_> = e
            .presets
            .iter()
            .map(|p| (p.id.as_str(), p.name.as_str()))
            .collect();
        assert_eq!(
            names,
            vec![("m1", "Custom"), ("m2", "Spotify"), ("m3", "Spotify 2")],
            "named after the app, deduplicated"
        );
        assert_eq!(e.presets[1].bands, (1..=10).collect::<Vec<_>>());
        assert_eq!(
            apps.iter()
                .map(|a| (a.bundle_id.as_str(), a.eq.as_str()))
                .collect::<Vec<_>>(),
            vec![
                ("com.spotify.client", "m2"),
                ("com.other.Spotify", "m3"),
                ("com.apple.Music", "off"),
                ("com.b", "bass_boost"),
                ("com.c", "same"),
                ("com.d", "same"),
            ],
            "flat is off; null is same; custom without bands is same; a corrupt entry goes alone"
        );
        assert!(apps.iter().all(|a| a.bands.is_none()));
        let again = norm(e.clone(), apps.clone());
        assert_eq!(again, (e, apps), "normalizing again changes nothing");
    }

    #[test]
    fn app_names_from_bundle_ids() {
        assert_eq!(app_name("com.spotify.client"), "Spotify");
        assert_eq!(app_name("com.apple.Music"), "Music");
        assert_eq!(app_name("com.google.Chrome"), "Chrome");
        assert_eq!(app_name("tv.plex.desktop"), "Plex");
        assert_eq!(app_name("x"), "X");
    }
}
