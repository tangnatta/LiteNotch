# 0024. A look-ahead true-peak limiter and soft clipper on every audio path

- **Status:** Accepted
- **Date:** Dec 2026

## Context

The EQ, per-app gain up to 120 % and presets can push audio over full scale. macOS only hard-clips at the device.

## Decision

Every LiteNotch audio path runs EQ → gain and pre-gain → look-ahead true-peak limiter → soft clipper (`lneq.c`). Limiter: feed-forward, gain in dB (Giannoulis, Massberg & Reiss 2012), ceiling −1 dBTP (EBU R 128, AES TD1008), 1.5 ms look-ahead, linked channels. True peak per BS.1770-5 Annex 2 (4× oversampling, detection only), skipped for blocks under −6 dBFS. Soft clipper as the backstop. Always on, whatever Match loudness says: it is speaker protection, not a sound choice. Realtime-safe: no allocation, lock or runtime call on the audio thread.

## Consequences

- Output is delayed by about 1.6 ms at 48 kHz.
- Measured cost: EQ 25 ns/frame, with true peak 26 (quiet) to 49 (loud) ns/frame; vDSP was not needed.
- Nobody has listened to it in the running app.

## Alternatives tried and dropped

None recorded.
