/* This file is appended to gpu_kernels.h at build time. */
#include <metal_simdgroup_matrix>

/* Pad only the time axis. All input and output channel counts in these
 * checkpoints are multiples of 32. */
kernel void pack_rows(device half *dst [[buffer(0)]],
                      device const float *src [[buffer(1)]],
                      constant Params &s [[buffer(4)]],
                      uint i [[thread_position_in_grid]]) {
    if(i<uint(s.p)) dst[i]=i<uint(s.n)?half(src[i]):half(0);
}

/* 32x32 output per threadgroup. Each SIMD group owns a 16x16 sub-tile.
 * W is already in [out,in] order, so transpose while loading its fragments. */
kernel void matmul(device float *out [[buffer(0)]],
                   device const half *x [[buffer(1)]],
                   device const half *w [[buffer(2)]],
                   constant Params &s [[buffer(4)]],
                   uint2 group [[threadgroup_position_in_grid]],
                   uint sg [[simdgroup_index_in_threadgroup]],
                   uint laneid [[thread_index_in_simdgroup]]) {
    uint m=s.n,n=s.p,k=s.q;
    uint row=group.y*32+(sg/2)*16,col=group.x*32+(sg%2)*16;
    simdgroup_float8x8 acc00=make_filled_simdgroup_matrix<float,8,8>(0.f);
    simdgroup_float8x8 acc01=acc00,acc10=acc00,acc11=acc00;
    for(uint i=0;i<k;i+=8) {
        simdgroup_half8x8 a0,a1,b0,b1;
        simdgroup_load(a0,x+row*k+i,k);
        simdgroup_load(a1,x+(row+8)*k+i,k);
        simdgroup_load(b0,w+col*k+i,k,ulong2(0),true);
        simdgroup_load(b1,w+(col+8)*k+i,k,ulong2(0),true);
        simdgroup_multiply_accumulate(acc00,a0,b0,acc00);
        simdgroup_multiply_accumulate(acc01,a0,b1,acc01);
        simdgroup_multiply_accumulate(acc10,a1,b0,acc10);
        simdgroup_multiply_accumulate(acc11,a1,b1,acc11);
    }
    threadgroup float tail[4*256];
    if(row+16<=m) {
        simdgroup_store(acc00,out+row*n+col,n);
        simdgroup_store(acc01,out+row*n+col+8,n);
        simdgroup_store(acc10,out+(row+8)*n+col,n);
        simdgroup_store(acc11,out+(row+8)*n+col+8,n);
    } else if(row<m) {
        threadgroup float *tile=tail+sg*256;
        simdgroup_store(acc00,tile,16);
        simdgroup_store(acc01,tile+8,16);
        simdgroup_store(acc10,tile+128,16);
        simdgroup_store(acc11,tile+136,16);
        simdgroup_barrier(mem_flags::mem_threadgroup);
        for(uint i=laneid;i<(m-row)*16;i+=32)
            out[(row+i/16)*n+col+i%16]=tile[i];
    }
}

/* Weights in the format Q5_K of GGUF. 256 numbers share two half floats. Each 32 of them have their own scale and
 * minimum of 6 bits, whose upper 2 bits are kept apart for the last four. A number has 5 bits: the lower four in
 * `low`, the fifth in `high`. */
struct Q5 {
    half scale, minimum;
    uchar parts[12];
    uchar high[32];
    uchar low[128];
};
inline float2 q5_range(device const Q5 &b, uint part) {
    uint scale, minimum;
    if (part < 4) {
        scale = b.parts[part] & 63;
        minimum = b.parts[part + 4] & 63;
    } else {
        scale = (b.parts[part + 4] & 15) | (b.parts[part - 4] >> 6) << 4;
        minimum = (b.parts[part + 4] >> 4) | (b.parts[part] >> 6) << 4;
    }
    return float2(float(b.scale) * scale, float(b.minimum) * minimum);
}
inline float q5_bits(device const Q5 &b, uint part, uint x) {
    uint low = b.low[part / 2 * 32 + x] >> (part % 2 * 4) & 15;
    return float(low | (b.high[x] >> part & 1) << 4);
}
inline float q5_number(device const Q5 *w, uint i) {
    device const Q5 &b = w[i / 256];
    uint part = i % 256 / 32;
    float2 range = q5_range(b, part);
    return range.x * q5_bits(b, part, i % 32) - range.y;
}
kernel void q5_unpack(device half *y [[buffer(0)]], device const Q5 *w [[buffer(1)]],
                      constant Params &s [[buffer(4)]], uint i [[thread_position_in_grid]]) {
    if (i < uint(s.n)) y[i] = half(q5_number(w, i));
}
kernel void q5_token_row(device float *y [[buffer(0)]], device const Q5 *w [[buffer(1)]],
                         constant Params &s [[buffer(4)]], uint i [[thread_position_in_grid]]) {
    if (i < 1024) y[s.p * 1024 + i] = q5_number(w, uint(s.n) * 1024 + i);
}
/* One SIMD group makes one number of the result, as in matrix_vector. */
kernel void q5_matrix_vector(device float *y [[buffer(0)]], device const float *a [[buffer(1)]],
                             device const Q5 *w [[buffer(2)]], constant Params &s [[buffer(4)]],
                             uint lane [[thread_index_in_threadgroup]],
                             uint block [[threadgroup_position_in_grid]]) {
    uint row = block * 8 + lane / 32, x = lane % 32, blocks = uint(s.p) / 256;
    if (row >= uint(s.n)) return;
    float sum = 0;
    for (uint i = 0; i < blocks; i++) {
        device const Q5 &b = w[row * blocks + i];
        for (uint part = 0; part < 8; part++) {
            float2 range = q5_range(b, part);
            sum += (range.x * q5_bits(b, part, x) - range.y) * a[i * 256 + part * 32 + x];
        }
    }
    sum = simd_sum(sum);
    if (!x) y[row] = sum;
}

/* Weights in the format Q8_0 of GGUF: 32 numbers of 8 bits share a scale. */
struct Q8 {
    half scale;
    char numbers[32];
};
inline float q8_number(device const Q8 *w, uint i) {
    device const Q8 &b = w[i / 32];
    return float(b.scale) * b.numbers[i % 32];
}
kernel void q8_unpack(device half *y [[buffer(0)]], device const Q8 *w [[buffer(1)]],
                      constant Params &s [[buffer(4)]], uint i [[thread_position_in_grid]]) {
    if (i < uint(s.n)) y[i] = half(q8_number(w, i));
}
kernel void q8_token_row(device float *y [[buffer(0)]], device const Q8 *w [[buffer(1)]],
                         constant Params &s [[buffer(4)]], uint i [[thread_position_in_grid]]) {
    if (i < 1024) y[s.p * 1024 + i] = q8_number(w, uint(s.n) * 1024 + i);
}
kernel void q8_matrix_vector(device float *y [[buffer(0)]], device const float *a [[buffer(1)]],
                             device const Q8 *w [[buffer(2)]], constant Params &s [[buffer(4)]],
                             uint lane [[thread_index_in_threadgroup]],
                             uint block [[threadgroup_position_in_grid]]) {
    uint row = block * 8 + lane / 32, x = lane % 32, blocks = uint(s.p) / 32;
    if (row >= uint(s.n)) return;
    float sum = 0;
    for (uint i = 0; i < blocks; i++) {
        device const Q8 &b = w[row * blocks + i];
        sum += float(b.scale) * b.numbers[x] * a[i * 32 + x];
    }
    sum = simd_sum(sum);
    if (!x) y[row] = sum;
}
