#include "core/CatProtocol.h"

#include <cctype>
#include <cstdio>

namespace qmx {

const char* modeName(Mode m) {
    switch (m) {
        case Mode::LSB: return "LSB";
        case Mode::USB: return "USB";
        case Mode::CW: return "CW";
        case Mode::FM: return "FM";
        case Mode::AM: return "AM";
        case Mode::DIGI: return "DIGI";
        case Mode::CWR: return "CW-R";
        default: return "---";
    }
}

Mode modeFromCat(int code) {
    if (code >= 1 && code <= 7) return static_cast<Mode>(code);
    return Mode::Unknown;
}

namespace cat {

static std::string freqCmd(const char* p, long long hz) {
    if (hz < 0) hz = 0;
    if (hz > 99999999999LL) hz = 99999999999LL;
    char b[32];
    std::snprintf(b, sizeof b, "%s%011lld;", p, hz);
    return b;
}

std::string setFreqA(long long hz) { return freqCmd("FA", hz); }
std::string setFreqB(long long hz) { return freqCmd("FB", hz); }

std::string setMode(Mode m) {
    return "MD" + std::to_string(static_cast<int>(m)) + ";";
}
std::string setRxVfo(int vfo) { return vfo ? "FR1;" : "FR0;"; }
std::string setTxVfo(int vfo) { return vfo ? "FT1;" : "FT0;"; }
std::string setTx(bool on) { return on ? "TX;" : "RX;"; }

std::string setKeyerWpm(int wpm) {
    if (wpm < 5) wpm = 5;
    if (wpm > 60) wpm = 60;
    char b[16];
    std::snprintf(b, sizeof b, "KS%03d;", wpm);
    return b;
}

std::vector<std::string> sendCwText(const std::string& text) {
    std::vector<std::string> out;
    std::string clean;
    for (char c : text) {
        if (c == ';') continue;  // would terminate the command
        clean += static_cast<char>(std::toupper(static_cast<unsigned char>(c)));
    }
    for (size_t i = 0; i < clean.size(); i += 24)
        out.push_back("KY " + clean.substr(i, 24) + ";");
    return out;
}

static bool allDigits(const std::string& s, size_t from, size_t len) {
    if (s.size() < from + len) return false;
    for (size_t i = from; i < from + len; ++i)
        if (!std::isdigit(static_cast<unsigned char>(s[i]))) return false;
    return true;
}

std::optional<int> parseNumber(const std::string& reply, size_t prefixLen) {
    if (reply.size() <= prefixLen) return std::nullopt;
    if (!allDigits(reply, prefixLen, reply.size() - prefixLen)) return std::nullopt;
    return std::stoi(reply.substr(prefixLen));
}

std::optional<long long> parseFreq(const std::string& r) {
    if (r.size() < 3 || (r.compare(0, 2, "FA") != 0 && r.compare(0, 2, "FB") != 0))
        return std::nullopt;
    if (!allDigits(r, 2, r.size() - 2)) return std::nullopt;
    return std::stoll(r.substr(2));
}

std::optional<Mode> parseMode(const std::string& r) {
    if (r.size() != 3 || r.compare(0, 2, "MD") != 0) return std::nullopt;
    if (!std::isdigit(static_cast<unsigned char>(r[2]))) return std::nullopt;
    return modeFromCat(r[2] - '0');
}

std::optional<int> parseSMeter(const std::string& r) {
    // "SM0nnnn" (TS-480) or "SMnnnn"
    if (r.size() < 3 || r.compare(0, 2, "SM") != 0) return std::nullopt;
    if (r.size() == 7) return parseNumber(r, 3);
    return parseNumber(r, 2);
}

// TS-480 IF reply, offsets relative to the first char after "IF":
//  [0,11) freq  [11,16) step/blank  [16,21) RIT/XIT offset (+/-nnnn)
//  21 RIT on  22 XIT on  23 0  [24,26) memory ch  26 TX  27 mode
//  28 VFO  29 scan  30 split  31 tone  [32,34) tone#  34 0
std::optional<IfStatus> parseIF(const std::string& r) {
    if (r.size() < 2 + 31 || r.compare(0, 2, "IF") != 0) return std::nullopt;
    const std::string p = r.substr(2);
    if (!allDigits(p, 0, 11)) return std::nullopt;
    IfStatus s;
    s.freqHz = std::stoll(p.substr(0, 11));
    std::string rit = p.substr(16, 5);
    try {
        s.ritHz = std::stoi(rit);
    } catch (...) {
        s.ritHz = 0;
    }
    s.ritOn = p[21] == '1';
    s.xitOn = p[22] == '1';
    s.tx = p[26] == '1';
    s.mode = std::isdigit(static_cast<unsigned char>(p[27])) ? modeFromCat(p[27] - '0') : Mode::Unknown;
    s.vfo = p[28] == '1' ? 1 : 0;
    s.split = p[30] == '1';
    return s;
}

std::vector<std::string> Framer::feed(const char* data, size_t n) {
    std::vector<std::string> out;
    for (size_t i = 0; i < n; ++i) {
        char c = data[i];
        if (c == ';') {
            if (!buf_.empty()) out.push_back(buf_);
            buf_.clear();
        } else if (c == '\r' || c == '\n' || c == '\0') {
            continue;
        } else {
            buf_ += c;
            if (buf_.size() > 256) buf_.clear();  // garbage guard
        }
    }
    return out;
}

}  // namespace cat
}  // namespace qmx
