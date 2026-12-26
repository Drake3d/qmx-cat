# Picking this up on another Mac

Written 26 December 2026, moving from the M1 Pro to the M3. The source has not changed since 3 December 2026.

## Start here
1. Run `gh repo clone Drake3d/qmx-cat "QMX CAT"`, or copy the whole `QMX CAT` folder. If you copy, you can leave
   out `build/` and `xcode/` (the script recreates both), but keep the hidden `.git` folder.
2. In Terminal, `cd` to the folder and run:
   ```bash
   sh setup-mac.sh --run
   ```
3. In the app, choose **QMX Simulator (no radio)** and press **Connect** to check it works.

The script needs macOS 13 or later and either Xcode or Apple's Command Line Tools (`xcode-select --install`).
CMake and Ninja are optional, but the Xcode project needs CMake: `brew install cmake ninja`.
Get these before you travel, because they need a download. The build itself works offline.

## What does not come with the folder
- **App settings:** callsign, last frequency on each band, CW pitch, waterfall levels. Set these again.
- **Microphone permission:** macOS asks again. Allow it, or the waterfall gets no QMX audio.
- **The Claude conversation and its memory.** Open Claude Code in this folder; it reads `CLAUDE.md`, which points here.

## Where things stand
- Works in the simulator: tuning, bands, modes, both waterfall views, click-to-tune, TX button, raw console.
- **Never tested on a real QMX.**
- Private GitHub repository: `Drake3d/qmx-cat`. `git pull` before you start on either Mac, commit and `git push` when you stop.

## Fix or check before transmitting
1. **The app may leave the radio transmitting on disconnect or quit.** It sends `RX;` only if it believes the
   radio is transmitting, and that comes from the radio's `IF` reply, whose layout is unverified on a QMX. Also,
   switching TX off and disconnecting at once can drop the queued `RX;`.
   Fix: always send `RX;` in `RadioController::disconnect()` (`src/core/RadioController.cpp`).
2. **Set "My call" before using the CW macros.** If it is blank, CQ and Call send `N0CALL`.
3. Make the first transmit test into a dummy load, ready to switch the radio off.

## First session with the real QMX
These were written from memory of the TS-480 command set, not checked against the QMX manual:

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

Tick **Show polling** to see the `IF` and `SM` replies.

## Known quirk
The simulator uses a 600 Hz CW pitch and the app defaults to 700 Hz, so click-to-tune in the CW *Audio* view
lands 100 Hz off in the simulator. Set CW pitch to 600 there.

## Ideas for later
RIT/XIT, memory channels, listening to QMX audio on the Mac, a rigctld/Hamlib bridge for WSJT-X and loggers.

See `README.md` for features, building and code layout.
