import AppKit
import SwiftUI

// The Utilities tab: an Overview of cards, one per utility, like Wellness';
// a card opens its utility's page, with a sidebar of every page on the left
// (`UtilityPane`: sound, the volume mixer, the startup disk, updates, what can be cleaned,
// Downloads, build folders, listening ports). Swipes and ⌥↑ ⌥↓ (↑ ↓ too)
// step the sidebar's order; Esc goes back to Overview. Homebrew's list opens
// as a page of its own with a back chevron. Shown only while Settings › Utilities › Show Utilities tab is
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
                store: store, audio: model.app?.audio, mixer: model.app?.mixer, brew: model.view?.settings.mac.brew == true,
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
    var mixer: VolumeMixer? = nil
    var brew = false
    var battery = false
    /// nil: build folders are off. Empty: no folder chosen yet.
    var buildRoot: String? = nil
    var sessions: [String] = []
    var chooseRoot: () -> Void = {}
    @Binding var page: MacPage
    /// The page shown, among `panes`.
    var pane: UtilityPane = .overview
    var panes: [UtilityPane] = UtilityPane.allCases
    /// The panel, for the sidebar's clicks and the slide; nil draws without (tests).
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

    // MARK: Pages

    /// Overview alone, or the sidebar beside one utility.
    @ViewBuilder private func paned(_ shown: UtilityPane) -> some View {
        if shown == .overview {
            overview.transition(.offset(y: -Self.slide).combined(with: .opacity))
        } else {
            HStack(spacing: 0) {
                sidebar(shown).frame(width: NPanel.topicListWidth)
                Rectangle().fill(NT.hairline).frame(width: 1).accessibilityHidden(true)
                detail(shown).padding(.leading, NSpace.l)
            }
            .transition(.offset(y: Self.slide).combined(with: .opacity))
        }
    }

    /// How far Overview and the pages travel as they swap, as in Wellness.
    private static let slide: CGFloat = 40

    @ViewBuilder private func detail(_ shown: UtilityPane) -> some View {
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
        } else {
            page
        }
    }

    private func go(_ to: UtilityPane) {
        guard let rail else { return }
        let from = UtilityPane.current(pane, in: panes)
        let forward = (panes.firstIndex(of: to) ?? 0) > (panes.firstIndex(of: from) ?? 0)
        if from == .overview || to == .overview {
            withAnimation(NMotion.base) { rail.utilityPane = to }
        } else {
            rail.showPane(forward: forward) { rail.utilityPane = to }
        }
    }

    private func sidebar(_ on: UtilityPane) -> some View {
        ScrollViewReader { proxy in
            NotchScroll {
                VStack(alignment: .leading, spacing: NSpace.xxs) {
                    ForEach(panes, id: \.self) { p in
                        SidebarRow(
                            title: UtilityPane.title(p), on: p == on,
                            icon: Image(systemName: p == .overview ? "arrow.up" : p.symbol).glyph(
                                p == .overview ? NGlyph.tiny : NGlyph.small)
                        ) { go(p) }
                        .id(p)
                    }
                }
            }
            .onAppear { proxy.scrollTo(on) }
            .onChange(of: on) { _, p in proxy.scrollTo(p) }
        }
        .frame(minHeight: 0, maxHeight: .infinity, alignment: .top)
        .clipped()
        .onGeometryChange(for: CGRect.self) {
            $0.frame(in: .global)
        } action: {
            rail?.utilitySidebarFrame = $0
        }
        .padding(.trailing, NSpace.s)
    }

    // MARK: Overview

    /// A card per utility, four to a row (`NPanel.smallCardWidth`), two rows.
    private var overview: some View {
        let cards = panes.filter { $0 != .overview }
        return VStack(spacing: NPanel.leadCardGap) {
            ForEach(0..<2, id: \.self) { r in
                HStack(spacing: NPanel.leadCardGap) {
                    ForEach(Array(cards.dropFirst(r * 4).prefix(4)), id: \.self) { card($0) }
                    // Keep the width of the cards in a short last row.
                    ForEach(0..<max(0, 4 - cards.dropFirst(r * 4).prefix(4).count), id: \.self) { _ in
                        Color.clear.frame(maxWidth: .infinity)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .task { await store.readPorts() }
    }

    @ViewBuilder func card(_ p: UtilityPane) -> some View {
        if p == .mixer, let mixer {
            // Its own view, so the card follows the mixer; it listens while shown.
            MixerSummary(mixer: mixer) { cardBody(p, $0, $1) }
        } else {
            let (value, line) = summary(p)
            cardBody(p, value, line)
        }
    }

    private func cardBody(_ p: UtilityPane, _ value: String, _ line: String) -> some View {
        Button {
            go(p)
        } label: {
            VStack(alignment: .leading, spacing: NSpace.xxs) {
                HStack(spacing: NSpace.xs) {
                    Image(systemName: p.symbol).glyph(NGlyph.small).accessibilityHidden(true)
                    Text(verbatim: UtilityPane.title(p)).nfont(.bodyMedium).lineLimit(1).minimumScaleFactor(0.85)
                }
                .foregroundStyle(NT.text2)
                Spacer(minLength: 0)
                Text(verbatim: value).nfont(.display).foregroundStyle(NT.text1).monospacedDigit()
                    .lineLimit(1).minimumScaleFactor(0.6)
                Text(verbatim: line).nfont(.caption).foregroundStyle(NT.text3).lineLimit(1).truncationMode(.middle)
            }
            .padding(NSpace.l)
            .wellnessCard()
        }
        .buttonStyle(CardPress())
        .keyFocus(RoundedRectangle(cornerRadius: NT.radiusContainer, style: .continuous)) { go(p) }
        .accessibilityElement(children: .combine)
    }

    /// A card's big figure and the line under it.
    func summary(_ p: UtilityPane) -> (String, String) {
        let dash = "\u{2013}"
        switch p {
        case .overview: return ("", "")
        case .mixer: return mixer?.summary ?? (dash, "Not available")
        case .audio:
            return (audio.flatMap { $0.name($0.output) }.map(MacText.visible) ?? dash, "Output")
        case .disk:
            guard let d = store.disk else { return (store.measuring ? "\u{2026}" : dash, "free") }
            return (MacText.bytes(d.free), "free of \(MacText.bytes(d.total))")
        case .updates:
            switch store.update {
            case .unknown, .checking: return ("\u{2026}", "Checking")
            case .upToDate: return ("0", "Up to date")
            case .available(let t): return ("\(t.count)", t.first ?? "")
            case .failed: return (dash, "Could not check")
            }
        case .clean:
            if spots.isEmpty { return (store.measuring ? "\u{2026}" : "0 B", store.measuring ? "Measuring" : "Nothing to clean") }
            return (MacText.bytes(cleanableTotal), "in \(spots.count) \(spots.count == 1 ? "place" : "places")")
        case .downloads:
            let n = store.bigFiles.count
            if n == 0 { return (store.measuring ? "\u{2026}" : "0", "over \(MacText.bytes(MacText.bigFileMin))") }
            return ("\(n)", MacText.bytes(store.bigFiles.reduce(0) { $0 + $1.bytes }))
        case .builds:
            if (buildRoot ?? "").isEmpty { return (dash, "No folder chosen") }
            if store.builds.isEmpty { return (store.findingBuilds ? "\u{2026}" : "0 B", store.findingBuilds ? "Looking" : "None found") }
            return (
                MacText.bytes(store.builds.reduce(0) { $0 + $1.bytes }),
                "in \(store.builds.count) \(store.builds.count == 1 ? "folder" : "folders")"
            )
        case .ports:
            switch store.ports {
            case .unknown: return ("\u{2026}", "Reading")
            case .failed: return (dash, "Could not read")
            case .listed(let l):
                let open = l.filter { !$0.local }.count
                return ("\(l.count)", open == 0 ? "this Mac only" : "\(open) on the network")
            }
        }
    }

    /// One utility, filling the pane.
    @ViewBuilder func utility(_ p: UtilityPane) -> some View {
        switch p {
        case .overview: overview
        case .ports: subpage("Listening ports", total: nil, back: false, accessory: portsRefresh) { portRows }
        case .audio:
            if let audio { tile("speaker.wave.2", "Sound", height: .infinity) { AudioRows(devices: audio) } }
        case .mixer:
            if let mixer {
                subpage("Volume mixer", total: nil, back: false) { MixerRows(mixer: mixer, selected: rail?.listSelection) }
            }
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
                Spinner(size: .mini)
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
            figure(
                updateLine, store.update == .checking || store.update == .failed ? nil : store.checkedAt,
                loading: [.unknown, .checking].contains(store.update))
            if store.update == .failed {
                TextPill(title: "Try again", height: NControl.small) { Task { await store.checkUpdates() } }
            } else {
                TextPill(title: "Software Update", height: NControl.small) { NSWorkspace.shared.open(MacText.softwareUpdateURL) }
            }
        }
    }

    private var brewTile: some View {
        tile("mug", "Homebrew", height: .infinity) {
            figure(brewLine, store.brew == .checking ? nil : store.brewCheckedAt, loading: store.brew == .checking)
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
    private func figure(_ text: String, _ at: Date?, loading: Bool = false) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: NSpace.s) {
            if loading { Spinner(size: .mini) }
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
        subpage(title, total: total, back: back, accessory: EmptyView(), rows: rows)
    }

    private func subpage<A: View, C: View>(
        _ title: String, total: Int64?, back: Bool = true, accessory: A, @ViewBuilder rows: () -> C
    ) -> some View {
        VStack(alignment: .leading, spacing: NSpace.m) {
            HStack(spacing: NSpace.xs) {
                if back { BackButton(label: "Back to Utilities") { page = .main } }
                Text(verbatim: title).nfont(.title).foregroundStyle(NT.text1).lineLimit(1)
                Spacer(minLength: NSpace.m)
                if let total, total > 0 {
                    Text(verbatim: MacText.bytes(total)).nfont(.caption).monospacedDigit().foregroundStyle(NT.text2)
                }
                accessory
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
            if store.findingBuilds { Spinner(size: .mini) }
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
            if store.brew == .checking { Spinner(size: .mini) }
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

    @ViewBuilder private var portsRefresh: some View {
        if store.readingPorts {
            Spinner(size: .mini)
        } else {
            IconButton(symbol: "arrow.clockwise", label: "Refresh", size: NGlyph.small, frame: 18) {
                Task { await store.readPorts() }
            }
        }
    }

    /// Read when shown and on Refresh (at most every `PortsText.minSecs`); never killed from here.
    @ViewBuilder private var portRows: some View {
        Group {
            switch store.ports {
            case .unknown: note("Reading\u{2026}")
            case .failed: note("Could not read the ports. Try Refresh.")
            case .listed(let l) where l.isEmpty: note("Nothing of yours is listening.")
            case .listed(let l):
                ForEach(l) { port in
                    if port != l.first { Hairline() }
                    row(port.name, port.local ? "This Mac only" : "Open to the network", nil) {
                        Text(verbatim: "pid \(port.pid)").nfont(.caption).monospacedDigit().foregroundStyle(NT.text3)
                        Text(verbatim: ":\(port.port)").nfont(.bodyMedium).monospacedDigit().foregroundStyle(NT.text1)
                    }
                }
            }
        }
        .task { await store.readPorts() }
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

/// The mixer card's figure and line, kept up to date, listening while shown.
private struct MixerSummary<Label: View>: View {
    @ObservedObject var mixer: VolumeMixer
    let label: (String, String) -> Label

    var body: some View {
        let (value, line) = mixer.summary
        label(value, line)
            .onAppear { mixer.show() }
            .onDisappear { mixer.hide() }
    }
}
