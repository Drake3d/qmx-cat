#include "core/RadioController.h"

#include "core/QmxSimulator.h"
#include "core/SerialPort.h"

namespace qmx {

using Clock = std::chrono::steady_clock;

RadioController::RadioController() = default;
RadioController::~RadioController() { disconnect(); }

bool RadioController::connectSerial(const std::string& path, std::string& err) {
    disconnect();
    auto sp = std::make_unique<SerialPort>();
    if (!sp->open(path, 38400, err)) {
        std::lock_guard<std::mutex> l(m_);
        state_.lastError = err;
        return false;
    }
    start(std::move(sp), nullptr);
    return true;
}

void RadioController::connectSimulator(std::shared_ptr<QmxSimulator> sim) {
    disconnect();
    start(sim->makeTransport(), sim);
}

void RadioController::start(std::unique_ptr<Transport> t, std::shared_ptr<QmxSimulator> sim) {
    {
        std::lock_guard<std::mutex> l(m_);
        state_ = RadioState{};
        state_.connected = true;
        state_.port = t->description();
        outQueue_.clear();
        pendingA_.reset();
        pendingB_.reset();
    }
    transport_ = std::move(t);
    sim_ = std::move(sim);
    log("Connected to " + transport_->description());
    // Initial read-out of everything we display.
    for (const char* c : {"ID;", "FA;", "FB;", "MD;", "IF;", "KS;"}) enqueue(c);
    running_ = true;
    thread_ = std::thread(&RadioController::ioLoop, this);
}

void RadioController::disconnect() {
    bool was = running_.exchange(false);
    if (thread_.joinable()) thread_.join();
    if (transport_) {
        // Never leave the radio keyed when we let go of it.
        bool tx;
        {
            std::lock_guard<std::mutex> l(m_);
            tx = state_.tx;
        }
        if (tx) transport_->write("RX;");
        transport_.reset();
    }
    sim_.reset();
    {
        std::lock_guard<std::mutex> l(m_);
        state_.connected = false;
        state_.tx = false;
    }
    if (was) log("Disconnected");
}

RadioState RadioController::snapshot() const {
    std::lock_guard<std::mutex> l(m_);
    return state_;
}

void RadioController::log(const std::string& line) {
    std::lock_guard<std::mutex> l(logM_);
    log_.push_back(line);
    while (log_.size() > 2000) log_.pop_front();
}

std::vector<std::string> RadioController::drainLog() {
    std::lock_guard<std::mutex> l(logM_);
    std::vector<std::string> v(log_.begin(), log_.end());
    log_.clear();
    return v;
}

void RadioController::enqueue(const std::string& cmd, bool logIt) {
    {
        std::lock_guard<std::mutex> l(m_);
        if (!state_.connected) return;
        outQueue_.push_back(cmd);
    }
    if (logIt) log("> " + cmd);
}

void RadioController::holdPolling(int ms) {
    holdUntil_ = Clock::now() + std::chrono::milliseconds(ms);
}

void RadioController::setRxFrequency(long long hz) {
    int vfo;
    {
        std::lock_guard<std::mutex> l(m_);
        vfo = state_.rxVfo;
    }
    vfo ? setFreqB(hz) : setFreqA(hz);
}

void RadioController::setFreqA(long long hz) {
    std::lock_guard<std::mutex> l(m_);
    if (!state_.connected) return;
    state_.freqA = hz;  // optimistic: UI follows the knob instantly
    pendingA_ = hz;
    holdPolling(500);
}

void RadioController::setFreqB(long long hz) {
    std::lock_guard<std::mutex> l(m_);
    if (!state_.connected) return;
    state_.freqB = hz;
    pendingB_ = hz;
    holdPolling(500);
}

void RadioController::setMode(Mode m) {
    {
        std::lock_guard<std::mutex> l(m_);
        state_.mode = m;
        holdPolling(400);
    }
    enqueue(cat::setMode(m), true);
}

void RadioController::setTx(bool on) {
    {
        std::lock_guard<std::mutex> l(m_);
        state_.tx = on;
        holdPolling(300);
    }
    enqueue(cat::setTx(on), true);
}

void RadioController::setSplit(bool on) {
    int rx;
    {
        std::lock_guard<std::mutex> l(m_);
        rx = state_.rxVfo;
        state_.split = on;
        holdPolling(400);
    }
    enqueue(cat::setRxVfo(rx), true);
    enqueue(cat::setTxVfo(on ? 1 - rx : rx), true);
}

void RadioController::swapAB() {
    long long a, b;
    {
        std::lock_guard<std::mutex> l(m_);
        a = state_.freqA;
        b = state_.freqB;
    }
    setFreqA(b);
    setFreqB(a);
    log("A <-> B");
}

void RadioController::copyAtoB() {
    long long a;
    {
        std::lock_guard<std::mutex> l(m_);
        a = state_.freqA;
    }
    setFreqB(a);
    log("A = B");
}

void RadioController::setKeyerWpm(int wpm) {
    {
        std::lock_guard<std::mutex> l(m_);
        state_.keyerWpm = wpm;
    }
    enqueue(cat::setKeyerWpm(wpm), true);
}

void RadioController::sendCw(const std::string& text) {
    for (const auto& c : cat::sendCwText(text)) enqueue(c, true);
}

void RadioController::sendRaw(const std::string& cmd) {
    std::string c = cmd;
    while (!c.empty() && (c.back() == ' ' || c.back() == '\n')) c.pop_back();
    if (c.empty()) return;
    if (c.back() != ';') c += ';';
    enqueue(c, true);
}

void RadioController::ioLoop() {
    cat::Framer framer;
    auto nextPoll = Clock::now();
    int pollPhase = 0;
    char buf[512];

    while (running_) {
        std::vector<std::string> toSend;
        Clock::time_point hold;
        {
            std::lock_guard<std::mutex> l(m_);
            hold = holdUntil_;
            if (pendingA_) toSend.push_back(cat::setFreqA(*pendingA_));
            if (pendingB_) toSend.push_back(cat::setFreqB(*pendingB_));
            pendingA_.reset();
            pendingB_.reset();
            while (!outQueue_.empty()) {
                toSend.push_back(outQueue_.front());
                outQueue_.pop_front();
            }
        }
        auto now = Clock::now();
        if (now >= nextPoll && now >= hold) {
            // IF carries freq/mode/TX/split; S-meter on alternate polls; VFO B slowly.
            toSend.push_back("IF;");
            if (pollPhase % 2 == 0) toSend.push_back("SM0;");
            if (pollPhase % 8 == 4) toSend.push_back("FB;");
            ++pollPhase;
            nextPoll = now + std::chrono::milliseconds(150);
        }
        if (!toSend.empty()) {
            std::string all;
            for (auto& s : toSend) all += s;
            if (!transport_->write(all)) {
                std::lock_guard<std::mutex> l(m_);
                state_.lastError = "Write failed - radio disconnected?";
                state_.connected = false;
                log("ERROR: write failed, link lost");
                running_ = false;
                break;
            }
        }
        int n = transport_->read(buf, sizeof buf, 15);
        if (n < 0) {
            std::lock_guard<std::mutex> l(m_);
            state_.lastError = "Serial port closed - radio unplugged?";
            state_.connected = false;
            log("ERROR: serial link lost");
            running_ = false;
            break;
        }
        for (auto& r : framer.feed(buf, static_cast<size_t>(n))) handleReply(r);
    }
}

void RadioController::handleReply(const std::string& r) {
    const bool polling = r.rfind("IF", 0) == 0 || r.rfind("SM", 0) == 0 || r.rfind("FB", 0) == 0;
    if (!polling || verbose_) log("< " + r + ";");

    std::lock_guard<std::mutex> l(m_);
    ++state_.replies;
    const bool held = Clock::now() < holdUntil_ || pendingA_ || pendingB_;

    if (r == "?") {
        state_.lastError = "Radio rejected a command (?)";
        return;
    }
    if (auto s = cat::parseIF(r)) {
        if (held) return;  // user is turning the knob; don't snap back
        state_.rxVfo = s->vfo;
        if (s->vfo) state_.freqB = s->freqHz; else state_.freqA = s->freqHz;
        state_.mode = s->mode;
        state_.tx = s->tx;
        state_.split = s->split;
        state_.ritHz = s->ritHz;
        state_.ritOn = s->ritOn;
        return;
    }
    if (r.rfind("FA", 0) == 0) {
        if (auto f = cat::parseFreq(r); f && !held) state_.freqA = *f;
        return;
    }
    if (r.rfind("FB", 0) == 0) {
        if (auto f = cat::parseFreq(r); f && !held) state_.freqB = *f;
        return;
    }
    if (auto m = cat::parseMode(r)) {
        if (!held) state_.mode = *m;
        return;
    }
    if (auto s = cat::parseSMeter(r)) {
        state_.sMeter = *s;
        return;
    }
    if (r.rfind("KS", 0) == 0) {
        if (auto w = cat::parseNumber(r, 2)) state_.keyerWpm = *w;
        return;
    }
    if (r.rfind("ID", 0) == 0) {
        state_.radioId = r.substr(2);
        return;
    }
}

}  // namespace qmx
