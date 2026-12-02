#include "bazel/cuda/example/gemm/kernels.cuh"

#include <cuda_fp4.h>
#include <cuda_fp8.h>
#include <cuda_runtime.h>

#include <cstdio>
#include <cstdlib>

// Blackwell narrow floats arrive with CUDA 13's headers.
static_assert(sizeof(__nv_fp8_e4m3) == 1, "fp8 is one byte");
static_assert(sizeof(__nv_fp4_e2m1) == 1, "fp4 storage is one byte");

namespace {

constexpr int kTile = 16;

void Check(cudaError_t status, const char* what) {
    if (status != cudaSuccess) {
        std::fprintf(stderr, "%s: %s\n", what, cudaGetErrorString(status));
        std::abort();
    }
}

__global__ void QuantizeFp8(const float* in, __nv_fp8_e4m3* out, int n) {
    const int i = blockIdx.x * blockDim.x + threadIdx.x;
    if (i < n) {
        out[i] = __nv_fp8_e4m3(in[i]);
    }
}

// Shared-memory tiled GEMM: fp8 operands widened to float, fp32 accumulate.
__global__ void Fp8GemmKernel(const __nv_fp8_e4m3* a, const __nv_fp8_e4m3* b, float* c, int n) {
    __shared__ float tile_a[kTile][kTile];
    __shared__ float tile_b[kTile][kTile];

    const int row = blockIdx.y * kTile + threadIdx.y;
    const int col = blockIdx.x * kTile + threadIdx.x;
    float acc = 0.0f;

    for (int step = 0; step < (n + kTile - 1) / kTile; ++step) {
        const int a_col = step * kTile + threadIdx.x;
        const int b_row = step * kTile + threadIdx.y;
        tile_a[threadIdx.y][threadIdx.x] =
            (row < n && a_col < n) ? float(a[row * n + a_col]) : 0.0f;
        tile_b[threadIdx.y][threadIdx.x] =
            (b_row < n && col < n) ? float(b[b_row * n + col]) : 0.0f;
        __syncthreads();

        for (int k = 0; k < kTile; ++k) {
            acc += tile_a[threadIdx.y][k] * tile_b[k][threadIdx.x];
        }
        __syncthreads();
    }

    if (row < n && col < n) {
        c[row * n + col] = acc;
    }
}

__global__ void RoundTripKernel(float value, float* out) {
    out[0] = float(__nv_fp8_e4m3(value));
    out[1] = float(__nv_fp4_e2m1(value));
}

__nv_fp8_e4m3* QuantizeToDevice(const std::vector<float>& host, int count) {
    float* raw = nullptr;
    Check(cudaMalloc(&raw, count * sizeof(float)), "cudaMalloc raw");
    Check(cudaMemcpy(raw, host.data(), count * sizeof(float), cudaMemcpyHostToDevice), "copy raw");

    __nv_fp8_e4m3* quantized = nullptr;
    Check(cudaMalloc(&quantized, count * sizeof(__nv_fp8_e4m3)), "cudaMalloc fp8");
    const int block = 256;
    QuantizeFp8<<<(count + block - 1) / block, block>>>(raw, quantized, count);
    Check(cudaGetLastError(), "quantize launch");
    Check(cudaFree(raw), "free raw");
    return quantized;
}

}  // namespace

std::vector<float> Fp8Gemm(const std::vector<float>& a, const std::vector<float>& b, int n) {
    const int count = n * n;
    __nv_fp8_e4m3* da = QuantizeToDevice(a, count);
    __nv_fp8_e4m3* db = QuantizeToDevice(b, count);

    float* dc = nullptr;
    Check(cudaMalloc(&dc, count * sizeof(float)), "cudaMalloc c");

    const dim3 block(kTile, kTile);
    const dim3 grid((n + kTile - 1) / kTile, (n + kTile - 1) / kTile);
    Fp8GemmKernel<<<grid, block>>>(da, db, dc, n);
    Check(cudaGetLastError(), "gemm launch");

    std::vector<float> c(count);
    Check(cudaMemcpy(c.data(), dc, count * sizeof(float), cudaMemcpyDeviceToHost), "copy c");
    Check(cudaFree(da), "free a");
    Check(cudaFree(db), "free b");
    Check(cudaFree(dc), "free c");
    return c;
}

NarrowRoundTrip RoundTripNarrow(float value) {
    float* d = nullptr;
    Check(cudaMalloc(&d, 2 * sizeof(float)), "cudaMalloc narrow");
    RoundTripKernel<<<1, 1>>>(value, d);
    Check(cudaGetLastError(), "narrow launch");
    float host[2] = {0.0f, 0.0f};
    Check(cudaMemcpy(host, d, sizeof(host), cudaMemcpyDeviceToHost), "copy narrow");
    Check(cudaFree(d), "free narrow");
    return NarrowRoundTrip{host[0], host[1]};
}
