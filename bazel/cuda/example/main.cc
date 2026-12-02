#include "bazel/cuda/example/kernels.cuh"

// Toolkit headers reach plain C++ consumers through the cuda_library.
#include <cuda_runtime.h>

#include <cstdio>
#include <vector>

static_assert(__cplusplus >= 202302L, "expected -std=c++23");

int main() {
    int count = 0;
    if (cudaGetDeviceCount(&count) != cudaSuccess || count == 0) {
        std::fprintf(stderr, "no CUDA device\n");
        return 1;
    }

    cudaDeviceProp prop;
    if (cudaGetDeviceProperties(&prop, 0) != cudaSuccess) {
        std::fprintf(stderr, "cudaGetDeviceProperties failed\n");
        return 1;
    }
    std::printf("device: %s, sm_%d%d, runtime %d\n", prop.name, prop.major, prop.minor,
                CUDART_VERSION);

    std::vector<float> x(1 << 20);
    std::vector<float> y(x.size());
    for (size_t i = 0; i < x.size(); ++i) {
        x[i] = static_cast<float>(i);
        y[i] = 1.0f;
    }

    const std::vector<float> out = Saxpy(x, y);
    for (size_t i = 0; i < out.size(); ++i) {
        const float want = 3.0f * static_cast<float>(i) + 1.0f;
        if (out[i] != want) {
            std::printf("FAIL at %zu: got %f, want %f\n", i, out[i], want);
            return 1;
        }
    }
    std::printf("PASS: %zu elements\n", out.size());
    return 0;
}
