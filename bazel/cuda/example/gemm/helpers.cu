#include "bazel/cuda/example/gemm/kernels.cuh"

#include <cuda_runtime.h>

namespace {

__global__ void TagKernel(int* out) { *out = 1; }

}  // namespace

int HelperTag() {
    int* d = nullptr;
    if (cudaMalloc(&d, sizeof(int)) != cudaSuccess) return -1;
    TagKernel<<<1, 1>>>(d);
    int host = -1;
    cudaMemcpy(&host, d, sizeof(int), cudaMemcpyDeviceToHost);
    cudaFree(d);
    return host;
}
