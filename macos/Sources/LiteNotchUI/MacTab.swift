import AppKit
import SwiftUI

// The Utilities tab (template 2, a list): sound devices, the startup disk
// and macOS updates on top, then what can be cleaned and the large files in
// Downloads. Shown only while Settings › Utilities › Show Utilities tab is
// on (`mac.enabled`; the code keeps the old "Mac" names, saved files too).

struct MacTab: View {
    @ObservedObject var model: PanelState

    var body: some View {
        if model.view?.settings.mac.enabled != true {
            EmptyState(
                symbol: "internaldrive", title: "Utilities is off", hint: "Turn it on for sound devices, free space, caches and updates."
            ) {
                TextPill(title: "Turn on", tint: NT.onAccent, background: NT.accent, weight: .semibold) {
                    guard var s = model.view?.settings else { return }
                    s.mac.enabled = true
                    model.send(.setSettings(s))
                }
            }
        } else if let store = model.app?.mac {
            MacPane(
                store: store, audio: model.app?.audio, brew: model.view?.settings.mac.brew == true,
                battery: model.view?.settings.mac.batteryHealth == true,
                buildRoot: model.view?.settings.mac.buildFolders == true ? model.view?.settings.mac.buildRoot : nil,
                sessions: (model.view?.agents.sessions ?? []).filter { $0.status != .ended }.map(\.cwd),
                chooseRoot: { chooseBuildRoot() })
        } else {
            EmptyState(symbol: "internaldrive", title: "Not available", hint: "")
        }
    }

    private func chooseBuildRoot() {
        let open = NSOpenPanel()
        open.canChooseDirectories = true
        open.canChooseFiles = false
        open.prompt = "Choose"
        open.message = "Choose the folder your projects are in."
        // There is no Dock icon, so the app must come forward for its own dialog.
        NSApp.activate(ignoringOtherApps: true)
        open.begin { answer in
            guard answer == .OK, let url = open.url, var s = model.view?.settings else { return }
            s.mac.buildRoot = url.path
            model.send(.setSettings(s))
        }
    }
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

    var body: some View {
        NotchScroll {
            VStack(alignment: .leading, spacing: NSpace.m) {
                if let audio {
                    AudioGroup(devices: audio)
                    Hairline()
                }
                header
                list
            }
        }
        .task(id: buildRoot) { await store.refresh(brew: brew, battery: battery, builds: buildRoot ?? "") }
    }

    var list: some View {
        VStack(alignment: .leading, spacing: NSpace.m) {
            if let p = store.problem {
                Text(verbatim: p).nfont(.caption).foregroundStyle(NT.deny).fixedSize(horizontal: false, vertical: true)
            }
            cleanable
            downloads
            if let buildRoot { buildFolders(buildRoot) }
            if brew { homebrew }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }

    // MARK: Disk and updates

    /// Two rows: the disk, then macOS updates.
    private var header: some View {
        VStack(alignment: .leading, spacing: NSpace.m) {
            VStack(alignment: .leading, spacing: NSpace.xxs) {
                HStack(spacing: NSpace.s) {
                    Text(verbatim: "Startup disk").nfont(.emphasis).foregroundStyle(NT.text1)
                    Spacer(minLength: NSpace.s)
                    Text(verbatim: store.disk.map(MacText.free) ?? "\u{2013}").nfont(.caption).monospacedDigit()
                        .foregroundStyle(NT.text2)
                }
                if let d = store.disk, d.total > 0 {
                    ProgressBar(value: 1 - Double(d.free) / Double(d.total), tint: d.free < d.total / 10 ? NT.accent : NT.text1)
                }
                if battery, let b = store.battery {
                    Text(verbatim: MacText.battery(b)).nfont(.caption).monospacedDigit().foregroundStyle(NT.text2).lineLimit(1)
                }
            }
            .accessibilityElement(children: .combine)
            HStack(spacing: NSpace.s) {
                VStack(alignment: .leading, spacing: NSpace.xxs) {
                    Text(verbatim: updateLine).nfont(.caption).foregroundStyle(NT.text2).lineLimit(2)
                    if let at = store.checkedAt, store.update != .checking, store.update != .failed {
                        Text(verbatim: MacText.checked(at, now: Date(ms: clock.ms()))).nfont(.caption).foregroundStyle(NT.text3).lineLimit(
                            1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if !store.measuring && store.update != .checking {
                    if store.update == .failed {
                        TextPill(title: "Try again", height: NControl.small) { Task { await store.checkUpdates() } }
                    } else {
                        IconButton(symbol: "arrow.clockwise", label: "Refresh", size: NGlyph.small) {
                            Task { await store.refresh(force: true, brew: brew, battery: battery, builds: buildRoot ?? "") }
                        }
                    }
                }
                TextPill(title: "Software Update", height: NControl.small) {
                    NSWorkspace.shared.open(MacText.softwareUpdateURL)
                }
            }
        }
    }

    private var updateLine: String {
        switch store.update {
        case .unknown, .checking: return "Checking for macOS updates\u{2026}"
        case .upToDate: return "macOS is up to date"
        case .available(let t): return "Update: \(t.joined(separator: ", "))"
        case .failed: return "Could not check for updates"
        }
    }

    // MARK: Caches

    @ViewBuilder private var cleanable: some View {
        VStack(alignment: .leading, spacing: NSpace.s) {
            HStack {
                SectionLabel(text: "Can be cleaned")
                if store.measuring { ProgressView().controlSize(.mini) }
            }
            ForEach(CacheSpot.all.filter { (store.sizes[$0.id] ?? 0) > 0 }) { spot in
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
            }
            row("Trash", "Finder empties it and asks first.", nil) {
                TextPill(title: "Open Trash", height: NControl.small) {
                    NSWorkspace.shared.open(FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".Trash"))
                }
            }
        }
    }

    // MARK: Downloads

    @ViewBuilder private var downloads: some View {
        VStack(alignment: .leading, spacing: NSpace.s) {
            SectionLabel(text: "Large files in Downloads")
            if store.bigFiles.isEmpty {
                Text(verbatim: store.measuring ? "Looking\u{2026}" : "Nothing over \(MacText.bytes(MacText.bigFileMin)).")
                    .nfont(.caption).foregroundStyle(NT.text3)
            }
            ForEach(store.bigFiles) { f in
                row(MacText.name(f.url), nil, f.bytes) {
                    TextPill(title: "Show", height: NControl.small) {
                        NSWorkspace.shared.activateFileViewerSelecting([f.url])
                    }
                    ConfirmPill(
                        title: "Move to Trash", question: "Move \(MacText.bytes(f.bytes))?",
                        help: "Moves it to the Trash; you can put it back from there.", height: NControl.small
                    ) { Task { await store.trash(f) } }
                }
            }
        }
    }

    // MARK: Build folders

    @ViewBuilder private func buildFolders(_ root: String) -> some View {
        VStack(alignment: .leading, spacing: NSpace.s) {
            HStack(spacing: NSpace.m) {
                SectionLabel(text: "Build folders")
                if store.findingBuilds { ProgressView().controlSize(.mini) }
                Spacer(minLength: NSpace.m)
                if !root.isEmpty {
                    Text(verbatim: MacText.visible((root as NSString).abbreviatingWithTildeInPath)).nfont(.caption)
                        .foregroundStyle(NT.text3).lineLimit(1).truncationMode(.head)
                }
                TextPill(title: "Choose folder", height: NControl.small) { chooseRoot() }
            }
            if root.isEmpty {
                note("Choose the folder your projects are in.")
            } else if store.builds.isEmpty {
                note(store.findingBuilds ? "Looking\u{2026}" : "No build folders found.")
            }
            if !root.isEmpty {
                ForEach(store.builds) { f in
                    row("\(MacText.name(f.url.deletingLastPathComponent()))/\(MacText.name(f.url))", nil, f.bytes) {
                        TextPill(title: "Show", height: NControl.small) {
                            NSWorkspace.shared.activateFileViewerSelecting([f.url])
                        }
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
    }

    // MARK: Homebrew

    @ViewBuilder private var homebrew: some View {
        if store.brew != .absent {
            VStack(alignment: .leading, spacing: NSpace.s) {
                HStack(spacing: NSpace.m) {
                    SectionLabel(text: "Homebrew")
                    if store.brew == .checking { ProgressView().controlSize(.mini) }
                    Spacer(minLength: NSpace.m)
                    if let at = store.brewCheckedAt, store.brew != .checking {
                        Text(verbatim: MacText.checked(at, now: Date(ms: clock.ms()))).nfont(.caption).foregroundStyle(NT.text3)
                    }
                    if case .outdated(let p) = store.brew, !p.isEmpty {
                        TextPill(title: "Copy", height: NControl.small) {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(MacText.brewUpgradeCommand, forType: .string)
                        }
                        .help("Copies \u{201C}\(MacText.brewUpgradeCommand)\u{201D} to run in a terminal.")
                    }
                }
                switch store.brew {
                case .absent: EmptyView()
                case .checking: note("Checking Homebrew\u{2026}")
                case .failed: note("Could not check Homebrew.")
                case .outdated(let p):
                    if p.isEmpty { note("Nothing to upgrade.") }
                    ForEach(p.prefix(MacText.brewRows)) { brewRow($0) }
                    if p.count > MacText.brewRows { note("And \(p.count - MacText.brewRows) more.") }
                }
            }
        }
    }

    private func note(_ text: String) -> some View {
        Text(verbatim: text).nfont(.caption).foregroundStyle(NT.text3)
    }

    private func brewRow(_ p: BrewPackage) -> some View {
        HStack(spacing: NSpace.m) {
            Text(verbatim: p.name).nfont(.body).foregroundStyle(NT.text1).lineLimit(1).truncationMode(.middle)
            Spacer(minLength: NSpace.m)
            Text(verbatim: "\(p.installed) \u{2192} \(p.current)").nfont(.caption).monospacedDigit().foregroundStyle(NT.text2)
                .lineLimit(1)
        }
        .accessibilityElement(children: .combine)
    }

    private func row<B: View>(_ title: String, _ hint: String?, _ bytes: Int64?, @ViewBuilder buttons: () -> B)
        -> some View
    {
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
        .accessibilityElement(children: .contain)
    }
}
