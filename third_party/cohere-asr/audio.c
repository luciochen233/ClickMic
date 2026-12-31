/* The Transcribe 2 log-mel frontend. */
#include "internal.h"
#include <math.h>
#include <string.h>

#define PI 3.14159265358979323846
/* Length-seeded MT19937 and groups of eight Box-Muller pairs, as in the
 * CPU feature extractor. Generating noise before pre-emphasis matters on
 * recordings with long silent regions. */
typedef struct {
    uint32_t s[624];
    int next;
} mt;
static float uniform(mt *g) {
    int i = g->next;
    uint32_t y = (g->s[i] & 0x80000000u) | (g->s[(i + 1) % 624] & 0x7fffffffu);
    y = g->s[i] = g->s[(i + 397) % 624] ^ (y >> 1) ^ ((0u - (y & 1)) & 0x9908b0dfu);
    g->next = (i + 1) % 624;
    y ^= y >> 11;
    y ^= (y << 7) & 0x9d2c5680u;
    y ^= (y << 15) & 0xefc60000u;
    y ^= y >> 18;
    return (y & 0xffffff) * 0x1p-24f;
}
static void preemphasis(float *x, const float *pcm, int n) {
    mt g = {{(uint32_t)n}, 0};
    for (int i = 1; i < 624; i++) {
        uint32_t a = g.s[i - 1];
        g.s[i] = 1812433253u * (a ^ (a >> 30)) + i;
    }
    for (int i = 0; i < n; i++) x[i] = uniform(&g);
    for (int i = 0; i < n; i += 16) {
        int start = i;
        if (i + 16 > n) {
            start = n - 16;
            for (int j = start; j < n; j++) x[j] = uniform(&g);
        }
        for (int j = start; j < start + 8; j++) {
            float mag = sqrtf(-2 * logf(1 - x[j])) * 1e-5f;
            float theta = (float)(2 * PI) * x[j + 8];
            x[j] = pcm[j] + mag * cosf(theta);
            x[j + 8] = pcm[j + 8] + mag * sinf(theta);
        }
    }
    for (int i = n - 1; i > 0; i--) x[i] -= .97f * x[i - 1];
}

static double mel_hz(double m) {
    return m < 15 ? m * (200.0 / 3) : 1000 * exp((m - 15) * log(6.4) / 27);
}
static void fft(float *re, float *im, const float *cs, const float *sn) {
    /* Bit-reversed input, decimation in time. */
    for (int s = 1; s < 512; s *= 2) {
        for (int i = 0; i < 512; i += 2 * s)
            for (int j = 0; j < s; j++) {
                int k = j * 256 / s, a = i + j, b = a + s;
                float r = re[b] * cs[k] - im[b] * sn[k], t = re[b] * sn[k] + im[b] * cs[k];
                re[b] = re[a] - r;
                im[b] = im[a] - t;
                re[a] += r;
                im[a] += t;
            }
    }
}
void log_mel(float *features, const float *pcm, int n) {
    int frames = n / 160;
    /* The trailing region is scratch provided by the caller. */
    float *x = features + MAX_FRAMES * BANDS;
    preemphasis(x, pcm, n);
    float cs[256], sn[256], window[400], filters[BANDS][257];
    int lo[BANDS], hi[BANDS], reverse[512];
    for (int i = 0; i < 256; i++) {
        cs[i] = cos(-2 * PI * i / 512);
        sn[i] = sin(-2 * PI * i / 512);
    }
    for (int i = 0; i < 400; i++) window[i] = .5 - .5 * cos(2 * PI * i / 399);
    reverse[0] = 0;
    for (int i = 1; i < 512; i++) reverse[i] = (reverse[i >> 1] >> 1) | ((i & 1) << 8);
    double step = (15 + 27 * log(8) / log(6.4)) / (BANDS + 1);
    for (int b = 0; b < BANDS; b++) {
        double left = mel_hz(b * step), mid = mel_hz((b + 1) * step),
               right = mel_hz((b + 2) * step);
        lo[b] = (int)ceil(left * 512 / RATE);
        hi[b] = (int)fmin(256, floor(right * 512 / RATE));
        for (int j = lo[b]; j <= hi[b]; j++) {
            double hz = j * (RATE / 512.0);
            filters[b][j] =
                fmax(0, fmin((hz - left) / (mid - left), (right - hz) / (right - mid))) * 2 /
                (right - left);
        }
    }
    for (int t = 0; t < frames; t++) {
        float re[512] = {0}, im[512] = {0};
        for (int j = 0; j < 400; j++) {
            int k = t * 160 + j - 200;
            if (k >= 0 && k < n) re[reverse[j + 56]] = x[k] * window[j];
        }
        fft(re, im, cs, sn);
        for (int j = 0; j <= 256; j++) re[j] = re[j] * re[j] + im[j] * im[j];
        for (int b = 0; b < BANDS; b++) {
            float power = 0;
            for (int j = lo[b]; j <= hi[b]; j++) power += filters[b][j] * re[j];
            features[t * BANDS + b] = logf(power + 0x1p-24f);
        }
    }
    for (int b = 0; b < BANDS; b++) {
        double sum = 0, var = 0;
        for (int t = 0; t < frames; t++) sum += features[t * BANDS + b];
        float mean = sum / frames;
        for (int t = 0; t < frames; t++) {
            float v = features[t * BANDS + b] - mean;
            var += v * v;
        }
        float scale = 1 / (sqrt(var / (frames - 1)) + 1e-5);
        for (int t = 0; t < frames; t++)
            features[t * BANDS + b] = (features[t * BANDS + b] - mean) * scale;
    }
}
