//! Home's tiles (`settings.home`): an ordered list of {kind, size} on a
//! 4 x 2 grid. The shell places them first fit, row by row, and draws them;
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

pub const TILE_KINDS: [TileKind; 13] = [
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
];

/// The grid holds this many units (4 columns x 2 rows).
pub const GRID_UNITS: usize = 8;

impl TileKind {
    /// The sizes this kind offers, smallest first.
    pub fn sizes(self) -> &'static [TileSize] {
        use TileSize::*;
        match self {
            TileKind::Card => &[Big],
            TileKind::NowPlaying | TileKind::Day => &[Small, Wide, Big, Strip],
            TileKind::Timer | TileKind::Agents | TileKind::Body | TileKind::Notes => {
                &[Small, Wide, Big]
            }
            TileKind::Usage | TileKind::Event | TileKind::Clipboard | TileKind::Notification => {
                &[Small, Wide, Strip]
            }
            TileKind::Awake | TileKind::Disk => &[Small, Wide],
            TileKind::Unknown => &[],
        }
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

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
pub struct Tile {
    pub kind: TileKind,
    pub size: TileSize,
}

const fn t(kind: TileKind, size: TileSize) -> Tile {
    Tile { kind, size }
}

/// Today's Home: the big card and four small tiles. Keep awake, not the
/// next event: that needs the calendar on and left a hole without it.
pub const DEFAULT_TILES: [Tile; 5] = [
    t(TileKind::Card, TileSize::Big),
    t(TileKind::Timer, TileSize::Small),
    t(TileKind::Agents, TileSize::Small),
    t(TileKind::Notification, TileSize::Small),
    t(TileKind::Awake, TileSize::Small),
];

/// The catalogue's presets: (name, tiles). Choosing one replaces the list.
pub const PRESETS: [(&str, &[Tile]); 3] = [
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
            tiles: DEFAULT_TILES.to_vec(),
        }
    }
}

impl HomeConfig {
    /// Unknown kinds and repeats dropped, sizes made ones the kind offers,
    /// and tiles past the grid's 8 units dropped.
    pub fn normalized(self) -> Self {
        let mut tiles: Vec<Tile> = Vec::new();
        let mut used = 0;
        for tile in self.tiles {
            if tiles.iter().any(|t| t.kind == tile.kind) {
                continue;
            }
            let Some(size) = tile.kind.fit(tile.size) else {
                continue;
            };
            if used + size.units() > GRID_UNITS {
                continue;
            }
            used += size.units();
            tiles.push(Tile {
                kind: tile.kind,
                size,
            });
        }
        Self { tiles }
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
            [
                t(TileKind::Timer, TileSize::Big),
                t(TileKind::Awake, TileSize::Small),
                t(TileKind::Usage, TileSize::Wide),
            ],
            "strip clamps down to big, an unknown size is small, the card (big) overflows"
        );
    }

    #[test]
    fn defaults_and_presets_are_already_valid() {
        let d = HomeConfig::default();
        assert_eq!(d.clone().normalized(), d);
        for (_, tiles) in PRESETS {
            let c = HomeConfig {
                tiles: tiles.to_vec(),
            };
            assert_eq!(c.clone().normalized(), c);
        }
        let old: crate::state::Settings =
            serde_json::from_value(json!({"general": {}})).expect("loads");
        assert_eq!(old.home, d);
    }
}
