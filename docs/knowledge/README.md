# Knowledge base

Topic guides for contributors. They summarise CLAUDE.md, DESIGN.md and the
code; when a guide and CLAUDE.md disagree, CLAUDE.md wins and the guide should
be fixed. Decisions and their reasons are in [../adr](../adr/README.md).
User-facing help is in [../guide.md](../guide.md).

| Guide | What it covers |
|---|---|
| [Architecture and the FFI](architecture.md) | Crates, the core, the three C functions, the runtime, the CLI and socket |
| [The notch: layouts and geometry](notch-layouts.md) | Four layouts, what the closed notch shows, toasts, Shrink, the panel |
| [Glass and theme](glass-and-theme.md) | Theme, accent, closed-notch scheme, Liquid Glass rules and cost |
| [Agents and hooks](agents-and-hooks.md) | Claude Code, Codex and Antigravity hooks, approvals, questions, the dot |
| [Usage limits and their sources](usage-limits.md) | Where each number comes from, cost, gauges in the notch |
| [Calendar](calendar.md) | Alerts, the Calendar tab's window, editing |
| [Notes](notes.md) | Apple Notes through `osascript`, sync, what survives, the editor |
| [Audio](audio.md) | Mixer, equalizer, Match loudness, the limiter |
| [Keep awake and closed-lid mode](keep-awake.md) | The root helper, caps, leaks across a restart |
| [Testing](testing.md) | Test layers, fixtures, parity, off-screen views, CI quirks |
| [Benchmarks and budgets](benchmarks.md) | `bench.sh`, budgets, how to read the numbers |
| [Releasing and signing](releasing.md) | CI, cutting a release, Homebrew casks, signing |
| [Platform API limits and gotchas](platform-limits.md) | Private APIs, undocumented formats, traps |
| [Known open issues](open-issues.md) | Over budget, untested, not built |
