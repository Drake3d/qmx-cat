# Project status

Last updated 26 December 2026. Version 0.1.0, early development.

**QMX CAT has only been run against its built-in simulator. It has never been tested on a real QMX.**
The simulator was written from the same assumptions as the app, so it can't show whether they are right.

## Works in the simulator
Tuning, band and mode changes, the Audio and I/Q waterfall views, click-to-tune, the TX button and the raw CAT
console. Unit tests cover CAT parsing and formatting, a simulator round trip and the FFT.

## Known problems
1. **The app may leave the radio transmitting on disconnect or quit.** It sends `RX;` only if it believes the
   radio is transmitting. That comes from the radio's `IF` reply, whose layout is unverified on a QMX. Also,
   switching TX off and disconnecting at once can drop the queued `RX;`.
   Planned fix: always send `RX;` in `RadioController::disconnect()` (`src/core/RadioController.cpp`).
2. **A blank callsign sends `N0CALL`.** Fill in **My call** before using the CQ or Call macro.
3. **CW pitch mismatch in the simulator.** It uses 600 Hz and the app defaults to 700 Hz, so click-to-tune in
   the CW *Audio* view lands 100 Hz off. Set **CW pitch** to 600 when using the simulator.

## Needs checking on a real QMX
The CAT handling follows the Kenwood TS-480 command set and has not been checked against the QMX manual.
For any transmit test, use a dummy load and be ready to switch the radio off.

| Check | How | Code |
|---|---|---|
| Rejected commands | Watch the console for `?` | `RadioController.cpp` |
| Status reply | Send `IF;`, compare with the parser's offsets | `CatProtocol.cpp`, `parseIF` |
| Mode numbers | Change mode on the radio, send `MD;` | `CatProtocol.h`, `Mode` |
| S-meter scale | Send `SM0;` on weak and strong signals | `MeterView.mm` |
| Split | Toggle Split, check `FR;` and `FT;` | `RadioController.cpp`, `setSplit` |
| CW sending | Send short text at low power | `CatProtocol.cpp`, `sendCwText` |
| I/Q centre and direction | Tune a known signal; use I/Q offset and Swap I/Q | `MainWindowController.mm`, `updateWaterfall` |
| CW pitch | Match the app's CW pitch to the radio | app setting |

If you try it on a QMX, an issue with your firmware version and the console output (tick **Show polling**) would
help a lot.

## Ideas
RIT/XIT, memory channels, listening to QMX audio on the Mac, and a rigctld/Hamlib bridge for WSJT-X and loggers.
