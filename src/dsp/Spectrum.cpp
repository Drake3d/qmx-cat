#include "dsp/Spectrum.h"

#include <algorithm>
#include <cmath>

namespace qmx {

Spectrum::Spectrum(int fftSize) : n_(fftSize) {
    ringI_.assign(n_, 0.0f);
    ringQ_.assign(n_, 0.0f);
    window_.resize(n_);
    inR_.resize(n_);
    inI_.resize(n_);
    outR_.resize(n_);
    outI_.resize(n_);
    power_.resize(n_);
    avgPower_.assign(n_, 0.0f);
    setup_ = vDSP_DFT_zop_CreateSetup(nullptr, static_cast<vDSP_Length>(n_), vDSP_DFT_FORWARD);

    // 4-term Blackman-Harris: low sidelobes keep weak signals visible.
    double sum = 0;
    for (int i = 0; i < n_; ++i) {
        double x = 2.0 * M_PI * i / (n_ - 1);
        double w = 0.35875 - 0.48829 * std::cos(x) + 0.14128 * std::cos(2 * x) - 0.01168 * std::cos(3 * x);
        window_[i] = static_cast<float>(w);
        sum += w;
    }
    norm_ = static_cast<float>(sum);  // coherent gain * N
}

Spectrum::~Spectrum() {
    if (setup_) vDSP_DFT_DestroySetup(setup_);
}

void Spectrum::push(const float* in, size_t frames) {
    std::lock_guard<std::mutex> l(m_);
    for (size_t i = 0; i < frames; ++i) {
        ringI_[write_] = in[2 * i];
        ringQ_[write_] = in[2 * i + 1];
        write_ = (write_ + 1) % ringI_.size();
    }
    filled_ = std::min(filled_ + frames, ringI_.size());
}

void Spectrum::clear() {
    std::lock_guard<std::mutex> l(m_);
    std::fill(ringI_.begin(), ringI_.end(), 0.0f);
    std::fill(ringQ_.begin(), ringQ_.end(), 0.0f);
    filled_ = 0;
    write_ = 0;
    std::fill(avgPower_.begin(), avgPower_.end(), 0.0f);
}

bool Spectrum::compute(bool iq, bool swapIQ, std::vector<float>& outDb) {
    if (!setup_) return false;
    {
        std::lock_guard<std::mutex> l(m_);
        if (filled_ < ringI_.size()) return false;
        // Oldest sample first.
        for (int i = 0; i < n_; ++i) {
            size_t k = (write_ + i) % ringI_.size();
            float I = ringI_[k], Q = ringQ_[k];
            if (iq && swapIQ) std::swap(I, Q);
            inR_[i] = I;
            inI_[i] = iq ? Q : 0.0f;
        }
    }
    if (iq != lastIq_) {
        std::fill(avgPower_.begin(), avgPower_.end(), 0.0f);
        lastIq_ = iq;
    }
    vDSP_vmul(inR_.data(), 1, window_.data(), 1, inR_.data(), 1, n_);
    vDSP_vmul(inI_.data(), 1, window_.data(), 1, inI_.data(), 1, n_);
    vDSP_DFT_Execute(setup_, inR_.data(), inI_.data(), outR_.data(), outI_.data());

    DSPSplitComplex z{outR_.data(), outI_.data()};
    vDSP_zvmags(&z, 1, power_.data(), 1, n_);
    // Full-scale complex tone -> 0 dB; full-scale real tone -> ~0 dB (x4 for one-sided).
    float scale = (iq ? 1.0f : 4.0f) / (norm_ * norm_);
    vDSP_vsmul(power_.data(), 1, &scale, power_.data(), 1, n_);

    float a = std::clamp(avg_, 0.0f, 0.98f);
    for (int i = 0; i < n_; ++i) avgPower_[i] = a * avgPower_[i] + (1.0f - a) * power_[i];

    const int outN = iq ? n_ : n_ / 2;
    outDb.resize(outN);
    for (int i = 0; i < outN; ++i) {
        int src = iq ? (i + n_ / 2) % n_ : i;  // fftshift for I/Q
        outDb[i] = 10.0f * std::log10(avgPower_[src] + 1e-14f);
    }
    return true;
}

}  // namespace qmx
