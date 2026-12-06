# Instructions for AI assistants

You are helping someone build or modify the Kawai F-30 triple pedal → MIDI project in this repo. Read this file whole before touching code or giving wiring advice. It records how the pieces fit and every problem already hit, so you don't repeat them.

## The pieces

- `Firmware/KawaiF30_ESP32_BLE_MIDI/KawaiF30_ESP32_BLE_MIDI.ino` — main firmware (classic ESP32 or ESP32-S3). Reads 3 KY-035 Hall sensors, sends MIDI CC over Bluetooth (`Kawai F-30 BLE`) and streams readings over USB serial at 115200 baud.
- `Firmware/KawaiF30_Arduino_Serial_USB/` — minimal firmware for any Arduino: only streams `RAW:p1,p2,p3`; the app does all the MIDI.
- `KawaiPedalSwiftApp/` — native macOS app (SwiftUI + CoreMIDI + POSIX serial). Creates the virtual MIDI port `Kawai F-30 Virtual Pedal`, edits each pedal's config and pushes it to the board.
- `build_app.sh` — builds, adds the icon, signs and installs the app in `/Applications`.
- `step-by-step-guide.html` — interactive assembly guide. `index.html` — landing page (GitHub Pages).
- Original project: Costis, "USB Standalone Triple Piano Pedal — Kawai F-30 Hack" on Hackster.io. Keep the credit wherever it appears.

## How the app and the board talk

- **The app is the source of truth for configs; the board stores them in flash** (`Preferences`). Two profiles live in slots A (0) and B (1).
- Same text commands over USB (one per line) or Bluetooth MIDI (SysEx `F0 7D <text> F7`, 0x7D = non-commercial ID):
  - `CAL:p` recalibrate pedal p · `CFG:s,p,number,channel,low,high,invert,smoothing,level,x1,y1,x2,y2` set slot s / pedal p · `SLOT:0|1`, `SLOT?` · `BLE:0|1` · `MAP:p,quarter,half,threeQuarters` set pedal p's real-travel map · `CFG?` dump everything.
  - The board answers each accepted command on USB with `OK:<command>`; malformed or out-of-range commands are ignored.
- USB telemetry: `RAW:p1,p2,p3|CC:c1,c2,c3` every ~12 ms. **Only lines starting with `RAW:` are readings.** Everything else (`OK:…`, `SLOT:n`, `BLE:n`) is a board message. A past bug parsed `OK:CFG:…` replies as pedal readings — keep `SerialPortManager.handleIncomingLine` strict.
- Factory defaults exist twice and **must match**: `FACTORY_PEDALS` in the .ino and `PedalConfiguration.defaultConfigs` in `PedalModels.swift`. Change both together.
- **Real-travel calibration** ("Travel…" button per pedal): the KY-035 reading is not proportional to the pedal's movement (the field grows fast as the magnet gets close). The user just presses the pedal fully a few times; `TravelRecorder` assumes each press follows a minimum-jerk path in time and fits a magnet-field response (`1/(gap + 1 − x)^power`) to the strokes. It fits on the full reading range, because the thresholds would hide where a press starts. Presses and releases are combined so the board's smoothing lag cancels. Tested on simulated strokes: within ~1–4 % of the range. From the fit it derives the reading's position at 1/4, 1/2 and 3/4 of the real travel between the thresholds. Both sides then map readings back to real travel piece by piece before polarity and curve: `TravelMap.realTravel` (Swift) and `realTravel` (.ino). It belongs to the physical pedal, not to a profile: separate UserDefaults key in the app, `map0..2` in the board's flash. `{250, 500, 750}` = no correction. The profile-switch gesture still uses the uncorrected position, because `SWITCH_TRAVEL` was measured on it.
- Smoothing level ranges (keep `validConfig` in the .ino and `SmoothingKind.levelRange` in Swift equal): StreamLine 0–99 (`out += (x − out)·(1 − 0.99·level/100)`), moving average 2–100, by motion 2–200 (`MAX_WINDOW`), string 1–200.
- The response curve is a cubic Bézier (CSS `cubic-bezier` style, control points in thousandths on the wire), evaluated identically in `curveValue` (.ino) and `ResponseCurve.value(at:)` (Swift). Change both together.

## Profile switch gesture

- Holding all three pedals down for 1.5 s (`SWITCH_HOLD_MS`) toggles slot A/B; releasing any pedal re-arms it. The board sends `SLOT:n` on USB and as SysEx over BLE; the app follows it.
- The threshold is `SWITCH_TRAVEL = 0.15` (15 % of travel). It started at 80 % and never fired: with two feet on three pedals the center pedal only goes down 21–26 %, measured. Don't raise it without measuring.
- The gesture uses **physical travel**, not the polarity-inverted output, so it works with inverted pedals.
- On a slot change the board sends 0 on any CC the new config no longer uses, so a held sustain can't get stuck.

## Hardware facts learned the hard way

- Power the sensors from **3V3, never VIN/5V**: at 5 V the signal exceeds the ESP32's 3.3 V input limit.
- Use **ADC1 pins only** (GPIO 32–39 on the classic ESP32). ADC2 stops working while Bluetooth is on.
- The ESP32 ADC spikes, especially with BLE active: the firmware averages 32 samples per reading (`OVERSAMPLES`). Then the "String" smoothing (level 14) keeps a resting pedal stable to ±1.
- With no magnet nearby a KY-035 reads ~1900–1960 and wobbles by a few tens; that is normal noise.
- Magnet polarity matters: the reading must **go up** when the pedal is pressed. If it goes down, flip that magnet stack (or use "Invert polarity").
- **Neighbouring magnets interfere.** The left pedal's magnet pulls the center sensor, and the center pedal returns slowly. That is why the center pedal's rest threshold (`low`) is 80, not 15. Calibration fixes the rest point at the first reading after (re)calibrating, so a neighbour can't drag it. After that, rest tracking follows the reading only inside the ±`low` band.
- The board saves each pedal's bottom in flash, so after power-on it works without a first full press.
- **Pin map: the firmware is the truth.** `pedalPins = { 33, 34, 32 }` = left, center, right. The README and the guide describe wiring the signals to D32/D33/D34 in left/center/right order. If a pedal responds as the wrong one, compare the wiring against `pedalPins` before changing anything else.
- Factory CCs are 1 (left), 21 (center), 11 (right), all reassignable in the app. Older docs mention 67/66/64.

## Tooling pitfalls

- **Testing the serial port from a macOS shell:** `stty` settings don't stick (macOS resets the baud rate when the port closes), so `stty` + `cat` reads garbage. Use Python with pyserial, which opens and configures the port in one process. Close the app first: only one process can hold the port.
- **Right after flashing,** the USB serial port may return garbage until the cable is unplugged and plugged back in.
- **Uploading:** if the upload doesn't start, hold BOOT until it begins. Board: "ESP32 Dev Module" for the common 30-pin CP2102 boards. Libraries: esp32 core (Espressif) + `BLE-MIDI` (lathoub).
- **Code signing:** if the repo lives in iCloud Drive (or anywhere that adds Finder xattrs), `codesign` fails with "resource fork, Finder information, or similar detritus not allowed". `build_app.sh` stages the bundle in `$TMPDIR` and runs `xattr -cr` before signing for that reason. Without a Developer ID identity, sign ad hoc with `--sign -`.

## Debugging

- Firmware: set `#define DEBUG_SLOT_SWITCH 1` to print the gesture's inputs on USB every 200 ms. Set it back to 0 afterwards.
- App: launch with the `DEBUG_SERIAL` environment variable set (e.g. `DEBUG_SERIAL=1 /Applications/KawaiPedalApp.app/Contents/MacOS/KawaiPedalApp`). It logs non-`RAW` serial lines, commands sent and BLE SysEx received.
- When a behaviour looks wrong, log the inputs from inside the code path rather than guessing from outside. Several bugs here were only found by measuring (the gesture threshold, the neighbour-magnet drift).
