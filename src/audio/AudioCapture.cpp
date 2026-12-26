#include "audio/AudioCapture.h"

#include <CoreAudio/CoreAudio.h>

#include <algorithm>

namespace qmx {

namespace {

std::string cfToString(CFStringRef s) {
    if (!s) return {};
    char buf[512];
    if (CFStringGetCString(s, buf, sizeof buf, kCFStringEncodingUTF8)) return buf;
    return {};
}

int inputChannelCount(AudioObjectID dev) {
    AudioObjectPropertyAddress a{kAudioDevicePropertyStreamConfiguration,
                                 kAudioDevicePropertyScopeInput, kAudioObjectPropertyElementMain};
    UInt32 size = 0;
    if (AudioObjectGetPropertyDataSize(dev, &a, 0, nullptr, &size) != noErr || size == 0) return 0;
    std::vector<unsigned char> mem(size);
    auto* list = reinterpret_cast<AudioBufferList*>(mem.data());
    if (AudioObjectGetPropertyData(dev, &a, 0, nullptr, &size, list) != noErr) return 0;
    int ch = 0;
    for (UInt32 i = 0; i < list->mNumberBuffers; ++i) ch += static_cast<int>(list->mBuffers[i].mNumberChannels);
    return ch;
}

}  // namespace

AudioCapture::~AudioCapture() { stop(); }

std::vector<AudioDevice> AudioCapture::listInputDevices() {
    std::vector<AudioDevice> out;
    AudioObjectPropertyAddress a{kAudioHardwarePropertyDevices, kAudioObjectPropertyScopeGlobal,
                                 kAudioObjectPropertyElementMain};
    UInt32 size = 0;
    if (AudioObjectGetPropertyDataSize(kAudioObjectSystemObject, &a, 0, nullptr, &size) != noErr) return out;
    std::vector<AudioObjectID> ids(size / sizeof(AudioObjectID));
    if (AudioObjectGetPropertyData(kAudioObjectSystemObject, &a, 0, nullptr, &size, ids.data()) != noErr)
        return out;

    for (AudioObjectID id : ids) {
        int ch = inputChannelCount(id);
        if (ch <= 0) continue;
        AudioDevice d;
        d.inputChannels = ch;
        CFStringRef s = nullptr;
        UInt32 sz = sizeof s;
        AudioObjectPropertyAddress n{kAudioObjectPropertyName, kAudioObjectPropertyScopeGlobal,
                                     kAudioObjectPropertyElementMain};
        if (AudioObjectGetPropertyData(id, &n, 0, nullptr, &sz, &s) == noErr && s) {
            d.name = cfToString(s);
            CFRelease(s);
        }
        s = nullptr;
        sz = sizeof s;
        AudioObjectPropertyAddress u{kAudioDevicePropertyDeviceUID, kAudioObjectPropertyScopeGlobal,
                                     kAudioObjectPropertyElementMain};
        if (AudioObjectGetPropertyData(id, &u, 0, nullptr, &sz, &s) == noErr && s) {
            d.uid = cfToString(s);
            CFRelease(s);
        }
        Float64 sr = 0;
        sz = sizeof sr;
        AudioObjectPropertyAddress r{kAudioDevicePropertyNominalSampleRate, kAudioObjectPropertyScopeGlobal,
                                     kAudioObjectPropertyElementMain};
        AudioObjectGetPropertyData(id, &r, 0, nullptr, &sz, &sr);
        d.sampleRate = sr;
        if (!d.uid.empty()) out.push_back(d);
    }
    // QMX first.
    std::stable_sort(out.begin(), out.end(), [](const AudioDevice& x, const AudioDevice& y) {
        bool qx = x.name.find("QMX") != std::string::npos, qy = y.name.find("QMX") != std::string::npos;
        return qx && !qy;
    });
    return out;
}

bool AudioCapture::start(const std::string& uid, AudioSink sink, std::string& err) {
    stop();
    int devCh = 2;
    for (const auto& d : listInputDevices())
        if (d.uid == uid) devCh = d.inputChannels;
    channels_ = std::min(2, std::max(1, devCh));
    sink_ = std::move(sink);
    stopping_ = false;

    AudioStreamBasicDescription f{};
    f.mSampleRate = kSampleRate;
    f.mFormatID = kAudioFormatLinearPCM;
    f.mFormatFlags = kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked;
    f.mChannelsPerFrame = static_cast<UInt32>(channels_);
    f.mBitsPerChannel = 32;
    f.mBytesPerFrame = 4 * f.mChannelsPerFrame;
    f.mFramesPerPacket = 1;
    f.mBytesPerPacket = f.mBytesPerFrame;

    OSStatus st = AudioQueueNewInput(&f, &AudioCapture::onBuffer, this, nullptr, nullptr, 0, &queue_);
    if (st != noErr) {
        err = "AudioQueueNewInput failed (" + std::to_string(st) + ")";
        queue_ = nullptr;
        return false;
    }
    CFStringRef cfUid = CFStringCreateWithCString(nullptr, uid.c_str(), kCFStringEncodingUTF8);
    st = AudioQueueSetProperty(queue_, kAudioQueueProperty_CurrentDevice, &cfUid, sizeof cfUid);
    CFRelease(cfUid);
    if (st != noErr) {
        err = "Cannot select audio device (" + std::to_string(st) + ")";
        stop();
        return false;
    }
    const UInt32 frames = 1024;
    for (int i = 0; i < 4; ++i) {
        AudioQueueBufferRef b = nullptr;
        if (AudioQueueAllocateBuffer(queue_, frames * f.mBytesPerFrame, &b) == noErr)
            AudioQueueEnqueueBuffer(queue_, b, 0, nullptr);
    }
    st = AudioQueueStart(queue_, nullptr);
    if (st != noErr) {
        err = "AudioQueueStart failed (" + std::to_string(st) +
              "). Check System Settings > Privacy & Security > Microphone.";
        stop();
        return false;
    }
    return true;
}

void AudioCapture::stop() {
    if (!queue_) return;
    stopping_ = true;
    AudioQueueStop(queue_, true);
    AudioQueueDispose(queue_, true);
    queue_ = nullptr;
}

void AudioCapture::onBuffer(void* user, AudioQueueRef q, AudioQueueBufferRef buf, const AudioTimeStamp*,
                            UInt32, const AudioStreamPacketDescription*) {
    auto* self = static_cast<AudioCapture*>(user);
    if (self->stopping_) return;
    const auto* data = static_cast<const float*>(buf->mAudioData);
    size_t frames = buf->mAudioDataByteSize / (sizeof(float) * self->channels_);
    if (self->sink_ && frames) {
        if (self->channels_ == 2) {
            self->sink_(data, frames);
        } else {
            self->stereo_.resize(frames * 2);
            for (size_t i = 0; i < frames; ++i) self->stereo_[2 * i] = self->stereo_[2 * i + 1] = data[i];
            self->sink_(self->stereo_.data(), frames);
        }
    }
    AudioQueueEnqueueBuffer(q, buf, 0, nullptr);
}

}  // namespace qmx
