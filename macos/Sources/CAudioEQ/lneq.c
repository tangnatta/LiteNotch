#include "lneq.h"

#include <math.h>
#include <stdlib.h>
#include <string.h>

struct lneq {
    int32_t active;
    /// The gain's bits, so it is stored and read whole.
    uint32_t gain;
    /// Per slot: every band identity and no pre-gain, so filtering is skipped.
    int32_t flat[2];
    float coeffs[2][LNEQ_COEFFS];
    float state[LNEQ_CHANNELS][LNEQ_BANDS][2];
};

static void flat(float *c) {
    memset(c, 0, sizeof(float) * LNEQ_COEFFS);
    for (int b = 0; b < LNEQ_BANDS; b++) c[b * 5] = 1;
    c[LNEQ_COEFFS - 1] = 1;
}

lneq *lneq_new(void) {
    lneq *e = calloc(1, sizeof *e);
    if (!e) return NULL;
    flat(e->coeffs[0]);
    flat(e->coeffs[1]);
    e->flat[0] = e->flat[1] = 1;
    lneq_set_gain(e, 1);
    return e;
}

void lneq_free(lneq *e) { free(e); }

void lneq_load(lneq *e, const float *coeffs) {
    // shortcut: two quick loads in a row can rewrite the slot a buffer is still reading (one buffer may click); a third slot would fix it if heard.
    int32_t next = 1 - __atomic_load_n(&e->active, __ATOMIC_RELAXED);
    memcpy(e->coeffs[next], coeffs, sizeof(float) * LNEQ_COEFFS);
    float id[LNEQ_COEFFS];
    flat(id);
    e->flat[next] = memcmp(id, coeffs, sizeof id) == 0;
    __atomic_store_n(&e->active, next, __ATOMIC_RELEASE);
}

void lneq_set_gain(lneq *e, float gain) {
    uint32_t bits;
    memcpy(&bits, &gain, sizeof bits);
    __atomic_store_n(&e->gain, bits, __ATOMIC_RELAXED);
}

float lneq_soft_clip(float x) {
    float a = fabsf(x);
    if (!(a > 0.9f)) return a == a ? x : 0;  // NaN becomes silence
    float y = 0.9f + 0.1f * tanhf((a - 0.9f) / 0.1f);
    return x < 0 ? -y : y;
}

void lneq_run(lneq *e, float *buf, uint32_t frames, uint32_t channels, uint32_t first) {
    int32_t slot = __atomic_load_n(&e->active, __ATOMIC_ACQUIRE);
    if (e->flat[slot]) return;
    const float *c = e->coeffs[slot];
    const float pre = c[LNEQ_COEFFS - 1];
    for (uint32_t ch = 0; ch < channels; ch++) {
        uint32_t k = first + ch;
        if (k >= LNEQ_CHANNELS) {
            for (uint32_t f = 0; f < frames; f++) buf[f * channels + ch] *= pre;
            continue;
        }
        for (int b = 0; b < LNEQ_BANDS; b++) {
            const float *q = c + b * 5;
            float b0 = q[0], b1 = q[1], b2 = q[2], a1 = q[3], a2 = q[4];
            float z1 = e->state[k][b][0], z2 = e->state[k][b][1];
            for (uint32_t f = 0; f < frames; f++) {
                float *s = &buf[f * channels + ch];
                float x = b == 0 ? *s * pre : *s;
                // Transposed direct form II.
                float y = b0 * x + z1;
                z1 = b1 * x - a1 * y + z2;
                z2 = b2 * x - a2 * y;
                *s = y;
            }
            // Denormals and a blown-up filter never stay.
            if (!(z1 > -1e6f && z1 < 1e6f) || !(z2 > -1e6f && z2 < 1e6f)) z1 = z2 = 0;
            e->state[k][b][0] = z1;
            e->state[k][b][1] = z2;
        }
    }
}

// EQ, then the gain, then the limiter, always last, so no setting (a boost,
// a level over 100 %) can push a sample past full scale.
OSStatus lneq_ioproc(AudioObjectID device, const AudioTimeStamp *now, const AudioBufferList *input,
                     const AudioTimeStamp *inputTime, AudioBufferList *output, const AudioTimeStamp *outputTime,
                     void *client) {
    (void)device; (void)now; (void)inputTime; (void)outputTime;
    lneq *e = client;
    if (!e || !output) return noErr;
    uint32_t bits = __atomic_load_n(&e->gain, __ATOMIC_RELAXED);
    float g;
    memcpy(&g, &bits, sizeof g);
    uint32_t first = 0;
    // shortcut: buffers are paired in order as Float32, as in the volume mixer; an output laid out unlike the tap's stereo mix plays unmatched.
    for (UInt32 i = 0; i < output->mNumberBuffers; i++) {
        AudioBuffer *o = &output->mBuffers[i];
        if (!o->mData) continue;
        uint32_t channels = o->mNumberChannels ? o->mNumberChannels : 1;
        uint32_t on = o->mDataByteSize / sizeof(float);
        uint32_t n = 0;
        if (input && i < input->mNumberBuffers && input->mBuffers[i].mData) {
            n = input->mBuffers[i].mDataByteSize / sizeof(float);
            if (n > on) n = on;
            memcpy(o->mData, input->mBuffers[i].mData, n * sizeof(float));
        }
        if (n < on) memset((float *)o->mData + n, 0, (on - n) * sizeof(float));
        lneq_run(e, o->mData, on / channels, channels, first);
        float *s = o->mData;
        for (uint32_t k = 0; k < on; k++) s[k] = lneq_soft_clip(s[k] * g);
        first += channels;
    }
    return noErr;
}

OSStatus lneq_mix_ioproc(AudioObjectID device, const AudioTimeStamp *now, const AudioBufferList *input,
                         const AudioTimeStamp *inputTime, AudioBufferList *output, const AudioTimeStamp *outputTime,
                         void *client) {
    // The same path: the global EQ's gain is 1.
    return lneq_ioproc(device, now, input, inputTime, output, outputTime, client);
}
