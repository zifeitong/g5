#pragma once

#include <cstddef>
#include <vector>

// FP8 (e4m3) inputs, FP32 accumulate: c = a * b, all row-major n x n.
std::vector<float> Fp8Gemm(const std::vector<float>& a, const std::vector<float>& b, int n);

// max(2x + 1): an extended __device__ lambda feeds a cub reduction.
//
// cub::DeviceReduce::Reduce() with an extended lambda does not compile with
// CUDA 13.5 and clang: the lambda's __nv_dl_wrapper_t lives in the global
// namespace, so ADL cannot reach cub::detail::select_accum_t in a default
// template argument. Max() takes no operation, so it is unaffected.
float MaxOfScaled(const std::vector<float>& x);

// Round-trips a value through fp8 e4m3 and fp4 e2m1 on the device.
struct NarrowRoundTrip {
    float fp8_e4m3;
    float fp4_e2m1;
};
NarrowRoundTrip RoundTripNarrow(float value);

// Defined in helpers.cu and detail/helpers.cu: two sources, one basename.
int HelperTag();
int DetailHelperTag();
