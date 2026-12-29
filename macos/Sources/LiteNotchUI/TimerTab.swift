import SwiftUI

/// Focus: the pomodoro timer, today's totals and the schedule in use.
/// Meeting: an agenda with a time box per item.
/// Timer: a plain countdown.
struct TimerTab: View {
    let vm: ViewModel
    @ObservedObject var model: PanelState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: NSpace.m) {
            TimerHeader(vm: vm, model: model)
            ZStack {
                switch model.timerPane {
                case .focus: focus
                case .meeting: MeetingPane(vm: vm, model: model)
                case .countdown: CountdownPane(t: vm.timer, model: model)
                }
            }
            .id(model.timerPane)
            .paneSlide(model, reduceMotion: reduceMotion)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .clipped()
            .modifier(
                PaneRail(shown: model.timerPane, name: TimerPane.title, model: model) { to in
                    model.showPane(forward: to.index > model.timerPane.index) { model.timerPane = to }
                })
        }
    }

    private var focus: some View {
        HStack(alignment: .top, spacing: NPanel.leadCardGap) {
            PomodoroCard(p: vm.pomodoro, send: model.send)
                .frame(width: NPanel.leadCardWidth)
            VStack(alignment: .leading, spacing: NSpace.l) {
                today
                Hairline()
                schedule
                Spacer(minLength: 0)
            }
            .padding(.top, NSpace.s)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    /// Today's totals; the captions say what they count, so no label.
    private var today: some View {
        HStack(alignment: .top, spacing: 0) {
            stat(
                "\(vm.pomodoro.completedToday)",
                vm.pomodoro.completedToday == 1 ? "focus session today" : "focus sessions today",
                tomato: true)
            stat(Format.duration(secs: vm.pomodoro.focusSecsToday), "focused today")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func stat(_ value: String, _ caption: String, tomato: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: NSpace.xxs) {
            HStack(spacing: NSpace.xs) {
                if tomato { TomatoIcon(size: 22) }
                Text(verbatim: value).nfont(.display)
                    .foregroundStyle(NT.text1).lineLimit(1)
            }
            Text(verbatim: caption).nfont(.caption).foregroundStyle(NT.text2).lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private var schedule: some View {
        HStack(alignment: .top, spacing: NSpace.m) {
            VStack(alignment: .leading, spacing: NSpace.xxs) {
                SectionLabel(text: "Schedule")
                ForEach(Format.scheduleLines(vm.settings.pomodoro), id: \.self) { line in
                    Text(verbatim: line).nfont(.body).foregroundStyle(NT.text2).lineLimit(1)
                        .minimumScaleFactor(0.9)
                }
            }
            Spacer(minLength: 4)
            TextPill(title: "Edit", tint: NT.text1, height: NControl.small) { model.openSettings(.timer) }
                .help("Change the lengths in Settings \u{203A} Timer & breaks")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// The mode switch and, for a meeting that has not started, the presets.
/// It must fit the panel's width in every mode (a test checks this).
struct TimerHeader: View {
    let vm: ViewModel
    @ObservedObject var model: PanelState

    var body: some View {
        HStack(spacing: NSpace.m) {
            SegmentedPill(
                options: TimerPane.allCases.map { ($0, TimerPane.title($0)) },
                selection: $model.timerPane, label: "Timer view")
            Spacer(minLength: 4)
            if model.timerPane == .meeting
                && (vm.meeting.runState == .stopped || vm.meeting.runState == .unknown)
            {
                MeetingPresets(m: vm.meeting, send: model.send)
            }
        }
        .frame(height: NControl.regular)
    }
}

// MARK: - Pomodoro

struct PomodoroCard: View {
    let p: PomodoroView
    let send: (ShellCommand) -> Void

    var body: some View {
        Card(padding: 10, expand: true) {
            VStack(spacing: NSpace.m) {
                ring
                dots
                controls
            }
            .frame(maxWidth: .infinity)
        }
    }

    private var tint: Color { p.phase == .focus ? NT.accentText : NT.text1 }

    private var ring: some View {
        EverySecond { now in
            let left = Format.secondsLeft(
                running: p.runState == .running, endsAtMs: p.endsAtMs, remaining: p.remainingSecs, nowMs: now)
            let progress = p.phase == .idle || p.totalSecs <= 0 ? 0 : 1 - Double(left) / Double(p.totalSecs)
            ZStack {
                Circle().stroke(NB.control, lineWidth: 5)
                Circle().trim(from: 0, to: max(0, min(1, progress)))
                    .stroke(tint, style: StrokeStyle(lineWidth: 5, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                VStack(spacing: NSpace.xxs) {
                    Text(verbatim: Format.countdown(seconds: left))
                        .nfont(.display)
                        .foregroundStyle(NT.text1)
                    Text(verbatim: Format.pomodoroCaption(p.phase, p.runState))
                        .nfont(.caption).foregroundStyle(NT.text2)
                        .lineLimit(1).minimumScaleFactor(0.75)
                        .padding(.horizontal, NSpace.s)
                }
            }
            .frame(width: 100, height: 100)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(verbatim: "\(Format.pomodoroCaption(p.phase, p.runState)), \(Format.countdown(seconds: left)) left"))
        }
    }

    private var dots: some View {
        // Done rounds are ripe tomatoes, the one being focused on ripens
        // from the accent as the session goes, the rest are grey: how far
        // it is to the long break.
        HStack(spacing: NSpace.xs) {
            ForEach(0..<max(1, min(p.roundsBeforeLong, 12)), id: \.self) { i in
                if i == p.round && p.phase == .focus {
                    FocusTomato(endsAtMs: p.endsAtMs, totalSecs: p.totalSecs, remainingSecs: p.remainingSecs, size: 14)
                } else {
                    TomatoIcon(size: 14, tint: i < p.round ? nil : NB.control)
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: "Round \(p.round) of \(p.roundsBeforeLong)"))
    }

    /// Nothing to reset or skip: the core ignores both.
    private var idle: Bool { p.phase == .idle }

    private var controls: some View {
        HStack(spacing: NSpace.m) {
            roundButton("arrow.counterclockwise", label: "Reset", size: 28, fill: NB.tile, tint: NT.text2) {
                send(.pomodoroReset)
            }
            .dimmedWhenDisabled(idle)
            roundButton(
                p.runState == .running ? "pause.fill" : "play.fill",
                label: p.runState == .running ? "Pause" : "Start",
                size: 36, fill: NT.accent, tint: NT.onAccent
            ) { send(.pomodoroToggle) }
            roundButton(
                "forward.end.fill", label: Format.pomodoroSkipLabel(p.phase), size: 28, fill: NB.tile, tint: NT.text2
            ) { send(.pomodoroSkip) }
            .dimmedWhenDisabled(idle)
        }
    }

}

// MARK: - Countdown

extension CountdownView {
    /// Stopped at its full set length, so Reset would change nothing.
    var resetDoesNothing: Bool { runState == .stopped && remainingSecs == durationSecs }
}

struct CountdownPane: View {
    let t: CountdownView
    @ObservedObject var model: PanelState
    /// The time being typed into the circle; nil when not typing.
    @State private var typed: String?
    @FocusState private var focused: Bool

    private var send: (ShellCommand) -> Void { model.send }
    private var editable: Bool { !t.isActive }

    var body: some View {
        HStack(alignment: .top, spacing: NPanel.leadCardGap) {
            clock.frame(width: NPanel.leadCardWidth)
            VStack(alignment: .leading, spacing: NSpace.l) {
                if editable {
                    presets
                    Hairline()
                    length
                } else {
                    // Lengths only change while stopped, so they are not
                    // shown at all rather than shown disabled.
                    VStack(alignment: .leading, spacing: NSpace.xxs) {
                        Text(verbatim: "Set for \(Format.timerPreset(t.durationSecs))")
                            .nfont(.title).foregroundStyle(NT.text1)
                        if t.runState == .running, let end = t.endsAtMs {
                            Text(verbatim: Format.timerEnd(endsAtMs: end))
                                .nfont(.body).foregroundStyle(NT.text2)
                        }
                        Text(verbatim: "Reset the timer to change its length.")
                            .nfont(.caption).foregroundStyle(NT.text3)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.top, NSpace.s)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }

    private func left(_ now: Int) -> Int {
        Format.secondsLeft(running: t.runState == .running, endsAtMs: t.endsAtMs, remaining: t.remainingSecs, nowMs: now)
    }

    private var clock: some View {
        Card(padding: 10, expand: true) {
            VStack(spacing: NSpace.m) {
                EverySecond { now in
                    let l = left(now)
                    let progress = t.durationSecs > 0 ? 1 - Double(l) / Double(t.durationSecs) : 0
                    ZStack {
                        Circle().stroke(NB.control, lineWidth: 5)
                        Circle().trim(from: 0, to: max(0, min(1, progress)))
                            .stroke(NT.accentText, style: StrokeStyle(lineWidth: 5, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                        VStack(spacing: NSpace.xxs) {
                            if typed != nil {
                                timeField
                            } else if !editable {
                                // Plain text while running: a disabled
                                // button would draw the digits greyed out.
                                Text(verbatim: Format.countdown(seconds: l))
                                    .nfont(.display).foregroundStyle(NT.text1)
                            } else {
                                Button(action: beginTyping) {
                                    Text(verbatim: Format.countdown(seconds: l))
                                        .nfont(.display)
                                        .foregroundStyle(NT.text1)
                                        .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .disabled(!editable)
                                .help(editable ? "Click to type a time, e.g. 25, 1:30 or 1h 15m" : "")
                                .accessibilityLabel(Text(verbatim: "Set the time"))
                            }
                            Text(verbatim: typed != nil ? typingHint : status).nfont(.caption)
                                .foregroundStyle(
                                    typed != nil && invalid
                                        ? NT.deny
                                        : (t.runState == .done ? NT.accentText : NT.text2))
                        }
                    }
                    .frame(width: 104, height: 104)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(Text(verbatim: "Timer, \(Format.countdown(seconds: l)) left, \(status)"))
                }
                HStack(spacing: NSpace.m) {
                    roundButton("arrow.counterclockwise", label: "Reset", size: 28, fill: NB.tile, tint: NT.text2) { send(.timerReset) }
                        .dimmedWhenDisabled(t.resetDoesNothing)
                    roundButton(
                        t.runState == .running ? "pause.fill" : "play.fill",
                        label: t.runState == .running ? "Pause" : "Start", size: 36, fill: NT.accent, tint: NT.onAccent
                    ) {
                        send(.timerToggle)
                    }
                    Button {
                        send(.timerAdd(secs: 60))
                    } label: {
                        Text(verbatim: "+1m").nfont(.captionStrong).foregroundStyle(NT.text2)
                            .frame(width: 28, height: 28)
                            .background(NB.tile, in: Circle())
                            .contentShape(Circle())
                            .controlHover(Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text(verbatim: "Add one minute"))
                    .help("Add one minute")
                }
            }
            .frame(maxWidth: .infinity)
        }
    }

    /// What was typed parses (empty means "keep the current length").
    private var invalid: Bool {
        guard let typed, !typed.trimmingCharacters(in: .whitespaces).isEmpty else { return false }
        return Format.parseDuration(typed) == nil
    }

    private var typingHint: String { invalid ? "e.g. 25 or 1:30" : "Return to set" }

    private var timeField: some View {
        TextField(
            "", text: Binding(get: { typed ?? "" }, set: { typed = $0 }),
            prompt: Text(verbatim: Format.countdown(seconds: t.durationSecs))
        )
        .textFieldStyle(.plain)
        .multilineTextAlignment(.center)
        .font(NType.display.font)
        .foregroundStyle(invalid ? NT.deny : NT.text1)
        .frame(width: 90)
        .focused($focused)
        .onSubmit(commitTyping)
        .onExitCommand(perform: cancelTyping)
        .onChange(of: focused) { _, f in if !f { cancelTyping() } }
    }

    private func beginTyping() {
        guard editable else { return }
        typed = ""
        model.requestKeyboard(true)
        DispatchQueue.main.async { focused = true }
    }

    private func commitTyping() {
        if let text = typed, let secs = Format.parseDuration(text) {
            send(.timerSet(secs: secs))
        } else if invalid {
            return
        }
        cancelTyping()
    }

    private func cancelTyping() {
        typed = nil
        focused = false
        model.requestKeyboard(false)
    }

    private var status: String {
        switch t.runState {
        case .running: return "Running"
        case .paused: return "Paused"
        case .done: return "Done"
        case .stopped, .unknown: return "Timer"
        }
    }

    /// Preset lengths; they read as times, so no label.
    private var presets: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: NSpace.s), count: 3), spacing: NSpace.s) {
            ForEach(t.presets, id: \.self) { secs in
                let selected = secs == t.durationSecs
                Button {
                    send(.timerSet(secs: secs))
                } label: {
                    Text(verbatim: Format.timerPreset(secs))
                        .nfont(selected ? .emphasis : .bodyMedium)
                        .foregroundStyle(selected ? NT.text1 : NT.text2)
                        .frame(maxWidth: .infinity, minHeight: NControl.regular)
                        .background(selected ? NB.control : NB.tile, in: Capsule())
                        .overlay(Capsule().strokeBorder(selected ? NT.text3 : Color.clear, lineWidth: 1))
                        .contentShape(Capsule())
                        .controlHover(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? .isSelected : [])
                .help("Set the timer to \(Format.timerPreset(secs))")
                .accessibilityLabel(Text(verbatim: "Set timer to \(Format.timerPreset(secs))"))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var length: some View {
        HStack(spacing: NSpace.m) {
            VStack(alignment: .leading, spacing: NSpace.xxs) {
                SectionLabel(text: "Length in minutes")
                Text(verbatim: "Or click the time or this number to type")
                    .nfont(.caption).foregroundStyle(NT.text3).lineLimit(1)
            }
            Spacer(minLength: 4)
            MiniStepper(
                value: Binding(
                    get: { max(1, t.durationSecs / 60) },
                    set: { send(.timerSet(secs: $0 * 60)) }),
                range: 1...240, label: "Timer minutes")
        }
    }

}
