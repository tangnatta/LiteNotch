# Audio: equalizer, mixer, limiter

All in the Utilities tab, shell-side (`Mixer.swift`, `Equalizer.swift`,
`macos/Sources/CAudioEQ/lneq.c`). Nothing runs unless a feature needs it.

## Volume mixer ([ADR 0054](../adr/0054-mixer-taps-only-while-needed.md))

- Rows: microphone, speaker, then apps. Apps are Core Audio process objects
  grouped under their app (a Dock app, a bundle-id prefix, the nearest Dock
  parent, else the process). Safari's sound comes from
  `com.apple.WebKit.GPU`.
- Mute and volume per app use a private process tap (macOS 14.2+) read by a
  private aggregate device on the current output, through a C IOProc. The gain
  is level squared, up to 120 % (about +3 dB). A tap exists only while needed;
  at 100 %, unmuted, no preset, nothing runs.
- A muted tap silences its processes only while a running device reads it; the
  first version made a tap and never read it, so Mute did nothing.
- Choices are remembered per bundle id in `settings.mixer.apps` (at most 50)
  and applied from launch.
- Taps need the system audio recording permission
  (`NSAudioCaptureUsageDescription`); there is no public way to ask whether it
  is granted, so the first mute explains first.
- Listeners only while the page or overview card is on screen or a tap exists.
  No timer.
- Buffers are paired in order as Float32; an output whose layout differs from
  the tap's stereo mix would not match (a shortcut noted in the code).

## Equalizer

- Ten bands (32 Hz to 16 kHz), ±12 dB in whole dB. A preset library: five
  built-ins (Flat, Bass boost, Vocal, Treble boost, Loudness) and the user's own
  (at most 100). All apps is Off or one preset; each app can follow it, be Off,
  or use its own preset.
- While All apps is on a non-flat preset: one muted private global tap that
  leaves out LiteNotch's own process and every process the mixer already taps
  (else a scaled app would play twice and a muted one aloud).
- Ten RBJ peaking biquads (Q 1.41, transposed direct form II) per channel,
  state for 16 channels. Coefficients are computed in Swift and handed over
  with two slots and an atomic index: no lock or allocation on the audio
  thread.
- **Match loudness** (on by default): a static BS.1770-5 K-weighted pre-gain
  per preset ([ADR 0023](../adr/0023-eq-match-loudness.md)).

## Protection chain ([ADR 0024](../adr/0024-true-peak-limiter.md))

Every LiteNotch path: EQ → gain and pre-gain → look-ahead true-peak limiter at
−1 dBTP → soft clipper. Always on. Realtime-safe; FTZ set per buffer and put
back; bands at 0 dB skipped; quiet blocks not oversampled. Output is delayed by
about 1.6 ms at 48 kHz. Channels past 16 get the gain and clipper undelayed (a
shortcut in the code).

## Tests

`LimiterTests` (synthetic signals, cost per frame), `MixerTests`,
`EqualizerE2ETests` and `MixerE2ETests` (skipped unless
`LITENOTCH_EQ_E2E=1` / `LITENOTCH_MIXER_E2E=1`; need the audio recording
permission and play a quiet tone). Nothing reads the output past the tap, so no
test proves the sound changed, and nobody has listened in the running app.

## Also audio

- **Sound** on timer and break ends: the core emits `Effect::PlaySound` with a
  name from `SOUNDS` (letters only, checked twice); the platform runs `afplay`
  on `/System/Library/Sounds/<name>`.
- **Volume and brightness keys** in the notch: see
  [ADR 0053](../adr/0053-level-hud-event-tap.md).
- A music visualiser from a Core Audio tap was removed for cost
  ([ADR 0047](../adr/0047-removed-audio-tap-visualiser.md)).
