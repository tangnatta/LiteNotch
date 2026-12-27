// The equalizer's realtime part (Utilities › Equalizer): a cascade of
// biquads run in a Core Audio IOProc. In C so the audio thread provably
// does no allocation, lock or Swift/ObjC runtime call. Coefficients are
// computed in Swift (`EQMath`) and handed over through two slots and an
// atomic index (`lneq_load`).
#ifndef LNEQ_H
#define LNEQ_H

#include <CoreAudio/CoreAudio.h>
#include <stdint.h>

#define LNEQ_BANDS 10
/// b0 b1 b2 a1 a2 per band (a0 = 1), then the linear pre-gain.
#define LNEQ_COEFFS (LNEQ_BANDS * 5 + 1)
/// Channels with their own filter state; more are passed through at the pre-gain.
#define LNEQ_CHANNELS 16

typedef struct lneq lneq;

/// Flat coefficients in both slots, zeroed state; NULL when out of memory.
lneq *lneq_new(void);
void lneq_free(lneq *e);
/// Off the audio thread: copies `LNEQ_COEFFS` floats into the idle slot, then
/// publishes it (release). Filter state is kept, so a change does not click.
void lneq_load(lneq *e, const float *coeffs);
/// Filters `frames` interleaved frames of `channels` in place; `first` is the
/// filter-state index of its first channel.
void lneq_run(lneq *e, float *buf, uint32_t frames, uint32_t channels, uint32_t first);
/// Off the audio thread: the gain `lneq_mix_ioproc` plays at (the volume
/// mixer's level; 0 mutes).
void lneq_set_gain(lneq *e, float gain);
/// The limiter on every path: unity for |x| <= 0.9, above it a tanh knee that
/// never reaches 1; monotonic, no allocation or lock.
float lneq_soft_clip(float x);
/// The IOProc; its client data is an `lneq *`.
OSStatus lneq_ioproc(AudioObjectID device, const AudioTimeStamp *now, const AudioBufferList *input,
                     const AudioTimeStamp *inputTime, AudioBufferList *output, const AudioTimeStamp *outputTime,
                     void *client);

/// The volume mixer's IOProc: the tap times the gain, then the filter (when not flat).
OSStatus lneq_mix_ioproc(AudioObjectID device, const AudioTimeStamp *now, const AudioBufferList *input,
                         const AudioTimeStamp *inputTime, AudioBufferList *output, const AudioTimeStamp *outputTime,
                         void *client);

#endif
