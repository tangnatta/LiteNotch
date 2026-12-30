import Foundation

/// What a Home tile shows (`settings.home.tiles`, the core's `TileKind`).
public enum TileKind: String, Codable, CaseIterable, Equatable {
    case card, nowPlaying = "now_playing", timer, agents, body, notes, day, usage, event, clipboard, notification, awake, disk, wellness,
        water, stretch, eyeBreak = "eye_break", list
}

/// 1 x 1, 2 x 1, 2 x 2 or 4 x 1 units of Home's 4 x 2 grid.
public enum TileSize: String, Codable, CaseIterable, Equatable {
    case small, wide, big, strip

    public var cols: Int { self == .small ? 1 : self == .strip ? 4 : 2 }
    public var rows: Int { self == .big ? 2 : 1 }
    public var title: String {
        switch self {
        case .small: return "Small"
        // Named as macOS widgets are; the 4 x 1 strip is the extra one.
        case .wide: return "Medium"
        case .big: return "Big"
        case .strip: return "Wide"
        }
    }
}

/// One place on the grid: a stack of kinds (usually one) at one size; the
/// first kind is the tile's own (`kind`), the rest are flipped to.
public struct HomeTile: Codable, Equatable, Hashable {
    public var kinds: [TileKind]
    public var size: TileSize
    /// Show the kind `StackPick` chooses, as the big card's Auto does.
    public var auto: Bool
    public var kind: TileKind { kinds[0] }
    public init(_ kind: TileKind, _ size: TileSize) {
        self.init([kind], size)
    }
    public init(_ kinds: [TileKind], _ size: TileSize, auto: Bool = false) {
        self.kinds = kinds
        self.size = size
        self.auto = auto
    }

    /// The old big card as a stack (the core's `card_stack`): day, gauges,
    /// music; Auto, or a fixed `day.home_card` first with Auto off.
    public static func cardStack(_ card: HomeCard = .auto, _ size: TileSize = .big) -> HomeTile {
        switch card {
        case .auto: return HomeTile([.day, .body, .nowPlaying], size, auto: true)
        case .day: return HomeTile([.day, .body, .nowPlaying], size)
        case .media: return HomeTile([.nowPlaying, .day, .body], size)
        case .body: return HomeTile([.body, .day, .nowPlaying], size)
        }
    }
}

/// Home's tiles in order. The core repairs whatever is sent (`home::HomeConfig`).
public struct HomeConfig: Codable, Equatable {
    public var tiles: [HomeTile]

    /// Mirrors the core's `DEFAULT_TILES`, `PRESETS` and `TileKind::sizes`
    /// (checked by `ParityTests`).
    public static let `default` = HomeConfig(tiles: [.cardStack(), .init(.list, .big)])
    public static let presets: [(name: String, tiles: [HomeTile])] = [
        (
            "general",
            [
                .cardStack(), .init(.timer, .small), .init(.agents, .small), .init(.notification, .small),
                .init(.awake, .small),
            ]
        ),
        ("developer", [.init(.agents, .big), .init(.usage, .wide), .init(.timer, .small), .init(.event, .small)]),
        ("focus", [.init(.timer, .big), .init(.body, .wide), .init(.day, .small), .init(.nowPlaying, .small)]),
        ("music", [.init(.nowPlaying, .big), .init(.timer, .wide), .init(.event, .small), .init(.awake, .small)]),
    ]

    public static func sizes(_ k: TileKind) -> [TileSize] {
        switch k {
        case .card, .list: return [.big]
        case .nowPlaying: return [.small, .wide, .big]
        case .day: return [.small, .wide, .big, .strip]
        case .timer, .agents, .body, .notes: return [.small, .wide, .big]
        case .usage, .event, .clipboard, .notification, .wellness: return [.small, .wide, .strip]
        case .awake, .disk, .water, .stretch, .eyeBreak: return [.small, .wide]
        }
    }
}

extension HomeTile {
    /// Edit mode's note on a tile Home leaves out now: the feature to turn
    /// on, or that it has nothing to show (day progress on a day off).
    public static func hiddenReason(_ t: HomeTile, _ vm: ViewModel, shown: (TileKind) -> Bool) -> String? {
        guard !t.kinds.contains(where: shown) else { return nil }
        if let need = t.kinds.lazy.compactMap({ $0.needs(vm.settings) }).first { return "\(need) is off" }
        return "Nothing to show now"
    }
}

/// What Home's list leaves out.
public enum HomeList {
    /// A notice older than this is not news on Home (one said "43d ago").
    public static let freshMs = 24 * 3_600_000

    public static func hasEvent(_ c: CalendarView, nowMs: Int) -> Bool { c.current(nowMs: nowMs) != nil }

    /// The banner, else the latest notice while unread or under a day old.
    public static func freshNotice(_ i: InboxView, nowMs: Int) -> NotificationItem? {
        if let b = i.banner { return b }
        guard let n = i.history.first, i.unread > 0 || nowMs - n.createdMs < freshMs else { return nil }
        return n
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
        let visible = changed.filter { $0.kinds.contains(where: shown) }
        return place(visible).count == visible.count
    }

    /// Whether `kind` at `size` (its smallest by default) can join the shown tiles.
    public static func room(_ tiles: [HomeTile], shown: (TileKind) -> Bool, for kind: TileKind, size: TileSize? = nil) -> Bool {
        let visible = (tiles + [HomeTile(kind, size ?? HomeConfig.sizes(kind)[0])]).filter { $0.kinds.contains(where: shown) }
        return place(visible).count == visible.count
    }

    /// A tile's frame from its spot, the columns and the rows.
    public static func rect(
        _ col: Int, _ row: Int, _ s: TileSize, columns: [(x: CGFloat, width: CGFloat)], rows: [(y: CGFloat, height: CGFloat)]
    ) -> CGRect {
        let last = columns[col + s.cols - 1]
        let low = rows[row + s.rows - 1]
        return CGRect(
            x: columns[col].x, y: rows[row].y, width: last.x + last.width - columns[col].x,
            height: low.y + low.height - rows[row].y)
    }

    /// The four columns' places. A big tile filling one half divides the page
    /// as the other tabs do (`GoldenSplit`), the other half taking the big
    /// part: a list or several tiles need the width, a gauge or the day does
    /// not. Two big tiles, or none, keep even columns.
    public static func columns(_ placed: [PlacedTile], width: CGFloat, gap: CGFloat) -> [(x: CGFloat, width: CGFloat)] {
        guard let big = half(placed) else {
            let w = (width - gap * CGFloat(cols - 1)) / CGFloat(cols)
            return (0..<cols).map { (CGFloat($0) * (w + gap), w) }
        }
        let middle = placed.contains { $0.tile.kind == .list } ? NPanel.leadCardGap : gap
        let p = GoldenSplit.parts(width, gap: middle)
        let left = big.col == 0 ? p.small : p.big
        return [(0, left), (left + middle, width - left - middle)].flatMap { half in
            let w = (half.1 - gap) / 2
            return [(x: half.0, width: w), (x: half.0 + w + gap, width: w)]
        }
    }

    /// The two rows' places: golden like the columns when those are, the upper row the taller.
    public static func rows(_ placed: [PlacedTile], height: CGFloat, gap: CGFloat) -> [(y: CGFloat, height: CGFloat)] {
        let even = (height - gap) / 2
        let top = half(placed) == nil ? even : GoldenSplit.parts(height, gap: gap).big
        return [(0, top), (top + gap, height - gap - top)]
    }

    /// The one big tile that fills a half of Home with something else beside it.
    private static func half(_ placed: [PlacedTile]) -> PlacedTile? {
        let halves = placed.filter { $0.tile.size == .big && $0.tile.kind != .list && $0.col % 2 == 0 }
        return placed.count > 1 && halves.count == 1 ? halves[0] : nil
    }

    private static func units(col: Int, row: Int, _ s: TileSize) -> Set<Int> {
        Set((row..<row + s.rows).flatMap { r in (col..<col + s.cols).map { r * cols + $0 } })
    }
}

extension TileKind {
    /// Drawn by this build; notes and disk need data Home does not have yet,
    /// and the old big card is now a stack of day, gauges and music.
    public static let built: [TileKind] = allCases.filter { $0 != .notes && $0 != .disk && $0 != .card }

    public var title: String {
        switch self {
        case .card: return "Big card"
        case .nowPlaying: return "Now playing"
        case .timer: return "Timer"
        case .agents: return "Agents"
        case .body: return "Water and stretch"
        case .notes: return "Notes"
        case .day: return "Day"
        case .usage: return "Usage"
        case .event: return "Next event"
        case .clipboard: return "Clipboard"
        case .notification: return "Notification"
        case .awake: return "Keep awake"
        case .disk: return "Disk"
        case .wellness: return "Screen time"
        case .water: return "Water"
        case .stretch: return "Stretch"
        case .eyeBreak: return "Eye break"
        case .list: return "Overview"
        }
    }

    /// Shown alone, never in a stack (the core's `solo`).
    public var solo: Bool { self == .card || self == .list }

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
        case .wellness: return "figure.mind.and.body"
        case .water: return "drop.fill"
        case .stretch: return "figure.flexibility"
        case .eyeBreak: return "eye"
        case .list: return "list.bullet"
        }
    }

    /// Whether a tile of this kind can draw now: built, its feature on, its data there.
    public func shows(_ vm: ViewModel) -> Bool {
        TileKind.built.contains(self) && needs(vm.settings) == nil
            && (self != .day || vm.day != nil) && (self != .body || vm.body != nil)
            && (self != .wellness || vm.wellness != nil)
            && (self != .water || vm.body?.water != nil) && (self != .stretch || vm.body?.stretch != nil)
    }

    /// The feature to turn on before the tile can show, or nil when it can.
    public func needs(_ s: Settings) -> String? {
        switch self {
        case .nowPlaying: return s.media.enabled ? nil : "Now playing"
        case .event: return s.calendar.enabled ? nil : "Calendar"
        case .day: return s.day.enabled ? nil : "Day progress"
        case .body: return s.body.waterMins > 0 || s.body.stretchMins > 0 ? nil : "Water and stretch"
        case .wellness: return s.wellness.enabled ? nil : "Wellness"
        case .water: return s.body.waterMins > 0 ? nil : "Water"
        case .stretch: return s.body.stretchMins > 0 ? nil : "Stretch"
        case .eyeBreak: return s.peek.eyeBreakMins > 0 ? nil : "Eye break"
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
        guard !onHome(kind) else { return }
        tiles.append(HomeTile(kind, HomeConfig.sizes(kind)[0]))
    }

    /// Whether `kind` is in any tile's stack.
    public func onHome(_ kind: TileKind) -> Bool { tiles.contains { $0.kinds.contains(kind) } }

    /// Moves `kind` one place earlier in tile `i`'s stack; the first shows when Auto is off.
    public mutating func raise(_ i: Int, _ kind: TileKind) {
        guard tiles.indices.contains(i), let at = tiles[i].kinds.firstIndex(of: kind), at > 0 else { return }
        tiles[i].kinds.swapAt(at, at - 1)
    }

    /// Kinds that can join tile `i`'s stack: built, not on Home, offering its size, not solo.
    public func stackable(_ i: Int) -> [TileKind] {
        guard tiles.indices.contains(i), !tiles[i].kind.solo else { return [] }
        return TileKind.built.filter { !$0.solo && !onHome($0) && HomeConfig.sizes($0).contains(tiles[i].size) }
    }

    /// Takes `kind` out of tile `i`'s stack; the last one removes the tile.
    public mutating func unstack(_ i: Int, _ kind: TileKind) {
        guard tiles.indices.contains(i) else { return }
        tiles[i].kinds.removeAll { $0 == kind }
        if tiles[i].kinds.isEmpty { tiles.remove(at: i) } else if tiles[i].kinds.count < 2 { tiles[i].auto = false }
    }
}

/// Edit mode's Layout menu: the Home of before the tiles, the card with
/// small tiles, or whatever the user arranged.
public enum HomeLayout: String, CaseIterable {
    case classic, cards, custom

    public var title: String { rawValue.capitalized }

    /// The tiles a preset puts on Home; Custom has none of its own.
    public var tiles: [HomeTile]? {
        switch self {
        case .classic: return HomeConfig.default.tiles
        case .cards: return HomeConfig.presets[0].tiles
        case .custom: return nil
        }
    }

    public static func of(_ tiles: [HomeTile]) -> HomeLayout {
        allCases.first { $0.tiles == tiles } ?? .custom
    }
}

extension HomeTile {
    /// The sizes every kind of the stack offers, in the first kind's order.
    public var sizes: [TileSize] {
        HomeConfig.sizes(kind).filter { s in kinds.allSatisfy { HomeConfig.sizes($0).contains(s) } }
    }
}

extension HomeGrid {
    /// The sizes tile `index` can take without pushing another off the grid; its own included.
    public static func sizes(_ tiles: [HomeTile], shown: (TileKind) -> Bool, index: Int) -> [TileSize] {
        tiles[index].sizes.filter { $0 == tiles[index].size || fits(tiles, shown: shown, index: index, size: $0) }
    }
}

extension HomeConfig {
    /// Adds `kind` at `size` at the end; a kind shows once.
    public mutating func add(_ kind: TileKind, _ size: TileSize) {
        guard !onHome(kind), HomeConfig.sizes(kind).contains(size) else { return }
        tiles.append(HomeTile(kind, size))
    }

    /// Whether dropping tile `from` onto tile `onto` makes a stack: same
    /// size, neither the list, and every kind offering that size.
    public func stacks(_ from: Int, onto: Int) -> Bool {
        guard tiles.indices.contains(from), tiles.indices.contains(onto), from != onto else { return false }
        let a = tiles[from]
        let b = tiles[onto]
        return a.size == b.size && !a.kind.solo && !b.kind.solo
            && a.kinds.allSatisfy { HomeConfig.sizes($0).contains(b.size) }
    }

    /// A tile dragged onto another: joins its stack (iOS style) when
    /// `stacks` allows, else takes its place in the order.
    public mutating func drop(_ from: Int, onto: Int) {
        guard tiles.indices.contains(from), tiles.indices.contains(onto), from != onto else { return }
        if stacks(from, onto: onto) {
            tiles[onto].kinds += tiles[from].kinds
            tiles.remove(at: from)
        } else {
            tiles.insert(tiles.remove(at: from), at: onto)
        }
    }

    /// Moves `kind` to `to` in tile `i`'s stack (Edit Stack's drag).
    public mutating func reorder(_ i: Int, _ kind: TileKind, to: Int) {
        guard tiles.indices.contains(i), let at = tiles[i].kinds.firstIndex(of: kind) else { return }
        var kinds = tiles[i].kinds
        kinds.remove(at: at)
        kinds.insert(kind, at: min(max(to, 0), kinds.count))
        tiles[i].kinds = kinds
    }
}
