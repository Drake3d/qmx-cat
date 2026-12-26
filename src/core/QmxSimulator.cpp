#include "core/QmxSimulator.h"

#include <algorithm>
#include <chrono>
#include <cmath>
#include <condition_variable>
#include <cstdio>
#include <deque>

#include "core/Bands.h"

namespace qmx {

namespace {

constexpr double kTwoPi = 6.283185307179586;

// In-memory transport: writes are parsed by the simulator, replies queue up.
class SimTransport : public Transport {
public:
    explicit SimTransport(std::shared_ptr<QmxSimulator> sim) : sim_(std::move(sim)) {}

    bool write(const std::string& data) override {
        std::lock_guard<std::mutex> l(m_);
        for (char c : data) {
            if (c == ';') {
                std::string reply = sim_->handle(cmd_);
                cmd_.clear();
                rx_.insert(rx_.end(), reply.begin(), reply.end());
            } else if (c != '\r' && c != '\n') {
                cmd_ += c;
            }
        }
        cv_.notify_all();
        return true;
    }

    int read(char* buf, size_t max, int timeoutMs) override {
        std::unique_lock<std::mutex> l(m_);
        cv_.wait_for(l, std::chrono::milliseconds(timeoutMs), [&] { return !rx_.empty(); });
        size_t n = 0;
        while (n < max && !rx_.empty()) {
            buf[n++] = rx_.front();
            rx_.pop_front();
        }
        return static_cast<int>(n);
    }

    std::string description() const override { return "QMX Simulator"; }

private:
    std::shared_ptr<QmxSimulator> sim_;
    std::mutex m_;
    std::condition_variable cv_;
    std::string cmd_;
    std::deque<char> rx_;
};

const char* morse(char c) {
    switch (c) {
        case 'A': return ".-";    case 'B': return "-...";  case 'C': return "-.-.";
        case 'D': return "-..";   case 'E': return ".";     case 'F': return "..-.";
        case 'G': return "--.";   case 'H': return "....";  case 'I': return "..";
        case 'J': return ".---";  case 'K': return "-.-";   case 'L': return ".-..";
        case 'M': return "--";    case 'N': return "-.";    case 'O': return "---";
        case 'P': return ".--.";  case 'Q': return "--.-";  case 'R': return ".-.";
        case 'S': return "...";   case 'T': return "-";     case 'U': return "..-";
        case 'V': return "...-";  case 'W': return ".--";   case 'X': return "-..-";
        case 'Y': return "-.--";  case 'Z': return "--..";
        case '0': return "-----"; case '1': return ".----"; case '2': return "..---";
        case '3': return "...--"; case '4': return "....-"; case '5': return ".....";
        case '6': return "-...."; case '7': return "--...";  case '8': return "---..";
        case '9': return "----.";  case '/': return "-..-.";
        default: return "";
    }
}

std::vector<unsigned char> keyingFor(const std::string& text) {
    std::vector<unsigned char> k;
    for (char c : text) {
        if (c == ' ') {
            k.insert(k.end(), 4, 0);  // + 3 from letter gap = 7
            continue;
        }
        for (const char* p = morse(c); *p; ++p) {
            k.insert(k.end(), *p == '-' ? 3 : 1, 1);
            k.push_back(0);
        }
        k.insert(k.end(), 2, 0);
    }
    k.insert(k.end(), 30, 0);  // pause before repeating
    return k;
}

}  // namespace

QmxSimulator::QmxSimulator() { buildStations(); }
QmxSimulator::~QmxSimulator() { stopAudio(); }

std::unique_ptr<Transport> QmxSimulator::makeTransport() {
    return std::make_unique<SimTransport>(shared_from_this());
}

void QmxSimulator::buildStations() {
    const char* calls[] = {"G4ABC", "DL1XYZ", "K1QRP", "JA2KLM", "VK3TST", "W6QMX", "F5RST", "OH2NOP"};
    unsigned seed = 7;
    auto rnd = [&] { seed = seed * 1103515245u + 12345u; return (seed >> 8) & 0xFFFF; };
    for (const auto& b : bands()) {
        // A handful of CW stations near the bottom of each band.
        for (int i = 0; i < 6; ++i) {
            Station s{};
            s.freq = b.lowHz + 8000 + static_cast<long long>(rnd() % 40000);
            s.amp = 0.004f + (rnd() % 1000) / 1000.0f * 0.08f;
            s.kind = 0;
            s.wpm = 14 + static_cast<int>(rnd() % 16);
            s.seed = rnd();
            std::string call = calls[rnd() % 8];
            s.keying = keyingFor((i % 2 ? "CQ CQ DE " : "TEST ") + call + " " + call + " K");
            stations_.push_back(s);
        }
        // FT8 cluster: 10 signals spread over 200..2800 Hz above the dial.
        for (int i = 0; i < 10; ++i) {
            Station s{};
            s.freq = b.digiHz + 200 + static_cast<long long>(rnd() % 2600);
            s.amp = 0.002f + (rnd() % 1000) / 1000.0f * 0.03f;
            s.kind = 1;
            s.seed = rnd();
            stations_.push_back(s);
        }
        // A steady beacon-like carrier.
        Station c{};
        c.freq = b.lowHz + 52000;
        c.amp = 0.01f;
        c.kind = 2;
        stations_.push_back(c);
    }
}

std::string QmxSimulator::ifReply() {
    long long f = rxVfo_ ? freqB_ : freqA_;
    char b[64];
    // IF + freq(11) + step(5) + rit(5) + rit xit 0 mem(2) tx mode vfo scan split tone tone#(2) 0
    std::snprintf(b, sizeof b, "IF%011lld     +000000000%d%d%d0%d0000;", f, tx_ ? 1 : 0,
                  static_cast<int>(mode_), rxVfo_, (txVfo_ != rxVfo_) ? 1 : 0);
    return b;
}

std::string QmxSimulator::handle(const std::string& cmd) {
    std::lock_guard<std::mutex> l(m_);
    if (cmd.size() < 2) return "?;";
    const std::string c = cmd.substr(0, 2);
    const std::string arg = cmd.substr(2);
    char b[64];

    if (c == "ID") return "ID020;";  // TS-480 identity, as the QMX reports
    if (c == "IF") return ifReply();
    if (c == "FA" || c == "FB") {
        long long& f = c == "FA" ? freqA_ : freqB_;
        if (!arg.empty()) {
            if (auto v = cat::parseFreq(cmd)) f = *v;
            return "";
        }
        std::snprintf(b, sizeof b, "%s%011lld;", c.c_str(), f);
        return b;
    }
    if (c == "MD") {
        if (!arg.empty()) {
            if (auto m = cat::parseMode(cmd)) mode_ = *m;
            return "";
        }
        return "MD" + std::to_string(static_cast<int>(mode_)) + ";";
    }
    if (c == "FR") {
        if (!arg.empty()) { rxVfo_ = arg[0] == '1'; txVfo_ = rxVfo_; return ""; }
        return std::string("FR") + (rxVfo_ ? "1" : "0") + ";";
    }
    if (c == "FT") {
        if (!arg.empty()) { txVfo_ = arg[0] == '1'; return ""; }
        return std::string("FT") + (txVfo_ ? "1" : "0") + ";";
    }
    if (c == "TX") { tx_ = true; return ""; }
    if (c == "RX") { tx_ = false; return ""; }
    if (c == "KS") {
        if (!arg.empty()) { if (auto w = cat::parseNumber(cmd, 2)) wpm_ = *w; return ""; }
        std::snprintf(b, sizeof b, "KS%03d;", wpm_);
        return b;
    }
    if (c == "KY") return "";
    if (c == "SM") {
        // Strongest signal inside a ~3 kHz passband, on the TS-480 0..30 scale.
        long long rx = rxVfo_ ? freqB_ : freqA_;
        double best = 0.0015;
        for (const auto& s : stations_) {
            long long d = s.freq - rx;
            if (d > -500 && d < 3000) best = std::max(best, static_cast<double>(s.amp));
        }
        int raw = static_cast<int>(std::lround(20.0 * std::log10(best / 0.0015) / 2.5));
        raw = std::max(0, std::min(30, raw + 1));
        std::snprintf(b, sizeof b, "SM0%04d;", raw);
        return b;
    }
    return "?;";
}

void QmxSimulator::startAudio(AudioSink sink, bool iqMode) {
    stopAudio();
    sink_ = std::move(sink);
    iq_ = iqMode;
    audioRun_ = true;
    audioThread_ = std::thread(&QmxSimulator::audioLoop, this);
}

void QmxSimulator::stopAudio() {
    audioRun_ = false;
    if (audioThread_.joinable()) audioThread_.join();
}

void QmxSimulator::audioLoop() {
    const size_t kFrames = 480;  // 10 ms
    std::vector<float> out(kFrames * 2);
    auto next = std::chrono::steady_clock::now();
    double t = 0;
    const double dt = 1.0 / kSampleRate;
    const float envStep = static_cast<float>(1.0 / (0.005 * kSampleRate));  // 5 ms rise

    while (audioRun_) {
        long long rx;
        Mode mode;
        bool tx;
        {
            std::lock_guard<std::mutex> l(m_);
            rx = rxVfo_ ? freqB_ : freqA_;
            mode = mode_;
            tx = tx_;
        }
        const bool iq = iq_;
        const int pitch = cwPitchHz();

        for (size_t i = 0; i < kFrames; ++i) {
            // Cheap gaussian-ish noise.
            auto uni = [&] {
                noiseState_ = noiseState_ * 1664525u + 1013904223u;
                return ((noiseState_ >> 9) / 8388608.0f) - 0.5f;
            };
            float nI = (uni() + uni() + uni()) * 0.004f;
            float nQ = (uni() + uni() + uni()) * 0.004f;
            out[2 * i] = nI;
            out[2 * i + 1] = iq ? nQ : nI;
        }

        if (!tx) {
            for (auto& s : stations_) {
                long long off0 = s.freq - rx;
                if (off0 < -30000 || off0 > 30000) { s.env = 0; continue; }
                for (size_t i = 0; i < kFrames; ++i) {
                    double ti = t + i * dt;
                    bool key = true;
                    double rf = static_cast<double>(s.freq);
                    if (s.kind == 0) {
                        double dot = 1.2 / s.wpm;
                        size_t unit = static_cast<size_t>((ti + (s.seed % 97)) / dot) % s.keying.size();
                        key = s.keying[unit] != 0;
                    } else if (s.kind == 1) {
                        // 15 s cycles, transmit 12.64 s, even or odd slot.
                        double cyc = std::fmod(ti, 30.0);
                        double inSlot = std::fmod(cyc, 15.0);
                        bool mySlot = ((cyc >= 15.0) ? 1u : 0u) == (s.seed & 1u);
                        key = mySlot && inSlot < 12.64;
                        int sym = static_cast<int>(inSlot / 0.16);
                        unsigned h = (s.seed ^ (static_cast<unsigned>(sym) * 2654435761u)) >> 13;
                        rf += (h % 8) * 6.25;
                    }
                    s.env += key ? envStep : -envStep;
                    s.env = std::max(0.0f, std::min(1.0f, s.env));
                    if (s.env <= 0.0f) continue;

                    double off = rf - static_cast<double>(rx);
                    double af;
                    if (iq) {
                        af = off;
                    } else {
                        switch (mode) {
                            case Mode::LSB: af = -off; break;
                            case Mode::CW: af = off + pitch; break;
                            case Mode::CWR: af = -off + pitch; break;
                            default: af = off; break;  // USB, DIGI, AM, FM
                        }
                        bool narrow = (mode == Mode::CW || mode == Mode::CWR);
                        double lo = narrow ? pitch - 400 : 150, hi = narrow ? pitch + 400 : 3200;
                        if (af < lo || af > hi) {
                            s.phase += kTwoPi * af * dt;
                            continue;
                        }
                    }
                    float a = s.amp * s.env;
                    out[2 * i] += a * static_cast<float>(std::cos(s.phase));
                    out[2 * i + 1] += a * static_cast<float>(iq ? std::sin(s.phase) : std::cos(s.phase));
                    s.phase += kTwoPi * af * dt;
                    if (s.phase > 1e6 || s.phase < -1e6) s.phase = std::fmod(s.phase, kTwoPi);
                }
            }
        } else {
            for (auto& v : out) v *= 0.05f;  // receiver muted on TX
        }

        if (sink_) sink_(out.data(), kFrames);
        t += kFrames * dt;
        next += std::chrono::milliseconds(10);
        std::this_thread::sleep_until(next);
    }
}

}  // namespace qmx
