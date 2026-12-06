/*
 * Kawai F-30 Triple Pedal -> Firmware para la App Swift de macOS (y USB-MIDI opcional)
 * Basado en el proyecto de Costis (Hackster.io):
 * https://www.hackster.io/costis/usb-standalone-triple-piano-pedal-kawai-f-30-hack-e626b6
 *
 * ¿QUÉ HACE ESTE FIRMWARE?
 * - Lee los 3 sensores Hall analógicos (Keyes KY-035) en los pines A0, A1 y A2.
 * - Envía las lecturas por puerto USB Serie (115200 baudios) en formato `RAW:p1,p2,p3`
 *   (y también `p1,p2,p3` compatible con el modo debug original de Costis).
 * - La App nativa en Swift (macOS) lee estos valores en tiempo real, aplica la
 *   auto-calibración, las curvas cuasi-lineales y emite los mensajes MIDI CC a través
 *   de un puerto MIDI Virtual en macOS ("Kawai F-30 Virtual Pedal").
 * - ¡Ventaja adicional!: Con la App Swift puedes usar CUALQUIER placa (Arduino Nano,
 *   Arduino Uno, ESP32, Arduino Micro) sin depender de reprogramar el Arduino cada vez
 *   que quieras cambiar una curva, un CC o recalibrar.
 */

const int pedalPin1 = A0; // Pedal Izquierdo (Soft / Una Corda - Cable Naranja)
const int pedalPin2 = A1; // Pedal Central   (Sostenuto        - Cable Amarillo)
const int pedalPin3 = A2; // Pedal Derecho   (Hold / Sustain   - Cable Verde)

const int refreshCycle = 5; // 5 ms (200 lecturas por segundo)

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
