// A pretend QMX: answers CAT commands like the radio and synthesises the
// USB audio / I/Q stream (CW stations, an FT8 cluster, noise), so the app can
// be developed and demonstrated without hardware.
#pragma once

#include <atomic>
#include <functional>
#include <memory>
#include <mutex>
#include <string>
#include <thread>
#include <vector>

#include "core/AudioSink.h"
#include "core/CatProtocol.h"
#include "core/Transport.h"

namespace qmx {

class QmxSimulator : public std::enable_shared_from_this<QmxSimulator> {
public:
    static constexpr double kSampleRate = 48000.0;

    QmxSimulator();
    ~QmxSimulator();

    std::unique_ptr<Transport> makeTransport();

    void startAudio(AudioSink sink, bool iqMode);
    void stopAudio();
    void setIqMode(bool iq) { iq_ = iq; }

    // Called by the transport.
    std::string handle(const std::string& cmd);  // one command without ';'

    int cwPitchHz() const { return 600; }

private:
    struct Station {
        long long freq;
        float amp;
        int kind;        // 0 = CW, 1 = FT8 tone set, 2 = carrier
        int wpm;
        double phase = 0;
        unsigned seed;
        std::vector<unsigned char> keying;  // CW: 1 = key down, per dot unit
        float env = 0;
    };

    void audioLoop();
    void buildStations();
    std::string ifReply();

    std::mutex m_;
    long long freqA_ = 14074000, freqB_ = 14074000;
    Mode mode_ = Mode::DIGI;
    bool tx_ = false;
    int rxVfo_ = 0, txVfo_ = 0;
    int wpm_ = 20;

    std::vector<Station> stations_;
    std::atomic<bool> iq_{false};
    std::atomic<bool> audioRun_{false};
    std::thread audioThread_;
    AudioSink sink_;
    unsigned noiseState_ = 12345;
};

}  // namespace qmx
