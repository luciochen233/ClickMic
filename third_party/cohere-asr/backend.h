/* Interface of the GPU code. Activations use contiguous row-major float32. Only
 * dense weights have backend-specific storage. All sizes are in elements. */
#ifndef BACKEND_H
#define BACKEND_H
#include <stddef.h>
#include <stdint.h>
typedef struct device device;
typedef void *buf;

device *dev_open(void);
void dev_close(device *d);
void dev_weights_done(device *d); /* release any upload-only storage */
int dev_sync(device *d);
buf dev_alloc(device *d, size_t count, const float *init);
/* per_token marks decoder matrices used at each generation step. */
buf dev_weight(device *d, size_t count, const uint16_t *bf16, int per_token);
/* Matrices in two formats of GGUF. Q5_K has blocks of 256 numbers in 176 bytes, Q8_0 of 32 in 34. */
enum packing { Q5_K = 1, Q8_0 };
enum { Q5_COUNT = 256, Q5_BYTES = 176, Q8_COUNT = 32, Q8_BYTES = 34 };
buf dev_packed(device *d, size_t bytes, const void *src, enum packing packing);
/* The same storage as dev_weight. */
buf dev_halves(device *d, size_t count, const float *src);
/* What the GPU wrote, once it is done. NULL after a failure. */
const float *dev_read(device *d, buf src);
void dev_write(device *d, buf dest, const float *src, size_t count);
void linear(device *d, buf y, buf x, buf weight, int rows, int out, int in);
void embedding(device *d, buf y, int row, buf table, int token);
int top_token(device *d, buf logits);
/* Small operations share one argument layout. */
#include "ops.h"
void launch(device *d, enum operation op, buf y, buf a, buf b, buf c, int n, int p, int q, int r);
#endif
