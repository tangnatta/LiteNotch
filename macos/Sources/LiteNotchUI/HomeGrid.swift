import Foundation

/// What a Home tile shows (`settings.home.tiles`, the core's `TileKind`).
public enum TileKind: String, Codable, CaseIterable, Equatable {
    case card, nowPlaying = "now_playing", timer, agents, body, notes, day, usage, event, clipboard, notification, awake, disk
}

/// 1 x 1, 2 x 1, 2 x 2 or 4 x 1 units of Home's 4 x 2 grid.
public enum TileSize: String, Codable, CaseIterable, Equatable {
    case small, wide, big, strip

    public var cols: Int { self == .small ? 1 : self == .strip ? 4 : 2 }
    public var rows: Int { self == .big ? 2 : 1 }
    public var title: String {
        switch self {
        case .small: return "Small"
        case .wide: return "Wide"
        case .big: return "Big"
        case .strip: return "Strip"
        }
    }
}

public struct HomeTile: Codable, Equatable, Hashable {
    public var kind: TileKind
    public var size: TileSize
    public init(_ kind: TileKind, _ size: TileSize) {
        self.kind = kind
        self.size = size
    }
}

/// Home's tiles in order. The core repairs whatever is sent (`home::HomeConfig`).
public struct HomeConfig: Codable, Equatable {
    public var tiles: [HomeTile]

    /// Mirrors the core's `DEFAULT_TILES`, `PRESETS` and `TileKind::sizes`
    /// (checked by `ParityTests`).
    public static let `default` = HomeConfig(tiles: [
        .init(.card, .big), .init(.timer, .small), .init(.agents, .small), .init(.notification, .small),
        .init(.awake, .small),
    ])
    public static let presets: [(name: String, tiles: [HomeTile])] = [
        ("developer", [.init(.agents, .big), .init(.usage, .wide), .init(.timer, .small), .init(.event, .small)]),
        ("focus", [.init(.timer, .big), .init(.body, .wide), .init(.day, .small), .init(.nowPlaying, .small)]),
        ("music", [.init(.nowPlaying, .big), .init(.timer, .wide), .init(.event, .small), .init(.awake, .small)]),
    ]

    public static func sizes(_ k: TileKind) -> [TileSize] {
        switch k {
        case .card: return [.big]
        case .nowPlaying, .day: return [.small, .wide, .big, .strip]
        case .timer, .agents, .body, .notes: return [.small, .wide, .big]
        case .usage, .event, .clipboard, .notification: return [.small, .wide, .strip]
        case .awake, .disk: return [.small, .wide]
        }
    }
}

/// Where a tile sits: column and row of its top-left unit.
public struct PlacedTile: Equatable {
    public var tile: HomeTile
    public var col: Int
    public var row: Int
}

/// Home's placement rule: tiles in list order, each at the first free
/// spot scanning row by row, left to right, where all its units are free.
/// A tile with no such spot is left out (it stays in the list). Pure, so
/// it is unit-tested.
public enum HomeGrid {
    public static let cols = 4
    public static let rows = 2

    public static func place(_ tiles: [HomeTile]) -> [PlacedTile] {
        var used = Set<Int>()
        var out: [PlacedTile] = []
        for t in tiles {
            spots: for row in 0...(rows - t.size.rows) {
                for col in 0...(cols - t.size.cols) {
                    let cells = units(col: col, row: row, t.size)
                    if used.isDisjoint(with: cells) {
                        used.formUnion(cells)
                        out.append(PlacedTile(tile: t, col: col, row: row))
                        break spots
                    }
                }
            }
        }
        return out
    }

    /// Units no placed tile covers, as (col, row), row by row.
    public static func free(_ placed: [PlacedTile]) -> [(col: Int, row: Int)] {
        let used = placed.reduce(into: Set<Int>()) { $0.formUnion(units(col: $1.col, row: $1.row, $1.tile.size)) }
        return (0..<(cols * rows)).filter { !used.contains($0) }.map { ($0 % cols, $0 / cols) }
    }

    /// Whether `tiles` with `tile` at `index` resized to `size` still draws every tile that drew before.
    public static func fits(_ tiles: [HomeTile], shown: (TileKind) -> Bool, index: Int, size: TileSize) -> Bool {
        var changed = tiles
        changed[index].size = size
        let visible = changed.filter { shown($0.kind) }
        return place(visible).count == visible.count
    }

    /// The size after the tile's own, in the kind's order and round again, that still fits; nil if none.
    public static func nextSize(_ tiles: [HomeTile], shown: (TileKind) -> Bool, index: Int) -> TileSize? {
        let sizes = HomeConfig.sizes(tiles[index].kind)
        guard let at = sizes.firstIndex(of: tiles[index].size) else { return nil }
        return (1..<sizes.count).map { sizes[(at + $0) % sizes.count] }
            .first { fits(tiles, shown: shown, index: index, size: $0) }
    }

    /// Whether `kind` at its smallest size can join the shown tiles.
    public static func room(_ tiles: [HomeTile], shown: (TileKind) -> Bool, for kind: TileKind) -> Bool {
        let visible = (tiles + [HomeTile(kind, HomeConfig.sizes(kind)[0])]).filter { shown($0.kind) }
        return place(visible).count == visible.count
    }

    /// A tile's frame from its spot and the unit's size.
    public static func rect(_ col: Int, _ row: Int, _ s: TileSize, unit: CGSize, gap: CGFloat) -> CGRect {
        CGRect(
            x: CGFloat(col) * (unit.width + gap), y: CGFloat(row) * (unit.height + gap),
            width: CGFloat(s.cols) * unit.width + CGFloat(s.cols - 1) * gap,
            height: CGFloat(s.rows) * unit.height + CGFloat(s.rows - 1) * gap)
    }

    private static func units(col: Int, row: Int, _ s: TileSize) -> Set<Int> {
        Set((row..<row + s.rows).flatMap { r in (col..<col + s.cols).map { r * cols + $0 } })
    }
}

extension TileKind {
    /// Drawn by this build; notes and disk need data Home does not have yet.
    public static let built: [TileKind] = allCases.filter { $0 != .notes && $0 != .disk }

    public var title: String {
        switch self {
        case .card: return "Big card"
        case .nowPlaying: return "Now playing"
        case .timer: return "Timer"
        case .agents: return "Agents"
        case .body: return "Water & stretch"
        case .notes: return "Notes"
        case .day: return "Day"
        case .usage: return "Usage"
        case .event: return "Next event"
        case .clipboard: return "Clipboard"
        case .notification: return "Notification"
        case .awake: return "Keep awake"
        case .disk: return "Disk"
        }
    }

    public var symbol: String {
        switch self {
        case .card: return "rectangle.inset.filled"
        case .nowPlaying: return "music.note"
        case .timer: return "timer"
        case .agents: return "terminal"
        case .body: return "drop.fill"
        case .notes: return "note.text"
        case .day: return "sun.max"
        case .usage: return "chart.bar"
        case .event: return "calendar"
        case .clipboard: return "doc.on.clipboard"
        case .notification: return "bell"
        case .awake: return "cup.and.heat.waves"
        case .disk: return "internaldrive"
        }
    }

    /// The feature to turn on before the tile can show, or nil when it can.
    public func needs(_ s: Settings) -> String? {
        switch self {
        case .nowPlaying: return s.media.enabled ? nil : "Now playing"
        case .event: return s.calendar.enabled ? nil : "Calendar"
        case .day: return s.day.enabled ? nil : "Day progress"
        case .body: return s.body.waterMins > 0 || s.body.stretchMins > 0 ? nil : "Water and stretch"
        case .notes, .disk: return "a newer LiteNotch"
        default: return nil
        }
    }
}

extension HomeConfig {
    /// Edit mode's arrows: one place earlier (-1) or later.
    public mutating func move(_ i: Int, by d: Int) {
        guard tiles.indices.contains(i), tiles.indices.contains(i + d) else { return }
        tiles.swapAt(i, i + d)
    }

    /// Adds `kind` at its smallest size at the end; a kind shows once.
    public mutating func add(_ kind: TileKind) {
        guard !tiles.contains(where: { $0.kind == kind }) else { return }
        tiles.append(HomeTile(kind, HomeConfig.sizes(kind)[0]))
    }
}
