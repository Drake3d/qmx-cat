// CoreAudio input capture (the QMX shows up as a USB sound card).
#pragma once

#include <AudioToolbox/AudioToolbox.h>

#include <atomic>
#include <string>
#include <vector>

#include "core/AudioSink.h"

namespace qmx {

struct AudioDevice {
    std::string uid;
    std::string name;
    int inputChannels = 0;
    double sampleRate = 0;
};

class AudioCapture {
public:
    static constexpr double kSampleRate = 48000.0;

    ~AudioCapture();
    static std::vector<AudioDevice> listInputDevices();

    bool start(const std::string& uid, AudioSink sink, std::string& err);
    void stop();
    bool running() const { return queue_ != nullptr; }

private:
    static void onBuffer(void* user, AudioQueueRef q, AudioQueueBufferRef buf,
                         const AudioTimeStamp*, UInt32, const AudioStreamPacketDescription*);

    AudioQueueRef queue_ = nullptr;
    AudioSink sink_;
    int channels_ = 2;
    std::vector<float> stereo_;
    std::atomic<bool> stopping_{false};
};

}  // namespace qmx
