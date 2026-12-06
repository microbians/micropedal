/*
 * Kawai F-30 Triple Pedal -> ESP32 Bluetooth MIDI (BLE-MIDI) + USB Serial Bridge
 * Basado en el proyecto original de Costis (Hackster.io)
 * Adaptado para ESP32 / ESP32-S3 con:
 *   1. Envío directo de MIDI CC por Bluetooth Low Energy (BLE-MIDI) sin cables.
 *   2. Filtrado de ruido ADC (EMA) para lecturas de 12 bits (0-4095) ultra estables.
 *   3. Envío simultáneo de lecturas crudas por USB Serial (115200 baud) para la App Swift de macOS.
 *
 * LIBRERÍAS NECESARIAS EN ARDUINO IDE (Gestor de Librerías):
 *   - "BLE-MIDI" de lathoub (https://github.com/lathoub/Arduino-BLE-MIDI)
 *   - "MIDI Library" de Forty Seven Effects (se instala automáticamente como dependencia)
 *
 * CONEXIONES (IMPORTANTE: Alimentar sensores a 3.3V en ESP32, NO a 5V):
 *   - 3x Sensores Hall Analógicos Keyes KY-035 (o SS49E / AH3503):
 *     * Pin (-) GND de los 3 sensores -> GND del ESP32
 *     * Pin central (+) VCC de los 3 sensores -> Pin 3V3 (3.3V) del ESP32
 *     * Pin (S) Señal Pedal Izquierdo (Una Corda / Soft) -> GPIO 33 (ADC1_CH5)  [En ESP32-S3: GPIO 1]
 *     * Pin (S) Señal Pedal Central (Sostenuto)          -> GPIO 34 (ADC1_CH6)  [En ESP32-S3: GPIO 2]
 *     * Pin (S) Señal Pedal Derecho (Sustain / Hold)     -> GPIO 32 (ADC1_CH4)  [En ESP32-S3: GPIO 3]
 *   Nota: Usa siempre pines de ADC1 (GPIO 32-39 en ESP32 clásico) porque ADC2 entra en
 *   conflicto con la radio Bluetooth/WiFi.
 */

#include <BLEMIDI_Transport.h>
#include <hardware/BLEMIDI_ESP32.h>
#include <Preferences.h>

// Crea la instancia Bluetooth MIDI que aparecerá en macOS / iOS como "Kawai F-30 BLE"
BLEMIDI_CREATE_INSTANCE("Kawai F-30 BLE", MIDI);

// ***************** Configuración de Usuario *****************
// Los índices 0, 1, 2 corresponden a los pedales Izquierdo, Central y Derecho

#if defined(ARDUINO_NANO_ESP32) || defined(CONFIG_IDF_TARGET_ESP32S3)
// En Arduino Nano ESP32 [ABX00083] están serigrafiados directamente como A0, A1 y A2 (ADC1)
const int pedalPins[3] = { A0, A1, A2 };
#else
const int pedalPins[3] = { 33, 34, 32 };    // Izquierdo, Central, Derecho (pines ADC1 del ESP32 clásico)
#endif

// Configuración de cada pedal, en dos perfiles (ranuras A = 0 y B = 1): pisar los tres pedales a
// fondo un rato pasa de uno a otro. La app de macOS es la fuente: los envía con "CFG:" (por USB o
// por Bluetooth MIDI) y la placa los guarda en flash. Estos valores son solo los de fábrica (los
// mismos en las dos ranuras) y deben coincidir con PedalConfiguration.defaultConfigs de la app.
//   number: 0-127 Control Change, 128 Aftertouch, 129 Pitch Bend +, 130 Pitch Bend -
//   channel: 1-16
//   low / high: umbrales (unidades ADC de 12 bits) que se ignoran en reposo / a fondo
//   invert: 1 = invierte la polaridad del sensor
//   smoothing / level: suavizado (estabilizadores de trazo de tableta, en una dimensión):
//     0 ninguno
//     1 StreamLine      level 0..95  % de retraso (v += (x − v)·(1 − 0.9·level/100))
//     2 Media móvil     level 2..32  lecturas promediadas
//     3 Por movimiento  level 2..100 pasos de valor promediados (filtra por recorrido, no por tiempo)
//     4 Cuerda          level 1..80  unidades ADC: el valor solo se mueve cuando la lectura tira más que esto
//   x1, y1, x2, y2: curva de respuesta, Bézier cúbica de (0,0) a (1,1) como CSS cubic-bezier, con los
//             puntos de control en milésimas (0..1000). La de fábrica es el ajuste de la curva
//             cuasi-lineal de Costis, que compensa la respuesta cuadrática del sensor Hall KY-035.
enum SmoothingKind { SMOOTH_NONE, SMOOTH_STREAMLINE, SMOOTH_AVERAGE, SMOOTH_MOTION, SMOOTH_STRING };
struct PedalConfig {
  int number;
  int channel;
  int low;
  int high;
  int invert;
  int smoothing;
  int level;
  int x1, y1, x2, y2;
};
#define FACTORY_PEDALS { \
  { 1,  1, 15, 15, 0, SMOOTH_STRING, 14, 81, 634, 369, 572 },  /* Izquierdo: CC 1 */ \
  { 21, 1, 80, 15, 0, SMOOTH_STRING, 14, 81, 634, 369, 572 },  /* Central: CC 21 (low 80: imán vecino y retorno lento) */ \
  { 11, 1, 15, 15, 0, SMOOTH_STRING, 14, 81, 634, 369, 572 }   /* Derecho: CC 11 */ \
}
const int SLOTS = 2;
PedalConfig slots[SLOTS][3] = { FACTORY_PEDALS, FACTORY_PEDALS };
int activeSlot = 0;
PedalConfig* cfg = slots[0];  // the active slot's three pedals

// Profile switch: all three pedals held past SWITCH_TRAVEL of their travel for SWITCH_HOLD_MS.
// Two feet on three pedals: measured, the middle one only goes down 21–26 % while the others bottom out.
const float SWITCH_TRAVEL = 0.15f;
const unsigned long SWITCH_HOLD_MS = 1500;

// Rango mínimo (pedalMax - pedalMin) en unidades ADC de 12 bits para considerar
// que el pedal ha sido pisado al menos una vez tras encender (50 en 10-bit -> 200 en 12-bit)
const int MIN_RANGE = 200;

// Lecturas del ADC promediadas en cada medida (el ADC del ESP32 mete picos, sobre todo con BLE activo)
const int OVERSAMPLES = 32;

// Ciclo de refresco en milisegundos
const int refreshCycle = 3;

// Enviar también datos crudos por USB Serial para la App Swift en macOS
bool enableSerialTelemetry = true;

// ***************** Variables Internas *****************
int pedalValue[3]           = { 0, 0, 0 };
int pedalMax[3]             = { 0, 0, 0 };
int pedalMin[3]             = { 4095, 4095, 4095 };
int controllerValue[3]      = { 0, 0, 0 };
// How far each pedal is pressed (0 released .. 1 down), between the thresholds; the output then
// applies the polarity and the curve. The slot switch uses this, so it works with inverted pedals.
float pedalTravel[3]        = { 0, 0, 0 };
int prevControllerValue[3]  = { -1, -1, -1 };
bool pedalPressed[3]        = { false, false, false };
bool isBleConnected         = false;
// Bluetooth MIDI output on/off, set from the app ("BLE:0" / "BLE:1") and saved in flash.
bool bleOutput              = true;
unsigned long lastSerialMs  = 0;

// Bottom of each pedal saved in flash, so after power-on the pedal works without a first full press.
Preferences prefs;
int storedMax[3] = { 0, 0, 0 };
// Only a bottom this much deeper than the saved one is written again (avoids flash writes from noise).
const int STORED_MAX_STEP = 10;

void saveStoredMax(int i, int value) {
  char key[] = "max0";
  key[3] = '0' + i;
  prefs.putInt(key, value);
  storedMax[i] = value;
}

int outputRange(int number) {
  return (number > 128) ? 8191 : 127;
}

void sendPedalOutput(int number, int value, int channel) {
  if (!isBleConnected || !bleOutput) return;
  if (number < 128) {
    MIDI.sendControlChange(number, value, channel);
  } else if (number == 128) {
    MIDI.sendAfterTouch(value, channel);
  } else if (number == 129) {
    MIDI.sendPitchBend(value, channel);
  } else if (number == 130) {
    MIDI.sendPitchBend(-value, channel);
  }
}

float bezier(float t, float a, float b) {
  float u = 1 - t;
  return 3 * u * u * t * a + 3 * u * t * t * b + t * t * t;
}

// The response curve's y (0..1) for travel x (0..1): finds the curve's t at x (x(t) only grows
// while x1, x2 stay in 0..1), then y(t). Same as ResponseCurve.value(at:) in the app.
float curveValue(const PedalConfig& c, float x) {
  float x1 = c.x1 / 1000.0f, x2 = c.x2 / 1000.0f;
  float low = 0, high = 1;
  for (int k = 0; k < 24; k++) {
    float t = (low + high) / 2;
    if (bezier(t, x1, x2) < x) low = t; else high = t;
  }
  return constrain(bezier((low + high) / 2, c.y1 / 1000.0f, c.y2 / 1000.0f), 0.0f, 1.0f);
}

int readPedal(int pin) {
  long sum = 0;
  for (int s = 0; s < OVERSAMPLES; s++) sum += analogRead(pin);
  return (int)(sum / OVERSAMPLES);
}

// ***************** Suavizado (estabilizadores de trazo de tableta en una dimensión) *****************
const int MAX_WINDOW = 100;
struct Smoother {
  float out;              // current smoothed value
  float last;             // motion filter: last reading it resampled up to
  int samples[MAX_WINDOW];
  int count;
  int head;
  long sum;
};
Smoother smoother[3];

void pushSample(Smoother& s, int value, int window) {
  if (s.count == window) s.sum -= s.samples[s.head];
  else s.count++;
  s.samples[s.head] = value;
  s.sum += value;
  s.head = (s.head + 1) % window;
}

float sampleMean(const Smoother& s) {
  return (float)s.sum / s.count;
}

void resetSmoother(int i, int value) {
  Smoother& s = smoother[i];
  s.out = value;
  s.last = value;
  s.count = 0;
  s.head = 0;
  s.sum = 0;
  pushSample(s, value, max(cfg[i].level, 1));
}

// Each reading eased toward: out += (x − out)·(1 − 0.9·amount).
float smoothStreamline(Smoother& s, int x, int level) {
  s.out += (x - s.out) * (1.0f - 0.9f * level / 100.0f);
  return s.out;
}

// The mean of the last `window` readings.
float smoothAverage(Smoother& s, int x, int window) {
  pushSample(s, x, window);
  s.out = sampleMean(s);
  return s.out;
}

// The reading resampled every 1 unit of travel, out = mean of the last `window` steps, so the
// same wobble goes whether the pedal moves fast or slow; a still pedal doesn't drift.
float smoothMotion(Smoother& s, int x, int window) {
  float d = x - s.last;
  int steps = (int)fabsf(d);
  if (steps < 1) return s.out;
  float dir = d > 0 ? 1.0f : -1.0f;
  for (int t = max(1, steps - window + 1); t <= steps; t++) pushSample(s, (int)(s.last + dir * t), window);
  s.last = x;
  s.out = sampleMean(s);
  return s.out;
}

// Pulled string: out moves only when the reading pulls farther than `radius`, and only that far.
float smoothString(Smoother& s, int x, int radius) {
  if (x > s.out + radius) s.out = x - radius;
  else if (x < s.out - radius) s.out = x + radius;
  return s.out;
}

int smoothReading(int i, int x) {
  Smoother& s = smoother[i];
  const PedalConfig& c = cfg[i];
  float v;
  switch (c.smoothing) {
    case SMOOTH_STREAMLINE: v = smoothStreamline(s, x, c.level); break;
    case SMOOTH_AVERAGE:    v = smoothAverage(s, x, c.level); break;
    case SMOOTH_MOTION:     v = smoothMotion(s, x, c.level); break;
    case SMOOTH_STRING:     v = smoothString(s, x, c.level); break;
    default:                v = s.out = x; break;
  }
  return (int)(v + 0.5f);
}

// Starts calibrating one pedal: its current (released) reading becomes the rest position and
// stays fixed, so a neighbouring pedal's magnet pulling this sensor lower cannot move it.
// The next full press sets the bottom.
void startCalibration(int i) {
  pedalMin[i] = pedalValue[i];
  pedalMax[i] = pedalValue[i];
  pedalPressed[i] = false;
  controllerValue[i] = 0;
}

void configKey(char* key, int s, int i) {
  strcpy(key, "cfg00");
  key[3] = '0' + s;
  key[4] = '0' + i;
}

bool validConfig(const PedalConfig& c);

void loadConfigs() {
  char key[6];
  for (int s = 0; s < SLOTS; s++) {
    for (int i = 0; i < 3; i++) {
      configKey(key, s, i);
      PedalConfig saved;
      if (prefs.getBytesLength(key) == sizeof(PedalConfig) && prefs.getBytes(key, &saved, sizeof(PedalConfig)) &&
          validConfig(saved)) {
        slots[s][i] = saved;
      }
    }
  }
  activeSlot = constrain(prefs.getInt("slot", 0), 0, SLOTS - 1);
  cfg = slots[activeSlot];
  bleOutput = prefs.getBool("ble", true);
}

bool validConfig(const PedalConfig& c) {
  if (c.number < 0 || c.number > 130 || c.channel < 1 || c.channel > 16) return false;
  if (c.low < 0 || c.low > 1000 || c.high < 0 || c.high > 1000 || (c.invert != 0 && c.invert != 1)) return false;
  switch (c.smoothing) {
    case SMOOTH_NONE:       break;
    case SMOOTH_STREAMLINE: if (c.level < 0 || c.level > 95) return false; break;
    case SMOOTH_AVERAGE:    if (c.level < 2 || c.level > 32) return false; break;
    case SMOOTH_MOTION:     if (c.level < 2 || c.level > MAX_WINDOW) return false; break;
    case SMOOTH_STRING:     if (c.level < 1 || c.level > 80) return false; break;
    default:                return false;
  }
  // Control points in 0..1 keep x(t) growing, so the curve is a function of the travel.
  for (int v : { c.x1, c.y1, c.x2, c.y2 }) {
    if (v < 0 || v > 1000) return false;
  }
  return true;
}

String configText(int s, int i) {
  const PedalConfig& c = slots[s][i];
  char text[96];
  snprintf(text, sizeof(text), "CFG:%d,%d,%d,%d,%d,%d,%d,%d,%d,%d,%d,%d,%d", s, i,
           c.number, c.channel, c.low, c.high, c.invert, c.smoothing, c.level, c.x1, c.y1, c.x2, c.y2);
  return String(text);
}

// Config received but not yet saved to flash: dragging a curve handle sends many configs a
// second, so each pedal's is written once it has stayed the same for CONFIG_SAVE_DELAY_MS.
const unsigned long CONFIG_SAVE_DELAY_MS = 1000;
bool configUnsaved[SLOTS][3] = {};
unsigned long configChangedMs[SLOTS][3] = {};

void saveChangedConfigs() {
  for (int s = 0; s < SLOTS; s++) {
    for (int i = 0; i < 3; i++) {
      if (!configUnsaved[s][i] || millis() - configChangedMs[s][i] < CONFIG_SAVE_DELAY_MS) continue;
      char key[6];
      configKey(key, s, i);
      prefs.putBytes(key, &slots[s][i], sizeof(PedalConfig));
      configUnsaved[s][i] = false;
    }
  }
}

// Pedal i's active config changed from `was` (an edit, or the other slot): a control it no longer
// sends is released, so a held sustain can't stay stuck, and the next cycle sends its value again.
void followConfig(int i, const PedalConfig& was) {
  const PedalConfig& c = cfg[i];
  if (c.number != was.number || c.channel != was.channel) {
    if (controllerValue[i] != 0) sendPedalOutput(was.number, 0, was.channel);
    controllerValue[i] = -1;
  }
  if (c.smoothing != was.smoothing || c.level != was.level) resetSmoother(i, pedalValue[i]);
}

// Tells the app the active slot: on USB, and as SysEx F0 7D "SLOT:n" F7 over Bluetooth MIDI.
void reportSlot() {
  char text[8];
  snprintf(text, sizeof(text), "SLOT:%d", activeSlot);
  Serial.println(text);
  if (!isBleConnected) return;
  byte sysex[2 + sizeof(text)] = { 0xF0, 0x7D };
  unsigned size = 2;
  for (const char* k = text; *k; k++) sysex[size++] = *k;
  sysex[size++] = 0xF7;
  MIDI.sendSysEx(size, sysex, true);
}

void setActiveSlot(int s) {
  if (s != activeSlot) {
    PedalConfig* was = cfg;
    activeSlot = s;
    cfg = slots[s];
    for (int i = 0; i < 3; i++) followConfig(i, was[i]);
    prefs.putInt("slot", s);
  }
  reportSlot();
}

// Holding all three pedals down switches slot once; releasing any pedal re-arms it.
unsigned long allDownSinceMs = 0;
bool switchArmed = true;

bool pedalDeep(int i) {
  return pedalTravel[i] >= SWITCH_TRAVEL;
}

// 1: prints the switch's inputs on USB every 200 ms.
#define DEBUG_SLOT_SWITCH 0
unsigned long lastSwitchDebugMs = 0;

void checkSlotSwitch() {
#if DEBUG_SLOT_SWITCH
  if (millis() - lastSwitchDebugMs >= 200) {
    lastSwitchDebugMs = millis();
    Serial.printf("SWITCH travel=%.2f,%.2f,%.2f pressed=%d%d%d min=%d,%d,%d max=%d,%d,%d since=%lu armed=%d\n",
                  pedalTravel[0], pedalTravel[1], pedalTravel[2], pedalPressed[0], pedalPressed[1], pedalPressed[2],
                  pedalMin[0], pedalMin[1], pedalMin[2], pedalMax[0], pedalMax[1], pedalMax[2], allDownSinceMs, switchArmed);
  }
#endif
  if (!(pedalDeep(0) && pedalDeep(1) && pedalDeep(2))) {
    allDownSinceMs = 0;
    switchArmed = true;
    return;
  }
  if (!switchArmed) return;
  if (allDownSinceMs == 0) {
    allDownSinceMs = millis();
  } else if (millis() - allDownSinceMs >= SWITCH_HOLD_MS) {
    switchArmed = false;
    setActiveSlot(1 - activeSlot);
  }
}

// Commands from the Mac app, the same text over USB (one per line) or Bluetooth MIDI (SysEx):
//   "CAL:p"   recalibrates pedal p (0..2)
//   "CFG:s,p,number,channel,low,high,invert,smoothing,level,x1,y1,x2,y2"   sets and saves pedal p's
//             config in slot s (0 = A, 1 = B)
//   "SLOT:0|1" makes slot A / B the active one (saved), answered with "SLOT:n"
//   "SLOT?"   answers "SLOT:n" (also sent whenever the pedals switch slot)
//   "BLE:0|1" turns the Bluetooth MIDI output off / on (saved)
//   "CFG?"    reports every slot's config in that same format, plus "BLE:0|1" and "SLOT:n"
// Each accepted command is answered on USB with "OK:<command>"; anything malformed or out of
// range is ignored.
void handleCommand(const String& cmd) {
  if (cmd == "CFG?") {
    for (int s = 0; s < SLOTS; s++) {
      for (int i = 0; i < 3; i++) Serial.println(configText(s, i));
    }
    Serial.printf("BLE:%d\n", bleOutput ? 1 : 0);
    reportSlot();
    return;
  }
  if (cmd == "SLOT?") {
    reportSlot();
    return;
  }
  if (cmd == "SLOT:0" || cmd == "SLOT:1") {
    Serial.println("OK:" + cmd);
    setActiveSlot(cmd[5] - '0');
    return;
  }
  if (cmd == "BLE:0" || cmd == "BLE:1") {
    bleOutput = cmd[4] == '1';
    prefs.putBool("ble", bleOutput);
    Serial.println("OK:" + cmd);
    return;
  }
  if (cmd.length() == 5 && cmd.startsWith("CAL:")) {
    int i = cmd[4] - '0';
    if (i >= 0 && i < 3) {
      startCalibration(i);
      saveStoredMax(i, 0);
      Serial.println("OK:" + cmd);
    }
    return;
  }
  int s, p;
  PedalConfig c;
  char tail;
  if (cmd.startsWith("CFG:") &&
      sscanf(cmd.c_str() + 4, "%d,%d,%d,%d,%d,%d,%d,%d,%d,%d,%d,%d,%d%c", &s, &p,
             &c.number, &c.channel, &c.low, &c.high, &c.invert, &c.smoothing, &c.level,
             &c.x1, &c.y1, &c.x2, &c.y2, &tail) == 13 &&
      s >= 0 && s < SLOTS && p >= 0 && p < 3 && validConfig(c)) {
    PedalConfig was = slots[s][p];
    slots[s][p] = c;
    if (s == activeSlot) followConfig(p, was);
    configUnsaved[s][p] = true;
    configChangedMs[s][p] = millis();
    Serial.println("OK:" + cmd);
  }
}

String serialCommand;

void handleSerialCommands() {
  while (Serial.available()) {
    char c = Serial.read();
    if (c == '\n') {
      handleCommand(serialCommand);
      serialCommand = "";
    } else if (c != '\r' && serialCommand.length() < 96) {
      serialCommand += c;
    }
  }
}

// SysEx over Bluetooth MIDI: F0 7D <command text> F7 (0x7D = non-commercial manufacturer ID).
void handleSysEx(byte* data, unsigned size) {
  if (size < 4 || data[0] != 0xF0 || data[1] != 0x7D || data[size - 1] != 0xF7) return;
  String cmd;
  for (unsigned k = 2; k < size - 1 && cmd.length() < 96; k++) cmd += (char)data[k];
  handleCommand(cmd);
}

void setup() {
  Serial.begin(115200);
  analogReadResolution(12); // 0..4095 en ESP32

  for (int i = 0; i < 3; i++) {
    pinMode(pedalPins[i], INPUT);
    pedalValue[i] = readPedal(pedalPins[i]);
    startCalibration(i);
  }

  prefs.begin("kawaipedal", false);
  loadConfigs();
  for (int i = 0; i < 3; i++) {
    resetSmoother(i, pedalValue[i]);
    char key[] = "max0";
    key[3] = '0' + i;
    storedMax[i] = prefs.getInt(key, 0);
    if (storedMax[i] - pedalMin[i] > MIN_RANGE) {
      pedalMax[i] = storedMax[i];
      pedalPressed[i] = true;
    }
  }

  BLEMIDI.setHandleConnected([]() {
    isBleConnected = true;
  });

  BLEMIDI.setHandleDisconnected([]() {
    isBleConnected = false;
  });

  MIDI.setHandleSystemExclusive(handleSysEx);
  MIDI.begin(MIDI_CHANNEL_OMNI);
}

void loop() {
  handleSerialCommands();
  MIDI.read();
  saveChangedConfigs();
  checkSlotSwitch();

  for (int i = 0; i < 3; i++) {
    pedalValue[i] = smoothReading(i, readPedal(pedalPins[i]));

    const PedalConfig& c = cfg[i];
    int outRange = outputRange(c.number);

    // Auto-calibración idéntica al proyecto original de Costis
    if (pedalValue[i] > pedalMax[i]) {
      pedalMax[i] = pedalValue[i];
      if (!pedalPressed[i] && (pedalMax[i] - pedalMin[i]) > MIN_RANGE) {
        pedalPressed[i] = true;
        sendPedalOutput(c.number, outRange, c.channel);
      }
    }

    prevControllerValue[i] = controllerValue[i];

    // Rest tracking: while the reading stays within the low threshold of the rest point, the rest
    // point follows it one unit per cycle, so a pedal that comes back slightly higher or lower
    // still reads 0. Bigger moves (a press, a neighbour's magnet) are outside the band and ignored.
    if (pedalPressed[i] && abs(pedalValue[i] - pedalMin[i]) < c.low) {
      pedalMin[i] += (pedalValue[i] > pedalMin[i]) - (pedalValue[i] < pedalMin[i]);
    }

    int pedalUp   = pedalMin[i] + c.low;
    int pedalDown = pedalMax[i] - c.high;

    if (pedalPressed[i] && pedalDown > pedalUp) {
      int constrained = constrain(pedalValue[i], pedalUp, pedalDown);
      pedalTravel[i] = (float)(constrained - pedalUp) / (pedalDown - pedalUp);
      float travel = c.invert ? 1 - pedalTravel[i] : pedalTravel[i];
      controllerValue[i] = (int)(curveValue(c, travel) * outRange + 0.5f);
    } else {
      pedalTravel[i] = 0;
      controllerValue[i] = 0;
    }

    // Back at rest after a deeper press than the saved one: remember the new bottom.
    if (pedalPressed[i] && pedalValue[i] < pedalUp && pedalMax[i] > storedMax[i] + STORED_MAX_STEP) {
      saveStoredMax(i, pedalMax[i]);
    }

    if (controllerValue[i] != prevControllerValue[i] && pedalPressed[i]) {
      sendPedalOutput(c.number, controllerValue[i], c.channel);
    }
  }

  // Envía telemetría por USB Serial cada ~12ms (~83 Hz) para la App Swift de macOS
  // Formato: RAW:p1,p2,p3|CC:c1,c2,c3
  if (enableSerialTelemetry && (millis() - lastSerialMs >= 12)) {
    lastSerialMs = millis();
    Serial.print("RAW:");
    Serial.print(pedalValue[0]);
    Serial.print(",");
    Serial.print(pedalValue[1]);
    Serial.print(",");
    Serial.print(pedalValue[2]);
    Serial.print("|CC:");
    Serial.print(controllerValue[0]);
    Serial.print(",");
    Serial.print(controllerValue[1]);
    Serial.print(",");
    Serial.println(controllerValue[2]);
  }

  delay(refreshCycle);
}
