#include "bazel/cuda/example/kernels.cuh"

#include <cuda_runtime.h>

#include <cstdio>
#include <cstdlib>

// The toolchain's cuda_std reaches nvcc's device pass.
static_assert(__cplusplus >= 202302L, "expected -std=c++23");
// local_defines reach nvcc, but not consumers of this library.
static_assert(SAXPY_A == 3, "expected -DSAXPY_A=3");

namespace {

void Check(cudaError_t status, const char* what) {
    if (status != cudaSuccess) {
        std::fprintf(stderr, "%s: %s\n", what, cudaGetErrorString(status));
        std::abort();
    }
}

__global__ void SaxpyKernel(const float* x, const float* y, float* out, int n) {
    const int i = blockIdx.x * blockDim.x + threadIdx.x;
    if (i < n) {
        out[i] = SAXPY_A * x[i] + y[i];
    }
}

}  // namespace

std::vector<float> Saxpy(const std::vector<float>& x, const std::vector<float>& y) {
    const int n = static_cast<int>(x.size());
    const size_t bytes = x.size() * sizeof(float);

    float* dx = nullptr;
    float* dy = nullptr;
    float* dout = nullptr;
    Check(cudaMalloc(&dx, bytes), "cudaMalloc x");
    Check(cudaMalloc(&dy, bytes), "cudaMalloc y");
    Check(cudaMalloc(&dout, bytes), "cudaMalloc out");

    Check(cudaMemcpy(dx, x.data(), bytes, cudaMemcpyHostToDevice), "copy x");
    Check(cudaMemcpy(dy, y.data(), bytes, cudaMemcpyHostToDevice), "copy y");

    const int block = 256;
    SaxpyKernel<<<(n + block - 1) / block, block>>>(dx, dy, dout, n);
    Check(cudaGetLastError(), "launch");

    std::vector<float> out(x.size());
    Check(cudaMemcpy(out.data(), dout, bytes, cudaMemcpyDeviceToHost), "copy out");

    Check(cudaFree(dx), "free x");
    Check(cudaFree(dy), "free y");
    Check(cudaFree(dout), "free out");
    return out;
}
