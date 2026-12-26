// Minimal self-contained tests: CAT parsing/formatting, simulator round trip, FFT.
#include <chrono>
#include <cmath>
#include <cstdio>
#include <memory>
#include <thread>
#include <vector>

#include "core/Bands.h"
#include "core/CatProtocol.h"
#include "core/QmxSimulator.h"
#include "core/RadioController.h"
#include "dsp/Spectrum.h"

using namespace qmx;

static int failures = 0;
#define CHECK(c)                                                       \
    do {                                                               \
        if (!(c)) {                                                    \
            std::printf("FAIL %s:%d  %s\n", __FILE__, __LINE__, #c);   \
            ++failures;                                                \
        }                                                              \
    } while (0)

static void testFormatting() {
    CHECK(cat::setFreqA(14074000) == "FA00014074000;");
    CHECK(cat::setFreqB(7030000) == "FB00007030000;");
    CHECK(cat::setMode(Mode::CW) == "MD3;");
    CHECK(cat::setKeyerWpm(22) == "KS022;");
    CHECK(cat::setKeyerWpm(200) == "KS060;");
    CHECK(cat::setTx(true) == "TX;");
    auto ky = cat::sendCwText("cq cq de m0abc m0abc k; extra text here");
    CHECK(ky.size() == 2);
    CHECK(ky[0] == "KY CQ CQ DE M0ABC M0ABC K E;");
}

static void testParsing() {
    CHECK(cat::parseFreq("FA00014074000").value_or(0) == 14074000);
    CHECK(!cat::parseFreq("FA0001407x000"));
    CHECK(cat::parseMode("MD2").value_or(Mode::Unknown) == Mode::USB);
    CHECK(cat::parseSMeter("SM00012").value_or(-1) == 12);
    CHECK(cat::parseSMeter("SM0015").value_or(-1) == 15);

    auto s = cat::parseIF("IF00007030000     -005010000030000000");
    CHECK(s.has_value());
    if (s) {
        CHECK(s->freqHz == 7030000);
        CHECK(s->ritHz == -50);
        CHECK(s->ritOn);
        CHECK(!s->tx);
        CHECK(s->mode == Mode::CW);
        CHECK(s->vfo == 0);
    }
    CHECK(!cat::parseIF("IF123"));

    cat::Framer f;
    auto r1 = f.feed("FA000140", 8);
    CHECK(r1.empty());
    auto r2 = f.feed("74000;MD3;\r\nSM", 14);
    CHECK(r2.size() == 2 && r2[0] == "FA00014074000" && r2[1] == "MD3");
}

static void testBands() {
    CHECK(bands()[bandIndexFor(14074000)].name == "20m");
    CHECK(bandIndexFor(15000000) == -1);
    CHECK(defaultSsbMode(7100000) == Mode::LSB);
}

static void testSimulatorRoundTrip() {
    auto sim = std::make_shared<QmxSimulator>();
    CHECK(sim->handle("ID") == "ID020;");
    sim->handle("FA00007030000");
    sim->handle("MD3");
    auto s = cat::parseIF(sim->handle("IF").substr(0, sim->handle("IF").size() - 1));
    CHECK(s && s->freqHz == 7030000 && s->mode == Mode::CW);
    CHECK(sim->handle("ZZ") == "?;");

    RadioController rc;
    rc.connectSimulator(sim);
    rc.setFreqA(21074000);
    rc.setMode(Mode::DIGI);
    std::this_thread::sleep_for(std::chrono::milliseconds(1200));
    RadioState st = rc.snapshot();
    CHECK(st.connected);
    CHECK(st.freqA == 21074000);
    CHECK(st.mode == Mode::DIGI);
    CHECK(st.radioId == "020");
    CHECK(st.keyerWpm == 20);
    CHECK(st.replies > 3);
    rc.disconnect();
    CHECK(!rc.snapshot().connected);
}

static void testSpectrumFindsTone() {
    Spectrum sp(4096);
    const double fs = 48000, f0 = 1500;
    std::vector<float> buf(4096 * 2);
    for (int i = 0; i < 4096; ++i) {
        float v = 0.5f * static_cast<float>(std::cos(2 * M_PI * f0 * i / fs));
        buf[2 * i] = buf[2 * i + 1] = v;
    }
    sp.setAveraging(0);
    sp.push(buf.data(), 4096);
    std::vector<float> db;
    CHECK(sp.compute(false, false, db));
    int peak = 0;
    for (int i = 1; i < static_cast<int>(db.size()); ++i)
        if (db[i] > db[peak]) peak = i;
    CHECK(std::abs(peak * sp.binHz() - f0) < sp.binHz());
    CHECK(db[peak] > -10 && db[peak] < 0);  // 0.5 amplitude ~ -6 dBFS

    // I/Q: tone at -3 kHz must land left of centre.
    for (int i = 0; i < 4096; ++i) {
        double ph = 2 * M_PI * -3000.0 * i / fs;
        buf[2 * i] = static_cast<float>(std::cos(ph));
        buf[2 * i + 1] = static_cast<float>(std::sin(ph));
    }
    sp.push(buf.data(), 4096);
    CHECK(sp.compute(true, false, db));
    peak = 0;
    for (int i = 1; i < static_cast<int>(db.size()); ++i)
        if (db[i] > db[peak]) peak = i;
    double hz = (peak - 2048) * sp.binHz();
    CHECK(std::abs(hz - -3000.0) < sp.binHz());
}

int main() {
    testFormatting();
    testParsing();
    testBands();
    testSimulatorRoundTrip();
    testSpectrumFindsTone();
    if (failures) {
        std::printf("%d check(s) failed\n", failures);
        return 1;
    }
    std::printf("All tests passed\n");
    return 0;
}
