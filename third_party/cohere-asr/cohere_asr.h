#ifndef COHERE_ASR_H
#define COHERE_ASR_H
#include <stddef.h>
#include <stdint.h>

typedef struct cohere_ctx cohere_ctx;

typedef struct {
    const char *language; /* ISO code, English name, "auto" or NULL */
    int clean;            /* zero keeps repetitions and fillers */
    /* Tokens of the words that are likely to be said. Only with the add-on. */
    const int *context;
    int context_count;
    /* Chooses the next token from the scores of all 16384, 3 for the end. `count` is the number of tokens so far.
     * A smaller number takes the last ones back, and the text goes on from there. NULL takes the highest score. */
    int (*choose)(void *userdata, const float *scores, int *count);
    void *userdata;
} cohere_options;

/* A context owns all device state and caches. Reuse it across requests.
 * Serialize calls on each context. Load returns NULL on failure. */
/* The paths of tokenizer.json, of the weights (model.safetensors of either model, or a GGUF file with the weights as
 * Q5_K or Q8_0) and of the add-on for lists of words, which can be NULL. */
cohere_ctx *cohere_load(const char *tokenizer, const char *weights, const char *context);
void cohere_free(cohere_ctx *ctx);
/* Nonzero after the GPU has failed. Such a context never answers again. */
int cohere_broken(cohere_ctx *ctx);
int cohere_language_id(const char *name);

/* How much of the sound to recognize at once: all of it, or up to a quiet place after 30 to 35 seconds. */
size_t cohere_cut(const float *pcm, size_t count);
/* Hears 0.02 to 35 seconds of mono 16 kHz sound, nominal range [-1,1]. Zero means failure. */
int cohere_listen(cohere_ctx *ctx, const float *pcm, size_t count);
/* The text of what was heard last. Can be called again with other options. Free it with free(). Empty text is valid.
 * NULL means failure, also if the text has no end. opts can be NULL. */
char *cohere_write(cohere_ctx *ctx, const cohere_options *opts);
#endif
