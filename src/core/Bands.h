#pragma once

#include <string>
#include <vector>

#include "core/CatProtocol.h"

namespace qmx {

struct Band {
    std::string name;     // "20m"
    long long lowHz;
    long long highHz;
    long long cwHz;       // default CW frequency
    long long digiHz;     // FT8 frequency
    long long ssbHz;      // default SSB frequency
};

// HF bands the QMX / QMX+ family covers (160 m - 6 m).
const std::vector<Band>& bands();
// Index into bands() or -1.
int bandIndexFor(long long hz);
long long defaultFreqFor(const Band& b, Mode m);
Mode defaultSsbMode(long long hz);  // LSB below 10 MHz, USB above

}  // namespace qmx
