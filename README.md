# QMX CAT

A native macOS control app for the QRP Labs **QMX / QMX+**: CAT control, a spectrum display and waterfall, a CW keyer and a raw command console.
The core is C++17. The UI is a thin native AppKit layer in Objective-C++. It uses only system frameworks, with no third-party dependencies.

> **Early version, not yet tested on a real QMX.** So far it has only been run against its built-in simulator.
> It can key your transmitter, and a known problem may leave the radio transmitting after you disconnect or quit.
> Read [STATUS.md](STATUS.md) before connecting a radio, and use a dummy load for the first transmit test.

## Features
- **VFO A/B**: large readout. Scroll over a digit to tune that digit, click the top or bottom half of a digit to step it up or down, arrow keys tune by the step size (←/→ move 10 steps), or type a frequency in kHz or MHz.
- **Modes**: LSB / USB / CW / CW-R / DIGI. **Steps**: 1 Hz – 10 kHz.
- **Band buttons** 160 m–6 m with a band stack (each band remembers its last frequency and mode).
- **A = B, A ⇄ B, Split** (uses `FR`/`FT`).
- **S-meter** with peak hold, and a **TX button** (`TX;`/`RX;`). The app tries to switch the radio back to RX when you disconnect or quit; this is not yet reliable, see [STATUS.md](STATUS.md).
- **Spectrum and waterfall** from the QMX's USB sound card:
  - *Audio*: the demodulated audio, 3–24 kHz span, with passband and CW-pitch markers.
  - *I/Q*: put the QMX in I/Q mode for a ±24 kHz panadapter (48/24/12/6/3 kHz span), with Swap I/Q and a centre offset setting.
  - Click or drag to tune, scroll to step. The history shifts when you retune. Auto level, floor, range and averaging controls, and three colour palettes.
- **CW keyer**: send typed text (`KY`), set speed (`KS`), macros (CQ / call / 5NN / TU 73 / ?).
- **CAT console**: send any raw command and see the replies (tick *Show polling* to also see the regular IF/SM status queries).
- **Built-in simulator**: a pretend QMX with CW stations, FT8 activity, a beacon and noise on every band, so you can use the app without a radio.

## Build
You need macOS 13 or later and either Xcode or Apple's Command Line Tools (`xcode-select --install`).

### Quick start
```bash
git clone https://github.com/Drake3d/qmx-cat.git && cd qmx-cat && sh setup-mac.sh --run
```
This builds the app, runs the tests and opens the app. It installs nothing. To look around without a radio, choose
**QMX Simulator (no radio)** as the CAT port and press **Connect**.
CMake is optional here, but the Xcode project and the manual build below need it: `brew install cmake ninja`.

### Xcode
The Xcode project is generated from `CMakeLists.txt`, so the two builds can't drift apart:
```bash
./make-xcode-project.sh && open xcode/QMXCat.xcodeproj
```
Pick the **QMXCat** scheme and press Run (⌘R). Use the **qmx_tests** scheme to build the tests, or **RUN_TESTS** to run them.
Add or remove source files in `CMakeLists.txt`, not in Xcode. Xcode notices the change and regenerates the project on the next build.
To auto-connect to the simulator, add `--simulator` under Product › Scheme › Edit Scheme › Arguments.

### Command line
```bash
cmake -S . -B build -G Ninja && cmake --build build
```
```bash
open "build/QMX CAT.app"
```
Run `build/qmx_tests` for the unit tests (CAT parsing, the simulator round trip and the FFT).
Add `--simulator` to the launch arguments to auto-connect to the simulator.

## Using it with a QMX
These steps describe how it is meant to work; they have not been tried on a real radio yet.

1. Plug the QMX in over USB. It appears as a serial port (`/dev/cu.usbmodem…`) and as a sound card ("QMX…").
2. Choose the port and the audio device, then press **Connect**. The first time, macOS asks for microphone permission; this is how the app reads the QMX's USB audio.
3. For a wide panadapter, switch the QMX to I/Q mode in its menu and select **I/Q** in the app. If signals appear mirrored, tick **Swap I/Q**. If they are shifted, set the **I/Q offset**.
4. Set **CW pitch** to match your QMX's sidetone, so that click-to-tune zero-beats correctly.

## Notes
- The app assumes the QMX speaks the Kenwood TS-480 CAT dialect (ID `020`). If a command isn't supported, the radio replies `?`, and the status bar shows it.
- The S-meter assumes the TS-480 0–30 scale (S9 ≈ 15), so the readings are approximate.

## Layout
```
src/core   CatProtocol (pure parse/format), SerialPort (termios), RadioController
           (I/O thread, polling, coalesced tuning), QmxSimulator, Bands
src/dsp    Spectrum (vDSP FFT, Blackman-Harris window, averaging)
src/audio  AudioCapture (CoreAudio device list + AudioQueue input)
src/ui     AppKit: main window, frequency / meter / waterfall views
tests      qmx_tests
xcode      generated Xcode project (make-xcode-project.sh)
```

## Disclaimer
An independent hobby project, not affiliated with or endorsed by QRP Labs. Use it at your own risk. You are
responsible for operating within your amateur radio licence and for what your station transmits.

## Licence
[MIT](LICENSE)
