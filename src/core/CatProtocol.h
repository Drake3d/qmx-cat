// CAT protocol for the QRP Labs QMX / QMX+.
// The QMX implements a Kenwood TS-480 style command set: ASCII commands
// terminated by ';', e.g. "FA00014074000;". This file holds pure functions
// (no I/O) so they can be unit tested.
#pragma once

#include <optional>
#include <string>
#include <vector>

namespace qmx {

enum class Mode { Unknown = 0, LSB = 1, USB = 2, CW = 3, FM = 4, AM = 5, DIGI = 6, CWR = 7 };

const char* modeName(Mode m);
Mode modeFromCat(int code);

// Parsed reply to "IF;" (TS-480 layout).
struct IfStatus {
    long long freqHz = 0;
    int ritHz = 0;
    bool ritOn = false;
    bool xitOn = false;
    bool tx = false;
    Mode mode = Mode::Unknown;
    int vfo = 0;      // 0 = A, 1 = B
    bool split = false;
};

namespace cat {

// ---- Command builders (all include the trailing ';') ----
std::string setFreqA(long long hz);
std::string setFreqB(long long hz);
std::string setMode(Mode m);
std::string setRxVfo(int vfo);   // FR0 / FR1
std::string setTxVfo(int vfo);   // FT0 / FT1
std::string setTx(bool on);      // TX; / RX;
std::string setKeyerWpm(int wpm);
// KY sends at most 24 characters per command; long text is split.
std::vector<std::string> sendCwText(const std::string& text);

// ---- Reply parsers. Input is one reply WITHOUT the trailing ';' ----
std::optional<long long> parseFreq(const std::string& reply);   // "FA..." / "FB..."
std::optional<IfStatus> parseIF(const std::string& reply);
std::optional<Mode> parseMode(const std::string& reply);        // "MD2"
std::optional<int> parseSMeter(const std::string& reply);       // "SM00012"
std::optional<int> parseNumber(const std::string& reply, size_t prefixLen);

// Accumulates serial bytes and splits them into complete replies.
class Framer {
public:
    std::vector<std::string> feed(const char* data, size_t n);
    void reset() { buf_.clear(); }
private:
    std::string buf_;
};

}  // namespace cat
}  // namespace qmx
