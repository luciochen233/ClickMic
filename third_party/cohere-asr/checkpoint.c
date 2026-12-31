/* Direct reader for the released BF16 safetensors checkpoints, and for a GGUF
 * file with the same tensors as F32, Q5_K and Q8_0.
 * Never interprets metadata as executable code. Every tensor used by the
 * graph is checked for its exact dimensions, dtype and byte range. */
#include "internal.h"
#include <ctype.h>
#include <fcntl.h>
#include <math.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include <unistd.h>

typedef struct {
    const char *p, *end;
} json;
enum type { OTHER, TYPE_Q5 = Q5_K, TYPE_Q8 = Q8_0, BF16, F32 };
typedef struct {
    char name[192];
    size_t off, bytes;
    int shape[4], rank;
    enum type type;
} tensor;
typedef struct {
    tensor t[2048];
    int count, bad, gguf;
    const unsigned char *data;
    size_t size;
    device *dev;
} checkpoint;

static void ws(json *j) {
    while (j->p < j->end && isspace((unsigned char)*j->p)) j->p++;
}
static int take(json *j, char c) {
    ws(j);
    if (j->p == j->end || *j->p != c) return 0;
    j->p++;
    return 1;
}
static int number(json *j, size_t *out) {
    ws(j);
    size_t n = 0;
    const char *p = j->p;
    while (j->p < j->end && *j->p >= '0' && *j->p <= '9') {
        unsigned digit = *j->p++ - '0';
        if (n > (SIZE_MAX - digit) / 10) return 0;
        n = n * 10 + digit;
    }
    *out = n;
    return p != j->p;
}
static int string(json *j, char *out, size_t cap) {
    if (!take(j, '"')) return 0;
    size_t n = 0;
    while (j->p < j->end) {
        unsigned char c = *j->p++;
        if (c == '"') {
            if (out) out[n] = 0;
            return 1;
        }
        if (c < 32) return 0;
        if (c == '\\') {
            if (j->p == j->end) return 0;
            c = *j->p++;
            if (c == 'u') {
                if (j->end - j->p < 4) return 0;
                unsigned v = 0;
                for (int i = 0; i < 4; i++) {
                    int h = (unsigned char)*j->p++;
                    if (!isxdigit(h)) return 0;
                    v = v * 16 + (isdigit(h) ? h - '0' : tolower(h) - 'a' + 10);
                }
                if (!v || (v >= 0xd800 && v <= 0xdfff)) return 0;
                if (out && n + 3 >= cap) return 0;
                if (v >= 2048) {
                    if (out) out[n++] = (char)(0xe0 | (v >> 12));
                    if (out) out[n++] = (char)(0x80 | ((v >> 6) & 63));
                } else if (v >= 128 && out)
                    out[n++] = (char)(0xc0 | (v >> 6));
                c = v < 128 ? v : (0x80 | (v & 63));
            } else {
                const char *esc = "\"\\/bfnrt";
                const char *s = c ? strchr(esc, c) : NULL;
                if (!s) return 0;
                c = "\"\\/\b\f\n\r\t"[s - esc];
            }
        }
        if (out) {
            if (n + 1 >= cap) return 0;
            out[n++] = c;
        }
    }
    return 0;
}
static int skip(json *j, int depth) {
    if (depth > 32) return 0;
    ws(j);
    if (j->p == j->end) return 0;
    if (*j->p == '"') return string(j, NULL, 0);
    int obj = *j->p == '{';
    if (obj || *j->p == '[') {
        j->p++;
        char end = obj ? '}' : ']';
        if (take(j, end)) return 1;
        do {
            if (obj && (!string(j, NULL, 0) || !take(j, ':'))) return 0;
            if (!skip(j, depth + 1)) return 0;
        } while (take(j, ','));
        return take(j, end);
    }
    const char *p = j->p;
    while (j->p < j->end && !strchr(",}] \t\r\n", *j->p)) j->p++;
    return j->p > p;
}
static int field(json *j, const char *name) {
    char key[128];
    if (!take(j, '{')) return 0;
    do {
        if (!string(j, key, sizeof key) || !take(j, ':')) return 0;
        if (!strcmp(key, name)) return 1;
        if (!skip(j, 0)) return 0;
    } while (take(j, ','));
    return 0;
}
static int vocabulary(cohere_ctx *ctx, json j) {
    if (!field(&j, "model") || !field(&j, "vocab") || !take(&j, '{')) return 0;
    int count = 0;
    do {
        char word[1024];
        size_t id;
        if (!string(&j, word, sizeof word) || !take(&j, ':') || !number(&j, &id) || id >= VOCAB ||
            ctx->vocab[id])
            return 0;
        /* SentencePiece's U+2581 is a space except at the beginning. */
        char *to = word;
        for (char *p = word; *p;) {
            if (!strncmp(p, "▁", 3)) {
                *to++ = ' ';
                p += 3;
            } else
                *to++ = *p++;
        }
        *to = 0;
        if (!(ctx->vocab[id] = strdup(word))) return 0;
        count++;
    } while (take(&j, ','));
    return take(&j, '}') && count == VOCAB && !strcmp(ctx->vocab[13764], " ") &&
           !strcmp(ctx->vocab[3], "<|endoftext|>") && !strcmp(ctx->vocab[221], "<|verbatim|>") &&
           !strcmp(ctx->vocab[222], "<|clean|>");
}
static int header(checkpoint *f, json j) {
    if (!take(&j, '{')) return 0;
    do {
        char name[192];
        if (!string(&j, name, sizeof name) || !take(&j, ':')) return 0;
        if (!strcmp(name, "__metadata__")) {
            if (!skip(&j, 0)) return 0;
            continue;
        }
        if (f->count >= 2048 || !take(&j, '{')) return 0;
        tensor *t = &f->t[f->count++];
        strcpy(t->name, name);
        unsigned seen = 0;
        do {
            char key[64], type[16];
            if (!string(&j, key, sizeof key) || !take(&j, ':')) return 0;
            if (!strcmp(key, "dtype")) {
                if (!string(&j, type, sizeof type)) return 0;
                t->type = !strcmp(type, "BF16") ? BF16 : OTHER;
                seen |= 1;
            } else if (!strcmp(key, "shape")) {
                if (!take(&j, '[')) return 0;
                if (!take(&j, ']')) {
                    do {
                        size_t n;
                        if (t->rank >= 4 || !number(&j, &n) || n > INT32_MAX) return 0;
                        t->shape[t->rank++] = (int)n;
                    } while (take(&j, ','));
                    if (!take(&j, ']')) return 0;
                }
                seen |= 2;
            } else if (!strcmp(key, "data_offsets")) {
                size_t end;
                if (!take(&j, '[') || !number(&j, &t->off) || !take(&j, ',') || !number(&j, &end) ||
                    !take(&j, ']') || end < t->off || end > f->size || (t->off & 1))
                    return 0;
                t->bytes = end - t->off;
                seen |= 4;
            } else
                return 0;
        } while (take(&j, ','));
        if (!take(&j, '}') || seen != 7) return 0;
    } while (take(&j, ','));
    return take(&j, '}');
}
static size_t bytes_of(enum type type, size_t count) {
    if (type == TYPE_Q5) return count / Q5_COUNT * Q5_BYTES;
    if (type == TYPE_Q8) return count / Q8_COUNT * Q8_BYTES;
    return type == BF16 ? count * 2 : count * 4;
}
/* The GGUF file has short names. These turn them into the ones of the checkpoint, in this order. */
static const char *const names[][2] = {
    {"enc.pre.", "encoder.pre_encode."},
    {"enc.out_norm.", "encoder.final_norm."},
    {"enc.bridge.", "transf_decoder._decoder.encoder_bridge."},
    {"dec.emb.", "transf_decoder._decoder.embedding.token_embedding."},
    {"dec.out_norm.", "transf_decoder._decoder.final_norm."},
    {"enc.blk.", "encoder.layers."},
    {"dec.blk.", "transf_decoder._decoder.layers."},
    {".ff1.norm.", ".norm_feed_forward1."},
    {".ff2.norm.", ".norm_feed_forward2."},
    {".attn.norm.", ".norm_self_att."},
    {".conv.norm.", ".norm_conv."},
    {".ff1.", ".feed_forward1."},
    {".ff2.", ".feed_forward2."},
    {".gate.", ".gate_proj."},
    {".up.", ".up_proj."},
    {".down.", ".down_proj."},
    {".attn.out.", ".self_attn.linear_out."},
    {".attn.q.", ".self_attn.linear_q."},
    {".attn.k.", ".self_attn.linear_k."},
    {".attn.v.", ".self_attn.linear_v."},
    {".attn.", ".self_attn."},
    {".pw1.", ".pointwise_conv1."},
    {".pw2.", ".pointwise_conv2."},
    {".dw.", ".depthwise_conv."},
    {".bn.mean", ".batch_norm.running_mean"},
    {".bn.var", ".batch_norm.running_var"},
    {".bn.", ".batch_norm."},
    {".attn_norm.", ".self_norm."},
    {".attn_q_norm.", ".self_attention.q_norm."},
    {".attn_k_norm.", ".self_attention.k_norm."},
    {".attn_q.", ".self_attention.q_proj."},
    {".attn_k.", ".self_attention.k_proj."},
    {".attn_v.", ".self_attention.v_proj."},
    {".attn_o.", ".self_attention.o_proj."},
    {".cross_q_norm.", ".cross_attention.q_norm."},
    {".cross_k_norm.", ".cross_attention.k_norm."},
    {".cross_q.", ".cross_attention.q_proj."},
    {".cross_k.", ".cross_attention.k_proj."},
    {".cross_v.", ".cross_attention.v_proj."},
    {".cross_o.", ".cross_attention.o_proj."},
    {".ffn_gate.", ".ffn.gate_proj."},
    {".ffn_up.", ".ffn.up_proj."},
    {".ffn_down.", ".ffn.down_proj."},
};
static int rename_tensor(char *name, size_t cap) {
    for (size_t i = 0; i < sizeof names / sizeof *names; i++) {
        char *at = strstr(name, names[i][0]);
        if (!at) continue;
        size_t old = strlen(names[i][0]), new = strlen(names[i][1]), rest = strlen(at + old) + 1;
        if ((size_t)(at - name) + new + rest > cap) return 0;
        memmove(at + new, at + old, rest);
        memcpy(at, names[i][1], new);
    }
    return 1;
}
/* Little-endian numbers and strings with their length in front. */
typedef struct {
    const unsigned char *p, *end;
} binary;
static int integer(binary *b, int bytes, uint64_t *out) {
    if (b->end - b->p < bytes) return 0;
    *out = 0;
    memcpy(out, b->p, bytes);
    b->p += bytes;
    return 1;
}
static int text(binary *b, char *out, size_t cap) {
    uint64_t n;
    if (!integer(b, 8, &n) || n > (uint64_t)(b->end - b->p)) return 0;
    if (out) {
        if (n >= cap || memchr(b->p, 0, n)) return 0;
        memcpy(out, b->p, n);
        out[n] = 0;
    }
    b->p += n;
    return 1;
}
static int skip_value(binary *b, uint64_t type) {
    static const int sizes[] = {1, 1, 2, 2, 4, 4, 4, 1, 0, 0, 8, 8, 8};
    uint64_t of = type, n = 1;
    if (type == 9 && (!integer(b, 4, &of) || !integer(b, 8, &n))) return 0;
    if (of == 8) {
        while (n--)
            if (!text(b, NULL, 0)) return 0;
        return 1;
    }
    if (of >= sizeof sizes / sizeof *sizes || !sizes[of] || n > (uint64_t)(b->end - b->p) / sizes[of]) return 0;
    b->p += n * sizes[of];
    return 1;
}
static int gguf_header(checkpoint *f, const unsigned char *file, size_t size) {
    binary b = {file + 4, file + size};
    uint64_t version, tensors, keys, type, rank, side;
    if (!integer(&b, 4, &version) || version != 3 || !integer(&b, 8, &tensors) || tensors > 2048 ||
        !integer(&b, 8, &keys))
        return 0;
    while (keys--) {
        char key[128];
        /* The tensors lie at multiples of 32 unless the file says something else. */
        if (!text(&b, key, sizeof key) || !strcmp(key, "general.alignment") || !integer(&b, 4, &type) ||
            !skip_value(&b, type))
            return 0;
    }
    for (; f->count < (int)tensors; f->count++) {
        tensor *t = f->t + f->count;
        size_t count = 1;
        if (!text(&b, t->name, sizeof t->name) || !rename_tensor(t->name, sizeof t->name) ||
            !integer(&b, 4, &rank) || !rank || rank > 4)
            return 0;
        /* The innermost side comes first. */
        for (int i = (int)rank - 1; i >= 0; i--) {
            if (!integer(&b, 8, &side) || !side || side > 1 << 20 || count > size) return 0;
            t->shape[i] = (int)side;
            count *= side;
        }
        t->rank = (int)rank;
        while (t->rank > 1 && t->shape[t->rank - 1] == 1) t->shape[--t->rank] = 0;
        uint64_t off;
        if (!integer(&b, 4, &type) || !integer(&b, 8, &off)) return 0;
        t->type = type == 0 ? F32 : type == 13 ? TYPE_Q5 : type == 8 ? TYPE_Q8 : OTHER;
        t->off = off;
        t->bytes = t->type == OTHER ? 0 : bytes_of(t->type, count);
    }
    size_t start = ((size_t)(b.p - file) + 31) / 32 * 32;
    if (start > size) return 0;
    f->gguf = 1;
    f->data = file + start;
    f->size = size - start;
    for (int i = 0; i < f->count; i++)
        if (f->t[i].off % 32 || f->t[i].off > f->size || f->t[i].bytes > f->size - f->t[i].off) return 0;
    return 1;
}
static tensor *find(checkpoint *f, const char *name) {
    for (int i = 0; i < f->count; i++)
        if (!strcmp(f->t[i].name, name)) return f->t + i;
    return NULL;
}
/* One number of a tensor that is not packed. */
static float value(const tensor *t, const unsigned char *data, size_t i) {
    uint32_t bits;
    uint16_t half;
    float x;
    if (t->type == F32)
        memcpy(&bits, data + i * 4, 4);
    else {
        memcpy(&half, data + i * 2, 2);
        bits = (uint32_t)half << 16;
    }
    memcpy(&x, &bits, 4);
    return x;
}
static const tensor *get(checkpoint *f, const char *base, const char *suffix, int a, int b, int c, int d,
                         int packed) {
    if (f->bad) return NULL;
    char name[256];
    snprintf(name, sizeof name, "%s%s", base, suffix);
    tensor *t = find(f, name);
    int shape[4] = {a, b, c, d};
    int rank = d ? 4 : c ? 3 : b ? 2 : 1;
    /* GGUF leaves out the last sides if they are 1. */
    if (f->gguf)
        while (rank > 1 && shape[rank - 1] == 1) shape[--rank] = 0;
    size_t count = 1;
    for (int k = 0; k < rank; k++) count *= shape[k];
    if (!t || t->type == OTHER || (t->type < BF16 && !packed) || t->rank != rank ||
        memcmp(shape, t->shape, sizeof shape) || t->bytes != bytes_of(t->type, count)) {
        fprintf(stderr, "Missing or invalid tensor: %s\n", name);
        f->bad = 1;
        return NULL;
    }
    return t;
}
static buf upload(checkpoint *f, const float *p, size_t n) {
    buf b = dev_alloc(f->dev, n, p);
    if (!b) f->bad = 1;
    return b;
}
static buf vector(checkpoint *f, const char *base, const char *key, int n) {
    const tensor *v = get(f, base, key, n, 0, 0, 0, 0);
    if (!v) return NULL;
    float tmp[4096];
    for (int i = 0; i < n; i++) tmp[i] = value(v, f->data + v->off, i);
    return upload(f, tmp, n);
}
/* Audio projections operate on whole frames. Decoder projections also
 * serve the single-token path and may use a different CPU weight layout. */
enum matrix_kind { LINEAR, TOKEN_LINEAR, POINTWISE_1D, POINTWISE_2D };
static buf matrix(checkpoint *f, const char *base, const char *key, int n, int k,
                  enum matrix_kind kind) {
    const tensor *w =
        get(f, base, key, n, k, kind == POINTWISE_1D || kind == POINTWISE_2D, kind == POINTWISE_2D, 1);
    if (!w) return NULL;
    const unsigned char *data = f->data + w->off;
    size_t count = (size_t)n * k;
    buf b = NULL;
    if (w->type < BF16) {
        /* Every row starts with a new block. */
        if (k % (w->type == TYPE_Q5 ? Q5_COUNT : Q8_COUNT) == 0)
            b = dev_packed(f->dev, w->bytes, data, (enum packing)w->type);
    } else if (w->type == BF16)
        b = dev_weight(f->dev, count, (const uint16_t *)data, kind == TOKEN_LINEAR);
    else {
        /* These have been BF16 before, so the lower half is empty. */
        uint16_t *tmp = malloc(count * 2);
        for (size_t i = 0; tmp && i < count; i++) memcpy(tmp + i, data + i * 4 + 2, 2);
        if (tmp) b = dev_weight(f->dev, count, tmp, kind == TOKEN_LINEAR);
        free(tmp);
    }
    if (!b) f->bad = 1;
    return b;
}
static affine dense(checkpoint *f, const char *base, const char *key, int n, int k,
                    enum matrix_kind kind, int bias) {
    char path[192];
    snprintf(path, sizeof path, "%s%s", base, key);
    affine t;
    t.w = matrix(f, path, ".weight", n, k, kind);
    t.b = bias ? vector(f, path, ".bias", n) : NULL;
    return t;
}
static feedforward mlp(checkpoint *f, const char *base, int w, int encoder) {
    enum matrix_kind kind = encoder ? LINEAR : TOKEN_LINEAR;
    feedforward ff;
    ff.gate = dense(f, base, ".gate_proj", 3 * w, w, kind, encoder);
    ff.up = dense(f, base, ".up_proj", 3 * w, w, kind, encoder);
    ff.down = dense(f, base, ".down_proj", w, 3 * w, kind, encoder);
    ff.norm = NULL;
    return ff;
}
static attention attn(checkpoint *f, const char *base, int w, int encoder, int kv) {
    enum matrix_kind kind = encoder ? LINEAR : TOKEN_LINEAR;
    /* Only the decoder self-attention K/V grow one token at a time. */
    enum matrix_kind keys = !encoder && kv == KV ? TOKEN_LINEAR : LINEAR;
    attention a = {0};
    a.q = matrix(f, base, encoder ? ".linear_q.weight" : ".q_proj.weight", w, w, kind);
    a.k = matrix(f, base, encoder ? ".linear_k.weight" : ".k_proj.weight", kv, w, keys);
    a.v = matrix(f, base, encoder ? ".linear_v.weight" : ".v_proj.weight", kv, w, keys);
    a.qn = vector(f, base, ".q_norm.weight", w / 8);
    a.kn = vector(f, base, ".k_norm.weight", w / 8);
    a.out = dense(f, base, encoder ? ".linear_out" : ".o_proj", w, w, kind, encoder);
    return a;
}
static void depthwise(checkpoint *f, enc_layer *l, const char *path, int w) {
    /* Fold BatchNorm into the per-channel kernel once at load time. */
    enum { KERNEL, OFFSET, MEAN, VAR, GAIN, BIAS_, PARTS };
    static const char *const names[] = {".depthwise_conv.weight",   ".depthwise_conv.bias",
                                        ".batch_norm.running_mean", ".batch_norm.running_var",
                                        ".batch_norm.weight",       ".batch_norm.bias"};
    const tensor *t[PARTS];
    for (int i = 0; i < PARTS; i++)
        if (!(t[i] = get(f, path, names[i], w, i == KERNEL, i == KERNEL ? 9 : 0, 0, 0))) return;
#define AT(part, i) value(t[part], f->data + t[part]->off, i)
    float kernel[1280 * 9], offset[1280];
    for (int i = 0; i < w; i++) {
        float s = AT(GAIN, i) / sqrtf(AT(VAR, i) + 1e-5f);
        offset[i] = (AT(OFFSET, i) - AT(MEAN, i)) * s + AT(BIAS_, i);
        for (int j = 0; j < 9; j++) kernel[i * 9 + j] = s * AT(KERNEL, i * 9 + j);
    }
#undef AT
    l->dw = upload(f, kernel, w * 9);
    l->bias = upload(f, offset, w);
}
static int bind_weights(checkpoint *f, cohere_ctx *m) {
    tensor *norm = find(f, "encoder.final_norm.weight");
    if (!norm || (norm->shape[0] != 768 && norm->shape[0] != 1280)) return 0;
    int w = m->width = norm->shape[0];
    m->nenc = w == 768 ? 24 : 48;
    m->ndec = w == 768 ? 4 : 8;
    char path[96], base[64];
    for (int i = 0; i < 7; i++) {
        if (i == 1 || i == 4) continue;
        snprintf(path, sizeof path, "encoder.pre_encode.conv.%d", i);
        if (i == 3 || i == 6)
            m->conv[i] = dense(f, path, "", 256, 256, POINTWISE_2D, 1);
        else {
            const tensor *v = get(f, path, ".weight", 256, 1, 3, 3, 0);
            if (!v) return 0;
            float tmp[256 * 9];
            for (int j = 0; j < 256 * 9; j++) tmp[j] = value(v, f->data + v->off, j);
            m->conv[i].w = upload(f, tmp, 256 * 9);
            m->conv[i].b = vector(f, path, ".bias", 256);
        }
    }
    m->sub = dense(f, "encoder.pre_encode.out", "", w, 4096, LINEAR, 1);
    m->enc_norm = vector(f, "encoder.final_norm", ".weight", w);
    for (int i = 0; i < m->nenc && !f->bad; i++) {
        enc_layer *l = m->enc + i;
        snprintf(base, sizeof base, "encoder.layers.%d", i);
        for (int j = 0; j < 2; j++) {
            snprintf(path, sizeof path, "%s.feed_forward%d", base, j + 1);
            l->ff[j] = mlp(f, path, w, 1);
            l->ff[j].norm =
                vector(f, base, j ? ".norm_feed_forward2.weight" : ".norm_feed_forward1.weight", w);
        }
        snprintf(path, sizeof path, "%s.self_attn", base);
        l->self = attn(f, path, w, 1, w);
        l->self.norm = vector(f, base, ".norm_self_att.weight", w);
        l->norm = vector(f, base, ".norm_conv.weight", w);
        snprintf(path, sizeof path, "%s.conv", base);
        l->pw1 = dense(f, path, ".pointwise_conv1", 2 * w, w, POINTWISE_1D, 1);
        l->pw2 = dense(f, path, ".pointwise_conv2", w, w, POINTWISE_1D, 1);
        depthwise(f, l, path, w);
    }
    const char *decoder = "transf_decoder._decoder";
    m->bridge = matrix(f, decoder, ".encoder_bridge.weight", DEC, w, LINEAR);
    m->embedding =
        matrix(f, decoder, ".embedding.token_embedding.weight", VOCAB, DEC, TOKEN_LINEAR);
    m->dec_norm = vector(f, decoder, ".final_norm.weight", DEC);
    for (int i = 0; i < m->ndec && !f->bad; i++) {
        dec_layer *l = m->dec + i;
        snprintf(base, sizeof base, "%s.layers.%d", decoder, i);
        snprintf(path, sizeof path, "%s.self_attention", base);
        l->self = attn(f, path, DEC, 0, KV);
        l->self.norm = vector(f, base, ".self_norm.weight", DEC);
        snprintf(path, sizeof path, "%s.cross_attention", base);
        l->cross = attn(f, path, DEC, 0, DEC);
        l->cross.norm = vector(f, base, ".cross_norm.weight", DEC);
        snprintf(path, sizeof path, "%s.ffn", base);
        l->ff = mlp(f, path, DEC, 0);
        l->ff.norm = vector(f, base, ".ffn_norm.weight", DEC);
    }
    return !f->bad;
}
static void *mapfile(const char *path, size_t *size) {
    int fd = open(path, O_RDONLY);
    if (fd < 0) {
        /* Without the folder: it holds the name of the person's home folder. */
        const char *name = strrchr(path, '/');
        fprintf(stderr, "Cannot open %s\n", name ? name + 1 : path);
        return NULL;
    }
    struct stat st;
    if (fstat(fd, &st) || st.st_size < 8 || !S_ISREG(st.st_mode)) {
        close(fd);
        return NULL;
    }
    *size = (size_t)st.st_size;
    void *p = mmap(NULL, *size, PROT_READ, MAP_PRIVATE, fd, 0);
    close(fd);
    return p == MAP_FAILED ? NULL : p;
}
int load_checkpoint(cohere_ctx *m, const char *tokenizer, const char *weights) {
    size_t len;
    const char *p = mapfile(tokenizer, &len);
    if (!p) return 0;
    int ok = vocabulary(m, (json){p, p + len});
    munmap((void *)p, len);
    if (!ok) {
        fprintf(stderr, "Invalid tokenizer\n");
        return 0;
    }
    p = mapfile(weights, &len);
    if (!p) return 0;
    checkpoint *f = calloc(1, sizeof *f);
    uint64_t h;
    memcpy(&h, p, 8);
    ok = 0;
    if (f) f->dev = m->dev;
    if (f && !memcmp(p, "GGUF", 4))
        ok = gguf_header(f, (const unsigned char *)p, len) && bind_weights(f, m);
    else if (f && h <= len - 8 && !(h & 1) && h <= 16777216) {
        f->data = (const unsigned char *)p + 8 + h;
        f->size = len - 8 - h;
        ok = header(f, (json){p + 8, p + 8 + h}) && bind_weights(f, m);
    }
    free(f);
    munmap((void *)p, len);
    return ok;
}

/* The add-on is a file of PyTorch: a ZIP archive that is not compressed, in which data/0, data/1 and so on hold the
 * plain F32 numbers of one tensor each. data.pkl, which could hold instructions, is never read: the order of the
 * tensors is known, and their sizes are checked. */
static unsigned little(const unsigned char *p, int bytes) {
    unsigned n = 0;
    while (bytes--) n = n << 8 | p[bytes];
    return n;
}
static const unsigned char *stored(const unsigned char *zip, size_t size, int number, size_t bytes) {
    char wanted[32];
    size_t length = snprintf(wanted, sizeof wanted, "/data/%d", number);
    if (size < 22 || little(zip + size - 22, 4) != 0x06054b50) return NULL;
    size_t at = little(zip + size - 6, 4);
    for (int left = little(zip + size - 12, 2); left; left--) {
        if (at > size - 22 || size - at < 46 || little(zip + at, 4) != 0x02014b50) return NULL;
        const unsigned char *entry = zip + at;
        size_t name = little(entry + 28, 2), next = 46 + name + little(entry + 30, 2) + little(entry + 32, 2);
        if (next > size - at) return NULL;
        if (name >= length && !memcmp(entry + 46 + name - length, wanted, length)) {
            size_t local = little(entry + 42, 4);
            if (little(entry + 10, 2) || little(entry + 20, 4) != bytes || little(entry + 24, 4) != bytes ||
                local > size || size - local < 30 || little(zip + local, 4) != 0x04034b50)
                return NULL;
            size_t data = local + 30 + little(zip + local + 26, 2) + little(zip + local + 28, 2);
            return data <= size && bytes <= size - data ? zip + data : NULL;
        }
        at += next;
    }
    return NULL;
}
static buf part(cohere_ctx *m, const unsigned char *zip, size_t size, int number, size_t count, float scale) {
    const unsigned char *data = stored(zip, size, number, count * 4);
    float *numbers = data ? malloc(count * 4) : NULL;
    if (!numbers) return NULL;
    memcpy(numbers, data, count * 4);
    for (size_t i = 0; i < count; i++) numbers[i] *= scale;
    buf b = dev_halves(m->dev, count, numbers);
    free(numbers);
    return b;
}
int load_context(cohere_ctx *m, const char *path) {
    /* It was made for the larger model. */
    if (m->ndec != 8) return 0;
    size_t size;
    const unsigned char *zip = mapfile(path, &size);
    if (!zip) return 0;
    int number = 0;
    int ok = (m->context_row = part(m, zip, size, number++, DEC, 1)) != NULL;
    for (int i = 0; i < m->ndec && ok; i++) {
        dec_layer *l = m->dec + i;
        const struct {
            buf w;
            int out, in;
        } matrices[ADAPTED] = {
            {l->self.q, DEC, DEC},       {l->self.k, KV, DEC},      {l->self.v, KV, DEC},
            {l->self.out.w, DEC, DEC},   {l->cross.q, DEC, DEC},    {l->cross.k, DEC, DEC},
            {l->cross.v, DEC, DEC},      {l->cross.out.w, DEC, DEC}, {l->ff.gate.w, 3 * DEC, DEC},
            {l->ff.up.w, 3 * DEC, DEC}, {l->ff.down.w, DEC, 3 * DEC},
        };
        for (int j = 0; j < ADAPTED && ok; j++) {
            adapter *a = m->adapters + i * ADAPTED + j;
            a->w = matrices[j].w;
            a->down = part(m, zip, size, number++, (size_t)RANK * matrices[j].in, 1);
            /* Trained with a strength of 64 for a rank of 32. */
            a->up = part(m, zip, size, number++, (size_t)RANK * matrices[j].out, 64.f / RANK);
            ok = a->down && a->up;
        }
    }
    munmap((void *)zip, size);
    m->low = ok ? dev_alloc(m->dev, MAX_STEPS * RANK, NULL) : NULL;
    m->high = m->low ? dev_alloc(m->dev, (size_t)MAX_STEPS * 3 * DEC, NULL) : NULL;
    if (!m->high) fprintf(stderr, "Invalid add-on\n");
    return m->high != NULL;
}
