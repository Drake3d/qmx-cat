#include "core/Bands.h"

namespace qmx {

const std::vector<Band>& bands() {
    static const std::vector<Band> b = {
        {"160m", 1800000, 2000000, 1830000, 1840000, 1900000},
        {"80m", 3500000, 4000000, 3560000, 3573000, 3750000},
        {"60m", 5330000, 5410000, 5351500, 5357000, 5363000},
        {"40m", 7000000, 7300000, 7030000, 7074000, 7150000},
        {"30m", 10100000, 10150000, 10116000, 10136000, 10120000},
        {"20m", 14000000, 14350000, 14060000, 14074000, 14250000},
        {"17m", 18068000, 18168000, 18086000, 18100000, 18130000},
        {"15m", 21000000, 21450000, 21060000, 21074000, 21300000},
        {"12m", 24890000, 24990000, 24906000, 24915000, 24950000},
        {"11m", 26965000, 27405000, 27025000, 27265000, 27555000},
        {"10m", 28000000, 29700000, 28060000, 28074000, 28400000},
        {"6m", 50000000, 54000000, 50096000, 50313000, 50150000},
    };
    return b;
}

int bandIndexFor(long long hz) {
    const auto& b = bands();
    for (size_t i = 0; i < b.size(); ++i)
        if (hz >= b[i].lowHz && hz <= b[i].highHz) return static_cast<int>(i);
    return -1;
}

long long defaultFreqFor(const Band& b, Mode m) {
    switch (m) {
        case Mode::CW:
        case Mode::CWR: return b.cwHz;
        case Mode::DIGI: return b.digiHz;
        case Mode::USB:
        case Mode::LSB: return b.ssbHz;
        default: return b.cwHz;
    }
}

Mode defaultSsbMode(long long hz) { return hz < 10000000 ? Mode::LSB : Mode::USB; }

}  // namespace qmx
