#ifndef COHERE_INTERNAL_H
#define COHERE_INTERNAL_H
#include "cohere_asr.h"
#include "backend.h"
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>

enum {
    VOCAB = 16384,
    END = 3,     /* of the text */
    CONTEXT = 7, /* the mark in front of a list of words */
    DEC = 1024,
    KV = 512,
    LIMIT = 512,
    PROMPT = 6,
    RANK = 32,
    ADAPTED = 11,
    MAX_FRAMES = 3500,
    MAX_STEPS = (MAX_FRAMES + 7) / 8,
    BANDS = 128,
    RATE = 16000
};
typedef struct {
    buf w, b;
} affine;
typedef struct {
    affine gate, up, down;
    buf norm;
} feedforward;
typedef struct {
    buf norm, q, k, v, qn, kn;
    affine out;
} attention;
typedef struct {
    feedforward ff[2];
    attention self;
    buf norm, dw, bias;
    affine pw1, pw2;
} enc_layer;
typedef struct {
    attention self, cross;
    feedforward ff;
    buf key, value, audio_key, audio_value;
} dec_layer;

/* A small change to a matrix w of the decoder: w x becomes w x + up (down x). */
typedef struct {
    buf w, down, up;
} adapter;

struct cohere_ctx {
    device *dev;
    int width, nenc, ndec;
    char *vocab[VOCAB];
    affine conv[7], sub;
    enc_layer enc[48];
    dec_layer dec[8];
    buf enc_norm, bridge, embedding, dec_norm;
    /* Scratch storage, sized once for the largest supported chunk. */
    buf mel, sub1, sub2, x, z, u, v, q, k, val, att, projected, logits;
    float *features;
    int frames; /* encoder steps of the sound that was heard last */
    /* The add-on that makes the decoder read a list of words, and whether it is in use. */
    adapter adapters[8 * ADAPTED];
    buf context_row, low, high;
    int adapted;
};
int load_checkpoint(cohere_ctx *ctx, const char *tokenizer, const char *weights);
int load_context(cohere_ctx *ctx, const char *path);
void log_mel(float *features, const float *samples, int count);
#endif
