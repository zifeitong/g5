#include "bazel/cuda/example/gemm/kernels.cuh"

#include <cub/cub.cuh>
#include <cuda_runtime.h>

#include <cstdio>
#include <cstdlib>

namespace {

void Check(cudaError_t status, const char* what) {
    if (status != cudaSuccess) {
        std::fprintf(stderr, "%s: %s\n", what, cudaGetErrorString(status));
        std::abort();
    }
}

// Takes the operation as a template parameter, so an extended __device__
// lambda can be passed straight to a launch.
template <typename Op>
__global__ void MapKernel(const float* in, float* out, int n, Op op) {
    const int i = blockIdx.x * blockDim.x + threadIdx.x;
    if (i < n) {
        out[i] = op(in[i]);
    }
}

}  // namespace

float MaxOfScaled(const std::vector<float>& x) {
    const int n = static_cast<int>(x.size());
    const size_t bytes = x.size() * sizeof(float);

    float* dx = nullptr;
    float* dmapped = nullptr;
    float* dout = nullptr;
    Check(cudaMalloc(&dx, bytes), "cudaMalloc in");
    Check(cudaMalloc(&dmapped, bytes), "cudaMalloc mapped");
    Check(cudaMalloc(&dout, sizeof(float)), "cudaMalloc out");
    Check(cudaMemcpy(dx, x.data(), bytes, cudaMemcpyHostToDevice), "copy in");

    // Needs the toolchain's --extended-lambda.
    auto scale = [] __device__(float value) { return 2.0f * value + 1.0f; };
    const int block = 256;
    MapKernel<<<(n + block - 1) / block, block>>>(dx, dmapped, n, scale);
    Check(cudaGetLastError(), "map launch");

    // cub::DeviceReduce::Max takes no reduction-op parameter: see the comment
    // in kernels.cuh about Reduce() with an extended lambda.
    void* temp = nullptr;
    size_t temp_bytes = 0;
    Check(cub::DeviceReduce::Max(temp, temp_bytes, dmapped, dout, n), "max sizing");
    Check(cudaMalloc(&temp, temp_bytes), "cudaMalloc temp");
    Check(cub::DeviceReduce::Max(temp, temp_bytes, dmapped, dout, n), "max");

    float host = 0.0f;
    Check(cudaMemcpy(&host, dout, sizeof(float), cudaMemcpyDeviceToHost), "copy out");
    Check(cudaFree(temp), "free temp");
    Check(cudaFree(dx), "free in");
    Check(cudaFree(dmapped), "free mapped");
    Check(cudaFree(dout), "free out");
    return host;
}
