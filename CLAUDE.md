# QMX CAT

Native macOS CAT control and waterfall app for the QRP Labs QMX. Read `HANDOFF.md` first: current state, open
problems and the hardware checklist. `README.md` has features and code layout.

- C++17 core in `src/core`, `src/dsp`, `src/audio`; thin AppKit UI (Objective-C++, ARC) in `src/ui`.
- System frameworks only. Keep it free of third-party dependencies.
- Build and test: `cmake --build build && ./build/qmx_tests`. New machine or moved folder: `sh setup-mac.sh`.
- `build/` and `xcode/` are generated. Add source files in `CMakeLists.txt`, never in the Xcode project.
- Run without a radio: `"build/QMX CAT.app/Contents/MacOS/QMX CAT" --simulator`.
- QMX behaviour is unverified on hardware. Do not treat the simulator as evidence of how the real radio behaves.
- Never key the transmitter on real hardware without the user's explicit go-ahead.
