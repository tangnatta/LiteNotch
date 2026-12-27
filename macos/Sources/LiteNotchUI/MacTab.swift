import AppKit
import SwiftUI

// The Utilities tab: one utility per sub-page (`UtilityPane`: sound, the
// startup disk, updates, what can be cleaned, Downloads, build folders),
// stepped up and down like Timer's panes; Homebrew's list opens as a page
// of its own with a back chevron. Shown only while Settings › Utilities › Show Utilities tab is
// on (`mac.enabled`; the code keeps the old "Mac" names, saved files too).

struct MacTab: View {
    @ObservedObject var model: PanelState

    var body: some View {
        if model.view?.settings.mac.enabled != true {
            OffState(
                symbol: "internaldrive", title: "Utilities is off", hint: "Turn it on for sound devices, free space, caches and updates."
            ) {
                guard var s = model.view?.settings else { return }
                s.mac.enabled = true
                model.send(.setSettings(s))
            }
        } else if let store = model.app?.mac {
            MacPane(
                store: store, audio: model.app?.audio, brew: model.view?.settings.mac.brew == true,
                battery: model.view?.settings.mac.batteryHealth == true,
                buildRoot: model.view?.settings.mac.buildFolders == true ? model.view?.settings.mac.buildRoot : nil,
                sessions: (model.view?.agents.sessions ?? []).filter { $0.status != .ended }.map(\.cwd),
                chooseRoot: {
                    Self.chooseBuildRoot { path in
                        guard var s = model.view?.settings else { return }
                        s.mac.buildRoot = path
                        model.send(.setSettings(s))
                    }
                }, page: $model.macPage, pane: model.utilityPane, panes: model.utilityPanes, rail: model)
        } else {
            EmptyState(symbol: "internaldrive", title: "Not available", hint: "")
        }
    }

    /// Also used by Settings › Utilities.
    static func chooseBuildRoot(_ picked: @escaping (String) -> Void) {
        let open = NSOpenPanel()
        open.canChooseDirectories = true
        open.canChooseFiles = false
        open.prompt = "Choose"
        open.message = "Choose the folder your projects are in."
        // There is no Dock icon, so the app must come forward for its own dialog.
        NSApp.activate(ignoringOtherApps: true)
        open.begin { answer in
            guard answer == .OK, let url = open.url else { return }
            picked(url.path)
        }
    }
}

/// A page of the Utilities tab: the panes, or Homebrew's list.
public enum MacPage: Equatable {
    case main, brew
}

struct MacPane: View {
    @Environment(\.clock) private var clock
    @ObservedObject var store: MacStore
    var audio: AudioDevices? = nil
    var brew = false
    var battery = false
    /// nil: build folders are off. Empty: no folder chosen yet.
    var buildRoot: String? = nil
    var sessions: [String] = []
    var chooseRoot: () -> Void = {}
    @Binding var page: MacPage
    /// The utility shown on the main page, among `panes`.
    var pane: UtilityPane = .disk
    var panes: [UtilityPane] = UtilityPane.allCases
    /// The panel, for the pane dots and the slide; nil draws the pane alone (tests).
    var rail: PanelState? = nil
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// A list row's height.
    static let stripHeight: CGFloat = 36

    var body: some View {
        Group {
            switch page {
            case .main: paned(UtilityPane.current(pane, in: panes))
            case .brew: subpage("Homebrew", total: nil) { homebrew }
            }
        }
        .task(id: buildRoot) { await store.refresh(brew: brew, battery: battery, builds: buildRoot ?? "") }
    }

    private var spots: [CacheSpot] { CacheSpot.all.filter { (store.sizes[$0.id] ?? 0) > 0 } }
    private var cleanableTotal: Int64 { spots.reduce(0) { $0 + (store.sizes[$1.id] ?? 0) } }

    // MARK: Panes

    /// The shown utility, with the pane dots and the slide when in the panel.
    @ViewBuilder private func paned(_ shown: UtilityPane) -> some View {
        let page = VStack(alignment: .leading, spacing: NSpace.s) {
            utility(shown).frame(maxHeight: .infinity)
            if let p = store.problem {
                Text(verbatim: p).nfont(.caption).foregroundStyle(NT.deny).lineLimit(2)
            }
        }
        .id(shown)
        if let rail {
            page.paneSlide(rail, reduceMotion: reduceMotion)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                .clipped()
                .modifier(
                    PaneRail(shown: shown, name: UtilityPane.title, model: rail, pages: panes) { to in
                        rail.showPane(forward: (panes.firstIndex(of: to) ?? 0) > (panes.firstIndex(of: shown) ?? 0)) {
                            rail.utilityPane = to
                        }
                    })
        } else {
            page
        }
    }

    /// One utility, filling the pane.
    @ViewBuilder func utility(_ p: UtilityPane) -> some View {
        switch p {
        case .audio:
            if let audio { tile("speaker.wave.2", "Sound", height: .infinity) { AudioRows(devices: audio) } }
        case .disk: diskTile
        case .updates:
            VStack(spacing: NSpace.m) {
                updatesTile
                if brew && store.brew != .absent { brewTile }
            }
        case .clean: subpage("Can be cleaned", total: cleanableTotal, back: false) { cleanable }
        case .downloads:
            subpage("Large files in Downloads", total: store.bigFiles.reduce(0) { $0 + $1.bytes }, back: false) { downloads }
        case .builds:
            subpage("Build folders", total: store.builds.reduce(0) { $0 + $1.bytes }, back: false) { buildFolders(buildRoot ?? "") }
        }
    }

    private var diskTile: some View {
        tile("internaldrive", "Startup disk", height: .infinity) {
            if !store.measuring && store.update != .checking {
                IconButton(symbol: "arrow.clockwise", label: "Refresh", size: NGlyph.small, frame: 18) {
                    Task { await store.refresh(force: true, brew: brew, battery: battery, builds: buildRoot ?? "") }
                }
            } else {
                ProgressView().controlSize(.mini)
            }
        } content: {
            VStack(alignment: .leading, spacing: NSpace.xs) {
                HStack(alignment: .firstTextBaseline, spacing: NSpace.s) {
                    Text(verbatim: store.disk.map { "\(MacText.bytes($0.free)) free" } ?? "\u{2013}").nfont(.title).monospacedDigit()
                        .foregroundStyle(NT.text1)
                    if let d = store.disk {
                        Text(verbatim: "of \(MacText.bytes(d.total))").nfont(.caption).monospacedDigit().foregroundStyle(NT.text2)
                    }
                }
                if let d = store.disk, d.total > 0 {
                    ProgressBar(value: 1 - Double(d.free) / Double(d.total), tint: d.free < d.total / 10 ? NT.accentText : NT.text1)
                }
                if battery, let b = store.battery {
                    Text(verbatim: MacText.battery(b)).nfont(.caption).monospacedDigit().foregroundStyle(NT.text2).lineLimit(1)
                }
            }
            .accessibilityElement(children: .combine)
        }
    }

    private var updatesTile: some View {
        tile("arrow.down.circle", "macOS updates", height: .infinity) {
            figure(updateLine, store.update == .checking || store.update == .failed ? nil : store.checkedAt)
            if store.update == .failed {
                TextPill(title: "Try again", height: NControl.small) { Task { await store.checkUpdates() } }
            } else {
                TextPill(title: "Software Update", height: NControl.small) { NSWorkspace.shared.open(MacText.softwareUpdateURL) }
            }
        }
    }

    private var brewTile: some View {
        tile("mug", "Homebrew", height: .infinity) {
            figure(brewLine, store.brew == .checking ? nil : store.brewCheckedAt)
            if case .outdated(let p) = store.brew, !p.isEmpty {
                TextPill(title: "Review", height: NControl.small) { page = .brew }
            }
        }
    }

    private var updateLine: String {
        switch store.update {
        case .unknown, .checking: return "Checking\u{2026}"
        case .upToDate: return "Up to date"
        case .available(let t): return t.joined(separator: ", ")
        case .failed: return "Could not check"
        }
    }

    private var brewLine: String {
        switch store.brew {
        case .absent: return ""
        case .checking: return "Checking\u{2026}"
        case .failed: return "Could not check"
        case .outdated(let p): return p.isEmpty ? "Up to date" : "\(p.count) \(p.count == 1 ? "upgrade" : "upgrades")"
        }
    }

    /// A tile's main line and, when known, when it was read.
    private func figure(_ text: String, _ at: Date?) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: NSpace.s) {
            Text(verbatim: text).nfont(.emphasis).foregroundStyle(NT.text1).lineLimit(1)
            if let at {
                Text(verbatim: MacText.checked(at, now: Date(ms: clock.ms()))).nfont(.caption).foregroundStyle(NT.text2).lineLimit(1)
            }
        }
    }

    private func tile<C: View>(_ symbol: String, _ title: String, height: CGFloat, @ViewBuilder content: () -> C) -> some View {
        tile(symbol, title, height: height, accessory: { EmptyView() }, content: content)
    }

    /// A tile: icon and name on top (something on the right), then its content.
    private func tile<A: View, C: View>(
        _ symbol: String, _ title: String, height: CGFloat, @ViewBuilder accessory: () -> A, @ViewBuilder content: () -> C
    ) -> some View {
        VStack(alignment: .leading, spacing: NSpace.xs) {
            HStack(spacing: NSpace.s) {
                Image(systemName: symbol).glyph(NGlyph.small).foregroundStyle(NT.text2)
                Text(verbatim: title).nfont(.bodyMedium).foregroundStyle(NT.text2).lineLimit(1)
                Spacer(minLength: 0)
                accessory()
            }
            .frame(height: 18)
            Spacer(minLength: 0)
            content()
        }
        .padding(.horizontal, NSpace.l).padding(.vertical, NSpace.m)
        .frame(maxWidth: .infinity, minHeight: height.isFinite ? height : 0, maxHeight: height, alignment: .topLeading)
        .tileBackground(squircle(NB.radiusTile))
    }

    // MARK: Pages

    /// A list page: back chevron and title, the total on the right, rows on one tile.
    /// `back`: a page opened from a pane (Homebrew), not a pane itself.
    private func subpage<C: View>(_ title: String, total: Int64?, back: Bool = true, @ViewBuilder rows: () -> C) -> some View {
        VStack(alignment: .leading, spacing: NSpace.m) {
            HStack(spacing: NSpace.xs) {
                if back { BackButton(label: "Back to Utilities") { page = .main } }
                Text(verbatim: title).nfont(.title).foregroundStyle(NT.text1).lineLimit(1)
                Spacer(minLength: NSpace.m)
                if let total, total > 0 {
                    Text(verbatim: MacText.bytes(total)).nfont(.caption).monospacedDigit().foregroundStyle(NT.text2)
                }
            }
            .frame(height: NControl.regular)
            NotchScroll {
                VStack(alignment: .leading, spacing: 0) { rows() }
                    .padding(.horizontal, NSpace.l)
                    .tileBackground(squircle(NB.radiusTile))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    @ViewBuilder private var cleanable: some View {
        ForEach(spots) { spot in
            let size = store.sizes[spot.id] ?? 0
            row(spot.title, spot.hint, size) {
                if let why = store.blocked(spot) {
                    Text(verbatim: why).nfont(.caption).foregroundStyle(NT.text3)
                } else {
                    ConfirmPill(
                        title: "Move to Trash", question: "Move \(MacText.bytes(size))?",
                        help: "Moves \(spot.title.lowercased()) to the Trash; you can put it back from there.",
                        height: NControl.small
                    ) { Task { await store.clean(spot) } }
                }
            }
            Hairline()
        }
        row("Trash", "Finder empties it and asks first.", nil) {
            TextPill(title: "Open Trash", height: NControl.small) {
                NSWorkspace.shared.open(FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".Trash"))
            }
        }
    }

    @ViewBuilder private var downloads: some View {
        if store.bigFiles.isEmpty {
            row(store.measuring ? "Looking\u{2026}" : "Nothing over \(MacText.bytes(MacText.bigFileMin)).", nil, nil) {}
        }
        ForEach(store.bigFiles) { f in
            row(MacText.name(f.url), nil, f.bytes) {
                TextPill(title: "Show", height: NControl.small) { NSWorkspace.shared.activateFileViewerSelecting([f.url]) }
                ConfirmPill(
                    title: "Move to Trash", question: "Move \(MacText.bytes(f.bytes))?",
                    help: "Moves it to the Trash; you can put it back from there.", height: NControl.small
                ) { Task { await store.trash(f) } }
            }
            if f != store.bigFiles.last { Hairline() }
        }
    }

    @ViewBuilder private func buildFolders(_ root: String) -> some View {
        row(
            root.isEmpty ? "No folder chosen" : MacText.visible((root as NSString).abbreviatingWithTildeInPath), "Where your projects are",
            nil
        ) {
            if store.findingBuilds { ProgressView().controlSize(.mini) }
            TextPill(title: "Choose folder", height: NControl.small) { chooseRoot() }
        }
        if !root.isEmpty {
            if store.builds.isEmpty { Hairline(); note(store.findingBuilds ? "Looking\u{2026}" : "No build folders found.") }
            ForEach(store.builds) { f in
                Hairline()
                row("\(MacText.name(f.url.deletingLastPathComponent()))/\(MacText.name(f.url))", nil, f.bytes) {
                    TextPill(title: "Show", height: NControl.small) { NSWorkspace.shared.activateFileViewerSelecting([f.url]) }
                    if let why = store.blocked(f, sessions: sessions) {
                        Text(verbatim: why).nfont(.caption).foregroundStyle(NT.text3)
                    } else {
                        ConfirmPill(
                            title: "Move to Trash", question: "Move \(MacText.bytes(f.bytes))?",
                            help: "Moves it to the Trash; the next build makes it again.", height: NControl.small
                        ) { Task { await store.trashBuild(f, sessions: sessions) } }
                    }
                }
            }
        }
    }

    @ViewBuilder private var homebrew: some View {
        row(brewLine, store.brewCheckedAt.map { "Checked \(MacText.checked($0, now: Date(ms: clock.ms())))" }, nil) {
            if case .outdated(let p) = store.brew, !p.isEmpty {
                TextPill(title: "Copy command", height: NControl.small) {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(MacText.brewUpgradeCommand, forType: .string)
                }
                .help("Copies \u{201C}\(MacText.brewUpgradeCommand)\u{201D} to run in a terminal.")
            }
        }
        if case .outdated(let p) = store.brew {
            ForEach(p.prefix(MacText.brewRows)) { pkg in
                Hairline()
                row(pkg.name, nil, nil) {
                    Text(verbatim: "\(pkg.installed) \u{2192} \(pkg.current)").nfont(.caption).monospacedDigit()
                        .foregroundStyle(NT.text2).lineLimit(1)
                }
            }
            if p.count > MacText.brewRows { Hairline(); note("And \(p.count - MacText.brewRows) more.") }
        }
    }

    private func note(_ text: String) -> some View {
        Text(verbatim: text).nfont(.caption).foregroundStyle(NT.text3)
            .frame(maxWidth: .infinity, minHeight: Self.stripHeight, alignment: .leading)
    }

    /// A list row, 36 pt: name over a hint, the size right-aligned, its buttons.
    private func row<B: View>(_ title: String, _ hint: String?, _ bytes: Int64?, @ViewBuilder buttons: () -> B) -> some View {
        HStack(spacing: NSpace.m) {
            VStack(alignment: .leading, spacing: 0) {
                VText(title).nfont(.body).foregroundStyle(NT.text1).lineLimit(1).truncationMode(.middle)
                if let hint { Text(verbatim: hint).nfont(.caption).foregroundStyle(NT.text3).lineLimit(1) }
            }
            Spacer(minLength: NSpace.m)
            if let bytes {
                Text(verbatim: MacText.bytes(bytes)).nfont(.bodyMedium).monospacedDigit().foregroundStyle(NT.text1)
            }
            buttons()
        }
        .frame(minHeight: Self.stripHeight)
        .accessibilityElement(children: .contain)
    }
}
