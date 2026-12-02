#include "bazel/cuda/example/gemm/kernels.cuh"

#include <cuda_runtime.h>

#include <cmath>
#include <cstdio>
#include <vector>

namespace {

constexpr int kN = 256;

std::vector<float> Reference(const std::vector<float>& a, const std::vector<float>& b, int n) {
    std::vector<float> c(static_cast<size_t>(n) * n, 0.0f);
    for (int row = 0; row < n; ++row) {
        for (int k = 0; k < n; ++k) {
            const float lhs = a[static_cast<size_t>(row) * n + k];
            for (int col = 0; col < n; ++col) {
                c[static_cast<size_t>(row) * n + col] += lhs * b[static_cast<size_t>(k) * n + col];
            }
        }
    }
    return c;
}

}  // namespace

int main() {
    cudaDeviceProp prop;
    if (cudaGetDeviceProperties(&prop, 0) != cudaSuccess) {
        std::fprintf(stderr, "no CUDA device\n");
        return 1;
    }
    std::printf("device: %s, sm_%d%d, %d SMs\n", prop.name, prop.major, prop.minor,
                prop.multiProcessorCount);

    // fp8 e4m3 represents these exactly, so the GEMM matches the reference bit for bit.
    std::vector<float> a(static_cast<size_t>(kN) * kN);
    std::vector<float> b(a.size());
    for (size_t i = 0; i < a.size(); ++i) {
        a[i] = static_cast<float>(static_cast<int>(i % 7) - 3);
        b[i] = static_cast<float>(static_cast<int>(i % 5) - 2) * 0.5f;
    }

    const std::vector<float> got = Fp8Gemm(a, b, kN);
    const std::vector<float> want = Reference(a, b, kN);
    double worst = 0.0;
    for (size_t i = 0; i < got.size(); ++i) {
        worst = std::fmax(worst, std::fabs(static_cast<double>(got[i]) - want[i]));
    }
    std::printf("fp8 gemm %dx%d: max |error| = %g\n", kN, kN, worst);
    if (worst > 1e-3) {
        std::printf("FAIL: gemm mismatch\n");
        return 1;
    }

    const float max_value = MaxOfScaled(a);
    std::printf("cub max of 2x+1: %g\n", max_value);
    if (max_value != 7.0f) {
        std::printf("FAIL: expected max 7\n");
        return 1;
    }

    const NarrowRoundTrip narrow = RoundTripNarrow(1.75f);
    std::printf("round-trip 1.75 -> fp8 e4m3 %g, fp4 e2m1 %g\n", narrow.fp8_e4m3, narrow.fp4_e2m1);
    if (narrow.fp8_e4m3 != 1.75f || narrow.fp4_e2m1 != 2.0f) {
        std::printf("FAIL: narrow float round-trip\n");
        return 1;
    }

    if (HelperTag() != 1 || DetailHelperTag() != 2) {
        std::printf("FAIL: same-basename sources collided\n");
        return 1;
    }
    std::printf("same-basename sources: helpers.cu=%d detail/helpers.cu=%d\n", HelperTag(),
                DetailHelperTag());

    std::printf("PASS\n");
    return 0;
}
