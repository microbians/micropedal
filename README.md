# Kawai F-30 Triple Pedal Hack — Native Swift App (macOS) + ESP32 Bluetooth MIDI

This repository contains **two solutions** that modernize and extend the original project by [Costis on Hackster.io (USB Standalone Triple Piano Pedal - Kawai F-30 Hack)](https://www.hackster.io/costis/usb-standalone-triple-piano-pedal-kawai-f-30-hack-e626b6):

1. **Native Swift app for macOS (`KawaiPedalSwiftApp/`)**:
   - Reads the 3 analog Hall sensors in real time over USB serial (`115200 baud`).
   - Creates a **native virtual MIDI port on macOS** (`"Kawai F-30 Virtual Pedal"`) through `CoreMIDI`, which shows up directly in Pianoteq, Kontakt, Logic Pro, Reaper, MainStage or GarageBand.
   - Removes the biggest limitation of the original project (*having to edit the code and reflash the Arduino every time you want to adjust a curve, a threshold or a CC*): it includes **visual auto-calibration**, a **real-time quasi-linear curve editor**, **polarity inversion**, **MIDI CC / channel assignment** and a built-in **Simulator Mode**.
2. **Standalone firmware for ESP32 / ESP32-S3 with Bluetooth MIDI (`Firmware/KawaiF30_ESP32_BLE_MIDI/`)**:
   - Lets the pedal send **MIDI CC messages directly and wirelessly over Bluetooth Low Energy (BLE-MIDI)** to your Mac, iPad or iPhone, keeping Costis' auto-calibration and quasi-linear curves.
   - At the same time it streams the raw readings over the USB serial port, in case you want to connect it to the Swift app to monitor or calibrate.

---

## Assembly guide

- [`step-by-step-guide.html`](step-by-step-guide.html) — Interactive step-by-step guide with progress checkboxes and breadboard diagrams.
- [`index.html`](index.html) — Project landing page.
- [`AGENTS.md`](AGENTS.md) — Instructions for AI assistants (Claude, Codex, Cursor…): architecture, board protocol and every pitfall already hit.

---

## Credits

This project builds on the work of **Costis**: [USB Standalone Triple Piano Pedal — Kawai F-30 Hack](https://www.hackster.io/costis/usb-standalone-triple-piano-pedal-kawai-f-30-hack-e626b6) (Hackster.io). The idea of Hall sensors with magnets under each pedal, the auto-calibration and the quasi-linear curve are his; the assembly photos shown in the guide come from his tutorial and are linked from Hackster.

---

## Project structure

- [`KawaiPedalSwiftApp/`](KawaiPedalSwiftApp/) — Native macOS app in SwiftUI + CoreMIDI + POSIX serial:
  - [`Package.swift`](KawaiPedalSwiftApp/Package.swift) — Swift package that opens directly in Xcode.
  - [`Sources/KawaiPedalApp/PedalModels.swift`](KawaiPedalSwiftApp/Sources/KawaiPedalApp/PedalModels.swift) — Math engine (Costis' quasi-linear `mapToCurve`, auto-calibration, thresholds and presets).
  - [`Sources/KawaiPedalApp/MIDIManager.swift`](KawaiPedalSwiftApp/Sources/KawaiPedalApp/MIDIManager.swift) — Creates the CoreMIDI virtual port `"Kawai F-30 Virtual Pedal"` and sends CC / Aftertouch / PitchBend.
  - [`Sources/KawaiPedalApp/SerialPortManager.swift`](KawaiPedalSwiftApp/Sources/KawaiPedalApp/SerialPortManager.swift) — Low-latency USB serial reader (`/dev/cu.usb*`).
  - [`Sources/KawaiPedalApp/PedalEngine.swift`](KawaiPedalSwiftApp/Sources/KawaiPedalApp/PedalEngine.swift) — State coordinator and automatic persistence.
  - [`Sources/KawaiPedalApp/ContentView.swift`](KawaiPedalSwiftApp/Sources/KawaiPedalApp/ContentView.swift) — User interface with live curves, meters and MIDI monitor.
- [`Firmware/KawaiF30_ESP32_BLE_MIDI/KawaiF30_ESP32_BLE_MIDI.ino`](Firmware/KawaiF30_ESP32_BLE_MIDI/KawaiF30_ESP32_BLE_MIDI.ino) — Firmware for ESP32 / ESP32-S3 with direct Bluetooth MIDI + USB serial telemetry.
- [`Firmware/KawaiF30_Arduino_Serial_USB/KawaiF30_Arduino_Serial_USB.ino`](Firmware/KawaiF30_Arduino_Serial_USB/KawaiF30_Arduino_Serial_USB.ino) — Lightweight firmware for any Arduino (Nano, Uno, Micro, Leonardo) or ESP32, meant to work with the Swift app.

---

## Option 1: Use the Swift app on macOS

### Run it or open it in Xcode
Open the `KawaiPedalSwiftApp` folder in Xcode, or run it from Terminal:

```bash
cd KawaiPedalSwiftApp
swift run
```

Or package it as a `.app` with its icon, sign it and install it in `/Applications`:

```bash
./build_app.sh
open /Applications/KawaiPedalApp.app
```

`build_app.sh` signs with the `Developer ID Application` identity in your keychain. If you don't have one, change `--sign "Developer ID Application"` to `--sign -` (ad hoc signature, valid only on your Mac).

### How it works
1. When the app opens, it automatically creates the virtual MIDI port **`"Kawai F-30 Virtual Pedal"`** on macOS.
2. Open your piano software (Pianoteq, Kontakt, Logic Pro, Reaper, GarageBand) and enable `"Kawai F-30 Virtual Pedal"` as a MIDI input.
3. You can test the output right away with **Simulator Mode** on, by moving the sliders of the 3 pedals.
4. When you connect your Arduino or ESP32 over USB with the firmware loaded, pick the `/dev/cu.usb*` port in the top bar and press **Connect USB**.

---

## Option 2: Make the pedal send MIDI CC directly with an ESP32 (Bluetooth MIDI)

### Parts (solderless modification of Costis' tutorial)
- **1× Compact ESP32 board**:
  - Recommended for size: **Seeed Studio XIAO ESP32S3** or **ESP32-S3 Mini** (they also have native USB-MIDI besides Bluetooth MIDI), or any classic **ESP32 DevKit / Mini**.
- **3× Keyes KY-035 linear analog Hall sensors** (they carry the analog AH3503 / SS49E chip; do **not** use the KY-003, which is digital on/off).
- **3× 5×20 mm cylindrical neodymium magnets** (placed under each pedal with the **south pole** facing the sensor chip).
- **1× 170-point mini breadboard** + 9 male-to-female 20 cm Dupont wires + cable ties.
- *(Optional, for 100% wireless use)*: small 3.7 V LiPo battery (if you use a XIAO ESP32S3 or a board with a built-in battery charger) or a USB power bank.

### ESP32 wiring (important: 3.3 V!)
Unlike the Arduino Micro, which runs at 5 V, the ESP32 analog inputs (ADC) read **0 V to 3.3 V**. Since the **KY-035** Hall sensor works fine from 2.7 V to 6.5 V, **power the 3 sensors from the ESP32 `3V3` (3.3 V) pin**:

| KY-035 sensor | Sensor pin | Classic ESP32 pin | ESP32-S3 pin | Function |
| :--- | :--- | :--- | :--- | :--- |
| **All 3 sensors** | Left pin `(-)` | `GND` | `GND` | Common ground |
| **All 3 sensors** | Middle pin `(+)` | `3V3` (3.3 V) | `3V3` (3.3 V) | 3.3 V power |
| **Left pedal (Una Corda - CC 67)** | Right pin `(S)` | `GPIO 32` (ADC1) | `GPIO 1` (ADC1) | Analog signal 1 |
| **Center pedal (Sostenuto - CC 66)** | Right pin `(S)` | `GPIO 33` (ADC1) | `GPIO 2` (ADC1) | Analog signal 2 |
| **Right pedal (Sustain - CC 64)** | Right pin `(S)` | `GPIO 34` (ADC1) | `GPIO 3` (ADC1) | Analog signal 3 |

> **Critical ESP32 note**: always wire the signals to **ADC1** pins (`GPIO 32, 33, 34, 35, 36, 39` on the regular ESP32). Don't use `ADC2` pins: the ESP32 hardware disables `ADC2` while Bluetooth is on.

### Connect the ESP32 over Bluetooth MIDI on macOS
1. In the Arduino IDE, install the **`BLE-MIDI` (by lathoub)** library from the Library Manager.
2. Upload the sketch [`Firmware/KawaiF30_ESP32_BLE_MIDI/KawaiF30_ESP32_BLE_MIDI.ino`](Firmware/KawaiF30_ESP32_BLE_MIDI/KawaiF30_ESP32_BLE_MIDI.ino) to your ESP32.
3. On your Mac, open the built-in **Audio MIDI Setup** app:
   - Go to **Window → Show MIDI Studio** (`Cmd + 2`).
   - Click the **Bluetooth** icon in the MIDI Studio toolbar.
   - **`Kawai F-30 BLE`** shows up; press **Connect**.
4. Done! Press each of the 3 pedals all the way down once so they auto-calibrate (just like in Costis' original design), and it will send CC 67, CC 66 and CC 64 continuously and wirelessly.
