//! Home's tiles (`settings.home`): an ordered list of stacks
//! {kinds, size, auto} on a 4 x 2 grid. A stack shows one of its kinds at a
//! time; the user flips through them, or with `auto` the shell picks by the
//! big card's rule. Older files saved {kind, size}; they still load. The shell places them first fit, row by row, and draws them;
//! the core only keeps a list that is always valid.
//!
//! Every tile is a stack (Dec 2026, the user's choice): the old big card
//! (`card`) is no longer a kind of its own but a stack of day, gauges and
//! music (`card_stack`), which an old saved `card` turns into on load.

use crate::day::HomeCard;
use serde::{Deserialize, Serialize};

/// What a tile shows.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum TileKind {
    /// The old big card; loads as `card_stack` and is never kept.
    Card,
    NowPlaying,
    Timer,
    Agents,
    Body,
    Notes,
    Day,
    Usage,
    Event,
    Clipboard,
    Notification,
    Awake,
    Disk,
    /// Today's screen time and the Wellness tab's top takeaway.
    Wellness,
    /// One gauge of Water and stretch on its own, or the eye break.
    Water,
    Stretch,
    EyeBreak,
    /// The pre-tile Home's right column: timer, next event, day, agents, inbox.
    List,
    /// Saved by a newer version; dropped when loaded.
    #[serde(other)]
    Unknown,
}

/// 1 x 1, 2 x 1, 2 x 2 or 4 x 1 grid units.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum TileSize {
    Small,
    Wide,
    Big,
    Strip,
    #[serde(other)]
    Unknown,
}

impl TileSize {
    pub fn units(self) -> usize {
        match self {
            TileSize::Small => 1,
            TileSize::Wide => 2,
            TileSize::Big | TileSize::Strip => 4,
            TileSize::Unknown => 0,
        }
    }
}

pub const TILE_KINDS: [TileKind; 18] = [
    TileKind::Card,
    TileKind::NowPlaying,
    TileKind::Timer,
    TileKind::Agents,
    TileKind::Body,
    TileKind::Notes,
    TileKind::Day,
    TileKind::Usage,
    TileKind::Event,
    TileKind::Clipboard,
    TileKind::Notification,
    TileKind::Awake,
    TileKind::Disk,
    TileKind::Wellness,
    TileKind::Water,
    TileKind::Stretch,
    TileKind::EyeBreak,
    TileKind::List,
];

/// The grid holds this many units (4 columns x 2 rows).
pub const GRID_UNITS: usize = 8;

impl TileKind {
    /// The sizes this kind offers, smallest first.
    pub fn sizes(self) -> &'static [TileSize] {
        use TileSize::*;
        match self {
            TileKind::Card | TileKind::List => &[Big],
            TileKind::NowPlaying => &[Small, Wide, Big],
            TileKind::Day => &[Small, Wide, Big, Strip],
            TileKind::Timer | TileKind::Agents | TileKind::Body | TileKind::Notes => {
                &[Small, Wide, Big]
            }
            TileKind::Usage
            | TileKind::Event
            | TileKind::Clipboard
            | TileKind::Notification
            | TileKind::Wellness => &[Small, Wide, Strip],
            TileKind::Awake
            | TileKind::Disk
            | TileKind::Water
            | TileKind::Stretch
            | TileKind::EyeBreak => &[Small, Wide],
            TileKind::Unknown => &[],
        }
    }

    /// Shown alone: the card already flips through its own pages, the list is many tiles in one.
    fn solo(self) -> bool {
        matches!(self, TileKind::Card | TileKind::List)
    }

    /// `size` if offered, else the largest offered that is no larger, else the smallest.
    fn fit(self, size: TileSize) -> Option<TileSize> {
        let sizes = self.sizes();
        if sizes.contains(&size) {
            return Some(size);
        }
        sizes
            .iter()
            .rev()
            .find(|s| s.units() <= size.units())
            .or(sizes.first())
            .copied()
    }
}

/// One place on the grid: a stack of kinds (usually one) at one size.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(from = "RawTile")]
pub struct Tile {
    pub kinds: Vec<TileKind>,
    pub size: TileSize,
    /// Show the kind the big card's rule picks (low gauge, new track, day, …).
    pub auto: bool,
}

/// Either shape: {kinds, size, auto} or the older {kind, size}.
#[derive(Deserialize)]
struct RawTile {
    kind: Option<TileKind>,
    #[serde(default)]
    kinds: Vec<TileKind>,
    size: TileSize,
    #[serde(default)]
    auto: bool,
}

impl From<RawTile> for Tile {
    fn from(r: RawTile) -> Self {
        let mut kinds = r.kinds;
        if let Some(k) = r.kind {
            kinds.insert(0, k);
        }
        Tile {
            kinds,
            size: r.size,
            auto: r.auto,
        }
    }
}

const fn t(kind: TileKind, size: TileSize) -> (TileKind, TileSize) {
    (kind, size)
}

/// The old big card as a stack: day, gauges, music. Auto as before; a
/// fixed `day.home_card` puts its kind first with Auto off.
pub fn card_stack(card: HomeCard, size: TileSize) -> Tile {
    use TileKind::{Body, Day, NowPlaying};
    let kinds = match card {
        HomeCard::Auto | HomeCard::Day => vec![Day, Body, NowPlaying],
        HomeCard::Media => vec![NowPlaying, Day, Body],
        HomeCard::Body => vec![Body, Day, NowPlaying],
    };
    Tile {
        kinds,
        size,
        auto: card == HomeCard::Auto,
    }
}

/// A table of single-kind tiles as tiles; `card` as its Auto stack.
pub fn tiles(list: &[(TileKind, TileSize)]) -> Vec<Tile> {
    list.iter()
        .map(|&(k, size)| match k {
            TileKind::Card => card_stack(HomeCard::Auto, size),
            _ => Tile {
                kinds: vec![k],
                size,
                auto: false,
            },
        })
        .collect()
}

/// The Home of before the tiles: the big card (Auto over day, gauges and
/// music) and the list beside it, so nobody's Home changes on update.
pub const DEFAULT_TILES: [(TileKind, TileSize); 2] = [
    t(TileKind::Card, TileSize::Big),
    t(TileKind::List, TileSize::Big),
];

/// The catalogue's presets: (name, tiles). Choosing one replaces the list.
pub const PRESETS: [(&str, &[(TileKind, TileSize)]); 4] = [
    (
        "general",
        &[
            t(TileKind::Card, TileSize::Big),
            t(TileKind::Timer, TileSize::Small),
            t(TileKind::Agents, TileSize::Small),
            t(TileKind::Notification, TileSize::Small),
            t(TileKind::Awake, TileSize::Small),
        ],
    ),
    (
        "developer",
        &[
            t(TileKind::Agents, TileSize::Big),
            t(TileKind::Usage, TileSize::Wide),
            t(TileKind::Timer, TileSize::Small),
            t(TileKind::Event, TileSize::Small),
        ],
    ),
    (
        "focus",
        &[
            t(TileKind::Timer, TileSize::Big),
            t(TileKind::Body, TileSize::Wide),
            t(TileKind::Day, TileSize::Small),
            t(TileKind::NowPlaying, TileSize::Small),
        ],
    ),
    (
        "music",
        &[
            t(TileKind::NowPlaying, TileSize::Big),
            t(TileKind::Timer, TileSize::Wide),
            t(TileKind::Event, TileSize::Small),
            t(TileKind::Awake, TileSize::Small),
        ],
    ),
];

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(default)]
pub struct HomeConfig {
    pub tiles: Vec<Tile>,
}

impl Default for HomeConfig {
    fn default() -> Self {
        Self {
            tiles: tiles(&DEFAULT_TILES),
        }
    }
}

impl HomeConfig {
    /// Unknown kinds and repeats dropped (a kind shows once on Home), the
    /// size made one the stack's first kind offers, later kinds that do not
    /// offer it dropped, the card and the list kept alone, empty stacks and
    /// tiles past the grid's 8 units dropped.
    /// A saved `card` becomes its stack, picked by `home_card`.
    pub fn normalized(self, home_card: HomeCard) -> Self {
        let mut out: Vec<Tile> = Vec::new();
        let mut seen: Vec<TileKind> = Vec::new();
        let mut used = 0;
        for tile in self.tiles {
            let tile = if tile.kinds.first() == Some(&TileKind::Card) {
                card_stack(home_card, TileSize::Big)
            } else {
                tile
            };
            let mut kinds: Vec<TileKind> = Vec::new();
            for k in tile.kinds {
                if k == TileKind::Unknown
                    || k == TileKind::Card
                    || seen.contains(&k)
                    || kinds.contains(&k)
                {
                    continue;
                }
                kinds.push(k);
            }
            let Some(&first) = kinds.first() else {
                continue;
            };
            let Some(size) = first.fit(tile.size) else {
                continue;
            };
            if used + size.units() > GRID_UNITS {
                continue;
            }
            if first.solo() {
                kinds.truncate(1);
            } else {
                kinds.retain(|k| !k.solo() && k.sizes().contains(&size));
            }
            used += size.units();
            seen.extend(&kinds);
            let auto = tile.auto && kinds.len() > 1;
            out.push(Tile { kinds, size, auto });
        }
        Self { tiles: out }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;

    #[test]
    fn a_messy_list_is_repaired() {
        let messy: HomeConfig = serde_json::from_value(json!({"tiles": [
            {"kind": "lyrics", "size": "small"},
            {"kind": "timer", "size": "strip"},
            {"kind": "timer", "size": "small"},
            {"kind": "awake", "size": "huge"},
            {"kind": "usage", "size": "wide"},
        ]}))
        .expect("loads");
        let fixed = messy.normalized(HomeCard::Auto);
        assert_eq!(
            fixed.tiles,
            tiles(&[
                t(TileKind::Timer, TileSize::Big),
                t(TileKind::Awake, TileSize::Small),
                t(TileKind::Usage, TileSize::Wide),
            ]),
            "strip clamps down to big, an unknown size is small"
        );
    }

    #[test]
    fn music_has_no_wide_strip_and_wellness_kinds_load() {
        let saved: HomeConfig = serde_json::from_value(json!({"tiles": [
            {"kind": "now_playing", "size": "strip"},
            {"kinds": ["water", "stretch", "eye_break"], "size": "wide"},
        ]}))
        .expect("loads");
        let fixed = saved.normalized(HomeCard::Auto);
        assert_eq!(
            fixed.tiles[0].size,
            TileSize::Big,
            "the removed strip loads as big"
        );
        assert_eq!(
            fixed.tiles[1].kinds,
            vec![TileKind::Water, TileKind::Stretch, TileKind::EyeBreak]
        );
    }

    #[test]
    fn defaults_and_presets_are_already_valid() {
        let d = HomeConfig::default();
        assert_eq!(d.clone().normalized(HomeCard::Auto), d);
        for (_, list) in PRESETS {
            let c = HomeConfig { tiles: tiles(list) };
            assert_eq!(c.clone().normalized(HomeCard::Auto), c);
        }
        let old: crate::state::Settings =
            serde_json::from_value(json!({"general": {}})).expect("loads");
        assert_eq!(old.home, d);
    }

    #[test]
    fn stacks_keep_kinds_that_fit_and_auto_needs_two() {
        let c: HomeConfig = serde_json::from_value(json!({"tiles": [
            {"kinds": ["day", "body", "awake", "card", "day", "now_playing"], "size": "big", "auto": true},
            {"kinds": ["list", "timer"], "size": "big"},
            {"kinds": ["timer"], "size": "small", "auto": true},
        ]}))
        .expect("loads");
        let fixed = c.normalized(HomeCard::Auto);
        assert_eq!(
            fixed.tiles[0],
            Tile {
                kinds: vec![TileKind::Day, TileKind::Body, TileKind::NowPlaying],
                size: TileSize::Big,
                auto: true
            },
            "awake has no big size, a card in a stack goes, a repeat goes"
        );
        assert_eq!(fixed.tiles[1].kinds, [TileKind::List]);
        assert_eq!(fixed.tiles.len(), 2, "the grid is full");
        let one: HomeConfig =
            serde_json::from_value(json!({"tiles": [{"kinds": ["timer", "agents"], "size": "small", "auto": true}, {"kinds": ["body"], "size": "small", "auto": true}]}))
                .expect("loads");
        assert!(one.clone().normalized(HomeCard::Auto).tiles[0].auto);
        assert!(
            !one.normalized(HomeCard::Auto).tiles[1].auto,
            "auto needs a second kind"
        );
    }

    #[test]
    fn an_old_big_card_becomes_its_stack() {
        let old: HomeConfig = serde_json::from_value(json!({"tiles": [
            {"kind": "card", "size": "big"},
            {"kind": "list", "size": "big"},
        ]}))
        .expect("loads");
        assert_eq!(
            old.clone().normalized(HomeCard::Auto),
            HomeConfig::default()
        );
        let music = old.normalized(HomeCard::Media).tiles[0].clone();
        assert_eq!(
            music.kinds[0],
            TileKind::NowPlaying,
            "a fixed choice comes first"
        );
        assert!(!music.auto);
    }
}
