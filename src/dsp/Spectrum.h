// FFT spectrum of the incoming audio / I/Q stream, using Accelerate (vDSP).
#pragma once

#include <Accelerate/Accelerate.h>

#include <mutex>
#include <vector>

namespace qmx {

class Spectrum {
public:
    explicit Spectrum(int fftSize = 4096);
    ~Spectrum();
    Spectrum(const Spectrum&) = delete;
    Spectrum& operator=(const Spectrum&) = delete;

    // Safe to call from the audio thread.
    void push(const float* interleaved, size_t frames);
    void clear();

    // Computes the latest spectrum in dBFS.
    //   iq == false: real FFT of the left channel, size N/2, bin 0 = 0 Hz.
    //   iq == true:  complex FFT of I + jQ, size N, bin 0 = -fs/2, bin N/2 = 0 Hz.
    // Returns false until a full FFT's worth of samples has arrived.
    bool compute(bool iq, bool swapIQ, std::vector<float>& outDb);

    int size() const { return n_; }
    double sampleRate() const { return sampleRate_; }
    void setSampleRate(double sr) { sampleRate_ = sr; }
    double binHz() const { return sampleRate_ / n_; }
    void setAveraging(float a) { avg_ = a; }  // 0 = none, 0.9 = heavy

private:
    int n_;
    double sampleRate_ = 48000.0;
    float avg_ = 0.5f;

    std::mutex m_;
    std::vector<float> ringI_, ringQ_;
    size_t write_ = 0;
    size_t filled_ = 0;

    vDSP_DFT_Setup setup_ = nullptr;
    std::vector<float> window_, inR_, inI_, outR_, outI_, power_, avgPower_;
    bool lastIq_ = false;
    float norm_ = 1.0f;
};

}  // namespace qmx
