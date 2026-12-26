#pragma once

#include <cstddef>
#include <functional>

namespace qmx {

// Receives interleaved stereo float frames. In I/Q mode L = I, R = Q.
using AudioSink = std::function<void(const float* interleaved, size_t frames)>;

}  // namespace qmx
