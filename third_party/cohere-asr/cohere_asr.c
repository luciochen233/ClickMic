#include "internal.h"
#include <math.h>
#include <string.h>
#include <strings.h>

int cohere_language_id(const char *s) {
    static const struct {
        const char *code, *name;
        int id;
    } languages[] = {{"ar", "Arabic", 28},      {"de", "German", 76},   {"el", "Greek", 77},
                     {"en", "English", 62},     {"es", "Spanish", 169}, {"fr", "French", 69},
                     {"it", "Italian", 97},     {"ja", "Japanese", 98}, {"ko", "Korean", 110},
                     {"nl", "Dutch", 60},       {"pl", "Polish", 148},  {"pt", "Portuguese", 149},
                     {"vi", "Vietnamese", 194}, {"zh", "Chinese", 50},  {NULL, NULL, 0}};
    if (!s || !strcasecmp(s, "auto")) return 21;
    for (int i = 0; languages[i].code; i++)
        if (!strcasecmp(s, languages[i].code) || !strcasecmp(s, languages[i].name))
            return languages[i].id;
    return -1;
}

#define WORK(ptr, size)                                                                            \
    do {                                                                                           \
        if (!((ptr) = dev_alloc(m->dev, (size), NULL))) goto fail;                                 \
    } while (0)
cohere_ctx *cohere_load(const char *tokenizer, const char *weights, const char *context) {
    if (!tokenizer || !weights) return NULL;
    cohere_ctx *m = calloc(1, sizeof *m);
    if (!m) return NULL;
    m->dev = dev_open();
    if (!m->dev || !load_checkpoint(m, tokenizer, weights)) goto fail;
    if (context && !load_context(m, context)) goto fail;
    dev_weights_done(m->dev);
    m->features = malloc((MAX_FRAMES * BANDS + 35 * RATE) * sizeof(float));
    if (!m->features) goto fail;
    WORK(m->mel, MAX_FRAMES * BANDS);
    WORK(m->sub1, ((MAX_FRAMES + 1) / 2) * 64 * 256);
    WORK(m->sub2, ((MAX_FRAMES + 3) / 4) * 32 * 256);
    /* The encoder and decoder share scratch buffers. The encoder needs more. */
    int h = MAX_STEPS * m->width;
    WORK(m->x, h);
    WORK(m->z, h);
    WORK(m->u, 3 * h);
    WORK(m->v, 3 * h);
    WORK(m->q, h);
    WORK(m->k, h);
    WORK(m->val, h);
    WORK(m->att, h);
    WORK(m->projected, MAX_STEPS * DEC);
    WORK(m->logits, VOCAB);
    for (int i = 0; i < m->ndec; i++) {
        dec_layer *l = m->dec + i;
        WORK(l->key, LIMIT * KV);
        WORK(l->value, LIMIT * KV);
        WORK(l->audio_key, MAX_STEPS * DEC);
        WORK(l->audio_value, MAX_STEPS * DEC);
    }
    if (!dev_sync(m->dev)) goto fail;
    return m;
fail:
    cohere_free(m);
    return NULL;
}
#undef WORK

void cohere_free(cohere_ctx *m) {
    if (!m) return;
    dev_close(m->dev);
    for (int i = 0; i < VOCAB; i++) free(m->vocab[i]);
    free(m->features);
    free(m);
}

int cohere_broken(cohere_ctx *m) {
    return !dev_sync(m->dev);
}

/* A product with a matrix of the decoder, with the add-on if it is in use. */
static void multiply(cohere_ctx *m, buf y, buf x, buf w, int rows, int out, int in) {
    linear(m->dev, y, x, w, rows, out, in);
    if (!m->adapted) return;
    for (int i = 0; i < m->ndec * ADAPTED; i++) {
        adapter *a = m->adapters + i;
        if (a->w != w) continue;
        linear(m->dev, m->low, x, a->down, rows, RANK, in);
        linear(m->dev, m->high, m->low, a->up, rows, out, RANK);
        launch(m->dev, RESIDUAL, y, m->high, NULL, NULL, rows * out, out, 0, 0);
        return;
    }
}
static void residual(cohere_ctx *m, affine layer, buf input, int rows, int w, int in, int half) {
    multiply(m, m->z, input, layer.w, rows, w, in);
    launch(m->dev, RESIDUAL, m->x, m->z, layer.b, NULL, rows * w, w, half, layer.b != NULL);
}
static void feed_forward(cohere_ctx *m, feedforward *f, int rows, int w) {
    device *d = m->dev;
    launch(d, NORM, m->z, m->x, f->norm, NULL, rows, w, 0, 0);
    multiply(m, m->u, m->z, f->gate.w, rows, 3 * w, w);
    multiply(m, m->v, m->z, f->up.w, rows, 3 * w, w);
    if (f->gate.b) {
        launch(d, BIAS, m->u, m->u, f->gate.b, NULL, rows * 3 * w, 3 * w, 0, 0);
        launch(d, BIAS, m->v, m->v, f->up.b, NULL, rows * 3 * w, 3 * w, 0, 0);
    }
    launch(d, SILU_GATE, m->u, m->u, m->v, NULL, rows * 3 * w, 0, 0, 0);
    /* Only the two Macaron feed-forward branches have half residuals. */
    residual(m, f->down, m->u, rows, w, 3 * w, f->gate.b != NULL);
}
static void self_attention(cohere_ctx *m, attention *a, int rows, int w, dec_layer *cache,
                           int pos) {
    device *d = m->dev;
    int dim = w / 8, heads = cache ? 4 : 8, kv = heads * dim;
    launch(d, NORM, m->z, m->x, a->norm, NULL, rows, w, 0, 0);
    multiply(m, m->q, m->z, a->q, rows, w, w);
    multiply(m, m->k, m->z, a->k, rows, kv, w);
    multiply(m, m->val, m->z, a->v, rows, kv, w);
    launch(d, HEAD_NORM, m->q, m->q, a->qn, NULL, rows * 8, dim, 8, pos);
    launch(d, HEAD_NORM, cache ? cache->key : m->k, m->k, a->kn, NULL, rows * heads, dim, heads,
           pos);
    if (cache) {
        launch(d, CACHE, cache->value, m->val, NULL, NULL, rows * KV, pos * KV, 0, 0);
        launch(d, ATTENTION, m->att, m->q, cache->key, cache->value, rows, pos + rows, dim, heads);
    } else
        launch(d, ATTENTION, m->att, m->q, m->k, m->val, rows, rows, dim, heads);
    residual(m, a->out, m->att, rows, w, w, 0);
}

/* Three 2D stride-2 convolutions. The last two are separable. Restore the
 * checkpoint's channel-major order within each frame before projection. */
static int subsample(cohere_ctx *m, int t) {
    device *d = m->dev;
    int freq = BANDS;
    for (int step = 0; step < 3; step++) {
        int idx = step ? 3 * step - 1 : 0;
        affine f = m->conv[idx];
        int rows = ((t + 1) / 2) * (freq / 2);
        launch(d, SUBSAMPLE, step ? m->sub2 : m->sub1, step ? m->sub1 : m->mel, f.w, f.b,
               rows * 256, t, freq, step ? 256 : 1);
        if (step) {
            affine pw = m->conv[idx + 1];
            linear(d, m->sub1, m->sub2, pw.w, rows, 256, 256);
            launch(d, BIAS_SILU, m->sub1, m->sub1, pw.b, NULL, rows * 256, 256, 0, 0);
        }
        t = (t + 1) / 2;
        freq /= 2;
    }
    launch(d, TRANSPOSE, m->sub2, m->sub1, NULL, NULL, t * 4096, 0, 0, 0);
    linear(d, m->x, m->sub2, m->sub.w, t, m->width, 4096);
    launch(d, BIAS, m->x, m->x, m->sub.b, NULL, t * m->width, m->width, 0, 0);
    return t;
}
/* Cross-attention keys and values do not change during generation. */
static void remember(cohere_ctx *m, int t) {
    for (int i = 0; i < m->ndec; i++) {
        dec_layer *l = m->dec + i;
        multiply(m, l->audio_key, m->projected, l->cross.k, t, DEC, DEC);
        multiply(m, l->audio_value, m->projected, l->cross.v, t, DEC, DEC);
        launch(m->dev, HEAD_NORM, l->audio_key, l->audio_key, l->cross.kn, NULL, t * 8, 128, 0, 0);
    }
}
static int encode(cohere_ctx *m, const float *pcm, int count) {
    device *d = m->dev;
    m->adapted = 0;
    log_mel(m->features, pcm, count);
    dev_write(d, m->mel, m->features, (count / 160) * BANDS);
    int t = subsample(m, count / 160), w = m->width;
    for (int i = 0; i < m->nenc; i++) {
        enc_layer *l = m->enc + i;
        feed_forward(m, &l->ff[0], t, w);
        self_attention(m, &l->self, t, w, NULL, 0);
        launch(d, NORM, m->z, m->x, l->norm, NULL, t, w, 0, 0);
        linear(d, m->u, m->z, l->pw1.w, t, 2 * w, w);
        launch(d, GLU, m->v, m->u, l->pw1.b, NULL, t * w, w, 0, 0);
        launch(d, DEPTH, m->u, m->v, l->dw, l->bias, t * w, w, 0, 0);
        residual(m, l->pw2, m->u, t, w, w, 0);
        feed_forward(m, &l->ff[1], t, w);
    }
    launch(d, NORM, m->z, m->x, m->enc_norm, NULL, t, w, 0, 0);
    linear(d, m->projected, m->z, m->bridge, t, DEC, w);
    remember(m, t);
    return dev_sync(d) ? t : 0;
}
/* Evaluate all prompt rows together. The four-KV-head self-attention
 * masks future positions. Only the last row needs output logits. */
static void decode_step(cohere_ctx *m, int t, const int *tokens, int pos, int rows) {
    device *d = m->dev;
    for (int r = 0; r < rows; r++) {
        /* The add-on has its own row for the mark in front of the words. */
        int own = m->adapted && tokens[r] == CONTEXT;
        embedding(d, m->x, r, own ? m->context_row : m->embedding, own ? 0 : tokens[r]);
    }
    for (int i = 0; i < m->ndec; i++) {
        dec_layer *l = m->dec + i;
        self_attention(m, &l->self, rows, DEC, l, pos);
        attention *a = &l->cross;
        launch(d, NORM, m->z, m->x, a->norm, NULL, rows, DEC, 0, 0);
        multiply(m, m->q, m->z, a->q, rows, DEC, DEC);
        launch(d, HEAD_NORM, m->q, m->q, a->qn, NULL, rows * 8, 128, 0, 0);
        launch(d, ATTENTION, m->att, m->q, l->audio_key, l->audio_value, rows, t, 128, 8);
        residual(m, a->out, m->att, rows, DEC, DEC, 0);
        feed_forward(m, &l->ff, rows, DEC);
    }
    launch(d, NORM, m->z, m->x, m->dec_norm, NULL, 1, DEC, (rows - 1) * DEC, 0);
    linear(d, m->logits, m->z, m->embedding, 1, VOCAB, DEC);
}
typedef struct {
    char *text;
    size_t len, capacity;
    int first;
    unsigned char pending[5];
    int have, need;
} output;
static int append(output *out, const char *s) {
    if (out->first && *s == ' ') s++;
    if (!*s) return 1;
    size_t n = strlen(s);
    if (out->len + n + 2 > out->capacity) {
        size_t cap = 2 * (out->len + n + 2);
        char *tmp = realloc(out->text, cap);
        if (!tmp) return 0;
        out->text = tmp;
        out->capacity = cap;
    }
    out->first = 0;
    memcpy(out->text + out->len, s, n + 1);
    out->len += n;
    return 1;
}
static int piece(output *out, cohere_ctx *m, int id) {
    /* Hold byte fallback tokens until the callback can receive a complete
     * Unicode scalar. A malformed sequence becomes U+FFFD. */
    if (id < 255) return 1;
    if (id > 510) {
        if (out->have && !append(out, "�")) return 0;
        out->have = 0;
        return append(out, m->vocab[id]);
    }
    unsigned char c = id - 255;
    if (out->have && (c & 192) != 128) {
        out->have = 0;
        if (!append(out, "�")) return 0;
    }
    if (!out->have) {
        if (!c || (c >= 128 && c < 194) || c > 244) return append(out, "�");
        out->need = c < 128 ? 1 : c < 224 ? 2 : c < 240 ? 3 : 4;
    }
    out->pending[out->have++] = c;
    if (out->have < out->need) return 1;
    out->pending[out->have] = 0;
    out->have = 0;
    unsigned a = out->pending[0], b = out->pending[1];
    if ((a == 224 && b < 160) || (a == 237 && b >= 160) || (a == 240 && b < 144) ||
        (a == 244 && b >= 144))
        return append(out, "�");
    return append(out, (char *)out->pending);
}
size_t cohere_cut(const float *samples, size_t count) {
    const size_t end = 35 * RATE, window = 5 * RATE, step = RATE / 10;
    if (count <= end) return count;
    size_t best = end - window;
    double lowest = INFINITY;
    for (size_t i = best; i + step < end; i += step) {
        double energy = 0;
        for (size_t j = 0; j < step; j++) energy += samples[i + j] * samples[i + j];
        if (energy < lowest) {
            lowest = energy;
            best = i;
        }
    }
    return best;
}

int cohere_listen(cohere_ctx *m, const float *pcm, size_t count) {
    if (!m || !pcm || count < 320 || count > 35 * RATE) return 0;
    m->frames = encode(m, pcm, (int)count);
    return m->frames > 0;
}

char *cohere_write(cohere_ctx *m, const cohere_options *opts) {
    static const cohere_options defaults;
    if (!opts) opts = &defaults;
    int lang = cohere_language_id(opts->language), words = opts->context_count;
    if (!m || !m->frames || lang < 0 || words < 0 || words > LIMIT / 2 || (words && !m->context_row)) return NULL;
    int adapted = words > 0;
    if (adapted != m->adapted) {
        m->adapted = adapted;
        remember(m, m->frames);
    }
    int prompt[LIMIT / 2 + PROMPT] = {13764, CONTEXT}, length = 2;
    for (int i = 0; i < words; i++) prompt[length++] = opts->context[i];
    prompt[length++] = 4;
    prompt[length++] = 5;
    prompt[length++] = opts->clean ? 222 : 221;
    prompt[length++] = lang;

    int tokens[LIMIT], count = 0, id = 0;
    decode_step(m, m->frames, prompt, 0, length);
    for (;;) {
        if (opts->choose) {
            const float *scores = dev_read(m->dev, m->logits);
            id = scores ? opts->choose(opts->userdata, scores, &count) : -1;
        } else
            id = top_token(m->dev, m->logits);
        if (id < 0 || id >= VOCAB || count < 0) return NULL;
        if (id == END) break;
        if (length + count >= LIMIT) {
            fprintf(stderr, "Decoder reached the 512-token limit.\n");
            return NULL;
        }
        tokens[count++] = id;
        decode_step(m, m->frames, &id, length + count - 1, 1);
    }

    output out = {.text = calloc(1, 1), .capacity = 1, .first = 1};
    int ok = out.text != NULL;
    for (int i = 0; i < count && ok; i++) ok = piece(&out, m, tokens[i]);
    if (ok && out.have) ok = append(&out, "\xEF\xBF\xBD");
    if (ok) return out.text;
    free(out.text);
    return NULL;
}
