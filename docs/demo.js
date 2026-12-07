(() => {
  'use strict';

  const ACCENTS = {
    orange: { dark: '#ff9f0a', light: '#ff9f0a', textDark: '#ff9f0a', textLight: '#c45d00', onDark: '#000000', onLight: '#000000' },
    blue:   { dark: '#0a84ff', light: '#0a84ff', textDark: '#0a84ff', textLight: '#0060df', onDark: '#ffffff', onLight: '#ffffff' },
    green:  { dark: '#30d158', light: '#30d158', textDark: '#30d158', textLight: '#1c7c34', onDark: '#000000', onLight: '#000000' },
    purple: { dark: '#bf5af2', light: '#bf5af2', textDark: '#bf5af2', textLight: '#892cdc', onDark: '#ffffff', onLight: '#ffffff' },
    mono:   { dark: '#ffffff', light: '#121212', textDark: '#ffffff', textLight: '#121212', onDark: '#000000', onLight: '#ffffff' },
  };

  const TRACKS = [
    { title: "Why I'm no longer using Docker (on a Mac)", artist: 'Dreams of Code', album: 'YouTube', app: 'YouTube', duration: 642, elapsed: 378, grad: 'linear-gradient(135deg,#0f172a 0%,#0284c7 58%,#1e293b 100%)' },
    { title: 'Midnight City', artist: 'M83', album: "Hurry Up, We're Dreaming", app: 'Spotify', duration: 243, elapsed: 148, grad: 'linear-gradient(135deg,#2e1065 0%,#7c3aed 52%,#f43f5e 100%)' },
    { title: 'Veridis Quo', artist: 'Daft Punk', album: 'Discovery', app: 'Apple Music', duration: 345, elapsed: 192, grad: 'linear-gradient(135deg,#1e1b4b 0%,#ec4899 50%,#f59e0b 100%)' },
  ];

  const DAYS = [
    { key: '2026-12-06', wd: 'Sun', num: '6', label: 'Today, Dec 6', isToday: true },
    { key: '2026-12-07', wd: 'Mon', num: '7', label: 'Tomorrow, Dec 7', isToday: false },
    { key: '2026-12-08', wd: 'Tue', num: '8', label: 'Tue, Dec 8', isToday: false },
    { key: '2026-12-09', wd: 'Wed', num: '9', label: 'Wed, Dec 9', isToday: false },
    { key: '2026-12-10', wd: 'Thu', num: '10', label: 'Thu, Dec 10', isToday: false },
    { key: '2026-12-11', wd: 'Fri', num: '11', label: 'Fri, Dec 11', isToday: false },
    { key: '2026-12-12', wd: 'Sat', num: '12', label: 'Sat, Dec 12', isToday: false },
  ];

  const WEEK_USAGE = [
    { day: 'Mon', date: 'Dec 1', claude: 410, codex: 120, anti: 45, cost: 2.84 },
    { day: 'Tue', date: 'Dec 2', claude: 590, codex: 185, anti: 60, cost: 4.12 },
    { day: 'Wed', date: 'Dec 3', claude: 320, codex: 240, anti: 90, cost: 3.19 },
    { day: 'Thu', date: 'Dec 4', claude: 740, codex: 150, anti: 110, cost: 4.95 },
    { day: 'Fri', date: 'Dec 5', claude: 510, codex: 210, anti: 75, cost: 3.88 },
    { day: 'Sat', date: 'Dec 6', claude: 280, codex: 95, anti: 40, cost: 2.04 },
    { day: 'Sun', date: 'Today', claude: 542, codex: 198, anti: 92, cost: 4.18 },
  ];

  const QUESTIONS = [
    {
      header: 'Architecture',
      prompt: 'How should closed-notch usage gauges refresh in the background?',
      multi: false,
      options: [
        { label: 'Event-driven hook + 60s fallback poll', desc: 'Lowest CPU, instant updates on tool calls' },
        { label: 'Fixed 15s polling interval', desc: 'Simple timer, slightly more wakeups' },
        { label: 'Refresh only when notch opens', desc: 'Zero background work while closed' },
      ],
    },
    {
      header: 'Targets',
      prompt: 'Which coding agents should be enabled in the default gauge?',
      multi: true,
      options: [
        { label: 'Claude Code', desc: 'Reads ~/.claude/projects session transcripts' },
        { label: 'Codex CLI', desc: 'Tracks local 5-hour & weekly rate limits' },
        { label: 'Antigravity', desc: 'Includes background subagent token totals' },
      ],
    },
    {
      header: 'Release',
      prompt: 'Ready to tag v0.9.4 and update the Homebrew cask?',
      multi: false,
      options: [
        { label: 'Tag release and publish GitHub DMG', desc: 'Triggers notarization workflow' },
        { label: 'Keep on main for one more review', desc: 'No release artifacts yet' },
      ],
    },
  ];

  const SAMPLE_COLORS = ['#FF9F0A', '#0A84FF', '#30D158', '#BF5AF2', '#FF453A', '#30B0C7', '#FFD60A'];

  const state = {
    open: true,
    style: 'attached',
    theme: 'glass',
    accent: 'mono',
    tab: 'home',
    peekMode: 'music',
    banner: false,
    keepAwake: false,
    homeCard: 2, // 0 = Day, 1 = Body (Water & Stretch), 2 = Now Playing

    // Body gauges (Body.swift)
    waterPct: 68,
    waterSince: 'Drank 24m ago',
    stretchPct: 45,
    stretchSince: 'Stretched 40m ago',

    trackIdx: 0,
    playing: true,

    timerMode: 'focus',
    focusEdit: false,
    focusDur: 25,
    breakDur: 5,
    focusLeft: 25 * 60,
    focusRunning: false,
    focusSessions: 2,
    countdownDur: 10,
    countdownLeft: 10 * 60,
    countdownRunning: false,
    meetingRunning: false,
    meetingIdx: 0,
    meetingItems: [
      { title: 'Notch geometry review', dur: 10 * 60, left: 7 * 60 + 42 },
      { title: 'Claude Code hook latency', dur: 15 * 60, left: 15 * 60 },
      { title: 'Ship v0.9.4 checklist', dur: 5 * 60, left: 5 * 60 },
    ],

    agentsView: 'sessions',
    usageMetric: 'tokens',
    usageDayIdx: 6,
    sessions: [
      { id: 's1', project: 'LiteNotch', agent: 'Claude Code', color: 'var(--nt-agent-claude)', status: 'Waiting', tone: 'accent', age: 'now', msg: 'Wants to run: cargo test --workspace --no-fail-fast' },
      { id: 's2', project: 'api-gateway', agent: 'Codex', color: 'var(--nt-agent-codex)', status: 'Running', tone: 'strong', age: '2m', msg: 'Refactoring rate-limiter middleware & unit tests' },
      { id: 's3', project: 'design-system', agent: 'Antigravity', color: 'var(--nt-agent-antigravity)', status: 'Idle', tone: 'neutral', age: '18m', msg: 'Updated Liquid Glass contrast tokens across 4 views' },
    ],

    calDay: '2026-12-07',
    selectedEventId: null,
    events: [
      { id: 'e1', day: '2026-12-07', start: '10:00', end: '12:00', title: '[TB SCRUM] Product Backlog', calendar: 'Work', color: '#30b0c7', place: 'Tomorrow 10:00 – 12:00', link: 'https://meet.google.com/ltn-sync-4b', inLabel: 'in 11h 13m', guests: 'Nattavee, Alex, Maya', notes: 'Walk through Attached vs Island geometry and Liquid Glass contrast rules.' },
      { id: 'e2', day: '2026-12-07', start: '14:00', end: '14:45', title: 'Rust FFI profiling', calendar: 'Engineering', color: '#ff9f0a', place: 'Zoom', link: 'https://zoom.us/j/98421034', inLabel: '', guests: 'Nattavee, Ken', notes: 'Verify idle memory stays under 15 MB.' },
      { id: 'e3', day: '2026-12-07', start: '16:30', end: '17:00', title: 'Design review', calendar: 'Work', color: '#0a84ff', place: 'Meet', link: '', inLabel: '', guests: 'Core team', notes: '' },
      { id: 'e4', day: '2026-12-06', start: '18:30', end: '19:30', title: 'Gym — Upper body', calendar: 'Personal', color: '#30d158', place: 'Virgin Active', link: '', inLabel: '', guests: '', notes: '' },
    ],

    clipQuery: '',
    clipClearArmed: false,
    swatches: ['#FF9F0A', '#0A84FF', '#30D158'],
    clipboard: [
      { id: 'c1', kind: 'code', text: 'brew install --cask tangnatta/litenotch/litenotch', meta: 'Text · 49 chars', age: '1m', pinned: true },
      { id: 'c2', kind: 'link', text: 'https://github.com/tangnatta/LiteNotch', meta: 'URL · github.com', age: '6m', pinned: false },
      { id: 'c3', kind: 'color', text: '#FF9F0A', meta: 'Color · Warm Orange', age: '14m', pinned: false },
      { id: 'c4', kind: 'text', text: 'NotchGeometry.expandedSize = CGSize(width: 600, height: 280)', meta: 'Swift · 60 chars', age: '29m', pinned: false },
    ],

    inboxClearArmed: false,
    inbox: [
      { id: 'n1', title: 'LiteNotch needs input', source: 'Agent', body: 'Claude Code is waiting for your answer in LiteNotch', age: '20m ago', unread: true },
      { id: 'n2', title: 'Build failed on main', source: 'CI', body: '2 tests failed in crates/core/src/hooks.rs', age: '34m ago', unread: true },
      { id: 'n3', title: 'PR #142 approved by @alex', source: 'GitHub', body: 'feat(ui): Liquid Glass fallback for decision sheets', age: '1h ago', unread: false },
    ],

    settingsSection: 'general',
    hoverToOpen: true,
    showCalOnHome: true,
    dayStart: 9,
    dayEnd: 18,
    clearClipOnQuit: false,
    decision: null,
  };

  /* ---------- Exact SF Symbol SVG equivalents matching macOS LiteNotch ---------- */
  const svg = (d, size = 14, sw = 1.8, fill = 'none') =>
    `<svg width="${size}" height="${size}" viewBox="0 0 24 24" fill="${fill}" stroke="${fill === 'none' ? 'currentColor' : 'none'}" stroke-width="${sw}" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true">${d}</svg>`;

  const IC = {
    home: svg('<path d="M3 10.5 12 3l9 7.5"/><path d="M5 9.5V20a1 1 0 0 0 1 1h12a1 1 0 0 0 1-1V9.5"/><path d="M9 21v-6h6v6"/>', 14),
    music: svg('<path d="M12 18V5l7-2v4l-7 2"/><circle cx="9" cy="18" r="3"/>', 14),
    timer: svg('<circle cx="12" cy="13" r="8"/><path d="M12 9v4l2.5 1.5"/><path d="M10 2h4"/>', 14),
    clipboard: svg('<rect x="8" y="2" width="12" height="15" rx="2"/><path d="M16 17v2a2 2 0 0 1-2 2H6a2 2 0 0 1-2-2V8a2 2 0 0 1 2-2h2"/>', 14),
    agents: svg('<rect x="3" y="4" width="18" height="16" rx="3"/><path d="m8 10 3 2-3 2"/><path d="M13 14h3"/>', 14),
    coffee: svg('<path d="M17 8h1a4 4 0 1 1 0 8h-1"/><path d="M3 8h14v9a4 4 0 0 1-4 4H7a4 4 0 0 1-4-4Z"/><line x1="6" y1="2" x2="6" y2="4"/><line x1="10" y1="2" x2="10" y2="4"/><line x1="14" y1="2" x2="14" y2="4"/>', 14),
    calendar: svg('<rect x="3" y="4" width="18" height="18" rx="2"/><line x1="16" y1="2" x2="16" y2="6"/><line x1="8" y1="2" x2="8" y2="6"/><line x1="3" y1="10" x2="21" y2="10"/>', 14),
    bell: svg('<path d="M18 8A6 6 0 0 0 6 8c0 7-3 9-3 9h18s-3-2-3-9"/><path d="M13.73 21a2 2 0 0 1-3.46 0"/>', 14),
    settings: svg('<circle cx="12" cy="12" r="3"/><path d="M19.4 15a1.65 1.65 0 0 0 .33 1.82l.06.06a2 2 0 1 1-2.83 2.83l-.06-.06a1.65 1.65 0 0 0-1.82-.33 1.65 1.65 0 0 0-1 1.51V21a2 2 0 0 1-4 0v-.09A1.65 1.65 0 0 0 9 19.4a1.65 1.65 0 0 0-1.82.33l-.06.06a2 2 0 1 1-2.83-2.83l.06-.06a1.65 1.65 0 0 0 .33-1.82 1.65 1.65 0 0 0-1.51-1H3a2 2 0 0 1 0-4h.09A1.65 1.65 0 0 0 4.6 9a1.65 1.65 0 0 0-.33-1.82l-.06-.06a2 2 0 1 1 2.83-2.83l.06.06a1.65 1.65 0 0 0 1.82.33H9a1.65 1.65 0 0 0 1-1.51V3a2 2 0 0 1 4 0v.09a1.65 1.65 0 0 0 1 1.51 1.65 1.65 0 0 0 1.82-.33l.06-.06a2 2 0 1 1 2.83 2.83l-.06.06a1.65 1.65 0 0 0-.33 1.82V9c.26.6.85 1 1.51 1H21a2 2 0 0 1 0 4h-.09a1.65 1.65 0 0 0-1.51 1z"/>', 14),
    moon: svg('<path d="M21 12.79A9 9 0 1 1 11.21 3 7 7 0 0 0 21 12.79z"/>', 14, 0, 'currentColor'),
    drop: svg('<path d="M12 2.69l5.66 5.66a8 8 0 1 1-11.31 0z"/>', 12),
    stretch: svg('<circle cx="12" cy="5" r="2"/><path d="M7 20l3-7-3-3 5-2 5 2-3 3 3 7"/>', 12),
    play: (s = 13) => svg('<polygon points="7 4 20 12 7 20 7 4"/>', s, 0, 'currentColor'),
    pause: (s = 13) => svg('<rect x="6" y="4" width="4" height="16" rx="1"/><rect x="14" y="4" width="4" height="16" rx="1"/>', s, 0, 'currentColor'),
    prev: svg('<polygon points="11 19 2 12 11 5 11 19"/><polygon points="22 19 13 12 22 5 22 19"/>', 14, 0, 'currentColor'),
    next: svg('<polygon points="13 19 22 12 13 5 13 19"/><polygon points="2 19 11 12 2 5 2 19"/>', 14, 0, 'currentColor'),
    reset: svg('<path d="M3 12a9 9 0 1 0 3-6.7L3 8"/><path d="M3 3v5h5"/>', 13),
    chev: svg('<polyline points="9 18 15 12 9 6"/>', 12, 2),
    back: svg('<polyline points="15 18 9 12 15 6"/>', 12, 2),
    search: svg('<circle cx="11" cy="11" r="7"/><line x1="21" y1="21" x2="16.65" y2="16.65"/>', 12),
    dropper: svg('<path d="m2 22 1-1h3l9-9"/><path d="M3 21v-3l9-9"/><path d="m15 6 3.4-3.4a2.1 2.1 0 1 1 3 3L18 9l.4.4a2.1 2.1 0 1 1-3 3l-3.8-3.8a2.1 2.1 0 1 1 3-3l.4.4Z"/>', 13),
    pin: (filled) => svg('<path d="M12 17v5"/><path d="M9 10.76a2 2 0 0 1-1.11 1.79l-1.78.9A2 2 0 0 0 5 15.24V16a1 1 0 0 0 1 1h12a1 1 0 0 0 1-1v-.76a2 2 0 0 0-1.11-1.79l-1.78-.9A2 2 0 0 1 15 10.76V7a1 1 0 0 1 1-1 2 2 0 0 0 0-4H8a2 2 0 0 0 0 4 1 1 0 0 1 1 1z"/>', 11, 1.8, filled ? 'currentColor' : 'none'),
    sun: svg('<circle cx="12" cy="12" r="4"/><path d="M12 2v2m0 16v2M4.93 4.93l1.41 1.41m11.32 11.32 1.41 1.41M2 12h2m16 0h2M6.34 17.66l-1.41 1.41M19.07 4.93l-1.41 1.41"/>', 18),
    copy: svg('<rect x="9" y="9" width="13" height="13" rx="2"/><path d="M5 15H4a2 2 0 0 1-2-2V4a2 2 0 0 1 2-2h9a2 2 0 0 1 2 2v1"/>', 11),
    ext: svg('<path d="M7 17 17 7"/><path d="M7 7h10v10"/>', 11, 2),
    code: svg('<polyline points="16 18 22 12 16 6"/><polyline points="8 6 2 12 8 18"/>', 12),
    link: svg('<path d="M10 13a5 5 0 0 0 7.54.54l3-3a5 5 0 0 0-7.07-7.07l-1.72 1.71"/><path d="M14 11a5 5 0 0 0-7.54-.54l-3 3a5 5 0 0 0 7.07 7.07l1.71-1.71"/>', 12),
    text: svg('<line x1="4" y1="6" x2="20" y2="6"/><line x1="4" y1="12" x2="20" y2="12"/><line x1="4" y1="18" x2="14" y2="18"/>', 12),
    tomato: (filled) => `<svg width="11" height="11" viewBox="0 0 16 16" aria-hidden="true"><circle cx="8" cy="9" r="5.5" fill="${filled ? 'var(--nt-accent)' : 'var(--nt-fill-hi)'}"/><path d="M8 3.5c0-1.4 1.2-2.2 2.4-2.2" stroke="${filled ? '#30d158' : 'var(--nt-text3)'}" stroke-width="1.4" fill="none" stroke-linecap="round"/></svg>`,
  };

  const $ = (id) => document.getElementById(id);
  const esc = (s) => String(s).replace(/[&<>"']/g, (m) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[m]));
  const fmtMMSS = (sec) => `${String(Math.floor(Math.max(0, sec) / 60)).padStart(2, '0')}:${String(Math.floor(Math.max(0, sec) % 60)).padStart(2, '0')}`;
  const fmtM_SS = (sec) => `${Math.floor(Math.max(0, sec) / 60)}:${String(Math.floor(Math.max(0, sec) % 60)).padStart(2, '0')}`;

  let toastTimer = null;
  function showToast(msg) {
    const el = $('demoToast');
    if (!el) return;
    el.textContent = msg;
    el.classList.add('show');
    clearTimeout(toastTimer);
    toastTimer = setTimeout(() => el.classList.remove('show'), 2200);
  }

  function logTerminal(line, cls = '') {
    const log = $('pgTermLog');
    if (!log) return;
    const div = document.createElement('div');
    if (cls) div.className = cls;
    div.textContent = line;
    log.appendChild(div);
    log.scrollTop = log.scrollHeight;
  }

  function applyThemeTokens() {
    const anchor = $('notchAnchor');
    if (!anchor) return;
    anchor.setAttribute('data-style', state.style);
    anchor.setAttribute('data-theme', state.theme);
    const pal = ACCENTS[state.accent] || ACCENTS.mono;
    const isLight = state.theme === 'light';
    anchor.style.setProperty('--nt-accent', isLight ? pal.light : pal.dark);
    anchor.style.setProperty('--nt-accent-text', isLight ? pal.textLight : pal.textDark);
    anchor.style.setProperty('--nt-on-accent', isLight ? pal.onLight : pal.onDark);

    document.querySelectorAll('[data-set-style]').forEach((b) => b.classList.toggle('active', b.dataset.setStyle === state.style));
    document.querySelectorAll('[data-set-theme]').forEach((b) => b.classList.toggle('active', b.dataset.setTheme === state.theme));
    document.querySelectorAll('[data-set-accent]').forEach((b) => b.classList.toggle('active', b.dataset.setAccent === state.accent));
    const togBtn = $('btnToggleNotch');
    if (togBtn) togBtn.textContent = state.open ? 'Close notch' : 'Open notch';
  }

  function syncAnchorClasses() {
    const anchor = $('notchAnchor');
    if (!anchor) return;
    anchor.classList.toggle('is-open', state.open);
    anchor.classList.toggle('is-banner', !state.open && state.banner);
    anchor.classList.toggle('is-peek', !state.open && !state.banner && (state.peekMode === 'agents' || state.peekMode === 'calendar'));
    anchor.classList.toggle('is-decision', state.open && Boolean(state.decision));
  }

  function renderClosedWings() {
    const left = $('closedLeft');
    const right = $('closedRight');
    if (!left || !right) return;
    const track = TRACKS[state.trackIdx];
    const pct = Math.round((track.elapsed / track.duration) * 360);

    if (state.peekMode === 'music') {
      left.innerHTML = `<div class="wing-art-ring" style="background:conic-gradient(var(--nt-accent) 0deg ${pct}deg, rgba(255,255,255,0.22) ${pct}deg 360deg)"><div class="wing-art-inner" style="background:${track.grad}">${IC.music}</div></div>`;
      right.innerHTML = `<div class="eq-bars ${state.playing ? '' : 'paused'}"><span></span><span></span><span></span><span></span></div>`;
    } else if (state.peekMode === 'timer') {
      left.innerHTML = `<span class="waiting-dot"></span><span>Focus</span>`;
      right.innerHTML = `<span class="tabular">${fmtMMSS(state.focusLeft)}</span>`;
    } else if (state.peekMode === 'agents') {
      left.innerHTML = `<span class="waiting-dot"></span><span>LiteNotch</span>`;
      right.innerHTML = `<span class="tabular" style="color:var(--nt-accent)">23%</span>`;
    } else {
      left.innerHTML = `<span style="width:6px;height:6px;border-radius:50%;background:#30b0c7;flex-shrink:0"></span><span style="overflow:hidden;text-overflow:ellipsis">Product Backlog</span>`;
      right.innerHTML = `<span class="tabular" style="color:rgba(255,255,255,0.75)">10:00</span>`;
    }
  }

  function renderTopbar() {
    const topbar = $('ntTopbar');
    const decTop = $('ntDecisionTop');
    const left = $('ntTabsLeft');
    const right = $('ntTabsRight');
    if (!topbar || !decTop || !left || !right) return;

    if (state.decision) {
      topbar.style.display = 'none';
      decTop.style.display = 'flex';
      const warnColor = state.decision.remaining <= 15 ? 'var(--nt-warning)' : 'var(--nt-text3)';
      if (state.decision.kind === 'approval') {
        decTop.innerHTML = `<div class="nt-decision-kicker"><span class="waiting-dot lg"></span><span>Approval needed</span></div><span class="nt-caption tabular" style="color:${warnColor}">Back to terminal in ${fmtM_SS(state.decision.remaining)}</span>`;
      } else {
        const q = state.decision;
        const dots = QUESTIONS.map((_, i) => `<span style="width:6px;height:6px;border-radius:50%;background:${i === q.step ? 'var(--nt-accent)' : 'var(--nt-fill-hi)'}"></span>`).join('');
        decTop.innerHTML = `<div class="nt-decision-kicker"><span class="waiting-dot lg"></span><span>Question ${q.step + 1} of ${QUESTIONS.length}</span><span style="display:inline-flex;gap:4px;margin-left:4px">${dots}</span></div><span class="nt-caption tabular" style="color:${warnColor}">Back to terminal in ${fmtM_SS(q.remaining)}</span>`;
      }
      return;
    }

    topbar.style.display = 'flex';
    decTop.style.display = 'none';

    const leftTabs = [
      ['home', IC.home, 'Home'],
      ['music', IC.music, 'Music'],
      ['timer', IC.timer, 'Timer'],
      ['clipboard', IC.clipboard, 'Clipboard'],
      ['agents', IC.agents, 'Agents'],
    ];
    left.innerHTML = leftTabs.map(([id, icon, label]) => `
      <button type="button" class="nt-icon-tab ${state.tab === id ? 'active' : ''}" data-tab="${id}" title="${label}" aria-label="${label}">${icon}</button>
    `).join('');

    const unread = state.inbox.filter((n) => n.unread).length;
    right.innerHTML = `
      <button type="button" class="nt-icon-tab ${state.keepAwake ? 'accent-on' : ''}" data-action="toggle-awake" title="Keep Awake" aria-label="Keep Awake">${IC.coffee}</button>
      <button type="button" class="nt-icon-tab ${state.tab === 'calendar' ? 'active' : ''}" data-tab="calendar" title="Calendar" aria-label="Calendar">${IC.calendar}</button>
      <button type="button" class="nt-icon-tab ${state.tab === 'inbox' ? 'active' : ''}" data-tab="inbox" title="Inbox" aria-label="Inbox">
        ${IC.bell}
        ${unread > 0 ? `<span class="tab-badge">${unread}</span>` : ''}
      </button>
      <button type="button" class="nt-icon-tab ${state.tab === 'settings' ? 'active' : ''}" data-tab="settings" title="Settings" aria-label="Settings">${IC.settings}</button>
    `;
  }

  /* ---- 1. HomeTab (1-to-1 match with HomeTab.swift & Body.swift) ---- */
  function renderHome() {
    const track = TRACKS[state.trackIdx];
    const pct = Math.min(100, Math.round((track.elapsed / track.duration) * 100));
    const unread = state.inbox.filter((n) => n.unread).length;
    const latestInbox = state.inbox[0];
    const nextEvent = state.events[0];

    const dots = `
      <div class="nt-card-dots" role="tablist" aria-label="Home card">
        <button type="button" class="nt-card-dot ${state.homeCard === 0 ? 'active' : ''}" data-home-card="0" title="Day progress" aria-label="Day progress"></button>
        <button type="button" class="nt-card-dot ${state.homeCard === 1 ? 'active' : ''}" data-home-card="1" title="Water & Stretch" aria-label="Water and Stretch"></button>
        <button type="button" class="nt-card-dot ${state.homeCard === 2 ? 'active' : ''}" data-home-card="2" title="Now Playing" aria-label="Now Playing"></button>
      </div>
    `;

    let leadCard = '';
    if (state.homeCard === 0) {
      leadCard = `
        <div class="nt-card nt-day-sky" style="align-items:center;justify-content:center;text-align:center;gap:6px">
          ${dots}
          <div style="color:rgba(255,255,255,0.88)">${IC.sun}</div>
          <div style="display:flex;align-items:baseline;justify-content:center;gap:1px">
            <span class="nt-hero-num">+59</span><span class="nt-hero-unit">%</span>
          </div>
          <div class="nt-body-text" style="color:rgba(255,255,255,0.86)">Be kind to yourself today.</div>
        </div>
      `;
    } else if (state.homeCard === 1) {
      leadCard = `
        <div style="position:relative;height:100%">
          ${dots}
          <div class="nt-body-grid">
            <div class="nt-tank" data-action="body-drink">
              <div class="nt-tank-liquid water" style="height:${state.waterPct}%"></div>
              <div class="nt-tank-content">
                <div style="display:inline-flex;align-items:center;gap:4px;color:var(--nt-text2)" class="nt-caption">${IC.drop} Water</div>
                <div style="display:flex;align-items:baseline;justify-content:center"><span class="nt-hero-sm">${state.waterPct}</span><span class="nt-hero-sm-unit">%</span></div>
                <div class="nt-caption" style="color:var(--nt-text2)">${esc(state.waterSince)}</div>
                <button type="button" class="nt-pill small" style="background:var(--nt-fill-hi)" data-action="body-drink">Drank</button>
              </div>
            </div>
            <div class="nt-tank" data-action="body-stretch">
              <div class="nt-tank-liquid stretch" style="height:${state.stretchPct}%"></div>
              <div class="nt-tank-content">
                <div style="display:inline-flex;align-items:center;gap:4px;color:var(--nt-text2)" class="nt-caption">${IC.stretch} Stretch</div>
                <div style="display:flex;align-items:baseline;justify-content:center"><span class="nt-hero-sm">${state.stretchPct}</span><span class="nt-hero-sm-unit">%</span></div>
                <div class="nt-caption" style="color:var(--nt-text2)">${esc(state.stretchSince)}</div>
                <button type="button" class="nt-pill small" style="background:var(--nt-fill-hi)" data-action="body-stretch">Stretch</button>
              </div>
            </div>
          </div>
        </div>
      `;
    } else {
      leadCard = `
        <div class="nt-card">
          ${dots}
          <div style="display:flex;align-items:flex-start;gap:10px;padding-right:8px;cursor:pointer" data-tab="music">
            <div style="width:56px;height:56px;border-radius:10px;background:${track.grad};flex-shrink:0;display:grid;place-items:center;color:#fff;box-shadow:0 4px 12px rgba(0,0,0,0.35)">
              ${svg('<path d="M12 18V5l7-2v4l-7 2"/><circle cx="9" cy="18" r="3"/>', 22, 1.8)}
            </div>
            <div style="min-width:0;flex:1">
              <div class="nt-title nt-clamp-2">${esc(track.title)}</div>
              <div class="nt-body-text" style="color:var(--nt-text2);white-space:nowrap;overflow:hidden;text-overflow:ellipsis;margin-top:2px">${esc(track.artist)}</div>
            </div>
          </div>
          <div style="display:flex;align-items:center;justify-content:center;gap:16px;margin:auto 0">
            <button type="button" class="nt-icon-btn" style="color:var(--nt-text1)" data-action="prev-track" aria-label="Previous">${IC.prev}</button>
            <button type="button" class="nt-circle-btn" style="width:34px;height:34px" data-action="toggle-play" aria-label="Play or Pause">${state.playing ? IC.pause(14) : IC.play(14)}</button>
            <button type="button" class="nt-icon-btn" style="color:var(--nt-text1)" data-action="next-track" aria-label="Next">${IC.next}</button>
          </div>
          <div class="nt-progress" style="height:3px;cursor:pointer" data-action="seek-music">
            <div class="nt-progress-fill" style="width:${pct}%"></div>
          </div>
        </div>
      `;
    }

    return `
      <div class="nt-lead-layout">
        ${leadCard}
        <div class="nt-home-list">
          <div class="nt-home-row" data-tab="timer">
            <span class="nt-home-icon ${state.focusRunning ? 'accent' : ''}">${IC.timer}</span>
            <div style="min-width:0;flex:1">
              <div class="nt-heading tabular">${fmtMMSS(state.focusLeft)}</div>
              <div class="nt-caption" style="color:var(--nt-text2)">${state.focusRunning ? 'Focus' : 'Timer ready'}</div>
            </div>
            <button type="button" class="nt-circle-btn" data-action="toggle-focus" aria-label="Toggle timer">${state.focusRunning ? IC.pause(12) : IC.play(12)}</button>
          </div>
          <div class="nt-hairline"></div>
          ${state.showCalOnHome && nextEvent ? `
          <div class="nt-home-row" data-tab="calendar">
            <span class="nt-home-icon">${IC.calendar}</span>
            <div style="min-width:0;flex:1">
              <div style="display:flex;align-items:center;gap:5px;min-width:0">
                <span style="width:6px;height:6px;border-radius:50%;background:${nextEvent.color};flex-shrink:0"></span>
                <span class="nt-emphasis" style="white-space:nowrap;overflow:hidden;text-overflow:ellipsis">${esc(nextEvent.title)}</span>
              </div>
              <div class="nt-caption" style="color:var(--nt-text2);white-space:nowrap;overflow:hidden;text-overflow:ellipsis">${esc(nextEvent.place)}</div>
            </div>
            <div style="display:flex;align-items:center;gap:5px;flex-shrink:0">
              <span class="nt-caption tabular">${esc(nextEvent.inLabel)}</span>
              <span class="nt-caption tabular">+4</span>
              <span style="color:var(--nt-text3);display:grid">${IC.chev}</span>
            </div>
          </div>
          <div class="nt-hairline"></div>` : ''}
          ${state.homeCard !== 0 ? `
          <div class="nt-home-row" data-home-card="0">
            <span class="nt-home-icon">${IC.moon}</span>
            <div style="min-width:0;flex:1">
              <div class="nt-emphasis tabular">+59%</div>
              <div class="nt-caption" style="color:var(--nt-text2)">Be kind to yourself today.</div>
            </div>
            <span style="color:var(--nt-text3);display:grid">${IC.chev}</span>
          </div>
          <div class="nt-hairline"></div>` : ''}
          <div class="nt-home-row" data-tab="agents">
            <span class="nt-home-icon accent">${IC.agents}</span>
            <div style="min-width:0;flex:1">
              <div class="nt-emphasis">LiteNotch needs you</div>
              <div class="nt-caption tabular" style="color:var(--nt-text2)">4.8M tokens today</div>
            </div>
            <div style="display:flex;align-items:center;gap:5px;flex-shrink:0">
              <span class="nt-caption tabular">23% of 5-hour limit</span>
              <span style="color:var(--nt-text3);display:grid">${IC.chev}</span>
            </div>
          </div>
          <div class="nt-hairline"></div>
          <div class="nt-home-row" data-tab="inbox">
            <span class="nt-home-icon ${unread > 0 ? 'accent' : ''}">${IC.bell}</span>
            <div style="min-width:0;flex:1">
              <div class="nt-emphasis" style="white-space:nowrap;overflow:hidden;text-overflow:ellipsis">${latestInbox ? esc(latestInbox.title) : 'No notifications'}</div>
              <div class="nt-caption" style="color:var(--nt-text2)">${latestInbox ? esc(latestInbox.source) : "You're all caught up"}</div>
            </div>
            <div style="display:flex;align-items:center;gap:6px;flex-shrink:0">
              ${latestInbox ? `<span class="nt-caption tabular">${esc(latestInbox.age)}</span>` : ''}
              ${unread > 0 ? `<span class="nt-badge-pill">${unread}</span>` : `<span style="color:var(--nt-text3);display:grid">${IC.chev}</span>`}
            </div>
          </div>
        </div>
      </div>
    `;
  }

  /* ---- 2. MusicTab ---- */
  function renderMusic() {
    const track = TRACKS[state.trackIdx];
    const pct = Math.min(100, Math.round((track.elapsed / track.duration) * 100));
    const rem = Math.max(0, track.duration - track.elapsed);
    return `
      <div style="display:flex;align-items:center;gap:16px;height:100%;padding:0 12px">
        <div style="width:150px;height:150px;border-radius:14px;background:${track.grad};flex-shrink:0;display:grid;place-items:center;color:rgba(255,255,255,0.92);box-shadow:0 12px 28px rgba(0,0,0,0.38);position:relative;overflow:hidden">
          ${svg('<path d="M12 18V5l7-2v4l-7 2"/><circle cx="9" cy="18" r="3"/>', 44, 1.5)}
          <span style="position:absolute;bottom:8px;left:8px;font-size:10px;font-weight:600;padding:2px 7px;border-radius:999px;background:rgba(0,0,0,0.45);color:#fff">${esc(track.app)}</span>
        </div>
        <div style="flex:1;min-width:0;height:150px;display:flex;flex-direction:column;justify-content:space-between">
          <div>
            <div class="nt-heading" style="white-space:nowrap;overflow:hidden;text-overflow:ellipsis">${esc(track.title)}</div>
            <div class="nt-body-med" style="color:var(--nt-text2);margin-top:3px">${esc(track.artist)}</div>
            <div class="nt-caption" style="margin-top:2px">${esc(track.album)}</div>
          </div>
          <div style="display:flex;flex-direction:column;gap:5px">
            <div class="nt-progress" style="height:5px;cursor:pointer" data-action="seek-music"><div class="nt-progress-fill" style="width:${pct}%"></div></div>
            <div style="display:flex;justify-content:space-between" class="nt-caption tabular"><span>${fmtM_SS(track.elapsed)}</span><span>-${fmtM_SS(rem)}</span></div>
          </div>
          <div style="display:flex;align-items:center;justify-content:space-between">
            <div style="display:flex;align-items:center;gap:14px">
              <button type="button" class="nt-icon-btn" style="color:var(--nt-text1)" data-action="prev-track" aria-label="Previous">${IC.prev}</button>
              <button type="button" class="nt-circle-btn xl" data-action="toggle-play" aria-label="Play or Pause">${state.playing ? IC.pause(16) : IC.play(16)}</button>
              <button type="button" class="nt-icon-btn" style="color:var(--nt-text1)" data-action="next-track" aria-label="Next">${IC.next}</button>
            </div>
            <span class="nt-caption">AirPods Pro</span>
          </div>
        </div>
      </div>
    `;
  }

  /* ---- 3. TimerTab ---- */
  function ringSVG(size, progress, label) {
    const stroke = 5, r = (size - stroke) / 2, c = 2 * Math.PI * r, off = c * (1 - Math.max(0, Math.min(1, progress)));
    return `<div style="position:relative;width:${size}px;height:${size}px;display:grid;place-items:center;margin:0 auto"><svg width="${size}" height="${size}" style="transform:rotate(-90deg)"><circle cx="${size/2}" cy="${size/2}" r="${r}" fill="none" stroke="var(--nt-fill-hi)" stroke-width="${stroke}"/><circle cx="${size/2}" cy="${size/2}" r="${r}" fill="none" stroke="var(--nt-accent)" stroke-width="${stroke}" stroke-linecap="round" stroke-dasharray="${c.toFixed(1)}" stroke-dashoffset="${off.toFixed(1)}"/></svg><div class="nt-display" style="position:absolute;font-size:${size < 102 ? 22 : 24}px">${label}</div></div>`;
  }

  function renderTimer() {
    const seg = `<div class="nt-seg" style="margin-bottom:8px">${[['focus','Focus'],['meeting','Meeting'],['timer','Timer']].map(([id,lbl])=>`<button type="button" class="nt-seg-btn ${state.timerMode===id?'active':''}" data-timer-mode="${id}">${lbl}</button>`).join('')}</div>`;
    let body = '';
    if (state.timerMode === 'focus') {
      const prog = 1 - state.focusLeft / Math.max(1, state.focusDur * 60);
      body = `<div class="nt-lead-layout" style="flex:1"><div class="nt-card" style="align-items:center;padding:10px 12px">${ringSVG(100, prog, fmtMMSS(state.focusLeft))}<div style="display:flex;align-items:center;gap:5px">${[0,1,2,3].map(i=>IC.tomato(i<state.focusSessions)).join('')}</div><div style="display:flex;align-items:center;gap:10px"><button type="button" class="nt-circle-btn subtle" data-action="reset-focus">${IC.reset}</button><button type="button" class="nt-circle-btn lg" data-action="toggle-focus">${state.focusRunning?IC.pause(14):IC.play(14)}</button><button type="button" class="nt-circle-btn subtle" data-action="skip-focus">${IC.next}</button></div></div><div style="display:flex;flex-direction:column;justify-content:space-between;min-width:0;padding:2px 0"><div><div class="nt-caption-strong" style="margin-bottom:6px">Today</div><div style="display:flex;gap:18px;align-items:baseline"><div style="display:flex;align-items:center;gap:6px">${IC.tomato(true)}<span class="nt-heading tabular">${state.focusSessions}</span><span class="nt-caption">sessions</span></div><div style="display:flex;align-items:baseline;gap:4px"><span class="nt-heading tabular">${state.focusSessions*state.focusDur}m</span><span class="nt-caption">focused</span></div></div></div><div class="nt-hairline"></div><div><div style="display:flex;align-items:center;justify-content:space-between;margin-bottom:6px"><span class="nt-caption-strong">Schedule</span><button type="button" class="nt-pill small" data-action="toggle-focus-edit">${state.focusEdit?'Done':'Edit'}</button></div>${state.focusEdit?`<div style="display:flex;flex-direction:column;gap:6px"><div class="nt-set-row"><span class="nt-body-text">Focus (min)</span><div class="nt-stepper"><button type="button" data-step="focusDur" data-delta="-5">−</button><span>${state.focusDur}</span><button type="button" data-step="focusDur" data-delta="5">+</button></div></div><div class="nt-set-row"><span class="nt-body-text">Break (min)</span><div class="nt-stepper"><button type="button" data-step="breakDur" data-delta="-1">−</button><span>${state.breakDur}</span><button type="button" data-step="breakDur" data-delta="1">+</button></div></div></div>`:`<div class="nt-body-med">${state.focusDur}m focus · ${state.breakDur}m short break</div><div class="nt-caption" style="margin-top:2px">15m long break after 4 sessions</div>`}</div></div></div>`;
    } else if (state.timerMode === 'meeting') {
      const cur = state.meetingItems[state.meetingIdx] || state.meetingItems[0];
      body = `<div class="nt-lead-layout" style="flex:1"><div class="nt-card" style="align-items:center;padding:10px 12px">${ringSVG(98, 1 - cur.left / Math.max(1, cur.dur), fmtMMSS(cur.left))}<div class="nt-caption-strong" style="text-align:center;white-space:nowrap;overflow:hidden;text-overflow:ellipsis;max-width:100%">${esc(cur.title)}</div><div style="display:flex;align-items:center;gap:8px"><button type="button" class="nt-circle-btn" data-action="toggle-meeting">${state.meetingRunning?IC.pause(12):IC.play(12)}</button><button type="button" class="nt-pill small" data-action="next-meeting">Next item</button></div></div><div class="nt-scroll" style="display:flex;flex-direction:column;gap:2px"><div class="nt-caption-strong" style="margin-bottom:4px">Timed agenda</div>${state.meetingItems.map((it,i)=>`<div class="nt-row" data-meeting-idx="${i}" style="${i===state.meetingIdx?'background:var(--nt-fill-hi)':''}"><div style="display:flex;align-items:center;gap:7px;min-width:0"><span style="width:6px;height:6px;border-radius:50%;background:${i===state.meetingIdx?'var(--nt-accent)':'var(--nt-text3)'};flex-shrink:0"></span><span class="nt-body-med" style="white-space:nowrap;overflow:hidden;text-overflow:ellipsis">${esc(it.title)}</span></div><span class="nt-caption tabular">${fmtMMSS(it.left)}</span></div>`).join('')}</div></div>`;
    } else {
      body = `<div class="nt-lead-layout" style="flex:1"><div class="nt-card" style="align-items:center;padding:10px 12px">${ringSVG(104, 1 - state.countdownLeft / Math.max(1, state.countdownDur * 60), fmtMMSS(state.countdownLeft))}<div style="display:flex;align-items:center;gap:10px"><button type="button" class="nt-circle-btn subtle" data-action="reset-cd">${IC.reset}</button><button type="button" class="nt-circle-btn lg" data-action="toggle-cd">${state.countdownRunning?IC.pause(14):IC.play(14)}</button><button type="button" class="nt-pill small" data-action="add-cd-1m">+1m</button></div></div><div style="display:flex;flex-direction:column;justify-content:space-between;padding:2px 0"><div><div class="nt-caption-strong" style="margin-bottom:6px">Presets</div><div style="display:grid;grid-template-columns:repeat(3,1fr);gap:6px">${[1,3,5,10,15,25].map(m=>`<button type="button" class="nt-pill ${state.countdownDur===m?'accent':''}" data-cd-preset="${m}">${m}m</button>`).join('')}</div></div><div class="nt-set-row"><span class="nt-body-text">Custom minutes</span><div class="nt-stepper"><button type="button" data-step="countdownDur" data-delta="-1">−</button><span>${state.countdownDur}</span><button type="button" data-step="countdownDur" data-delta="1">+</button></div></div></div></div>`;
    }
    return `<div style="display:flex;flex-direction:column;height:100%">${seg}${body}</div>`;
  }

  /* ---- 4. AgentsTab ---- */
  function renderAgents() {
    const header = `<div style="display:flex;align-items:center;justify-content:space-between;margin-bottom:8px;flex-shrink:0"><div class="nt-seg"><button type="button" class="nt-seg-btn ${state.agentsView==='sessions'?'active':''}" data-agents-view="sessions">Sessions</button><button type="button" class="nt-seg-btn ${state.agentsView==='usage'?'active':''}" data-agents-view="usage">Usage</button></div><div style="display:flex;gap:6px"><button type="button" class="nt-pill small" data-action="fire-approval">Test approval</button><button type="button" class="nt-pill small" data-action="fire-question">Test question</button></div></div>`;
    if (state.agentsView === 'sessions') {
      const list = state.sessions.map((s) => `<div class="nt-row" data-session-id="${s.id}"><div style="min-width:0;flex:1"><div style="display:flex;align-items:center;gap:6px"><span style="width:7px;height:7px;border-radius:50%;background:${s.color};flex-shrink:0"></span><span class="nt-emphasis">${esc(s.project)}</span><span class="nt-status-tag ${s.tone}">${esc(s.status)}</span><span class="nt-caption">${esc(s.agent)}</span></div><div class="nt-caption" style="margin-top:2px;white-space:nowrap;overflow:hidden;text-overflow:ellipsis">${esc(s.msg)}</div></div><div style="display:flex;align-items:center;gap:6px;flex-shrink:0;color:var(--nt-text3)"><span class="nt-caption tabular">${esc(s.age)}</span>${IC.ext}</div></div>`).join('<div class="nt-hairline"></div>');
      return `<div style="display:flex;flex-direction:column;height:100%">${header}<div class="nt-scroll">${list}</div></div>`;
    }
    const sel = WEEK_USAGE[state.usageDayIdx] || WEEK_USAGE[6];
    const maxTok = Math.max(...WEEK_USAGE.map((d) => d.claude + d.codex + d.anti));
    const selTot = sel.claude + sel.codex + sel.anti;
    const bars = WEEK_USAGE.map((d, i) => {
      const tot = d.claude + d.codex + d.anti, h = Math.max(8, Math.round((tot / maxTok) * 58)), hC = Math.round((d.claude / tot) * h), hX = Math.round((d.codex / tot) * h), hA = Math.max(2, h - hC - hX);
      return `<div class="nt-week-col ${i===state.usageDayIdx?'':'dim'}" data-usage-day="${i}"><div class="nt-week-bar-stack" style="height:${h}px"><div style="height:${hC}px;background:var(--nt-agent-claude)"></div><div style="height:${hX}px;background:var(--nt-agent-codex)"></div><div style="height:${hA}px;background:var(--nt-agent-antigravity)"></div></div><span class="nt-caption" style="font-size:9.5px">${d.day}</span></div>`;
    }).join('');
    return `<div style="display:flex;flex-direction:column;height:100%">${header}<div class="nt-lead-layout" style="flex:1"><div class="nt-card" style="padding:10px 12px"><div style="display:flex;justify-content:space-between;align-items:center"><span class="nt-emphasis">Claude Code</span><span class="nt-caption tabular">resets 2h 14m</span></div><div><div style="display:flex;justify-content:space-between;margin-bottom:3px"><span class="nt-caption">5h window</span><span class="nt-caption-strong tabular">23%</span></div><div class="nt-progress"><div class="nt-progress-fill" style="width:23%;background:var(--nt-agent-claude)"></div><div class="nt-progress-marker" style="left:58%"></div></div></div><div><div style="display:flex;justify-content:space-between;margin-bottom:3px"><span class="nt-caption">7d window</span><span class="nt-caption-strong tabular">31%</span></div><div class="nt-progress"><div class="nt-progress-fill" style="width:31%;background:var(--nt-agent-claude)"></div><div class="nt-progress-marker" style="left:45%"></div></div></div><div class="nt-hairline"></div><div><div style="display:flex;justify-content:space-between;margin-bottom:3px"><span class="nt-emphasis">Codex</span><span class="nt-caption-strong tabular">18%</span></div><div class="nt-progress"><div class="nt-progress-fill" style="width:18%;background:var(--nt-agent-codex)"></div><div class="nt-progress-marker" style="left:40%"></div></div></div></div><div style="display:flex;flex-direction:column;justify-content:space-between;min-width:0"><div style="display:flex;align-items:center;justify-content:space-between"><div><span class="nt-emphasis tabular">${state.usageMetric==='tokens'?`${selTot}k`:`$${sel.cost.toFixed(2)}`}</span><span class="nt-caption" style="margin-left:5px">${sel.date}</span></div><div class="nt-seg small"><button type="button" class="nt-seg-btn ${state.usageMetric==='tokens'?'active':''}" data-usage-metric="tokens">Tokens</button><button type="button" class="nt-seg-btn ${state.usageMetric==='cost'?'active':''}" data-usage-metric="cost">Cost</button></div></div><div class="nt-week-chart">${bars}</div><div style="display:flex;align-items:center;justify-content:space-between;font-size:10px;color:var(--nt-text3)"><span style="display:inline-flex;align-items:center;gap:4px"><i style="width:6px;height:6px;border-radius:50%;background:var(--nt-agent-claude);display:inline-block"></i>Claude ${sel.claude}k</span><span style="display:inline-flex;align-items:center;gap:4px"><i style="width:6px;height:6px;border-radius:50%;background:var(--nt-agent-codex);display:inline-block"></i>Codex ${sel.codex}k</span><span style="display:inline-flex;align-items:center;gap:4px"><i style="width:6px;height:6px;border-radius:50%;background:var(--nt-agent-antigravity);display:inline-block"></i>Anti ${sel.anti}k</span></div><div style="display:flex;justify-content:space-between;padding-top:4px;border-top:1px solid var(--nt-hairline)" class="nt-caption"><span>Top model: <strong style="color:var(--nt-text2)">Sonnet 4.5</strong></span><span>Project: <strong style="color:var(--nt-text2)">LiteNotch</strong></span></div></div></div></div>`;
  }

  /* ---- 5. CalendarTab ---- */
  function renderCalendar() {
    if (state.selectedEventId) {
      const ev = state.events.find((e) => e.id === state.selectedEventId);
      if (ev) {
        const dayObj = DAYS.find((d) => d.key === ev.day);
        return `<div style="display:flex;flex-direction:column;height:100%;gap:8px"><div style="display:flex;align-items:center;gap:8px"><button type="button" class="nt-pill small" data-action="cal-back">${IC.back} Back</button><span style="width:8px;height:8px;border-radius:50%;background:${ev.color};flex-shrink:0"></span><span class="nt-title" style="white-space:nowrap;overflow:hidden;text-overflow:ellipsis">${esc(ev.title)}</span></div><div class="nt-scroll" style="display:flex;flex-direction:column;gap:6px;padding-top:2px"><div style="display:grid;grid-template-columns:62px 1fr;gap:8px"><span class="nt-caption">When</span><span class="nt-body-med tabular">${esc(dayObj?dayObj.label:ev.day)} · ${esc(ev.start)} – ${esc(ev.end)}</span></div><div style="display:grid;grid-template-columns:62px 1fr;gap:8px"><span class="nt-caption">Calendar</span><span class="nt-body-text">${esc(ev.calendar)}</span></div>${ev.place?`<div style="display:grid;grid-template-columns:62px 1fr;gap:8px"><span class="nt-caption">Where</span><span class="nt-body-text">${esc(ev.place)}</span></div>`:''}${ev.link?`<div style="display:grid;grid-template-columns:62px 1fr;gap:8px;align-items:center"><span class="nt-caption">Link</span><div style="display:flex;align-items:center;gap:8px;min-width:0"><span class="nt-body-text" style="color:var(--nt-accent-text);white-space:nowrap;overflow:hidden;text-overflow:ellipsis">${esc(ev.link)}</span><button type="button" class="nt-pill small" data-copy-text="${esc(ev.link)}">Copy</button></div></div>`:''}${ev.guests?`<div style="display:grid;grid-template-columns:62px 1fr;gap:8px"><span class="nt-caption">Guests</span><span class="nt-body-text">${esc(ev.guests)}</span></div>`:''}${ev.notes?`<div style="display:grid;grid-template-columns:62px 1fr;gap:8px"><span class="nt-caption">Notes</span><span class="nt-body-text" style="color:var(--nt-text2)">${esc(ev.notes)}</span></div>`:''}</div></div>`;
      }
    }
    const dayEvents = state.events.filter((e) => e.day === state.calDay);
    return `<div style="display:flex;flex-direction:column;height:100%;gap:8px"><div style="display:flex;align-items:center;justify-content:space-between;gap:8px;flex-shrink:0"><button type="button" class="nt-pill small" data-cal-day="2026-12-06">Today</button><div class="nt-date-strip">${DAYS.map(d=>`<button type="button" class="nt-date-circle ${d.isToday?'today':''} ${state.calDay===d.key?'lit':''}" data-cal-day="${d.key}"><span style="font-size:8.5px;opacity:0.78">${d.wd}</span><span class="tabular" style="font-size:11px;font-weight:600">${d.num}</span></button>`).join('')}</div><button type="button" class="nt-pill accent small" data-action="cal-new">New event</button></div><div class="nt-scroll">${dayEvents.length===0?`<div class="nt-caption" style="padding:36px 0;text-align:center">No events scheduled for this day</div>`:dayEvents.map(ev=>`<div class="nt-row" data-event-id="${ev.id}"><div style="display:flex;align-items:center;gap:9px;min-width:0;flex:1"><span class="nt-cal-bar" style="background:${ev.color}"></span><span class="nt-caption tabular" style="width:82px;flex-shrink:0">${esc(ev.start)}–${esc(ev.end)}</span><div style="min-width:0;flex:1"><div class="nt-emphasis" style="white-space:nowrap;overflow:hidden;text-overflow:ellipsis">${esc(ev.title)}</div><div class="nt-caption" style="white-space:nowrap;overflow:hidden;text-overflow:ellipsis">${esc(ev.place||ev.calendar)}</div></div></div><div style="display:flex;align-items:center;gap:6px;flex-shrink:0">${ev.inLabel?`<span class="nt-caption tabular">${esc(ev.inLabel)}</span>`:''}<span style="color:var(--nt-text3);display:grid">${IC.chev}</span></div></div>`).join('<div class="nt-hairline"></div>')}</div></div>`;
  }

  /* ---- 6. ClipboardTab ---- */
  function renderClipboard() {
    const q = state.clipQuery.trim().toLowerCase();
    const items = state.clipboard.filter((c) => !q || c.text.toLowerCase().includes(q) || c.meta.toLowerCase().includes(q)).sort((a, b) => Number(b.pinned) - Number(a.pinned));
    const kindIcon = (c) => c.kind === 'color' ? `<span style="width:12px;height:12px;border-radius:3px;background:${esc(c.text)};display:inline-block"></span>` : (c.kind === 'code' ? IC.code : (c.kind === 'link' ? IC.link : IC.text));
    return `<div style="display:flex;flex-direction:column;height:100%"><div class="nt-search-row"><div class="nt-search-box">${IC.search}<input type="text" id="clipSearchInput" value="${esc(state.clipQuery)}" placeholder="Search clipboard…" aria-label="Search clipboard"></div><button type="button" class="nt-icon-btn" data-action="pick-color" title="Pick screen color">${IC.dropper}</button><button type="button" class="nt-pill small ${state.clipClearArmed?'armed':''}" data-action="clear-clip" ${state.clipboard.length===0?'disabled':''}>${state.clipClearArmed?`Clear ${state.clipboard.length} items?`:'Clear history'}</button></div>${state.swatches.length?`<div style="display:flex;align-items:center;gap:6px;margin-bottom:6px;flex-shrink:0"><span class="nt-caption">Picked</span>${state.swatches.map(hex=>`<button type="button" data-copy-text="${hex}" style="display:inline-flex;align-items:center;gap:4px;height:20px;padding:0 7px;border-radius:999px;background:var(--nt-fill);font-size:10.5px;font-family:var(--font-mono);color:var(--nt-text2)"><span style="width:9px;height:9px;border-radius:50%;background:${hex}"></span>${hex}</button>`).join('')}</div>`:''}<div class="nt-scroll">${items.length===0?`<div class="nt-caption" style="padding:36px 0;text-align:center">No clipboard entries</div>`:items.map(c=>`<div class="nt-row nt-clip-row" data-copy-text="${esc(c.text)}"><div style="display:flex;align-items:center;gap:8px;min-width:0;flex:1"><div class="nt-clip-tile">${kindIcon(c)}</div><div style="min-width:0;flex:1"><div class="nt-body-med" style="white-space:nowrap;overflow:hidden;text-overflow:ellipsis;font-family:${c.kind==='code'||c.kind==='color'?'var(--font-mono)':'inherit'}">${esc(c.text)}</div><div class="nt-caption">${esc(c.meta)}</div></div></div><div style="display:flex;align-items:center;gap:6px;flex-shrink:0"><span class="nt-caption tabular clip-time">${esc(c.age)}</span><span class="clip-copy-cue">${IC.copy} Copy</span><button type="button" class="nt-icon-btn" style="width:22px;height:22px;color:${c.pinned?'var(--nt-accent-text)':'var(--nt-text3)'}" data-pin-clip="${c.id}">${IC.pin(c.pinned)}</button><button type="button" class="nt-icon-btn" style="width:22px;height:22px;font-size:14px" data-del-clip="${c.id}">×</button></div></div>`).join('<div class="nt-hairline"></div>')}</div></div>`;
  }

  /* ---- 7. InboxTab ---- */
  function renderInbox() {
    const unread = state.inbox.filter((n) => n.unread).length;
    return `<div style="display:flex;flex-direction:column;height:100%"><div style="display:flex;align-items:center;justify-content:space-between;margin-bottom:8px;flex-shrink:0"><span class="nt-caption-strong">${unread} unread</span><div style="display:flex;gap:6px"><button type="button" class="nt-pill small" data-action="mark-all-read" ${unread===0?'disabled':''}>Mark all read</button><button type="button" class="nt-pill small ${state.inboxClearArmed?'armed':''}" data-action="clear-inbox" ${state.inbox.length===0?'disabled':''}>${state.inboxClearArmed?`Clear ${state.inbox.length} items?`:'Clear inbox'}</button></div></div><div class="nt-scroll">${state.inbox.length===0?`<div class="nt-caption" style="padding:44px 0;text-align:center">Inbox is empty</div>`:state.inbox.map(n=>`<div class="nt-row" data-read-inbox="${n.id}"><div style="display:flex;align-items:flex-start;gap:8px;min-width:0;flex:1"><span style="width:7px;height:7px;border-radius:50%;margin-top:5px;flex-shrink:0;background:${n.unread?'var(--nt-accent)':'transparent'}"></span><div style="min-width:0;flex:1"><div style="display:flex;align-items:center;gap:6px"><span class="nt-emphasis" style="white-space:nowrap;overflow:hidden;text-overflow:ellipsis">${esc(n.title)}</span><span class="nt-caption">${esc(n.source)} · ${esc(n.age)}</span></div><div class="nt-caption" style="margin-top:2px;white-space:nowrap;overflow:hidden;text-overflow:ellipsis">${esc(n.body)}</div></div></div><button type="button" class="nt-icon-btn" style="width:22px;height:22px;font-size:14px" data-del-inbox="${n.id}">×</button></div>`).join('<div class="nt-hairline"></div>')}</div></div>`;
  }

  /* ---- 8. SettingsTab ---- */
  const toggleBtn = (on, key) => `<button type="button" class="nt-toggle ${on?'on':''}" data-toggle-set="${key}" aria-pressed="${on}"><span class="nt-toggle-knob"></span></button>`;
  function renderSettings() {
    const sections = [['general','General'],['notch','Notch'],['day','Day'],['timer','Timer'],['music','Music'],['calendar','Calendar'],['agents','Agents'],['privacy','Privacy']];
    const s = state.settingsSection;
    let pane = '';
    if (s === 'general') {
      pane = `<div class="nt-set-row"><span class="nt-body-text">Surface</span><div class="nt-seg small">${[['dark','Dark'],['light','Light'],['glass','Glass']].map(([id,lbl])=>`<button type="button" class="nt-seg-btn ${state.theme===id?'active':''}" data-set-theme-in="${id}">${lbl}</button>`).join('')}</div></div><div class="nt-set-row"><span class="nt-body-text">Accent</span><div style="display:flex;gap:8px;align-items:center">${[['orange','#ff9f0a'],['blue','#0a84ff'],['green','#30d158'],['purple','#bf5af2'],['mono','#ffffff']].map(([id,col])=>`<button type="button" class="nt-set-swatch ${state.accent===id?'active':''}" data-set-accent-in="${id}" style="background:${col}" aria-label="${id}"></button>`).join('')}</div></div><div class="nt-set-row"><span class="nt-body-text">Keep Awake</span>${toggleBtn(state.keepAwake,'keepAwake')}</div><div class="nt-set-row"><span class="nt-body-text">Launch at login</span>${toggleBtn(true,'noop')}</div>`;
    } else if (s === 'notch') {
      pane = `<div class="nt-set-row"><span class="nt-body-text">Style</span><div class="nt-seg small"><button type="button" class="nt-seg-btn ${state.style==='attached'?'active':''}" data-set-style-in="attached">Attached</button><button type="button" class="nt-seg-btn ${state.style==='island'?'active':''}" data-set-style-in="island">Island</button></div></div><div class="nt-set-row"><span class="nt-body-text">Hover to open</span>${toggleBtn(state.hoverToOpen,'hoverToOpen')}</div><div class="nt-set-row"><span class="nt-body-text">Closed peek</span><button type="button" class="nt-pill small" data-action="cycle-peek">${state.peekMode}</button></div>`;
    } else if (s === 'day') {
      pane = `<div class="nt-set-row"><span class="nt-body-text">Workday start</span><div class="nt-stepper"><button type="button" data-step="dayStart" data-delta="-1">−</button><span>${state.dayStart}h</span><button type="button" data-step="dayStart" data-delta="1">+</button></div></div><div class="nt-set-row"><span class="nt-body-text">Workday end</span><div class="nt-stepper"><button type="button" data-step="dayEnd" data-delta="-1">−</button><span>${state.dayEnd}h</span><button type="button" data-step="dayEnd" data-delta="1">+</button></div></div><div class="nt-set-row"><span class="nt-body-text">Water &amp; Stretch tanks</span><span class="nt-caption-strong">Screen-time only</span></div><div class="nt-caption">Swipe or click the middle dot on Home to log Water &amp; Stretch.</div>`;
    } else if (s === 'timer') {
      pane = `<div class="nt-set-row"><span class="nt-body-text">Focus minutes</span><div class="nt-stepper"><button type="button" data-step="focusDur" data-delta="-5">−</button><span>${state.focusDur}</span><button type="button" data-step="focusDur" data-delta="5">+</button></div></div><div class="nt-set-row"><span class="nt-body-text">Short break</span><div class="nt-stepper"><button type="button" data-step="breakDur" data-delta="-1">−</button><span>${state.breakDur}</span><button type="button" data-step="breakDur" data-delta="1">+</button></div></div>`;
    } else if (s === 'music') {
      pane = `<div class="nt-set-row"><span class="nt-body-text">Now Playing source</span><span class="nt-caption-strong">Auto (Spotify / Music / Browser)</span></div><div class="nt-set-row"><span class="nt-body-text">Closed notch equalizer</span>${toggleBtn(true,'noop')}</div>`;
    } else if (s === 'calendar') {
      pane = `<div class="nt-set-row"><span class="nt-body-text">Show next event on Home</span>${toggleBtn(state.showCalOnHome,'showCalOnHome')}</div><div class="nt-set-row"><span class="nt-body-text">Calendars</span><span class="nt-caption-strong">Work, Engineering, Personal</span></div>`;
    } else if (s === 'agents') {
      pane = `<div class="nt-set-row"><span class="nt-body-text">Claude Code hook</span><span class="nt-status-tag accent">Connected</span></div><div class="nt-set-row"><span class="nt-body-text">Codex usage gauge</span><span class="nt-status-tag strong">Active</span></div><div class="nt-caption">Approvals wait 0.6s before arming Allow so accidental clicks never run commands.</div>`;
    } else {
      pane = `<div class="nt-set-row"><span class="nt-body-text">Clear clipboard on quit</span>${toggleBtn(state.clearClipOnQuit,'clearClipOnQuit')}</div><div class="nt-set-row"><span class="nt-body-text">Telemetry</span><span class="nt-caption-strong">None (100% local)</span></div>`;
    }
    return `<div class="nt-settings-layout"><div class="nt-settings-nav">${sections.map(([id,lbl])=>`<button type="button" class="nt-settings-nav-btn ${state.settingsSection===id?'active':''}" data-set-sec="${id}">${lbl}</button>`).join('')}</div><div style="background:var(--nt-hairline);width:1px;height:100%"></div><div class="nt-scroll" style="display:flex;flex-direction:column;gap:10px;padding-right:2px">${pane}</div></div>`;
  }

  /* ---- 9. Decision Sheets ---- */
  function renderDecision() {
    const d = state.decision;
    if (d.kind === 'approval') {
      return `<div class="nt-decision"><div class="nt-decision-header"><span class="nt-title">${esc(d.project)} · ${esc(d.tool)}</span><span class="nt-caption">Claude Code</span></div><div class="nt-decision-box"><pre class="nt-code-pre">${esc(d.cmd)}</pre></div><div class="nt-decision-btns"><button type="button" class="nt-decision-btn deny" data-decision="deny">Deny</button><button type="button" class="nt-decision-btn neutral" data-decision="terminal">Answer in Terminal</button><button type="button" class="nt-decision-btn allow" data-decision="allow" ${d.armed?'':'disabled'}>Allow</button></div></div>`;
    }
    const q = QUESTIONS[d.step], picked = d.answers[d.step] || [], isLast = d.step === QUESTIONS.length - 1;
    return `<div class="nt-decision"><div style="display:flex;align-items:center;gap:8px"><span class="nt-status-tag strong">${esc(q.header)}</span><span class="nt-emphasis" style="white-space:nowrap;overflow:hidden;text-overflow:ellipsis">${esc(q.prompt)}</span></div><div class="nt-decision-box">${q.options.map((opt,idx)=>`<button type="button" class="nt-radio-row ${picked.includes(idx)?'selected':''}" data-q-opt="${idx}"><span class="nt-radio-circle" style="${q.multi?'border-radius:3px':''}"></span><span style="min-width:0;flex:1"><span class="nt-body-med">${esc(opt.label)}</span><span class="nt-caption" style="margin-left:6px">${esc(opt.desc)}</span></span></button>`).join('')}<div class="nt-other-input"><input type="text" id="qOtherInput" value="${esc(d.other[d.step]||'')}" placeholder="Something else…" aria-label="Custom answer"></div></div><div class="nt-decision-btns"><button type="button" class="nt-decision-btn neutral" data-q-nav="back" ${d.step===0?'disabled':''}>Back</button><button type="button" class="nt-decision-btn neutral" data-q-nav="skip">Skip</button><button type="button" class="nt-decision-btn allow" data-q-nav="next">${isLast?'Submit':'Next'}</button></div></div>`;
  }

  function renderBody() {
    const body = $('ntBody');
    if (!body) return;
    if (state.decision) { body.innerHTML = renderDecision(); return; }
    const map = { home: renderHome, music: renderMusic, timer: renderTimer, agents: renderAgents, calendar: renderCalendar, clipboard: renderClipboard, inbox: renderInbox, settings: renderSettings };
    body.innerHTML = (map[state.tab] || renderHome)();
  }

  function renderAll() { applyThemeTokens(); syncAnchorClasses(); renderClosedWings(); renderTopbar(); renderBody(); }

  function triggerApproval() {
    state.banner = false; state.open = true;
    state.decision = { kind: 'approval', project: 'LiteNotch', tool: 'Bash', cmd: 'cargo test --workspace --no-fail-fast', remaining: 30, armed: false };
    logTerminal('⚡ Claude Code requested approval: cargo test --workspace --no-fail-fast', 'warn');
    renderAll();
    setTimeout(() => { if (state.decision && state.decision.kind === 'approval') { state.decision.armed = true; renderBody(); } }, 600);
  }
  function triggerQuestion() {
    state.banner = false; state.open = true;
    state.decision = { kind: 'question', step: 0, remaining: 45, answers: { 0: [0], 1: [0, 1], 2: [0] }, other: {} };
    logTerminal('? Claude Code asked 3 questions in LiteNotch', 'warn');
    renderAll();
  }
  function triggerBanner() {
    state.decision = null; state.open = false; state.banner = true;
    logTerminal('✕ CI Alert pushed to LiteNotch banner: Build failed on main', 'warn');
    renderAll();
  }
  function cyclePeek() {
    const order = ['music', 'timer', 'agents', 'calendar'];
    state.peekMode = order[(order.indexOf(state.peekMode) + 1) % order.length];
    state.decision = null; state.banner = false; state.open = false;
    renderAll(); showToast(`Closed notch peek: ${state.peekMode}`);
  }
  function copyText(text) {
    navigator.clipboard?.writeText(text).catch(() => {});
    showToast(`Copied: ${text.length > 36 ? text.slice(0, 36) + '…' : text}`);
  }

  function bindEvents() {
    const anchor = $('notchAnchor'), shell = $('notchClosedHit');
    if (shell) {
      let hoverTimer = null;
      shell.addEventListener('mouseenter', () => {
        if (!state.open && !state.banner && state.hoverToOpen) {
          hoverTimer = setTimeout(() => { if (!state.open && !state.banner) { state.open = true; renderAll(); } }, 180);
        }
      });
      shell.addEventListener('mouseleave', () => clearTimeout(hoverTimer));
      shell.addEventListener('click', (e) => {
        if (e.target.closest('[data-action="dismiss-banner"]')) { state.banner = false; renderAll(); return; }
        if (!state.open) { state.banner = false; state.open = true; renderAll(); return; }
        if (e.target.closest('#ntTopbarSpacer')) { state.decision = null; state.open = false; renderAll(); return; }

        const btn = e.target.closest('button, [data-tab], [data-home-card], [data-timer-mode], [data-agents-view], [data-usage-day], [data-usage-metric], [data-cal-day], [data-event-id], [data-copy-text], [data-pin-clip], [data-del-clip], [data-read-inbox], [data-del-inbox], [data-set-sec], [data-toggle-set], [data-set-theme-in], [data-set-accent-in], [data-set-style-in], [data-step], [data-cd-preset], [data-meeting-idx], [data-session-id], [data-decision], [data-q-opt], [data-q-nav], [data-action]');
        if (!btn) return;

        if (btn.dataset.pinClip) { e.stopPropagation(); const it = state.clipboard.find(c => c.id === btn.dataset.pinClip); if (it) { it.pinned = !it.pinned; renderBody(); } return; }
        if (btn.dataset.delClip) { e.stopPropagation(); state.clipboard = state.clipboard.filter(c => c.id !== btn.dataset.delClip); renderBody(); return; }
        if (btn.dataset.delInbox) { e.stopPropagation(); state.inbox = state.inbox.filter(n => n.id !== btn.dataset.delInbox); renderTopbar(); renderBody(); return; }
        if (btn.dataset.action) {
          e.stopPropagation();
          const a = btn.dataset.action;
          if (a === 'body-drink') { state.waterPct = Math.min(100, state.waterPct + 50); state.waterSince = 'Drank just now'; renderBody(); showToast('+1 cup logged'); }
          else if (a === 'body-stretch') { state.stretchPct = Math.min(100, state.stretchPct + 35); state.stretchSince = 'Stretched just now'; renderBody(); showToast('+1 stretch logged'); }
          else if (a === 'toggle-awake') { state.keepAwake = !state.keepAwake; renderTopbar(); if (state.tab === 'settings') renderBody(); showToast(state.keepAwake ? 'Keep Awake enabled' : 'Keep Awake disabled'); }
          else if (a === 'toggle-play') { state.playing = !state.playing; renderClosedWings(); renderBody(); }
          else if (a === 'prev-track') { state.trackIdx = (state.trackIdx - 1 + TRACKS.length) % TRACKS.length; renderAll(); }
          else if (a === 'next-track') { state.trackIdx = (state.trackIdx + 1) % TRACKS.length; renderAll(); }
          else if (a === 'seek-music') { const r = btn.getBoundingClientRect(); TRACKS[state.trackIdx].elapsed = Math.round(TRACKS[state.trackIdx].duration * Math.max(0, Math.min(1, (e.clientX - r.left) / r.width))); renderClosedWings(); renderBody(); }
          else if (a === 'toggle-focus') { state.focusRunning = !state.focusRunning; renderBody(); }
          else if (a === 'reset-focus') { state.focusLeft = state.focusDur * 60; state.focusRunning = false; renderBody(); }
          else if (a === 'skip-focus') { state.focusSessions = Math.min(4, state.focusSessions + 1); state.focusLeft = state.focusDur * 60; renderBody(); showToast('Focus session recorded'); }
          else if (a === 'toggle-focus-edit') { state.focusEdit = !state.focusEdit; renderBody(); }
          else if (a === 'toggle-cd') { state.countdownRunning = !state.countdownRunning; renderBody(); }
          else if (a === 'reset-cd') { state.countdownLeft = state.countdownDur * 60; state.countdownRunning = false; renderBody(); }
          else if (a === 'add-cd-1m') { state.countdownLeft += 60; renderBody(); }
          else if (a === 'toggle-meeting') { state.meetingRunning = !state.meetingRunning; renderBody(); }
          else if (a === 'next-meeting') { state.meetingIdx = (state.meetingIdx + 1) % state.meetingItems.length; renderBody(); }
          else if (a === 'fire-approval') triggerApproval();
          else if (a === 'fire-question') triggerQuestion();
          else if (a === 'cal-back') { state.selectedEventId = null; renderBody(); }
          else if (a === 'cal-new') { state.events.push({ id: 'e' + Date.now(), day: state.calDay, start: '17:00', end: '17:30', title: 'Quick sync', calendar: 'Work', color: '#0a84ff', place: 'Meet', link: 'https://meet.google.com/new', inLabel: '', guests: 'Nattavee', notes: 'Created from LiteNotch.' }); renderBody(); showToast('Added Quick sync at 17:00'); }
          else if (a === 'pick-color') { const hex = SAMPLE_COLORS[Math.floor(Math.random() * SAMPLE_COLORS.length)]; if (!state.swatches.includes(hex)) state.swatches.unshift(hex); state.swatches = state.swatches.slice(0, 5); state.clipboard.unshift({ id: 'c' + Date.now(), kind: 'color', text: hex, meta: 'Picked color', age: 'now', pinned: false }); copyText(hex); renderBody(); }
          else if (a === 'clear-clip') { if (!state.clipClearArmed) { state.clipClearArmed = true; renderBody(); setTimeout(() => { if (state.clipClearArmed) { state.clipClearArmed = false; renderBody(); } }, 3500); } else { state.clipboard = []; state.clipClearArmed = false; renderBody(); showToast('Clipboard history cleared'); } }
          else if (a === 'mark-all-read') { state.inbox.forEach(n => { n.unread = false; }); renderTopbar(); renderBody(); }
          else if (a === 'clear-inbox') { if (!state.inboxClearArmed) { state.inboxClearArmed = true; renderBody(); setTimeout(() => { if (state.inboxClearArmed) { state.inboxClearArmed = false; renderBody(); } }, 3500); } else { state.inbox = []; state.inboxClearArmed = false; renderTopbar(); renderBody(); } }
          else if (a === 'cycle-peek') cyclePeek();
          return;
        }

        if (btn.dataset.homeCard !== undefined) { state.homeCard = Number(btn.dataset.homeCard); renderBody(); return; }
        if (btn.dataset.tab) { state.tab = btn.dataset.tab; state.selectedEventId = null; state.clipClearArmed = false; state.inboxClearArmed = false; renderTopbar(); renderBody(); return; }
        if (btn.dataset.timerMode) { state.timerMode = btn.dataset.timerMode; renderBody(); return; }
        if (btn.dataset.cdPreset) { state.countdownDur = Number(btn.dataset.cdPreset); state.countdownLeft = state.countdownDur * 60; state.countdownRunning = false; renderBody(); return; }
        if (btn.dataset.meetingIdx !== undefined) { state.meetingIdx = Number(btn.dataset.meetingIdx); renderBody(); return; }
        if (btn.dataset.agentsView) { state.agentsView = btn.dataset.agentsView; renderBody(); return; }
        if (btn.dataset.usageDay !== undefined) { state.usageDayIdx = Number(btn.dataset.usageDay); renderBody(); return; }
        if (btn.dataset.usageMetric) { state.usageMetric = btn.dataset.usageMetric; renderBody(); return; }
        if (btn.dataset.sessionId) { const s = state.sessions.find(x => x.id === btn.dataset.sessionId); if (s && s.status === 'Waiting') triggerApproval(); else if (s) showToast(`Focused terminal: ${s.project}`); return; }
        if (btn.dataset.calDay) { state.calDay = btn.dataset.calDay; state.selectedEventId = null; renderBody(); return; }
        if (btn.dataset.eventId) { state.selectedEventId = btn.dataset.eventId; renderBody(); return; }
        if (btn.dataset.copyText) { copyText(btn.dataset.copyText); return; }
        if (btn.dataset.readInbox) { const n = state.inbox.find(x => x.id === btn.dataset.readInbox); if (n) { n.unread = false; renderTopbar(); renderBody(); } return; }
        if (btn.dataset.setSec) { state.settingsSection = btn.dataset.setSec; renderBody(); return; }
        if (btn.dataset.setThemeIn) { state.theme = btn.dataset.setThemeIn; renderAll(); return; }
        if (btn.dataset.setAccentIn) { state.accent = btn.dataset.setAccentIn; renderAll(); return; }
        if (btn.dataset.setStyleIn) { state.style = btn.dataset.setStyleIn; renderAll(); return; }
        if (btn.dataset.toggleSet && btn.dataset.toggleSet in state) { state[btn.dataset.toggleSet] = !state[btn.dataset.toggleSet]; renderAll(); return; }
        if (btn.dataset.step) {
          const k = btn.dataset.step, d = Number(btn.dataset.delta);
          if (k === 'focusDur') { state.focusDur = Math.max(5, Math.min(60, state.focusDur + d)); state.focusLeft = state.focusDur * 60; }
          if (k === 'breakDur') state.breakDur = Math.max(1, Math.min(30, state.breakDur + d));
          if (k === 'countdownDur') { state.countdownDur = Math.max(1, Math.min(90, state.countdownDur + d)); state.countdownLeft = state.countdownDur * 60; }
          if (k === 'dayStart') state.dayStart = Math.max(5, Math.min(state.dayEnd - 1, state.dayStart + d));
          if (k === 'dayEnd') state.dayEnd = Math.max(state.dayStart + 1, Math.min(23, state.dayEnd + d));
          renderBody(); return;
        }
        if (btn.dataset.decision) {
          const act = btn.dataset.decision;
          if (act === 'allow') { logTerminal('✓ Allowed from LiteNotch → cargo test passed (48 ok)', 'ok'); showToast('Allowed command in Claude Code'); }
          else if (act === 'deny') { logTerminal('✕ Denied from LiteNotch → halted tool call', 'warn'); showToast('Denied command'); }
          else { logTerminal('↗ Returned approval prompt to Terminal', 'dim'); showToast('Handed back to Terminal'); }
          state.decision = null; renderAll(); return;
        }
        if (btn.dataset.qOpt !== undefined && state.decision?.kind === 'question') {
          const idx = Number(btn.dataset.qOpt), step = state.decision.step, q = QUESTIONS[step], cur = state.decision.answers[step] || [];
          state.decision.answers[step] = q.multi ? (cur.includes(idx) ? cur.filter(x => x !== idx) : [...cur, idx]) : [idx];
          renderBody(); return;
        }
        if (btn.dataset.qNav && state.decision?.kind === 'question') {
          const nav = btn.dataset.qNav;
          if (nav === 'back' && state.decision.step > 0) { state.decision.step -= 1; renderBody(); }
          else if (nav === 'skip' || nav === 'next') {
            if (state.decision.step < QUESTIONS.length - 1) { state.decision.step += 1; renderBody(); }
            else { logTerminal('✓ Submitted 3 answers from LiteNotch to Claude Code', 'ok'); showToast('Answers sent to Claude Code'); state.decision = null; renderAll(); }
          }
          return;
        }
      });

      shell.addEventListener('input', (e) => {
        if (e.target.id === 'clipSearchInput') {
          state.clipQuery = e.target.value; const pos = e.target.selectionStart; renderBody();
          const inp = $('clipSearchInput'); if (inp) { inp.focus(); inp.setSelectionRange(pos, pos); }
        } else if (e.target.id === 'qOtherInput' && state.decision?.kind === 'question') {
          state.decision.other[state.decision.step] = e.target.value;
        }
      });
    }

    $('btnTriggerApproval')?.addEventListener('click', triggerApproval);
    $('btnTriggerQuestion')?.addEventListener('click', triggerQuestion);
    $('btnTriggerPeek')?.addEventListener('click', cyclePeek);
    $('btnTriggerBanner')?.addEventListener('click', triggerBanner);
    $('btnToggleNotch')?.addEventListener('click', () => { state.banner = false; state.decision = null; state.open = !state.open; renderAll(); });
    document.querySelectorAll('[data-set-style]').forEach(b => b.addEventListener('click', () => { state.style = b.dataset.setStyle; renderAll(); }));
    document.querySelectorAll('[data-set-theme]').forEach(b => b.addEventListener('click', () => { state.theme = b.dataset.setTheme; renderAll(); }));
    document.querySelectorAll('[data-set-accent]').forEach(b => b.addEventListener('click', () => { state.accent = b.dataset.setAccent; renderAll(); }));
    document.addEventListener('keydown', (e) => { if (e.key === 'Escape' && anchor) { if (state.decision) { state.decision = null; renderAll(); } else if (state.open) { state.open = false; renderAll(); } } });
  }

  function startTick() {
    setInterval(() => {
      let dirtyClosed = false, dirtyBody = false;
      if (state.playing) {
        const t = TRACKS[state.trackIdx]; t.elapsed = (t.elapsed + 1) % t.duration;
        if (state.peekMode === 'music') dirtyClosed = true;
        if (state.open && !state.decision && (state.tab === 'music' || (state.tab === 'home' && state.homeCard === 2))) dirtyBody = true;
      }
      if (state.focusRunning && state.focusLeft > 0) {
        state.focusLeft -= 1;
        if (state.peekMode === 'timer') dirtyClosed = true;
        if (state.open && !state.decision && (state.tab === 'home' || (state.tab === 'timer' && state.timerMode === 'focus'))) dirtyBody = true;
      }
      if (state.countdownRunning && state.countdownLeft > 0) {
        state.countdownLeft -= 1;
        if (state.open && !state.decision && state.tab === 'timer' && state.timerMode === 'timer') dirtyBody = true;
      }
      if (state.meetingRunning) {
        const cur = state.meetingItems[state.meetingIdx];
        if (cur && cur.left > 0) { cur.left -= 1; if (state.open && !state.decision && state.tab === 'timer' && state.timerMode === 'meeting') dirtyBody = true; }
      }
      if (state.decision && state.decision.remaining > 0) {
        state.decision.remaining -= 1; renderTopbar();
        if (state.decision.remaining === 0) { logTerminal('⏱ Decision timed out → returned to Terminal', 'dim'); state.decision = null; renderAll(); return; }
      }
      if (dirtyClosed) renderClosedWings();
      if (dirtyBody) renderBody();
    }, 1000);
  }

  document.addEventListener('DOMContentLoaded', () => {
    if ($('notchAnchor')) { bindEvents(); renderAll(); startTick(); }
  });
})();
