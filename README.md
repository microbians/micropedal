# Kawai F-30 Triple Pedal Hack — App Nativa Swift (macOS) + ESP32 Bluetooth MIDI

Este repositorio contiene **ambas soluciones** para modernizar y ampliar el proyecto original de [Costis en Hackster.io (USB Standalone Triple Piano Pedal - Kawai F-30 Hack)](https://www.hackster.io/costis/usb-standalone-triple-piano-pedal-kawai-f-30-hack-e626b6):

1. **App nativa en Swift para macOS (`KawaiPedalSwiftApp/`)**:
   - Lee en tiempo real los 3 sensores Hall analógicos por USB Serie (`115200 baud`).
   - Crea un **Puerto MIDI Virtual nativo en macOS** (`"Kawai F-30 Virtual Pedal"`) mediante `CoreMIDI` que aparece directamente en Pianoteq, Kontakt, Logic Pro, Reaper, MainStage o GarageBand.
   - Soluciona la mayor limitación del proyecto original (*tener que editar el código y reprogramar el Arduino cada vez que quieres ajustar una curva, un umbral o un CC*): incluye **auto-calibración visual**, **editor de curvas cuasi-lineales en tiempo real**, **inversión de polaridad**, **asignación de MIDI CC / Canal** y **Modo Simulador** integrado.
2. **Firmware autónomo para ESP32 / ESP32-S3 con Bluetooth MIDI (`Firmware/KawaiF30_ESP32_BLE_MIDI/`)**:
   - Permite que el pedal envíe los mensajes **MIDI CC directamente sin cables por Bluetooth Low Energy (BLE-MIDI)** a tu Mac, iPad o iPhone, manteniendo la auto-calibración y las curvas cuasi-lineales de Costis.
   - Además, transmite simultáneamente las lecturas crudas por el puerto USB Serie por si deseas conectarlo a la App Swift para monitorizar o calibrar.

---

## Guías de montaje

- [`guia_paso_a_paso.html`](guia_paso_a_paso.html) — Guía interactiva paso a paso con casillas de progreso y esquemas de la protoboard.
- [`guia_montaje_kawai_f30.html`](guia_montaje_kawai_f30.html) — Guía completa con lista de la compra, tabla de conexiones y fotos del tutorial original.
- [`index.html`](index.html) — Página de presentación del proyecto.

---

## Créditos

Este proyecto parte del trabajo de **Costis**: [USB Standalone Triple Piano Pedal — Kawai F-30 Hack](https://www.hackster.io/costis/usb-standalone-triple-piano-pedal-kawai-f-30-hack-e626b6) (Hackster.io). La idea de los sensores Hall con imanes bajo cada pedal, la auto-calibración y la curva cuasi-lineal son suyas; las fotos de montaje que muestran las guías son de su tutorial y se enlazan desde Hackster.

---

## Estructura del Proyecto

- [`KawaiPedalSwiftApp/`](KawaiPedalSwiftApp/) — Aplicación nativa macOS en SwiftUI + CoreMIDI + POSIX Serial:
  - [`Package.swift`](KawaiPedalSwiftApp/Package.swift) — Paquete Swift abrible directamente en Xcode.
  - [`Sources/KawaiPedalApp/PedalModels.swift`](KawaiPedalSwiftApp/Sources/KawaiPedalApp/PedalModels.swift) — Motor matemático (`mapToCurve` cuasi-lineal de Costis, auto-calibración, umbrales y presets).
  - [`Sources/KawaiPedalApp/MIDIManager.swift`](KawaiPedalSwiftApp/Sources/KawaiPedalApp/MIDIManager.swift) — Creación del puerto virtual CoreMIDI `"Kawai F-30 Virtual Pedal"` y envío de CC / Aftertouch / PitchBend.
  - [`Sources/KawaiPedalApp/SerialPortManager.swift`](KawaiPedalSwiftApp/Sources/KawaiPedalApp/SerialPortManager.swift) — Lector serie USB de baja latencia (`/dev/cu.usb*`).
  - [`Sources/KawaiPedalApp/PedalEngine.swift`](KawaiPedalSwiftApp/Sources/KawaiPedalApp/PedalEngine.swift) — Coordinador de estado y persistencia automática.
  - [`Sources/KawaiPedalApp/ContentView.swift`](KawaiPedalSwiftApp/Sources/KawaiPedalApp/ContentView.swift) — Interfaz gráfica con curvas en vivo, medidores y monitor MIDI.
- [`Firmware/KawaiF30_ESP32_BLE_MIDI/KawaiF30_ESP32_BLE_MIDI.ino`](Firmware/KawaiF30_ESP32_BLE_MIDI/KawaiF30_ESP32_BLE_MIDI.ino) — Firmware para ESP32 / ESP32-S3 con Bluetooth MIDI directo + telemetría USB Serie.
- [`Firmware/KawaiF30_Arduino_Serial_USB/KawaiF30_Arduino_Serial_USB.ino`](Firmware/KawaiF30_Arduino_Serial_USB/KawaiF30_Arduino_Serial_USB.ino) — Firmware ligero para cualquier Arduino (Nano, Uno, Micro, Leonardo) o ESP32 pensado para trabajar con la App Swift.

---

## Opción 1: Usar la App Swift en macOS

### Cómo ejecutar o abrir en Xcode
Puedes abrir directamente la carpeta `KawaiPedalSwiftApp` en Xcode o ejecutarla desde Terminal:

```bash
cd KawaiPedalSwiftApp
swift run
```

O empaquetarla como aplicación `.app` con icono, firmarla e instalarla en `/Applications`:

```bash
./build_app.sh
open /Applications/KawaiPedalApp.app
```

`build_app.sh` firma con la identidad `Developer ID Application` del llavero. Si no tienes una, cambia `--sign "Developer ID Application"` por `--sign -` (firma ad hoc, válida solo en tu Mac).

### Cómo funciona
1. Al abrir la app, crea automáticamente el puerto MIDI virtual **`"Kawai F-30 Virtual Pedal"`** en macOS.
2. Abre tu software de piano (Pianoteq, Kontakt, Logic Pro, Reaper, GarageBand) y activa `"Kawai F-30 Virtual Pedal"` como entrada MIDI.
3. Puedes probar el envío inmediatamente con el **Modo Simulador** activado moviendo los deslizadores de los 3 pedales.
4. Cuando conectes tu Arduino o ESP32 por USB con el firmware cargado, selecciona el puerto `/dev/cu.usb*` en la barra superior y pulsa **Conectar USB**.

---

## Opción 2: Hacer que el pedal envíe MIDI CC directamente con un ESP32 (Bluetooth MIDI)

### Materiales necesarios (Modificación sin soldadura sobre el tutorial de Costis)
- **1× Placa ESP32 compacta**:
  - Recomendada por tamaño: **Seeed Studio XIAO ESP32S3** o **ESP32-S3 Mini** (también tienen USB-MIDI nativo además de Bluetooth MIDI), o cualquier **ESP32 DevKit / Mini** clásico.
- **3× Sensores Hall Lineales Analógicos Keyes KY-035** (llevan el chip analógico AH3503 / SS49E; **no** usar KY-003 que es digital on/off).
- **3× Imanes cilíndricos de neodimio de 5×20 mm** (colocados debajo de cada pedal con el **polo Sur** mirando hacia el chip del sensor).
- **1× Mini protoboard de 170 puntos** + 9 cables Dupont Macho-Hembra de 20 cm + bridas.
- *(Opcional para uso 100% sin cables)*: Batería LiPo pequeña de 3.7V (si usas un XIAO ESP32S3 o placa con cargador de batería integrado) o powerbank USB.

### Esquema de Conexiones en ESP32 (¡Importante: 3.3V!)
A diferencia del Arduino Micro que funciona a 5V, las entradas analógicas (ADC) del ESP32 leen de **0V a 3.3V**. Como el sensor Hall **KY-035** funciona perfectamente desde 2.7V hasta 6.5V, **conecta la alimentación de los 3 sensores al pin `3V3` (3.3V) del ESP32**:

| Sensor KY-035 | Pin del Sensor | Pin en ESP32 clásico | Pin en ESP32-S3 | Función |
| :--- | :--- | :--- | :--- | :--- |
| **Los 3 sensores** | Pin Izquierdo `(-)` | `GND` | `GND` | Tierra común |
| **Los 3 sensores** | Pin Central `(+)` | `3V3` (3.3V) | `3V3` (3.3V) | Alimentación 3.3V |
| **Pedal Izquierdo (Una Corda - CC 67)** | Pin Derecho `(S)` | `GPIO 32` (ADC1) | `GPIO 1` (ADC1) | Señal analógica 1 |
| **Pedal Central (Sostenuto - CC 66)** | Pin Derecho `(S)` | `GPIO 33` (ADC1) | `GPIO 2` (ADC1) | Señal analógica 2 |
| **Pedal Derecho (Sustain - CC 64)** | Pin Derecho `(S)` | `GPIO 34` (ADC1) | `GPIO 3` (ADC1) | Señal analógica 3 |

> **Nota técnica crítica sobre el ESP32**: Conecta siempre las señales a pines del **ADC1** (`GPIO 32, 33, 34, 35, 36, 39` en el ESP32 normal). No uses pines del `ADC2` porque el hardware del ESP32 desactiva el `ADC2` cuando el Bluetooth está activo.

### Cómo conectar el ESP32 por Bluetooth MIDI en macOS
1. Instala en el IDE de Arduino la librería **`BLE-MIDI` (de lathoub)** desde el Gestor de Librerías.
2. Sube el sketch [`Firmware/KawaiF30_ESP32_BLE_MIDI/KawaiF30_ESP32_BLE_MIDI.ino`](Firmware/KawaiF30_ESP32_BLE_MIDI/KawaiF30_ESP32_BLE_MIDI.ino) a tu ESP32.
3. En tu Mac, abre la aplicación nativa **Configuración de Audio MIDI** (*Audio MIDI Setup*):
   - Ve al menú superior **Ventana → Mostrar Estudio MIDI** (`Cmd + 2`).
   - Haz clic en el icono de **Bluetooth** en la barra de herramientas del Estudio MIDI.
   - Aparecerá **`Kawai F-30 BLE`** y pulsa **Conectar**.
4. ¡Listo! Pisa una vez a fondo cada uno de los 3 pedales para que se auto-calibren (igual que en el diseño original de Costis) y ya enviará CC 67, CC 66 y CC 64 de forma continua e inalámbrica.
