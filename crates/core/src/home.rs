//! Home's tiles (`settings.home`): an ordered list of stacks
//! {kinds, size, auto} on a 4 x 2 grid. A stack shows one of its kinds at a
//! time; the user flips through them, or with `auto` the shell picks by the
//! big card's rule. Older files saved {kind, size}; they still load. The shell places them first fit, row by row, and draws them;
//! the core only keeps a list that is always valid.

use serde::{Deserialize, Serialize};

/// What a tile shows.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum TileKind {
    /// Today's big card (Auto / Day / Music / Body, `day.home_card`).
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

pub const TILE_KINDS: [TileKind; 15] = [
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
            TileKind::NowPlaying | TileKind::Day => &[Small, Wide, Big, Strip],
            TileKind::Timer | TileKind::Agents | TileKind::Body | TileKind::Notes => {
                &[Small, Wide, Big]
            }
            TileKind::Usage
            | TileKind::Event
            | TileKind::Clipboard
            | TileKind::Notification
            | TileKind::Wellness => &[Small, Wide, Strip],
            TileKind::Awake | TileKind::Disk => &[Small, Wide],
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

/// A table of single-kind tiles as tiles.
pub fn tiles(list: &[(TileKind, TileSize)]) -> Vec<Tile> {
    list.iter()
        .map(|&(k, size)| Tile {
            kinds: vec![k],
            size,
            auto: false,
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
    pub fn normalized(self) -> Self {
        let mut out: Vec<Tile> = Vec::new();
        let mut seen: Vec<TileKind> = Vec::new();
        let mut used = 0;
        for tile in self.tiles {
            let mut kinds: Vec<TileKind> = Vec::new();
            for k in tile.kinds {
                if k == TileKind::Unknown || seen.contains(&k) || kinds.contains(&k) {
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
            {"kind": "card", "size": "small"},
            {"kind": "usage", "size": "wide"},
        ]}))
        .expect("loads");
        let fixed = messy.normalized();
        assert_eq!(
            fixed.tiles,
            tiles(&[
                t(TileKind::Timer, TileSize::Big),
                t(TileKind::Awake, TileSize::Small),
                t(TileKind::Usage, TileSize::Wide),
            ]),
            "strip clamps down to big, an unknown size is small, the card (big) overflows"
        );
    }

    #[test]
    fn defaults_and_presets_are_already_valid() {
        let d = HomeConfig::default();
        assert_eq!(d.clone().normalized(), d);
        for (_, list) in PRESETS {
            let c = HomeConfig { tiles: tiles(list) };
            assert_eq!(c.clone().normalized(), c);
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
        let fixed = c.normalized();
        assert_eq!(
            fixed.tiles[0],
            Tile {
                kinds: vec![TileKind::Day, TileKind::Body, TileKind::NowPlaying],
                size: TileSize::Big,
                auto: true
            },
            "awake has no big size, the card stays alone, a repeat goes"
        );
        assert_eq!(fixed.tiles[1].kinds, [TileKind::List]);
        assert_eq!(fixed.tiles.len(), 2, "the grid is full");
        let one: HomeConfig =
            serde_json::from_value(json!({"tiles": [{"kinds": ["timer", "agents"], "size": "small", "auto": true}, {"kinds": ["body"], "size": "small", "auto": true}]}))
                .expect("loads");
        assert!(one.clone().normalized().tiles[0].auto);
        assert!(!one.normalized().tiles[1].auto, "auto needs a second kind");
    }
}
