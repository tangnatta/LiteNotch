#include "lneq.h"

#include <math.h>
#include <stdlib.h>
#include <string.h>

/// Ring per channel: look-ahead (at most 1.5 ms at 192 kHz = 288) plus the FIR's 6.
#define LNEQ_RING 512
/// Channels the limiter sees at all (the first 16 delayed and detected).
#define LNEQ_ALL 64
/// 4x true-peak interpolator: 3 phases between samples, 12 taps each.
#define LNEQ_TAPS 12
/// The ceiling, -1 dBTP (EBU R 128, AES TD1008).
#define LNEQ_CEIL_DB (-1.0f)
/// Blocks whose sample peak is under -6 dBFS skip the oversampling: an
/// inter-sample over exceeds the sample peak by about 3 dB at worst for
/// real signals (a sine at fs/4 sampled 45 degrees off), so 5 dB of margin
/// below the ceiling is never reached; the clipper is the backstop for
/// pathological ones.
#define LNEQ_TP_SKIP 0.5011872f

struct lneq {
    int32_t active;
    /// The gain's bits, so it is stored and read whole.
    uint32_t gain;
    /// Per slot: every band identity and no pre-gain, so filtering is skipped.
    int32_t flat[2];
    float coeffs[2][LNEQ_COEFFS];
    float state[LNEQ_CHANNELS][LNEQ_BANDS][2];
    /// Per slot: a band that is identity (0 dB) is skipped.
    uint8_t identity[2][LNEQ_BANDS];

    // The limiter (feed-forward, gain in dB; Giannoulis, Massberg & Reiss,
    // JAES 2012), with ITU-R BS.1770-5 Annex 2 true-peak detection.
    /// The rate asked for (bits of a float), picked up and reset on the audio thread.
    uint32_t pending_rate;
    float rate;
    /// Look-ahead in frames (1.5 ms); output is delayed by `look + 5`.
    uint32_t look;
    float release;  // per-frame coefficient, ~100 ms
    float ring[LNEQ_CHANNELS][LNEQ_RING];
    uint32_t pos;
    /// Sliding minimum of the target gain (dB) over `look` frames: a monotonic deque.
    float dq_val[LNEQ_RING];
    uint32_t dq_at[LNEQ_RING];
    uint32_t dq_head, dq_tail;
    uint32_t frame;
    float smooth;     // dB, after release
    float box[LNEQ_RING];
    double box_sum;
    uint32_t box_pos;
    float fir[3][LNEQ_TAPS];
    int32_t mode;      // 0 off, 1 sample peak, 2 true peak (benchmarks only)
    int32_t optimize;  // skip identity bands and quiet blocks' oversampling (benchmarks only)
    uint64_t clips;    // samples the clipper changed
    /// Set once the tap gave a sample that is not 0 (`lneq_heard`).
    int32_t heard;
};

/// A 49-tap windowed sinc for 4x (zeros every 4 from its centre, so phase 0
/// is the sample itself), split into 3 phases of 12, each normalised to 1 at DC.
static void design_fir(lneq *e) {
    for (int p = 1; p <= 3; p++) {
        double sum = 0;
        for (int k = 0; k < LNEQ_TAPS; k++) {
            int m = 4 * k + p;
            double x = (m - 24) / 4.0;
            double sinc = sin(M_PI * x) / (M_PI * x);
            double w = 0.42 - 0.5 * cos(2 * M_PI * m / 48.0) + 0.08 * cos(4 * M_PI * m / 48.0);  // Blackman
            e->fir[p - 1][k] = (float)(sinc * w);
            sum += sinc * w;
        }
        for (int k = 0; k < LNEQ_TAPS; k++) e->fir[p - 1][k] /= (float)sum;
    }
}

static void reset_limiter(lneq *e, float rate) {
    if (!(rate >= 8000 && rate <= 192000)) rate = 48000;
    e->rate = rate;
    uint32_t look = (uint32_t)(rate * 0.0015f + 0.5f);
    e->look = look < LNEQ_TAPS ? LNEQ_TAPS : look;
    e->release = expf(-1.0f / (0.1f * rate));
    memset(e->ring, 0, sizeof e->ring);
    memset(e->box, 0, sizeof e->box);
    e->pos = e->dq_head = e->dq_tail = e->frame = e->box_pos = 0;
    e->box_sum = 0;
    e->smooth = 0;
}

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
    for (int b = 0; b < LNEQ_BANDS; b++) e->identity[0][b] = e->identity[1][b] = 1;
    lneq_set_gain(e, 1);
    design_fir(e);
    e->mode = 2;
    e->optimize = 1;
    reset_limiter(e, 48000);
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
    for (int b = 0; b < LNEQ_BANDS; b++) e->identity[next][b] = memcmp(id + b * 5, coeffs + b * 5, sizeof(float) * 5) == 0;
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

void lneq_set_rate(lneq *e, double rate) {
    float r = (float)rate;
    uint32_t bits;
    memcpy(&bits, &r, sizeof bits);
    __atomic_store_n(&e->pending_rate, bits, __ATOMIC_RELEASE);
}

uint32_t lneq_latency(lneq *e) { return e->look + 5; }

void lneq_bench_mode(lneq *e, int32_t limiter, int32_t optimize) {
    e->mode = limiter;
    e->optimize = optimize;
}

uint64_t lneq_clip_count(lneq *e) { return e->clips; }

int32_t lneq_heard(lneq *e) { return __atomic_load_n(&e->heard, __ATOMIC_RELAXED); }

static void take_rate(lneq *e) {
    uint32_t bits = __atomic_exchange_n(&e->pending_rate, 0, __ATOMIC_ACQUIRE);
    if (!bits) return;
    float r;
    memcpy(&r, &bits, sizeof r);
    reset_limiter(e, r);
}

/// One frame's target gain in dB (0 or a cut to the ceiling) from its peak.
static inline float target_db(float peak) {
    static const float ceil_lin = 0.8912509f;  // -1 dB
    if (peak <= ceil_lin) return 0;
    return LNEQ_CEIL_DB - 20.0f * log10f(peak);
}

/// The limiter and the clipper over `channels` channels, each at `ch[i]`
/// with stride `stride[i]`, linked (one gain for all). Output is the input
/// delayed by `lneq_latency`.
static void limit(lneq *e, float **ch, const uint32_t *stride, uint32_t channels, uint32_t frames) {
    uint32_t nc = channels < LNEQ_CHANNELS ? channels : LNEQ_CHANNELS;
    // shortcut: channels past 16 get the gain undelayed (they would drift by the look-ahead); no output has that many.
    int tp = e->mode == 2;
    if (tp && e->optimize) {
        float block = 0;
        for (uint32_t c = 0; c < channels; c++)
            for (uint32_t f = 0; f < frames; f++) {
                float a = fabsf(ch[c][f * stride[c]]);
                block = a > block ? a : block;
            }
        if (block < LNEQ_TP_SKIP) tp = 0;
    }
    const uint32_t L = e->look, D = e->look + 5, M = LNEQ_RING - 1;
    float gain_lin = 1;
    for (uint32_t f = 0; f < frames; f++) {
        uint32_t w = e->pos;
        float peak = 0;
        for (uint32_t c = 0; c < nc; c++) {
            float x = ch[c][f * stride[c]];
            if (!(x == x) || x > 1e30f || x < -1e30f) x = 0;  // NaN and inf become silence
            e->ring[c][w] = x;
            // Detection for the sample 6 frames back: it and, with true peak,
            // the 3 points between it and the next (4x).
            float s = fabsf(e->ring[c][(w - 6) & M]);
            peak = s > peak ? s : peak;
            if (tp) {
                for (int p = 0; p < 3; p++) {
                    float acc = 0;
                    for (int k = 0; k < LNEQ_TAPS; k++) acc += e->ring[c][(w - k) & M] * e->fir[p][k];
                    acc = fabsf(acc);
                    peak = acc > peak ? acc : peak;
                }
            }
        }
        if (e->mode == 0) peak = 0;
        // Sliding minimum over the last L targets.
        float t = target_db(peak);
        while (e->dq_tail != e->dq_head && e->dq_val[(e->dq_tail - 1) & M] >= t) e->dq_tail--;
        e->dq_val[e->dq_tail & M] = t;
        e->dq_at[e->dq_tail & M] = e->frame;
        e->dq_tail++;
        while (e->frame - e->dq_at[e->dq_head & M] >= L) e->dq_head++;
        float m = e->dq_val[e->dq_head & M];
        // Down at once, up with the release (dB domain).
        e->smooth = m < e->smooth ? m : m + (e->smooth - m) * e->release;
        if (e->smooth > -1e-6f) e->smooth = m < 0 ? e->smooth : 0;
        // A box average over L frames: reaches the minimum exactly when the delayed sample plays.
        e->box_sum += e->smooth - e->box[e->box_pos];
        e->box[e->box_pos] = e->smooth;
        e->box_pos = e->box_pos + 1 == L ? 0 : e->box_pos + 1;
        float avg = (float)(e->box_sum / L);
        if (avg > -1e-6f) {
            avg = 0;
            if (e->box_sum > -1e-3) e->box_sum = 0;
        }
        gain_lin = avg == 0 ? 1 : powf(10, avg / 20);
        for (uint32_t c = 0; c < nc; c++) {
            float y = e->ring[c][(w - D) & M] * gain_lin;
            float z = lneq_soft_clip(y);
            e->clips += z != y;
            ch[c][f * stride[c]] = z;
        }
        e->pos = (w + 1) & M;
        e->frame++;
    }
    for (uint32_t c = nc; c < channels; c++)
        for (uint32_t f = 0; f < frames; f++) ch[c][f * stride[c]] = lneq_soft_clip(ch[c][f * stride[c]] * gain_lin);
}

void lneq_process(lneq *e, float *buf, uint32_t frames, uint32_t channels) {
    take_rate(e);
    uint32_t bits = __atomic_load_n(&e->gain, __ATOMIC_RELAXED);
    float g;
    memcpy(&g, &bits, sizeof g);
    lneq_run(e, buf, frames, channels, 0);
    if (g != 1)
        for (uint32_t k = 0; k < frames * channels; k++) buf[k] *= g;
    float *ch[LNEQ_ALL];
    uint32_t stride[LNEQ_ALL];
    uint32_t n = channels < LNEQ_ALL ? channels : LNEQ_ALL;
    for (uint32_t c = 0; c < n; c++) {
        ch[c] = buf + c;
        stride[c] = channels;
    }
    limit(e, ch, stride, n, frames);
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
        int pre_done = pre == 1;
        for (int b = 0; b < LNEQ_BANDS; b++) {
            if (e->optimize && e->identity[slot][b]) continue;
            const float *q = c + b * 5;
            float b0 = q[0], b1 = q[1], b2 = q[2], a1 = q[3], a2 = q[4];
            float z1 = e->state[k][b][0], z2 = e->state[k][b][1];
            for (uint32_t f = 0; f < frames; f++) {
                float *s = &buf[f * channels + ch];
                float x = pre_done ? *s : *s * pre;
                // Transposed direct form II.
                float y = b0 * x + z1;
                z1 = b1 * x - a1 * y + z2;
                z2 = b2 * x - a2 * y;
                *s = y;
            }
            pre_done = 1;
            // Denormals and a blown-up filter never stay.
            if (!(z1 > -1e6f && z1 < 1e6f) || !(z2 > -1e6f && z2 < 1e6f)) z1 = z2 = 0;
            e->state[k][b][0] = z1;
            e->state[k][b][1] = z2;
        }
        if (!pre_done)
            for (uint32_t f = 0; f < frames; f++) buf[f * channels + ch] *= pre;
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
#if defined(__aarch64__)
    // Flush denormals while this buffer runs; put back after, since a caller's
    // thread (a test on the main thread) must not keep it: FTZ changed layout.
    uint64_t fpcr = __builtin_arm_rsr64("fpcr");
    __builtin_arm_wsr64("fpcr", fpcr | (1ULL << 24));
#endif
    take_rate(e);
    float *ch[LNEQ_ALL];
    uint32_t stride[LNEQ_ALL];
    uint32_t nch = 0, frames = UINT32_MAX;
    uint32_t first = 0;
    // The aggregate lists its output device's own input streams (a headset's or
    // a USB interface's microphone) before the tap's one stereo stream, so the
    // tap is the last input buffer; pairing from the first played the mic.
    // shortcut: buffers are paired in order as Float32 from there; an output laid out unlike the tap's stereo mix plays unmatched.
    UInt32 skip = input && input->mNumberBuffers ? input->mNumberBuffers - 1 : 0;
    for (UInt32 i = 0; i < output->mNumberBuffers; i++) {
        AudioBuffer *o = &output->mBuffers[i];
        if (!o->mData) continue;
        uint32_t channels = o->mNumberChannels ? o->mNumberChannels : 1;
        uint32_t on = o->mDataByteSize / sizeof(float);
        uint32_t n = 0;
        if (input && skip + i < input->mNumberBuffers && input->mBuffers[skip + i].mData) {
            n = input->mBuffers[skip + i].mDataByteSize / sizeof(float);
            if (n > on) n = on;
            memcpy(o->mData, input->mBuffers[skip + i].mData, n * sizeof(float));
            // The input, not the output: a muted app (gain 0) is silent on purpose.
            if (!__atomic_load_n(&e->heard, __ATOMIC_RELAXED)) {
                const float *in = input->mBuffers[skip + i].mData;
                for (uint32_t k = 0; k < n; k++)
                    if (in[k] != 0) {
                        __atomic_store_n(&e->heard, 1, __ATOMIC_RELAXED);
                        break;
                    }
            }
        }
        if (n < on) memset((float *)o->mData + n, 0, (on - n) * sizeof(float));
        lneq_run(e, o->mData, on / channels, channels, first);
        float *s = o->mData;
        if (g != 1)
            for (uint32_t k = 0; k < on; k++) s[k] *= g;
        for (uint32_t c = 0; c < channels && nch < LNEQ_ALL; c++) {
            ch[nch] = s + c;
            stride[nch] = channels;
            nch++;
        }
        uint32_t fr = on / channels;
        frames = frames < fr ? frames : fr;
        first += channels;
    }
    // One limiter over every channel of every buffer, linked.
    if (nch) limit(e, ch, stride, nch, frames);
#if defined(__aarch64__)
    __builtin_arm_wsr64("fpcr", fpcr);
#endif
    return noErr;
}

OSStatus lneq_mix_ioproc(AudioObjectID device, const AudioTimeStamp *now, const AudioBufferList *input,
                         const AudioTimeStamp *inputTime, AudioBufferList *output, const AudioTimeStamp *outputTime,
                         void *client) {
    // The same path: the global EQ's gain is 1.
    return lneq_ioproc(device, now, input, inputTime, output, outputTime, client);
}
