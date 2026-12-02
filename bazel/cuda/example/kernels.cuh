#pragma once

#include <vector>

// out[i] = SAXPY_A * x[i] + y[i], computed on the device.
std::vector<float> Saxpy(const std::vector<float>& x, const std::vector<float>& y);
