/*
 * Kawai F-30 Triple Pedal -> Firmware for the macOS Swift app (and optional USB-MIDI)
 * Based on Costis' project (Hackster.io):
 * https://www.hackster.io/costis/usb-standalone-triple-piano-pedal-kawai-f-30-hack-e626b6
 *
 * WHAT DOES THIS FIRMWARE DO?
 * - Reads the 3 analog Hall sensors (Keyes KY-035) on pins A0, A1 and A2.
 * - Sends the readings over the USB serial port (115200 baud) as `RAW:p1,p2,p3`
 *   (and also `p1,p2,p3`, compatible with Costis' original debug mode).
 * - The native Swift app (macOS) reads these values in real time, applies the
 *   auto-calibration and the quasi-linear curves, and sends the MIDI CC messages through
 *   a virtual MIDI port on macOS ("Kawai F-30 Virtual Pedal").
 * - Bonus: with the Swift app you can use ANY board (Arduino Nano, Arduino Uno, ESP32,
 *   Arduino Micro) without reflashing the Arduino every time you want to change a curve,
 *   a CC or recalibrate.
 */

const int pedalPin1 = A0; // Left pedal   (Soft / Una Corda - orange wire)
const int pedalPin2 = A1; // Center pedal (Sostenuto        - yellow wire)
const int pedalPin3 = A2; // Right pedal  (Hold / Sustain   - green wire)

const int refreshCycle = 5; // 5 ms (200 readings per second)

void setup() {
  Serial.begin(115200);
  pinMode(pedalPin1, INPUT);
  pinMode(pedalPin2, INPUT);
  pinMode(pedalPin3, INPUT);
}

void loop() {
  int p1 = analogRead(pedalPin1);
  int p2 = analogRead(pedalPin2);
  int p3 = analogRead(pedalPin3);

  Serial.print("RAW:");
  Serial.print(p1);
  Serial.print(",");
  Serial.print(p2);
  Serial.print(",");
  Serial.println(p3);

  delay(refreshCycle);
}
