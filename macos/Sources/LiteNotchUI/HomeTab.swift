import SwiftUI

/// At-a-glance dashboard: now playing on the left, then timer, agents and
/// inbox. Every block opens its tab; nothing else lives here.
struct HomeTab: View {
    let vm: ViewModel
    @ObservedObject var model: PanelState
    @Environment(\.clock) private var clock
    @Environment(\.isSnapshot) private var snapshot

    private var icons: DayIcons { vm.settings.day.icons }

    var body: some View {
        if model.welcome {
            WelcomeCard(hasNotch: model.hasNotch, shortcut: WelcomeCard.shortcut(vm.settings.general)) {
                model.app?.dismissWelcome()
            }
        } else {
            dashboard
        }
    }

    private var dashboard: some View {
        Group {
            if model.homeCatalogue {
                HomeCatalogue(vm: vm, model: model, shown: shown) { k, size in
                    AnyView(tile(k, size).environment(\.homeTileSize, size).allowsHitTesting(false))
                }
            } else if let k = model.homeStackEdit, let i = vm.settings.home.tiles.firstIndex(where: { $0.kind == k }) {
                StackEditor(tiles: vm.settings.home.tiles, index: i, model: model)
            } else {
                grid
            }
        }
        // An empty Home has nothing to right-click without this.
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(Rectangle())
        .contextMenu {
            Button("Edit Home") { model.editHome() }
        }
    }

    /// Whether a tile of `kind` can draw now: built, its feature on, its data there.
    private func shown(_ kind: TileKind) -> Bool { kind.shows(vm) }

    /// The tiles on the 4 x 2 grid (`HomeGrid.place`), with edit chrome and
    /// a "+" in each free unit while editing.
    private var grid: some View {
        let tiles = vm.settings.home.tiles
        // While editing, a tile whose feature is off keeps its place and says
        // why it is hidden: it used to vanish, so a preset looked half empty.
        let editing = model.homeEditing
        let visible: (TileKind) -> Bool = editing ? { TileKind.built.contains($0) } : shown
        let placed = HomeGrid.place(tiles.filter { $0.kinds.contains(where: visible) })
        let gap = NSpace.s
        return GeometryReader { g in
            let w = (g.size.width - gap * CGFloat(HomeGrid.cols - 1)) / CGFloat(HomeGrid.cols)
            let h = (g.size.height - gap * CGFloat(HomeGrid.rows - 1)) / CGFloat(HomeGrid.rows)
            ZStack(alignment: .topLeading) {
                ForEach(placed, id: \.tile.kind) { p in
                    let f = HomeGrid.rect(p.col, p.row, p.tile.size, unit: CGSize(width: w, height: h), gap: gap)
                    let i = tiles.firstIndex(of: p.tile)
                    Group {
                        if model.homeEditing, let why = HomeTile.hiddenReason(p.tile, vm, shown: shown) {
                            // Nothing live to draw: name the tile and say why it is hidden.
                            VStack(spacing: NSpace.xs) {
                                HStack(spacing: NSpace.xs) {
                                    ForEach(p.tile.kinds, id: \.self) {
                                        Image(systemName: $0.symbol).glyph(NGlyph.regular).foregroundStyle(NB.text2)
                                    }
                                }
                                Text(verbatim: p.tile.kinds.map(\.title).joined(separator: " \u{00B7} "))
                                    .nfont(.emphasis).foregroundStyle(NB.text1).lineLimit(2).multilineTextAlignment(.center)
                                Text(verbatim: why).nfont(.caption).foregroundStyle(NB.text3).lineLimit(2)
                                    .multilineTextAlignment(.center)
                            }
                            .padding(.horizontal, NSpace.s)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .tileBackground(squircle(NB.radiusTile))
                        } else if model.homeEditing {
                            // Live content, dimmed, as macOS widgets are while edited; it takes no clicks.
                            tile(p.tile).opacity(NT.editDimmed).allowsHitTesting(false)
                        } else {
                            tile(p.tile)
                        }
                    }
                    .environment(\.homeTileSize, p.tile.size)
                    .frame(width: f.width, height: f.height)
                    .overlay {
                        if model.homeEditing, let i {
                            TileEditChrome(tiles: tiles, index: i, model: model)
                        }
                    }
                    .contextMenu {
                        if let i { TileMenu(tiles: tiles, index: i, shown: visible, model: model) }
                    }
                    .accessibilityElement(children: model.homeEditing ? .contain : .combine)
                    .accessibilityLabel(Text(verbatim: "\(p.tile.kinds.map(\.title).joined(separator: ", ")), \(p.tile.size.title)"))
                    .offset(x: f.minX, y: f.minY)
                }
                if model.homeEditing {
                    ForEach(Array(HomeGrid.free(placed).enumerated()), id: \.offset) { _, cell in
                        let f = HomeGrid.rect(cell.col, cell.row, .small, unit: CGSize(width: w, height: h), gap: gap)
                        AddTileCell { model.homeCatalogue = true }
                            .frame(width: f.width, height: f.height)
                            .offset(x: f.minX, y: f.minY)
                    }
                }
            }
        }
    }

    @ViewBuilder private func tile(_ t: HomeTile) -> some View {
        if t.kinds.count > 1 {
            stackTile(t)
        } else {
            tile(t.kind, t.size)
        }
    }

    /// A stack: one of its kinds at a time, with dots and an up/down swipe
    /// like the big card; with Auto, redecided at the same moments.
    private func stackTile(_ t: HomeTile) -> some View {
        let pages = StackPick.pages(t, shown: shown)
        let held = model.homeStackHeld[t.kind]
        let now = clock.ms()
        return TimelineView(ChangeSchedule(timesMs: t.auto && !snapshot ? HomeCardPick.autoTimesMs(vm, nowMs: now) : [])) { ctx in
            let at = snapshot ? now : clock.ms(ctx.date)
            if let k = StackPick.pick(pages, auto: t.auto, vm, nowMs: at, held: held) {
                ZStack {
                    tile(k, t.size, stack: t.kind)
                        .id(k)
                        .transition(.push(from: model.homeCardForward ? .bottom : .top))
                }
                .clipShape(squircle(NB.radiusTile))
                .modifier(
                    AutoHidingDots(pages: pages, shown: k, name: \.title) { to in
                        model.showStack(t.kind, to, forward: (pages.firstIndex(of: to) ?? 0) > (pages.firstIndex(of: k) ?? 0))
                    }
                )
                .background(CardFrameReporter(model: model, stack: t.kind))
            }
        }
    }

    /// One kind drawn at `size`; `stack` is the first kind of the stack it is in.
    @ViewBuilder private func tile(_ kind: TileKind, _ size: TileSize, stack: TileKind? = nil) -> some View {
        let t = HomeTile(kind, size)
        switch t.kind {
        case .card: EmptyView()
        case .nowPlaying:
            if t.size == .big {
                nowPlaying
            } else {
                MusicTile(media: vm.media, size: t.size, enabled: vm.settings.media.enabled) { model.send($0) }
                    .opens(.music, "Music", model)
            }
        case .timer:
            if t.size == .big && !MeetingMath.isActive(vm.meeting) && !vm.timer.isActive { pomodoroCard } else { timerRow }
        case .agents: if t.size == .big { agentsCard } else { agentsRow() }
        case .event: calendarRow
        case .notification: inboxRow
        case .day:
            if let d = vm.day {
                if t.size == .big { dayCard(d) } else { dayRow(d) }
            }
        case .body:
            if let gauges = vm.body {
                if t.size == .big {
                    BodyCard(gauges: gauges, show: vm.settings.body.show) { command in
                        // A tap keeps the stack on the gauges: Auto would move on past 50 %.
                        if let stack, model.homeStackHeld[stack] != .body { model.homeStackHeld[stack] = .body }
                        model.send(command)
                    }
                } else {
                    bodyTile(gauges, .body, [.water, .stretch, .wander], t.size, stack: stack)
                }
            }
        case .water, .stretch:
            if let gauges = vm.body { bodyTile(gauges, t.kind, [t.kind == .water ? .water : .stretch], t.size, stack: stack) }
        case .eyeBreak: eyeBreakRow
        case .usage: usageRow
        case .clipboard: clipboardRow
        case .awake: awakeRow(t.size)
        case .wellness: wellnessRow
        case .list: listTile
        case .notes, .disk: EmptyView()
        }
    }

    /// The Home of before the tiles: one list, not cards. The day row only
    /// while no stack is on the day.
    private var listTile: some View {
        let now = clock.ms()
        let cardOnDay = vm.settings.home.tiles.contains { t in
            StackPick.pick(StackPick.pages(t, shown: shown), auto: t.auto, vm, nowMs: now, held: model.homeStackHeld[t.kind]) == .day
        }
        // Empty rows say nothing on an overview (Dec 2026 review): the
        // calendar only with an event coming, the inbox with a fresh notice,
        // unless the timer would be alone ("all caught up" then says so).
        let event = vm.settings.calendar.enabled && (HomeList.hasEvent(vm.calendar, nowMs: now) || model.calendarAccess == .denied)
        let day = cardOnDay ? nil : vm.day
        // Not until an agent is connected: "No coding agent yet" took a
        // row from three of five persona reviewers who use none (Dec 2026).
        let agents = !vm.agents.sessions.isEmpty || AgentsText.anyConnected(vm.agents)
        let inbox = HomeList.freshNotice(vm.inbox, nowMs: now) != nil || !(event || day != nil || agents)
        return VStack(spacing: 0) {
            timerRow
            if event {
                Hairline()
                calendarRow
            }
            if let day {
                Hairline()
                dayRow(day)
            }
            if agents {
                Hairline()
                agentsRow()
            }
            if inbox {
                Hairline()
                inboxRow
            }
        }
        .environment(\.homeInList, true)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: Day

    /// The day in the space now playing has: a big quiet number, the day's
    /// line, the hours. No bar and no judging colour: hours before and after
    /// work are the user's own, not a deficit or an overrun. With the sun
    /// icons the card is a sky for the part of the day (`DaySky`).
    private func dayCard(_ d: DayView) -> some View {
        EverySecond(interval: 60) { now in
            let p = Format.dayPercent(startMs: d.startMs, endMs: d.endMs, nowMs: now)
            let sky = icons == .sun ? SkyPhase.at(startMs: d.startMs, endMs: d.endMs, nowMs: now) : nil
            let ink1 = sky == nil ? NT.text1 : Color.white
            let ink2 = sky == nil ? NT.text2 : Color.white.opacity(0.85)
            // No tile fill under the sky: an opaque tile hid it.
            Card(padding: 12, expand: true, tile: sky == nil) {
                VStack(spacing: NSpace.s) {
                    Spacer(minLength: 0)
                    DayGlyph(
                        icons: icons, startMs: d.startMs, endMs: d.endMs, nowMs: now,
                        symbolFont: .system(size: 22, weight: .regular), plantSize: 28, color: icons == .tree ? NT.grow : ink2,
                        motion: vm.settings.day.motion)
                    // The number large and light, the `%` at half size on its baseline.
                    (Text(verbatim: String(Format.dayProgress(p).dropLast()))
                        .font(NType.hero.font)
                        + Text(verbatim: "%").font(NType.heroUnit.font))
                        .foregroundStyle(ink1).lineLimit(1).minimumScaleFactor(0.6)
                        .accessibilityLabel(Text(verbatim: Format.dayProgress(p)))
                    VText(d.line).nfont(.body).foregroundStyle(ink2)
                        .multilineTextAlignment(.center).lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .shadow(color: sky == nil ? .clear : .black.opacity(0.25), radius: 2, y: 1)
            }
            .background {
                if let sky {
                    DaySky(phase: sky)
                        .clipShape(squircle(NB.radiusTile))
                }
            }
        }
        .opens("day settings", model) {
            model.settingsSection = .day
            model.selectTab(.settings)
        }
    }

    // MARK: Now playing

    private var nowPlaying: some View {
        Card(padding: 12, expand: true) {
            if let m = vm.media {
                // The Music tab's cover layout, smaller: big artwork beside the
                // titles, the line with times under it, then the controls.
                VStack(alignment: .leading, spacing: 0) {
                    HStack(alignment: .top, spacing: NSpace.m) {
                        ArtworkView(path: m.artworkPath, size: 100, radius: NB.radiusTile)
                        VStack(alignment: .leading, spacing: NSpace.xxs) {
                            VText(m.title.isEmpty ? "Unknown title" : m.title)
                                .nfont(.title).foregroundStyle(NT.text1)
                                .lineLimit(3).fixedSize(horizontal: false, vertical: true)
                            VText(MediaText.secondLine(m))
                                .nfont(.body).foregroundStyle(NT.text2).lineLimit(2)
                            if !m.app.isEmpty && !(m.artist.isEmpty && m.album.isEmpty) {
                                VText(m.app).nfont(.caption).foregroundStyle(NT.text3).lineLimit(1)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    Spacer(minLength: NSpace.xs)
                    if m.controllable {
                        MediaProgress(media: m, seek: { model.send(.mediaSeek(secs: $0)) })
                        MediaControls(media: m, size: 32, spacing: NSpace.l) { command in
                            // Keeps its stack on the music (a kind is on Home once).
                            if let t = vm.settings.home.tiles.first(where: { $0.kinds.count > 1 && $0.kinds.contains(.nowPlaying) }) {
                                model.homeStackHeld[t.kind] = .nowPlaying
                            }
                            model.send(command)
                        }
                        .frame(maxWidth: .infinity)
                    } else {
                        // No controls for this player: say what is playing
                        // where, instead of leaving a hole.
                        VStack(alignment: .leading, spacing: NSpace.xxs) {
                            MediaStateLine(media: m)
                            Text(verbatim: MediaText.notControllable)
                                .nfont(.caption).foregroundStyle(NT.text3)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        Spacer(minLength: NSpace.xs)
                        MediaProgress(media: m)
                    }
                }
            } else {
                VStack(spacing: NSpace.s) {
                    ArtworkView(path: nil, size: 56, radius: 10, dimmed: true)
                    Text(verbatim: vm.settings.media.enabled ? "Nothing playing" : "Now playing is off")
                        .nfont(.emphasis).foregroundStyle(NT.text2)
                    Text(
                        verbatim: vm.settings.media.enabled
                            ? "Play something in Music, Spotify or a browser and it shows up here."
                            : "Turn it on in Settings \u{203A} Music."
                    )
                    .nfont(.caption).foregroundStyle(NT.text3)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .opens(.music, "Music", model)
    }

    // MARK: Rows

    @ViewBuilder private var timerRow: some View {
        if MeetingMath.isActive(vm.meeting) {
            meetingRow
        } else if vm.timer.isActive {
            countdownRow
        } else {
            pomodoroRow
        }
    }

    /// Replaces the pomodoro while the plain timer is running or paused.
    private var countdownRow: some View {
        let t = vm.timer
        let running = t.runState == .running
        return HomeRow(symbol: "hourglass", tint: NT.accentText) {
            EverySecond { now in
                let left = Format.secondsLeft(running: running, endsAtMs: t.endsAtMs, remaining: t.remainingSecs, nowMs: now)
                Text(verbatim: Format.countdown(seconds: left))
                    .nfont(.heading).monospacedDigit()
                    .foregroundStyle(NT.text1)
            }
            Text(verbatim: running ? "Timer" : "Timer paused")
                .nfont(.caption).foregroundStyle(NT.text2).lineLimit(1)
        } trailing: {
            playPause(running: running, label: running ? "Pause timer" : "Resume timer") { model.send(.timerToggle) }
        }
        .opens("Timer", model) { model.openTimer(.countdown) }
    }

    /// Replaces the pomodoro while a meeting is running or paused.
    private var meetingRow: some View {
        let m = vm.meeting
        let running = m.runState == .running
        return HomeRow(symbol: "person.2.fill", tint: NT.accentText) {
            if running {
                EverySecond { now in meetingClock(MeetingMath.currentLeft(m, nowMs: now)) }
            } else {
                meetingClock(MeetingMath.currentLeft(m, nowMs: 0))
            }
            HStack(spacing: NSpace.s) {
                VText(running ? MeetingMath.currentItem(m)?.name ?? m.title : "Paused")
                    .nfont(.caption).foregroundStyle(NT.text2).lineLimit(1)
                Spacer(minLength: 4)
                Text(verbatim: MeetingMath.position(m))
                    .nfont(.caption).monospacedDigit().foregroundStyle(NT.text3).lineLimit(1).fixedSize()
            }
        } trailing: {
            playPause(running: running, label: running ? "Pause meeting" : "Resume meeting") { model.send(.meetingToggle) }
        }
        .opens("Meeting", model) { model.openTimer(.meeting) }
    }

    private func meetingClock(_ left: Int) -> some View {
        OverrunText(left: left, font: .heading)
    }

    private var pomodoroRow: some View {
        let p = vm.pomodoro
        let running = p.runState == .running
        let onBreak = p.phase == .shortBreak || p.phase == .longBreak
        return HomeRow(symbol: "leaf.fill", tint: p.phase == .focus ? NT.text1 : NT.text2, tomato: onBreak ? nil : p) {
            EverySecond { now in
                let left = Format.secondsLeft(running: running, endsAtMs: p.endsAtMs, remaining: p.remainingSecs, nowMs: now)
                Text(verbatim: Format.countdown(seconds: left))
                    .nfont(.heading).monospacedDigit()
                    .foregroundStyle(NT.text1)
            }
            Text(verbatim: Format.pomodoroCaption(p.phase, p.runState))
                .nfont(.caption).foregroundStyle(NT.text2).lineLimit(1)
        } trailing: {
            playPause(running: running, label: Format.pomodoroPlayLabel(p.phase, p.runState)) { model.send(.pomodoroToggle) }
        }
        .opens("Timer", model) { model.openTimer(.focus) }
    }

    /// The big timer: the countdown large, the round as dots, what comes
    /// next and today's sessions, with skip and play.
    private var pomodoroCard: some View {
        let p = vm.pomodoro
        let running = p.runState == .running
        let onBreak = p.phase == .shortBreak || p.phase == .longBreak
        return VStack(alignment: .leading, spacing: NSpace.xs) {
            HStack(spacing: NSpace.xs) {
                Group {
                    if onBreak {
                        Image(systemName: "leaf.fill").glyph(NGlyph.small)
                    } else {
                        FocusTomato(endsAtMs: p.endsAtMs, totalSecs: p.totalSecs, remainingSecs: p.remainingSecs, size: NGlyph.small)
                    }
                }
                .foregroundStyle(p.phase == .focus ? NT.text1 : NT.text2)
                Text(verbatim: Format.pomodoroCaption(p.phase, p.runState)).nfont(.caption).foregroundStyle(NT.text2).lineLimit(1)
                Spacer(minLength: 0)
                HStack(spacing: NSpace.xxs) {
                    ForEach(1...max(1, p.roundsBeforeLong), id: \.self) { r in
                        Circle().fill(r <= p.round && p.phase != .idle ? NT.accent : NT.text2.opacity(NT.ringTrack * 2))
                            .frame(width: 6, height: 6)
                    }
                }
                .accessibilityElement()
                .accessibilityLabel(Text(verbatim: "Round \(p.round) of \(p.roundsBeforeLong)"))
            }
            Spacer(minLength: 0)
            EverySecond { now in
                let left = Format.secondsLeft(running: running, endsAtMs: p.endsAtMs, remaining: p.remainingSecs, nowMs: now)
                Text(verbatim: Format.countdown(seconds: left)).font(NType.hero.font)
                    .foregroundStyle(NT.text1).lineLimit(1).minimumScaleFactor(0.6)
            }
            Text(verbatim: Format.pomodoroNext(p, vm.settings.pomodoro)).nfont(.caption).foregroundStyle(NT.text2).lineLimit(2)
            Spacer(minLength: 0)
            HStack(spacing: NSpace.s) {
                Text(verbatim: Format.pomodoroToday(p)).nfont(.caption).monospacedDigit().foregroundStyle(NT.text3).lineLimit(1)
                Spacer(minLength: 0)
                if p.phase != .idle {
                    IconButton(symbol: "forward.end.fill", label: "Skip", size: NGlyph.small, tint: NT.text2, frame: 28) {
                        model.send(.pomodoroSkip)
                    }
                }
                playPause(running: running, label: Format.pomodoroPlayLabel(p.phase, p.runState)) { model.send(.pomodoroToggle) }
            }
        }
        .padding(NSpace.m)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .tileBackground(squircle(NB.radiusTile))
        .opens("Timer", model) { model.openTimer(.focus) }
    }

    /// How far through today's office hours, with the day's line. A click
    /// opens the setting.
    private func dayRow(_ d: DayView) -> some View {
        EverySecond(interval: 60) { now in
            let p = Format.dayPercent(startMs: d.startMs, endMs: d.endMs, nowMs: now)
            HomeRow(
                symbol: Format.daySymbol(startMs: d.startMs, endMs: d.endMs, nowMs: now), tint: NT.text2,
                plant: icons == .tree ? Format.growthStage(startMs: d.startMs, endMs: d.endMs, nowMs: now) : nil
            ) {
                Text(verbatim: Format.dayProgress(p)).nfont(.emphasis).monospacedDigit()
                    .foregroundStyle(NT.text1).lineLimit(1)
                VText(d.line).nfont(.caption).foregroundStyle(NT.text2).lineLimit(1)
            } trailing: {
                Chevron()
            }
            .opens("day settings", model) {
                model.settingsSection = .day
                model.selectTab(.settings)
            }
        }
    }

    /// The next event (or the one running). Shown only while the calendar
    /// is on; a click opens the Calendar tab on that event (on its list when
    /// there is none), or the setting when access is missing.
    private var calendarRow: some View {
        EverySecond(interval: 20) { now in
            let event = vm.calendar.current(nowMs: now)
            let later = vm.calendar.later(nowMs: now)
            let denied = model.calendarAccess == .denied
            let near = event.map { $0.startMs - now <= max(1, vm.settings.calendar.alertMinutes) * 60_000 } ?? false
            HomeRow(symbol: "calendar", tint: near ? NT.accentText : NT.text2) {
                if denied {
                    EmptyRowText(title: "Calendar needs permission", hint: "Open Settings \u{203A} Calendar")
                } else if let e = event {
                    HStack(spacing: NSpace.xs) {
                        if let hex = e.color {
                            Circle().fill(NT.color(hex)).frame(width: 6, height: 6).accessibilityHidden(true)
                        }
                        VText(e.title).nfont(.emphasis).foregroundStyle(NT.text1).lineLimit(1)
                    }
                    VText(CalendarText.detail(e, nowMs: now))
                        .nfont(.caption).foregroundStyle(NT.text2).lineLimit(1)
                } else {
                    EmptyRowText(title: "No upcoming events", hint: "Nothing in the next two days")
                }
            } trailing: {
                if !denied, let e = event {
                    Text(verbatim: Format.startsIn(startMs: e.startMs, nowMs: now))
                        .nfont(.caption).monospacedDigit()
                        .foregroundStyle(near ? NT.accentText : NT.text3).lineLimit(1).fixedSize()
                    if later > 0 {
                        Text(verbatim: "+\(later)")
                            .nfont(.caption).monospacedDigit().foregroundStyle(NT.text3).lineLimit(1).fixedSize()
                            .help(later == 1 ? "1 more event after this" : "\(later) more events after this")
                    }
                }
                Chevron()
            }
            .opens(denied ? "calendar settings" : "Calendar", model) {
                if denied {
                    model.settingsSection = .calendar
                    model.selectTab(.settings)
                } else {
                    model.calendarPage = event.map { .event($0.key) } ?? .list
                    model.selectTab(.calendar)
                }
            }
        }
    }

    /// The big agents tile: the headline, sessions waiting first with
    /// their state, and the limit or tokens at the foot.
    private var agentsCard: some View {
        let sessions = Format.tileSessions(vm.agents.sessions, max: 5)
        let detail = Format.agentsDetail(vm.usage, nowMs: clock.ms())
        let waiting = sessions.contains { $0.status == .waitingApproval || $0.status == .waitingInput }
        return VStack(alignment: .leading, spacing: NSpace.s) {
            HStack(spacing: NSpace.xs) {
                Image(systemName: "terminal").glyph(NGlyph.small).foregroundStyle(waiting ? NT.accentText : NT.text2)
                VText(Format.agentsHeadline(vm.agents.sessions)).nfont(.emphasis).foregroundStyle(NT.text1).lineLimit(1)
                Spacer(minLength: 0)
                Chevron()
            }
            if sessions.isEmpty {
                Spacer(minLength: 0)
                Text(verbatim: "Sessions show here while an agent runs").nfont(.caption).foregroundStyle(NT.text3)
                    .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
            } else {
                VStack(alignment: .leading, spacing: NSpace.xs) {
                    ForEach(sessions) { s in
                        let needs = s.status == .waitingApproval || s.status == .waitingInput
                        HStack(spacing: NSpace.s) {
                            Circle().fill(needs ? NT.accent : s.status == .working ? NT.text2 : NT.text3)
                                .frame(width: 6, height: 6).accessibilityHidden(true)
                            VText(s.project).nfont(.body).foregroundStyle(NT.text1).lineLimit(1)
                            Spacer(minLength: NSpace.s)
                            Text(verbatim: Format.statusLabel(s.status)).nfont(.caption)
                                .foregroundStyle(needs ? NT.accentText : NT.text2).lineLimit(1).fixedSize()
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
            }
            Spacer(minLength: 0)
            // Each platform's limit at the foot (two, room permitting), else tokens.
            let limits = Format.homeLimits(vm.usage, nowMs: clock.ms())
            if !limits.isEmpty {
                LimitRows(limits: Array(limits.prefix(sessions.count > 3 ? 1 : 2)), bars: true)
            } else if let foot = detail.tokens {
                Text(verbatim: foot).nfont(.caption).monospacedDigit().foregroundStyle(NT.text3).lineLimit(1)
            }
        }
        .padding(NSpace.m)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .tileBackground(squircle(NB.radiusTile))
        .opens(.agents, "Agents", model)
    }

    private func agentsRow() -> some View {
        let waiting = vm.agents.sessions.contains { $0.status == .waitingApproval || $0.status == .waitingInput }
        let detail = Format.agentsDetail(vm.usage, nowMs: clock.ms())
        return HomeRow(symbol: "terminal", tint: waiting ? NT.accentText : NT.text2) {
            VText(Format.agentsHeadline(vm.agents.sessions))
                .nfont(.emphasis).foregroundStyle(NT.text1).lineLimit(1)
            // The limit second, then tokens; nothing when neither is known.
            if let second = detail.limit ?? detail.tokens {
                Text(verbatim: second)
                    .nfont(.caption).monospacedDigit().foregroundStyle(NT.text2).lineLimit(1)
            }
        } trailing: {
            Chevron()
        }
        .opens(.agents, "Agents", model)
    }

    private var inboxRow: some View {
        let now = clock.ms()
        let latest = HomeList.freshNotice(vm.inbox, nowMs: now)
        return HomeRow(symbol: "bell", tint: vm.inbox.unread > 0 ? NT.accentText : NT.text2) {
            if let n = latest {
                VText(n.title).nfont(.emphasis).foregroundStyle(NT.text1).lineLimit(1)
                VText(Format.sourceTag(n.source) ?? "LiteNotch").nfont(.caption).foregroundStyle(NT.text2).lineLimit(1)
            } else {
                EmptyRowText(title: "No notifications", hint: "You\u{2019}re all caught up")
            }
        } trailing: {
            if let n = latest {
                Text(verbatim: Format.relative(from: n.createdMs, nowMs: now))
                    .nfont(.caption).foregroundStyle(NT.text3).lineLimit(1).fixedSize()
            }
            if vm.inbox.unread > 0 {
                Text(verbatim: vm.inbox.unread > 9 ? "9+" : "\(vm.inbox.unread)")
                    .nfont(.badge)
                    .foregroundStyle(NT.onAccent)
                    .padding(.horizontal, NSpace.xs)
                    .frame(minWidth: 18, minHeight: 18)
                    .background(NT.accent, in: Capsule())
                    .accessibilityLabel(Text(verbatim: "\(vm.inbox.unread) unread"))
            } else {
                Chevron()
            }
        }
        .opens(.inbox, "Inbox", model)
    }

    /// Water and stretch as tanks with a button each; the big size is the card.
    private func bodyTile(_ b: BodyView, _ own: TileKind, _ kinds: [BodyKind], _ size: TileSize, stack: TileKind?) -> some View {
        BodyTile(gauges: b, kinds: kinds, size: size) { command in
            // A tap keeps the stack where it is: Auto could move on.
            if let stack, model.homeStackHeld[stack] != own { model.homeStackHeld[stack] = own }
            model.send(command)
        }
    }

    /// The eye break's rhythm; nothing counts down here (the core keeps the time).
    private var eyeBreakRow: some View {
        HomeRow(symbol: "eye", tint: NT.accentText) {
            Text(verbatim: "Every \(vm.settings.peek.eyeBreakMins) min").nfont(.emphasis).foregroundStyle(NT.text1).lineLimit(1)
            Text(verbatim: "Blink and look away").nfont(.caption).foregroundStyle(NT.text2).lineLimit(1)
        } trailing: {
            Chevron()
        }
        .opens("Wellness settings", model) { model.openSettings(.wellness) }
    }

    /// Every platform with a known limit, a bar each (the shortest window);
    /// today's tokens when none is known.
    @ViewBuilder private var usageRow: some View {
        let now = clock.ms()
        let limits = Format.homeLimits(vm.usage, nowMs: now)
        let detail = Format.agentsDetail(vm.usage, nowMs: now)
        Group {
            if limits.isEmpty {
                HomeRow(symbol: "chart.bar", tint: NT.text2) {
                    Text(verbatim: "No limit read").nfont(.emphasis).foregroundStyle(NT.text1).lineLimit(1)
                    Text(verbatim: detail.tokens ?? "No tokens today")
                        .nfont(.caption).monospacedDigit().foregroundStyle(NT.text2).lineLimit(1)
                } trailing: {
                    EmptyView()
                }
            } else {
                UsageLimitsTile(limits: limits, tokens: detail.tokens)
            }
        }
        .opens("Usage", model) {
            model.agentsPane = .usage
            model.selectTab(.agents)
        }
    }

    private var clipboardRow: some View {
        let latest = vm.clipboard.items.first
        return HomeRow(symbol: "doc.on.clipboard", tint: NT.text2) {
            if let c = latest {
                VText(c.preview).nfont(.emphasis).foregroundStyle(NT.text1).lineLimit(1)
                VText(c.sourceApp ?? "Clipboard").nfont(.caption).foregroundStyle(NT.text2).lineLimit(1)
            } else {
                EmptyRowText(title: "Nothing copied", hint: "Copies show up here")
            }
        } trailing: {
            if let c = latest {
                IconButton(symbol: "doc.on.doc", label: "Copy again", size: NGlyph.small, tint: NT.text2) {
                    model.send(.clipCopy(id: c.id))
                }
            }
        }
        .opens(.clipboard, "Clipboard", model)
    }

    /// Screen time today, then the Wellness tab's top takeaway (a label in a
    /// small tile, where the takeaway was always cut short); the week's
    /// screen time as bars on the right.
    @ViewBuilder private var wellnessRow: some View {
        if let w = vm.wellness {
            EverySecond(interval: 60) { now in
                let facts = WellnessPages.facts(w, body: vm.body, agents: AgentsText.anyConnected(vm.agents), nowMs: now)
                let top = WellnessPages.pick(facts, at: WellnessPages.part(now, dayMs: w.dayMs)).wide.first
                HomeRow(symbol: "figure.mind.and.body", tint: NT.text2) {
                    HStack(alignment: .firstTextBaseline, spacing: NSpace.xs) {
                        Text(verbatim: WellnessText.duration(WellnessText.screenMs(w, nowMs: now)))
                            .nfont(.emphasis).monospacedDigit().foregroundStyle(NT.text1)
                        Text(verbatim: "screen time").nfont(.caption).foregroundStyle(NT.text2)
                    }
                    .lineLimit(1)
                    TakeawayLine(text: top?.say.line ?? "Today so far")
                } trailing: {
                    ScreenWeekBars(minutes: WellnessText.screenWeek(w, nowMs: now))
                }
            }
            .opens(.wellness, "Wellness", model)
        }
    }

    /// On or off, and what closed-lid mode does; Medium adds the lid switch.
    private func awakeRow(_ size: TileSize) -> some View {
        let on = vm.caffeine.mode != .off
        let lidOn = vm.caffeine.lid == .on || vm.caffeine.lid == .pending
        return HomeRow(symbol: on ? "cup.and.heat.waves.fill" : "cup.and.heat.waves", tint: on ? NT.accentText : NT.text2) {
            Text(verbatim: on ? "Keep awake on" : "Keep awake off").nfont(.emphasis).foregroundStyle(NT.text1).lineLimit(1)
            Text(verbatim: Format.awakeLid(vm.caffeine.lid, saved: vm.settings.caffeine.lidClosed))
                .nfont(.caption).foregroundStyle(lidOn ? NT.accentText : NT.text2).lineLimit(1)
        } trailing: {
            HStack(spacing: NSpace.xs) {
                if size != .small {
                    IconButton(
                        symbol: "laptopcomputer",
                        label: vm.settings.caffeine.lidClosed ? "Let it sleep with the lid closed" : "Stay awake with the lid closed",
                        size: NGlyph.small, tint: vm.settings.caffeine.lidClosed ? NT.accentText : NT.text2, frame: 28
                    ) { model.send(.caffeineLid(on: !vm.settings.caffeine.lidClosed)) }
                }
                playPause(running: on, label: on ? "Let the Mac sleep" : "Keep the Mac awake") { model.send(.caffeineToggle) }
            }
        }
        .opens("Keep awake settings", model) { model.openSettings(.keepAwake) }
    }
}

/// The takeaway: two lines where the tile is wide enough to read it whole.
private struct TakeawayLine: View {
    let text: String
    @Environment(\.homeTileSize) private var size
    @Environment(\.homeInList) private var inList

    var body: some View {
        let roomy = size != .small && !inList
        Text(verbatim: text).nfont(.caption).foregroundStyle(NT.text2)
            .lineLimit(roomy ? 2 : 1).fixedSize(horizontal: false, vertical: roomy)
    }
}

/// Home's usage tile: one row per platform, its name, a bar and the
/// percent (Small: no bar); three at most.
private struct UsageLimitsTile: View {
    let limits: [(name: String, pct: Double)]
    let tokens: String?
    @Environment(\.homeTileSize) private var size

    var body: some View {
        // Three rows fill a one-unit-high tile.
        let rows = Array(limits.prefix(3))
        VStack(alignment: .leading, spacing: NSpace.xs) {
            LimitRows(limits: rows, bars: size != .small)
            if size != .small, rows.count < 3, let tokens {
                Text(verbatim: tokens).nfont(.caption).monospacedDigit().foregroundStyle(NT.text3).lineLimit(1)
            }
        }
        .padding(NSpace.m)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .tileBackground(squircle(NB.radiusTile))
    }
}

/// A platform per row: name, a bar (`bars`) and the percent.
private struct LimitRows: View {
    let limits: [(name: String, pct: Double)]
    let bars: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: NSpace.xs) {
            ForEach(Array(limits.enumerated()), id: \.offset) { _, r in
                HStack(spacing: NSpace.s) {
                    Text(verbatim: r.name).nfont(.caption).foregroundStyle(NT.text2).lineLimit(1)
                        .frame(minWidth: bars ? 92 : 0, maxWidth: bars ? 92 : .infinity, alignment: .leading)
                    if bars { bar(r.pct) }
                    Text(verbatim: Format.percent(r.pct)).nfont(.caption).monospacedDigit().foregroundStyle(NT.text1)
                        .lineLimit(1).fixedSize()
                }
                .accessibilityElement(children: .combine)
            }
        }
    }

    private func bar(_ pct: Double) -> some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(NT.text2.opacity(NT.ringTrack))
                Capsule().fill(pct >= 90 ? NT.deny : NT.accent).frame(width: g.size.width * min(1, max(0, pct / 100)))
            }
        }
        .frame(height: 4)
    }
}

/// The week's screen time, one bar a day, today in the accent. Height is
/// relative to the longest day; a day without data is a dot.
struct ScreenWeekBars: View {
    let minutes: [Double?]

    var body: some View {
        let top = max(minutes.compactMap { $0 }.max() ?? 1, 1)
        HStack(alignment: .bottom, spacing: NSpace.xxs) {
            ForEach(Array(minutes.enumerated()), id: \.offset) { i, m in
                let today = i == minutes.count - 1
                Capsule()
                    .fill(today ? NT.accent : NT.text2.opacity(NT.ringTrack * 2))
                    .frame(width: 4, height: max(4, 24 * CGFloat((m ?? 0) / top)))
            }
        }
        .frame(height: 24, alignment: .bottom)
        .accessibilityElement()
        .accessibilityLabel(Text(verbatim: "Screen time, last \(minutes.count) days"))
    }
}

/// One Home tile: icon, two lines, something on the right. Small and Big
/// tiles stack the lines under the icon row; Wide and Strip lay them in a row.
private struct HomeRow<Lines: View, Trailing: View>: View {
    let symbol: String
    let tint: Color
    /// Drawn instead of `symbol`: day progress with the plant chosen.
    var plant: GrowthStage? = nil
    /// Drawn instead of `symbol`: the focus tomato, filled to the session.
    var tomato: PomodoroView? = nil
    @ViewBuilder var lines: Lines
    @ViewBuilder var trailing: Trailing
    @Environment(\.homeTileSize) private var size
    @Environment(\.homeInList) private var inList

    var body: some View {
        if inList {
            HStack(spacing: NSpace.m) {
                icon
                VStack(alignment: .leading, spacing: NSpace.xxs) { lines }
                    // One VoiceOver stop per tile: "25:00, Ready to focus".
                    .accessibilityElement(children: .combine)
                    .frame(maxWidth: .infinity, alignment: .leading)
                trailing
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .rowHover()
        } else {
            tileBody
        }
    }

    private var tileBody: some View {
        Group {
            if size == .small || size == .big {
                VStack(alignment: .leading, spacing: NSpace.xs) {
                    HStack(alignment: .top, spacing: NSpace.xs) {
                        icon
                        Spacer(minLength: 0)
                        // A long note (the 5-hour limit) gives way in a small tile.
                        ViewThatFits(in: .horizontal) {
                            trailing
                            Color.clear.frame(width: 0, height: 0)
                        }
                    }
                    Spacer(minLength: 0)
                    VStack(alignment: .leading, spacing: NSpace.xxs) { lines }
                        // One VoiceOver stop per tile: "25:00, Ready to focus".
                        .accessibilityElement(children: .combine)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            } else {
                HStack(spacing: NSpace.m) {
                    icon
                    VStack(alignment: .leading, spacing: NSpace.xxs) { lines }
                        // One VoiceOver stop per tile: "25:00, Ready to focus".
                        .accessibilityElement(children: .combine)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    trailing
                }
            }
        }
        .padding(NSpace.m)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .tileBackground(squircle(NB.radiusTile))
        .clipShape(squircle(NB.radiusTile))
    }

    private var icon: some View {
        Group {
            if let plant {
                GrowthIcon(stage: plant, size: 16, color: tint)
            } else if let p = tomato {
                FocusTomato(endsAtMs: p.endsAtMs, totalSecs: p.totalSecs, remainingSecs: p.remainingSecs, size: NGlyph.regular)
                    .foregroundStyle(tint)
            } else {
                Image(systemName: symbol).glyph(NGlyph.regular).foregroundStyle(tint)
            }
        }
        .frame(width: 22, height: 22)
    }
}

private struct HomeTileSizeKey: EnvironmentKey {
    static let defaultValue: TileSize = .wide
}

private struct HomeInListKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    /// The size of the Home tile being drawn.
    var homeTileSize: TileSize {
        get { self[HomeTileSizeKey.self] }
        set { self[HomeTileSizeKey.self] = newValue }
    }
    /// Drawn as a row of the Overview list, not as a tile of its own.
    var homeInList: Bool {
        get { self[HomeInListKey.self] }
        set { self[HomeInListKey.self] = newValue }
    }
}

extension View {
    /// Makes a whole block jump to `tab`. Buttons inside keep their own clicks.
    fileprivate func opens(_ tab: Tab, _ name: String, _ model: PanelState) -> some View {
        opens(name, model) { model.selectTab(tab) }
    }

    fileprivate func opens(_ name: String, _ model: PanelState, _ go: @escaping () -> Void) -> some View {
        contentShape(Rectangle())
            .onTapGesture(perform: go)
            .help("Open \(name)")
            .accessibilityAction(named: Text(verbatim: "Open \(name)"), go)
    }
}

/// Text for a calendar event; pure so it can be unit tested.
public enum CalendarText {
    /// Apple's Calendar app, which a click on the event opens.
    public static let appBundleId = "com.apple.iCal"

    /// The times, then the place if there is one.
    public static func detail(
        _ e: CalendarEvent, nowMs: Int, calendar: Calendar = .current,
        locale: Locale = .current
    ) -> String {
        let time = Format.eventTime(
            startMs: e.startMs, endMs: e.endMs, nowMs: nowMs,
            calendar: calendar, locale: locale)
        return e.location.isEmpty ? time : "\(time) \u{b7} \(e.location)"
    }
}

/// Shown on the first launch (and from Settings › General): what the notch is and how to open,
/// close and quit it. Fits the panel's 220 pt without scrolling.
struct WelcomeCard: View {
    var hasNotch = true
    /// The panel shortcut's keys as shown (`⌃⌥N`); nil while it is off.
    var shortcut: String?
    let done: () -> Void

    static func shortcut(_ g: GeneralSettings) -> String? {
        g.panelShortcut ? ShortcutKey(g.panelShortcutKey)?.display : nil
    }

    static func lines(hasNotch: Bool, shortcut: String?) -> [(symbol: String, text: String)] {
        let shape = hasNotch ? "the notch" : "the black shape at the top of the screen"
        let keys = shortcut.map { " (or press \($0))" } ?? ""
        return [
            ("cursorarrow.motionlines", "Move the pointer onto \(shape), or click it\(keys), to open this panel. Move away to close it."),
            (
                "square.grid.2x2",
                "Home, Music, Timer, Clipboard and Agents on the left; Keep awake, Inbox and Settings on the right. No Dock icon: quit from Settings \u{203A} General."
            ),
            (
                "rectangle.topthird.inset.filled",
                "While closed, \(hasNotch ? "the notch" : "it") shows what is running: a timer, music, a meeting. When nothing runs it stays empty; it still opens."
            ),
            ("terminal", "Using Claude Code, Codex or Antigravity? Settings \u{203A} Agents \u{203A} Connect shows its requests here."),
        ]
    }

    var body: some View {
        VStack(alignment: .leading, spacing: NSpace.m) {
            Text(verbatim: "Welcome to LiteNotch").nfont(.title).foregroundStyle(NT.text1)
            ForEach(Self.lines(hasNotch: hasNotch, shortcut: shortcut), id: \.text) { line in
                HStack(alignment: .firstTextBaseline, spacing: NSpace.m) {
                    Image(systemName: line.symbol).glyph(NGlyph.small).foregroundStyle(NT.accentText)
                        .frame(width: 16)
                    VText(line.text).nfont(.body).foregroundStyle(NT.text2)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 0)
            HStack {
                Spacer()
                TextPill(
                    title: "Got it", tint: NT.onAccent, background: NT.accent, height: NControl.regular, weight: .semibold, action: done)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

/// Tells the panel where a stack is, for `PanelState.swiped`. The
/// hosting view's coordinates are SwiftUI's global space.
private struct CardFrameReporter: View {
    let model: PanelState
    /// The stack's first kind.
    let stack: TileKind
    @State private var owner = UUID()

    var body: some View {
        GeometryReader { g in
            let frame = g.frame(in: .global)
            Color.clear
                .onAppear { model.reportStackFrame(stack, frame, owner: owner) }
                .onChange(of: frame) { _, f in model.reportStackFrame(stack, f, owner: owner) }
                .onDisappear { model.dropStackFrame(stack, owner: owner) }
        }
    }
}

/// Home's accent play/pause circle (timer, meeting, focus rows).
private func playPause(running: Bool, label: String, action: @escaping () -> Void) -> some View {
    Button(action: action) {
        Image(systemName: running ? "pause.fill" : "play.fill")
            .glyph(NGlyph.small, .bold).foregroundStyle(NT.onAccent)
            .frame(width: 28, height: 28)
            // No accentEdge (the user's choice, Dec 2026): the dark ring read as an
            // outline; the glyph on the fill is what has to be seen.
            .background(NT.accent, in: Circle())
            .contentShape(Circle())
    }
    .buttonStyle(NotchButtonStyle(shape: Circle()))
    .accessibilityLabel(Text(verbatim: label))
}

// MARK: - Music tile

/// Now playing when small (S, Wide, Strip): the artwork inside the closed
/// notch's progress ring (one Core Animation to the song's end), the title,
/// and time left that redraws only while Home is on screen.
struct MusicTile: View {
    let media: MediaView?
    let size: TileSize
    var enabled = true
    let send: (ShellCommand) -> Void

    var body: some View {
        let small = size == .small
        let ring: CGFloat = small ? 54 : 82
        Group {
            if small {
                VStack(alignment: .leading, spacing: NSpace.xs) {
                    HStack(alignment: .top, spacing: NSpace.xs) {
                        art(ring)
                        Spacer(minLength: 0)
                        if let m = media, m.controllable { play(m) }
                    }
                    Spacer(minLength: 0)
                    titles
                }
            } else {
                HStack(spacing: NSpace.m) {
                    art(ring)
                    VStack(alignment: .leading, spacing: NSpace.xxs) {
                        titles
                        Spacer(minLength: 0)
                        HStack(spacing: NSpace.s) {
                            if let m = media { timeLeft(m) }
                            Spacer(minLength: 0)
                            if let m = media, m.controllable {
                                if size == .strip {
                                    MediaControls(media: m, size: 28, spacing: NSpace.xs, send: send)
                                } else {
                                    play(m)
                                    IconButton(symbol: "forward.fill", label: "Next", size: 12, tint: NT.text1) { send(.media(.next)) }
                                }
                            }
                        }
                    }
                }
            }
        }
        .padding(small ? NSpace.s : NSpace.m)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .tileBackground(squircle(NB.radiusTile))
    }

    @ViewBuilder private func art(_ ring: CGFloat) -> some View {
        let line: CGFloat = 2
        let inset = line + 1
        let radius: CGFloat = ring >= 80 ? 16 : 14
        if let m = media, m.durationMs != nil, m.positionMs != nil {
            ZStack {
                ProgressRing(media: m, radius: radius + inset, line: line).frame(width: ring, height: ring)
                ArtworkView(path: m.artworkPath, size: ring - 2 * inset, radius: radius)
            }
            .frame(width: ring, height: ring)
        } else {
            ArtworkView(path: media?.artworkPath, size: ring - 2 * inset, radius: radius, dimmed: media == nil)
                .frame(width: ring, height: ring)
        }
    }

    @ViewBuilder private var titles: some View {
        if let m = media {
            VText(m.title.isEmpty ? "Unknown title" : m.title)
                .nfont(.emphasis).foregroundStyle(NT.text1).lineLimit(1)
            VText(m.artist).nfont(.caption).foregroundStyle(NT.text2).lineLimit(1)
        } else {
            Text(verbatim: enabled ? "Nothing playing" : "Now playing is off")
                .nfont(.emphasis).foregroundStyle(NT.text2).lineLimit(1)
        }
    }

    private func play(_ m: MediaView) -> some View {
        Button {
            send(.media(.playPause))
        } label: {
            Image(systemName: m.playing ? "pause.fill" : "play.fill")
                .glyph(NGlyph.small, .bold).foregroundStyle(NT.onAccent)
                .frame(width: 32, height: 32)
                .background(NT.accent, in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(verbatim: m.playing ? "Pause" : "Play"))
    }

    /// "−4:55"; once a second only while playing and on screen.
    @ViewBuilder private func timeLeft(_ m: MediaView) -> some View {
        if let dur = m.durationMs {
            let text = { (now: Int) in
                Text(verbatim: "\u{2212}" + Format.countdown(seconds: max(0, dur - (Format.mediaPosition(m, nowMs: now) ?? 0)) / 1000))
                    .nfont(.caption).monospacedDigit().foregroundStyle(NT.text2)
            }
            if m.playing { EverySecond { text($0) } } else { text(0) }
        }
    }
}

// MARK: - Edit mode

/// Over a tile while Home is edited: the remove badge, and a drag to
/// reorder or, onto a tile of the same size, to stack (iOS style). The
/// context menu (`TileMenu`) does all of it without a drag.
private struct TileEditChrome: View {
    let tiles: [HomeTile]
    let index: Int
    let model: PanelState
    @State private var target = false

    var body: some View {
        let t = tiles[index]
        squircle(NB.radiusTile).fill(Color.clear)
            .contentShape(squircle(NB.radiusTile)).onTapGesture {}
            .overlay {
                if target { squircle(NB.radiusTile).strokeBorder(NT.accentText, lineWidth: 2) }
            }
            .overlay(alignment: .topLeading) {
                IconButton(
                    symbol: "minus.circle.fill", label: "Remove \(t.kind.title)", size: NGlyph.regular, tint: NT.text1, frame: 24
                ) {
                    model.setHome { $0.tiles.remove(at: index) }
                }
                .offset(x: -NSpace.s, y: -NSpace.s)
            }
            .modifier(
                KindDrag(kind: t.kind) { from in
                    guard let from = tiles.firstIndex(where: { $0.kind == from }) else { return false }
                    model.setHome { $0.drop(from, onto: index) }
                    return true
                } targeted: {
                    target = $0
                })
    }
}

/// Drags a kind by its name and takes one dropped. Off in snapshots,
/// where `ImageRenderer` draws AppKit-backed drag views as a placeholder.
private struct KindDrag: ViewModifier {
    let kind: TileKind
    let dropped: (TileKind) -> Bool
    var targeted: (Bool) -> Void = { _ in }
    @Environment(\.isSnapshot) private var snapshot

    func body(content: Content) -> some View {
        if snapshot {
            content
        } else {
            content.draggable(kind.rawValue)
                .dropDestination(for: String.self) { items, _ in
                    guard let k = items.first.flatMap(TileKind.init(rawValue:)) else { return false }
                    return dropped(k)
                } isTargeted: {
                    targeted($0)
                }
        }
    }
}

/// A tile's right-click menu, in edit mode or not: size, Edit Stack,
/// move earlier / later (drag's keyboard stand-in), remove, Edit Home.
private struct TileMenu: View {
    let tiles: [HomeTile]
    let index: Int
    let shown: (TileKind) -> Bool
    let model: PanelState

    var body: some View {
        let t = tiles[index]
        let sizes = HomeGrid.sizes(tiles, shown: shown, index: index)
        if sizes.count > 1 {
            Section("Size") {
                ForEach(sizes, id: \.self) { size in
                    Toggle(size.title, isOn: Binding(get: { t.size == size }, set: { _ in model.setHome { $0.tiles[index].size = size } }))
                }
            }
        }
        if !t.kind.solo {
            Button("Edit Stack\u{2026}") {
                model.editHome()
                model.homeStackEdit = t.kind
            }
        }
        Button("Move Earlier") { model.setHome { $0.move(index, by: -1) } }.disabled(index == 0)
        Button("Move Later") { model.setHome { $0.move(index, by: 1) } }.disabled(index == tiles.count - 1)
        Divider()
        Button("Remove") { model.setHome { $0.tiles.remove(at: index) } }
        if !model.homeEditing { Button("Edit Home") { model.editHome() } }
    }
}

/// Edit Stack: the stack's widgets in order (drag or arrows to reorder,
/// remove), more to add, and Smart Rotate (the stack's Auto).
struct StackEditor: View {
    let tiles: [HomeTile]
    let index: Int
    @ObservedObject var model: PanelState

    var body: some View {
        let t = tiles[index]
        let more = HomeConfig(tiles: tiles).stackable(index)
        VStack(alignment: .leading, spacing: NSpace.s) {
            HStack(spacing: NSpace.xs) {
                BackButton(label: "Back to Home") { model.homeStackEdit = nil }
                Text(verbatim: "Edit Stack").nfont(.heading).foregroundStyle(NT.text1)
                Spacer(minLength: 0)
                if t.kinds.count > 1 {
                    Text(verbatim: "Smart Rotate").nfont(.caption).foregroundStyle(NT.text2)
                    NotchToggle(
                        isOn: Binding(get: { t.auto }, set: { on in model.setHome { $0.tiles[index].auto = on } }),
                        label: "Smart Rotate"
                    )
                    .help("Show what matters now, as the big card's Auto does")
                }
            }
            NotchScroll {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(t.kinds.enumerated()), id: \.element) { at, k in
                        HStack(spacing: NSpace.s) {
                            IconButton(
                                symbol: "minus.circle.fill", label: "Remove \(k.title) from stack", size: NGlyph.regular, tint: NT.text2,
                                frame: 24
                            ) {
                                model.setHome { $0.unstack(index, k) }
                                if t.kinds.count == 1 { model.homeStackEdit = nil }
                            }
                            Image(systemName: k.symbol).glyph(NGlyph.regular).foregroundStyle(NT.text2).frame(width: 22)
                            Text(verbatim: k.title).nfont(.emphasis).foregroundStyle(NT.text1)
                            Spacer(minLength: 0)
                            IconButton(symbol: "chevron.up", label: "Move \(k.title) up", size: NGlyph.small, tint: NT.text2, frame: 24) {
                                model.setHome { $0.reorder(index, k, to: at - 1) }
                            }
                            .disabled(at == 0)
                            Image(systemName: "line.3.horizontal").glyph(NGlyph.small).foregroundStyle(NT.text3)
                                .accessibilityHidden(true)
                        }
                        .frame(height: 36)
                        .contentShape(Rectangle())
                        .modifier(
                            KindDrag(kind: k) { from in
                                guard t.kinds.contains(from) else { return false }
                                model.setHome { $0.reorder(index, from, to: at) }
                                // The first kind names the stack; follow it.
                                if at == 0 { model.homeStackEdit = from }
                                return true
                            })
                        Hairline()
                    }
                    if !more.isEmpty {
                        Menu {
                            ForEach(more, id: \.self) { k in
                                Button(k.title) { model.setHome { $0.tiles[index].kinds.append(k) } }
                            }
                        } label: {
                            Label("Add to Stack", systemImage: "plus").nfont(.emphasis).foregroundStyle(NT.text1)
                        }
                        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
                        .frame(height: 36)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

private struct AddTileCell: View {
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            squircle(NB.radiusTile)
                .strokeBorder(NB.border, style: StrokeStyle(lineWidth: 1, dash: [4, 4]))
                .overlay { Image(systemName: "plus").glyph(NGlyph.regular).foregroundStyle(NB.text3) }
                .contentShape(squircle(NB.radiusTile))
        }
        .buttonStyle(.plain)
        .help("Add a tile")
        .accessibilityLabel(Text(verbatim: "Add a tile"))
    }
}

/// Add tile: every kind with its sizes. A kind shows once. Presets live in
/// edit mode's Layout menu only (a second list here was confusing).
struct HomeCatalogue: View {
    let vm: ViewModel
    @ObservedObject var model: PanelState
    let shown: (TileKind) -> Bool
    /// The kind drawn live at a size, for the gallery's previews.
    var preview: ((TileKind, TileSize) -> AnyView)?

    var body: some View {
        let tiles = vm.settings.home.tiles
        VStack(alignment: .leading, spacing: NSpace.s) {
            HStack(spacing: NSpace.xs) {
                BackButton(label: "Back to Home") { model.homeCatalogue = false }
                Text(verbatim: "Add a tile").nfont(.heading).foregroundStyle(NT.text1)
            }
            NotchScroll {
                VStack(alignment: .leading, spacing: NSpace.s) {
                    ForEach(TileKind.built, id: \.self) { k in
                        let note = HomeCatalogue.note(
                            k, tiles: tiles, settings: vm.settings, room: HomeGrid.room(tiles, shown: shown, for: k))
                        VStack(alignment: .leading, spacing: NSpace.xs) {
                            HStack(spacing: NSpace.s) {
                                Image(systemName: k.symbol).glyph(NGlyph.small).foregroundStyle(NT.text2)
                                Text(verbatim: k.title).nfont(.emphasis).foregroundStyle(NT.text1)
                                if let note { Text(verbatim: note).nfont(.caption).foregroundStyle(NT.text3) }
                            }
                            // Each size drawn live, scaled down; a click adds it at that size.
                            HStack(alignment: .top, spacing: NSpace.s) {
                                ForEach(HomeConfig.sizes(k), id: \.self) { size in
                                    sizeButton(k, size, disabled: note != nil || !HomeGrid.room(tiles, shown: shown, for: k, size: size))
                                }
                            }
                        }
                        .opacity(note == nil ? 1 : 0.5)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    /// A Home unit at its usual size, drawn at `scale` so every size of a kind fits one row.
    private static let unit = CGSize(width: 140, height: 98)
    private static let scale: CGFloat = 0.4

    private func sizeButton(_ k: TileKind, _ size: TileSize, disabled: Bool) -> some View {
        let f = HomeGrid.rect(0, 0, size, unit: Self.unit, gap: NSpace.s)
        return Button {
            model.setHome { $0.add(k, size) }
            model.homeCatalogue = false
        } label: {
            VStack(spacing: NSpace.xxs) {
                Group {
                    if let preview, k.shows(vm) {
                        preview(k, size)
                    } else {
                        Image(systemName: k.symbol).glyph(NGlyph.regular).foregroundStyle(NT.text3)
                            .frame(maxWidth: .infinity, maxHeight: .infinity).tileBackground(squircle(NB.radiusTile))
                    }
                }
                .frame(width: f.width, height: f.height)
                .scaleEffect(Self.scale)
                .frame(width: f.width * Self.scale, height: f.height * Self.scale)
                Text(verbatim: size.title).nfont(.caption).foregroundStyle(NT.text2)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .accessibilityLabel(Text(verbatim: "Add \(k.title), \(size.title)"))
    }

    /// Why a kind cannot be added now, or nil.
    static func note(_ k: TileKind, tiles: [HomeTile], settings: Settings, room: Bool) -> String? {
        if HomeConfig(tiles: tiles).onHome(k) { return "On Home" }
        if let feature = k.needs(settings) { return "Turn on \(feature) to add" }
        return room ? nil : "No room"
    }
}
