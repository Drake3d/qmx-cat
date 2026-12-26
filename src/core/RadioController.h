// Owns the CAT link: a background I/O thread sends queued commands, polls
// the radio, parses replies and keeps a RadioState the UI reads by snapshot.
#pragma once

#include <atomic>
#include <chrono>
#include <deque>
#include <memory>
#include <mutex>
#include <optional>
#include <string>
#include <thread>
#include <vector>

#include "core/CatProtocol.h"
#include "core/Transport.h"

namespace qmx {

class QmxSimulator;

struct RadioState {
    bool connected = false;
    std::string port;
    std::string radioId;
    long long freqA = 0;
    long long freqB = 0;
    Mode mode = Mode::Unknown;
    bool tx = false;
    bool split = false;
    int rxVfo = 0;
    int ritHz = 0;
    bool ritOn = false;
    int sMeter = 0;        // raw TS-480 scale, 0..30 (S9 ~= 15)
    int keyerWpm = 0;
    std::string lastError;
    unsigned long long replies = 0;

    long long rxFreq() const { return rxVfo ? freqB : freqA; }
    long long txFreq() const { return split ? (rxVfo ? freqA : freqB) : rxFreq(); }
};

class RadioController {
public:
    RadioController();
    ~RadioController();

    bool connectSerial(const std::string& path, std::string& err);
    void connectSimulator(std::shared_ptr<QmxSimulator> sim);
    void disconnect();

    RadioState snapshot() const;

    // Commands. Frequency changes are coalesced so fast tuning stays smooth.
    void setRxFrequency(long long hz);
    void setFreqA(long long hz);
    void setFreqB(long long hz);
    void setMode(Mode m);
    void setTx(bool on);
    void setSplit(bool on);
    void swapAB();
    void copyAtoB();
    void setKeyerWpm(int wpm);
    void sendCw(const std::string& text);
    void sendRaw(const std::string& cmd);   // ';' appended if missing

    void setVerboseLog(bool v) { verbose_ = v; }
    std::vector<std::string> drainLog();

private:
    void start(std::unique_ptr<Transport> t, std::shared_ptr<QmxSimulator> sim);
    void ioLoop();
    void handleReply(const std::string& r);
    void enqueue(const std::string& cmd, bool logIt = false);
    void log(const std::string& line);
    void holdPolling(int ms);

    std::unique_ptr<Transport> transport_;
    std::shared_ptr<QmxSimulator> sim_;
    std::thread thread_;
    std::atomic<bool> running_{false};
    std::atomic<bool> verbose_{false};

    mutable std::mutex m_;
    RadioState state_;
    std::deque<std::string> outQueue_;
    std::optional<long long> pendingA_, pendingB_;
    std::chrono::steady_clock::time_point holdUntil_{};

    std::mutex logM_;
    std::deque<std::string> log_;
};

}  // namespace qmx
