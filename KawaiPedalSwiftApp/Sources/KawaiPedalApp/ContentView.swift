import SwiftUI
import CoreMIDI

public struct ContentView: View {
    @ObservedObject var engine: PedalEngine
    @ObservedObject var midi: MIDIManager
    @ObservedObject var serial: SerialPortManager

    public init(engine: PedalEngine) {
        self.engine = engine
        self.midi = engine.midiManager
        self.serial = engine.serialManager
    }

    public var body: some View {
        VStack(spacing: 12) {
            HeaderToolbarView(engine: engine, midi: midi, serial: serial)

            HStack(alignment: .top, spacing: 14) {
                ForEach(0..<3, id: \.self) { index in
                    PedalColumnCardView(
                        index: index,
                        engine: engine,
                        config: $engine.configs[index],
                        state: engine.runtimeStates[index]
                    )
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            MIDIMonitorFooterView(midi: midi, serial: serial)
        }
        .padding(16)
        .frame(minWidth: 1080, minHeight: 760)
        .background(Color(nsColor: .windowBackgroundColor))
    }
}

struct HeaderToolbarView: View {
    @ObservedObject var engine: PedalEngine
    @ObservedObject var midi: MIDIManager
    @ObservedObject var serial: SerialPortManager

    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 16) {
                Image(systemName: "pianokeys.inverse")
                    .font(.title2)
                    .foregroundStyle(.tint)
                    .overlay(alignment: .bottomTrailing) {
                        Circle()
                            .fill(midi.virtualSourceCreated ? Color.green : Color.red)
                            .frame(width: 8, height: 8)
                            .overlay(Circle().stroke(Color(nsColor: .windowBackgroundColor), lineWidth: 1.5))
                            .offset(x: 3, y: 3)
                    }
                    .help(midi.virtualSourceCreated
                          ? "Puerto MIDI virtual \"\(midi.virtualSourceName)\" · \(serial.statusMessage)"
                          : "Error MIDI · \(serial.statusMessage)")
                Text("Kawai F-30 Triple Pedal Studio")
                    .font(.title3.bold())
                    .fixedSize()

                Spacer()

                Toggle(isOn: $engine.usbMidiOutput) {
                    Label("MIDI USB", systemImage: "cable.connector")
                        .font(.subheadline.weight(.medium))
                }
                .toggleStyle(.switch)
                .fixedSize()
                .help("MIDI que la app envía por \"Kawai F-30 Virtual Pedal\" (y al destino de reenvío)")

                Toggle(isOn: $engine.bleMidiOutput) {
                    Label("MIDI Bluetooth", systemImage: "dot.radiowaves.left.and.right")
                        .font(.subheadline.weight(.medium))
                }
                .toggleStyle(.switch)
                .fixedSize()
                .help("MIDI que la placa envía por Bluetooth (\"Kawai F-30 BLE\"). Se guarda en la placa.")

                Toggle(isOn: $engine.simulatorMode) {
                    Label("Modo Simulador", systemImage: "slider.horizontal.below.rectangle")
                        .font(.subheadline.weight(.medium))
                }
                .toggleStyle(.switch)
                .fixedSize()
            }

            Divider()

            ProfileBarView(engine: engine)

            Divider()

            HStack(spacing: 12) {
                Label("Puerto Serie USB:", systemImage: "cable.connector")
                    .font(.subheadline.weight(.medium))

                Picker("Puerto", selection: $serial.selectedPort) {
                    if serial.availablePorts.isEmpty {
                        Text("Ningún puerto USB detectado").tag("")
                    } else {
                        ForEach(serial.availablePorts, id: \.self) { port in
                            Text(port).tag(port)
                        }
                    }
                }
                .labelsHidden()
                .frame(width: 240)

                Button {
                    serial.refreshPorts()
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .help("Buscar puertos USB Serie (/dev/cu.usb*)")

                Picker("Baudios", selection: $serial.baudRate) {
                    Text("9600 baud").tag(9600)
                    Text("57600 baud").tag(57600)
                    Text("115200 baud").tag(115200)
                    Text("230400 baud").tag(230400)
                }
                .labelsHidden()
                .frame(width: 120)

                Button(serial.isConnected ? "Desconectar USB" : "Conectar USB") {
                    serial.toggleConnection()
                }
                .buttonStyle(.borderedProminent)
                .tint(serial.isConnected ? .red : .accentColor)
                .disabled(serial.availablePorts.isEmpty && !serial.isConnected)

                Spacer()

                Label("Reenviar también a:", systemImage: "arrow.triangle.branch")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)

                Picker("Destino MIDI", selection: $midi.selectedDestinationID) {
                    Text("Solo Puerto Virtual (Recomendado)").tag(MIDIEndpointRef?.none)
                    ForEach(midi.availableDestinations) { dest in
                        Text(dest.name).tag(MIDIEndpointRef?.some(dest.id))
                    }
                }
                .labelsHidden()
                .frame(width: 230)
            }
        }
        .padding(12)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
    }
}

/// Slots A / B (also switched on the pedals: all three held down), the profile in the active slot,
/// and the actions on the pedals the columns below edit.
struct ProfileBarView: View {
    @ObservedObject var engine: PedalEngine
    @State private var renaming = false
    @State private var newName = ""
    @State private var confirmingDelete = false

    var body: some View {
        HStack(spacing: 12) {
            Label("Perfil:", systemImage: "square.stack")
                .font(.subheadline.weight(.medium))
                .fixedSize()

            Picker("Ranura", selection: Binding(get: { engine.activeSlot }, set: { engine.selectSlot($0) })) {
                ForEach(PedalEngine.slotNames.indices, id: \.self) { slot in
                    Text("\(PedalEngine.slotNames[slot]) · \(engine.profile(inSlot: slot).name)").tag(slot)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: 300)
            .help("En la pedalera: pisa los tres pedales a fondo 1,5 s para pasar de A a B y al revés")

            Picker("Perfil en la ranura", selection: Binding(get: { engine.activeProfile.id }, set: { engine.assignProfile($0) })) {
                ForEach(engine.profiles) { profile in
                    Text(profile.name).tag(profile.id)
                }
            }
            .labelsHidden()
            .frame(width: 180)
            .help("Perfil que suena en la ranura \(PedalEngine.slotNames[engine.activeSlot])")

            Menu {
                Button("Duplicar perfil") { engine.duplicateActiveProfile() }
                Button("Renombrar…") {
                    newName = engine.activeProfile.name
                    renaming = true
                }
                Divider()
                Button("Borrar perfil…", role: .destructive) { confirmingDelete = true }
                    .disabled(engine.profiles.count < 2)
            } label: {
                Image(systemName: "ellipsis.circle")
            }
            .menuStyle(.borderlessButton)
            .fixedSize()

            Spacer()

            Button {
                engine.resetCalibration()
            } label: {
                Label("Calibrar 3 Pedales", systemImage: "scope")
            }
            .fixedSize()
            .help("Con los pedales sueltos, pulsa y pisa cada uno una vez a fondo. Calibra también el ESP32 (Bluetooth).")

            Button {
                engine.restoreDefaults()
            } label: {
                Label("Valores por defecto", systemImage: "arrow.counterclockwise")
            }
            .fixedSize()
            .help("Pone los valores de fábrica en los pedales del perfil activo")
        }
        .alert("Renombrar perfil", isPresented: $renaming) {
            TextField("Nombre", text: $newName)
            Button("Renombrar") {
                let name = newName.trimmingCharacters(in: .whitespaces)
                if !name.isEmpty { engine.renameActiveProfile(name) }
            }
            Button("Cancelar", role: .cancel) {}
        }
        .confirmationDialog("¿Borrar el perfil \"\(engine.activeProfile.name)\"?", isPresented: $confirmingDelete) {
            Button("Borrar", role: .destructive) { engine.deleteActiveProfile() }
        }
    }
}

struct PedalColumnCardView: View {
    let index: Int
    @ObservedObject var engine: PedalEngine
    @Binding var config: PedalConfiguration
    let state: PedalRuntimeState


    private var accentColor: Color {
        switch index {
        case 0: return .orange
        case 1: return .yellow
        default: return .green
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            // Cabecera del pedal
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Circle()
                            .fill(accentColor)
                            .frame(width: 10, height: 10)
                        Text(config.name)
                            .font(.headline)
                    }
                    Text(config.subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Text(state.pedalPressed ? "Calibrado" : "Pisa para calibrar")
                    .font(.caption2.weight(.semibold))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(
                        (state.pedalPressed ? Color.green : Color.orange).opacity(0.2),
                        in: Capsule()
                    )
                    .foregroundStyle(state.pedalPressed ? .green : .orange)
            }

            // Gráfica de Curva + Medidores en vivo
            HStack(spacing: 12) {
                PedalCurveEditor(
                    curve: config.curve,
                    onChange: { engine.setCurve($0, forPedal: index) },
                    liveInput127: state.normalizedInput127,
                    liveOutput127: min(127, max(0, state.controllerValue * 127 / max(1, config.outputRange))),
                    accentColor: accentColor
                )
                .frame(height: 150)

                // Barras verticales Entrada vs Salida MIDI
                HStack(spacing: 8) {
                    VerticalMeterBar(
                        label: "RAW",
                        valueText: "\(state.rawValue)",
                        fraction: normalizedRawFraction,
                        color: .secondary
                    )
                    VerticalMeterBar(
                        label: "MIDI",
                        valueText: "\(state.controllerValue)",
                        fraction: Double(state.controllerValue) / Double(max(1, config.outputRange)),
                        color: accentColor
                    )
                }
                .frame(width: 78, height: 150)
            }

            // Slider de simulación rápida
            if engine.simulatorMode {
                VStack(alignment: .leading, spacing: 2) {
                    HStack {
                        Text("Simulador Pedal (Arrastra para pisar):")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.secondary)
                        Spacer()
                        Text("ADC: \(state.rawValue)")
                            .font(.caption.monospacedDigit())
                    }
                    Slider(
                        value: Binding(
                            get: { Double(state.rawValue) },
                            set: { newVal in
                                engine.updatePedalReading(index: index, rawValue: Int(newVal))
                            }
                        ),
                        in: Double(PedalEngine.simulatorRange.lowerBound)...Double(PedalEngine.simulatorRange.upperBound)
                    )
                    .tint(accentColor)
                }
                .padding(8)
                .background(accentColor.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
            }

            Divider()

            // Selección de Controlador MIDI CC y Canal
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Mensaje MIDI CC / Tipo")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Picker("CC", selection: $config.controllerNumber) {
                        Text("CC 64 - Sustain (Hold)").tag(64)
                        Text("CC 66 - Sostenuto").tag(66)
                        Text("CC 67 - Una Corda (Soft)").tag(67)
                        Text("CC 11 - Expression").tag(11)
                        Text("CC 1 - Modulation Wheel").tag(1)
                        Divider()
                        Text("Aftertouch Monofónico (128)").tag(128)
                        Text("Pitch Bend Arriba (129)").tag(129)
                        Text("Pitch Bend Abajo (130)").tag(130)
                        Divider()
                        ForEach(0..<128, id: \.self) { cc in
                            if ![1, 11, 64, 66, 67].contains(cc) {
                                Text("CC \(cc)").tag(cc)
                            }
                        }
                    }
                    .labelsHidden()
                }

                VStack(alignment: .leading, spacing: 3) {
                    Text("Canal")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Picker("Canal", selection: $config.channel) {
                        ForEach(1...16, id: \.self) { ch in
                            Text("Ch \(ch)").tag(ch)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 76)
                }
            }

            // Selección de Curva
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("Curva de Respuesta")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text("Arrastra los dos tiradores en la gráfica")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }

                Picker("Curva", selection: Binding(
                    get: { config.curvePreset },
                    set: { engine.applyPreset($0, forPedal: index) }
                )) {
                    ForEach(CurvePreset.allCases) { preset in
                        Text(preset.rawValue).tag(preset)
                    }
                }
                .labelsHidden()
            }

            Divider()

            // Calibración y Umbrales (Thresholds de Costis)
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("Min: \(state.pedalMin <= state.pedalMax ? "\(state.pedalMin)" : "--")")
                    Spacer()
                    Text("Max: \(state.pedalMin <= state.pedalMax ? "\(state.pedalMax)" : "--")")
                    Spacer()
                    Button {
                        engine.resetCalibration(forPedal: index)
                    } label: {
                        Label("Calibrar", systemImage: "scope")
                    }
                    .controlSize(.small)
                    .help("Con el pedal suelto, pulsa y písalo una vez a fondo. Calibra también el ESP32 (Bluetooth).")
                }
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)

                HStack(spacing: 10) {
                    Stepper("Umbral Reposo: \(config.lowThreshold)", value: $config.lowThreshold, in: 0...150)
                        .font(.caption)
                    Stepper("Umbral Fondo: \(config.highThreshold)", value: $config.highThreshold, in: 0...150)
                        .font(.caption)
                }

                Toggle("Invertir polaridad del sensor (127 ↔ 0)", isOn: $config.invertPolarity)
                    .font(.caption)
                    .controlSize(.small)

                HStack(spacing: 10) {
                    Picker("Suavizado", selection: Binding(
                        get: { config.smoothing },
                        set: { engine.setSmoothing($0, forPedal: index) }
                    )) {
                        ForEach(SmoothingKind.allCases) { kind in
                            Text(kind.title).tag(kind)
                        }
                    }
                    .controlSize(.small)
                    .help(config.smoothing.help)

                    if let range = config.smoothing.levelRange {
                        Stepper(
                            "Nivel: \(config.smoothingLevel) \(config.smoothing.levelUnit)",
                            value: $config.smoothingLevel,
                            in: range,
                            step: config.smoothing.levelStep
                        )
                    }
                }
                .font(.caption)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
    }

    private var normalizedRawFraction: Double {
        guard state.pedalPressed, state.pedalMax > state.pedalMin else { return 0.0 }
        let clamped = min(max(state.rawValue, state.pedalMin), state.pedalMax)
        return Double(clamped - state.pedalMin) / Double(state.pedalMax - state.pedalMin)
    }
}

/// The response curve editor, modeled on a pen-tablet pressure curve editor: drag the two Bézier
/// handles on the graph; the white dot is the pedal live (travel, output).
struct PedalCurveEditor: View {
    let curve: ResponseCurve
    let onChange: (ResponseCurve) -> Void
    let liveInput127: Int
    let liveOutput127: Int
    let accentColor: Color
    private static let handle: CGFloat = 12

    var body: some View {
        GeometryReader { geometry in
            let r = CGRect(origin: .zero, size: geometry.size).insetBy(dx: Self.handle, dy: Self.handle)
            let point = { (x: Double, y: Double) in CGPoint(x: r.minX + x * r.width, y: r.maxY - y * r.height) }
            let start = point(0, 0), end = point(1, 1)
            let c1 = point(curve.x1, curve.y1), c2 = point(curve.x2, curve.y2)
            ZStack(alignment: .topLeading) {
                Path { path in
                    for i in 1...3 {
                        let f = Double(i) / 4
                        path.move(to: point(f, 0)); path.addLine(to: point(f, 1))
                        path.move(to: point(0, f)); path.addLine(to: point(1, f))
                    }
                }
                .stroke(Color.secondary.opacity(0.2), lineWidth: 1)
                Path { $0.move(to: start); $0.addLine(to: end) }
                    .stroke(Color.secondary.opacity(0.25), style: StrokeStyle(lineWidth: 1, dash: [4, 4]))
                Path { path in
                    path.move(to: start); path.addLine(to: c1)
                    path.move(to: end); path.addLine(to: c2)
                }
                .stroke(Color.secondary, lineWidth: 1)
                Path { $0.move(to: start); $0.addCurve(to: end, control1: c1, control2: c2) }
                    .stroke(accentColor, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                Circle()
                    .fill(Color.white)
                    .overlay(Circle().strokeBorder(accentColor, lineWidth: 3))
                    .frame(width: 12, height: 12)
                    .position(point(Double(min(max(liveInput127, 0), 127)) / 127, Double(min(max(liveOutput127, 0), 127)) / 127))
                    .allowsHitTesting(false)
                handle(at: c1, in: r) { onChange(ResponseCurve(x1: $0, y1: $1, x2: curve.x2, y2: curve.y2)) }
                handle(at: c2, in: r) { onChange(ResponseCurve(x1: curve.x1, y1: curve.y1, x2: $0, y2: $1)) }
            }
            .coordinateSpace(name: "curve")
        }
        .background(Color.black.opacity(0.18), in: RoundedRectangle(cornerRadius: 8))
    }

    /// A control point: x and y stay in 0…1 so the curve keeps going up.
    private func handle(at p: CGPoint, in r: CGRect, _ move: @escaping (Double, Double) -> Void) -> some View {
        Circle()
            .fill(Color(nsColor: .windowBackgroundColor))
            .overlay(Circle().strokeBorder(accentColor, lineWidth: 1.5))
            .frame(width: Self.handle, height: Self.handle)
            .contentShape(Rectangle().inset(by: -6))
            .position(p)
            .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .named("curve")).onChanged { drag in
                move(min(max((drag.location.x - r.minX) / r.width, 0), 1),
                     min(max((r.maxY - drag.location.y) / r.height, 0), 1))
            })
    }
}

struct VerticalMeterBar: View {
    let label: String
    let valueText: String
    let fraction: Double
    let color: Color

    var body: some View {
        VStack(spacing: 4) {
            Text(valueText)
                .font(.caption.monospacedDigit().bold())
            GeometryReader { geo in
                ZStack(alignment: .bottom) {
                    RoundedRectangle(cornerRadius: 6)
                        .fill(Color.black.opacity(0.2))
                    RoundedRectangle(cornerRadius: 6)
                        .fill(color)
                        .frame(height: max(4, geo.size.height * CGFloat(min(max(fraction, 0), 1))))
                }
            }
            Text(label)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
    }
}

struct MIDIMonitorFooterView: View {
    @ObservedObject var midi: MIDIManager
    @ObservedObject var serial: SerialPortManager

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Label("Monitor MIDI CC en Vivo (\(midi.totalMessagesSent) enviados)", systemImage: "waveform.path.ecg")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                if !serial.lastRawLine.isEmpty {
                    Text("Última trama Serie: \(serial.lastRawLine)")
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                }
                Button("Limpiar Log") {
                    midi.clearLogs()
                }
                .controlSize(.small)
            }

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 3) {
                    if midi.midiLogs.isEmpty {
                        Text("Mueve un pedal (o usa los sliders del Modo Simulador) para emitir mensajes MIDI CC...")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .padding(.vertical, 6)
                    } else {
                        ForEach(midi.midiLogs.prefix(12)) { entry in
                            HStack(spacing: 12) {
                                Text(entry.timestamp)
                                    .foregroundStyle(.secondary)
                                Text(entry.pedalName)
                                    .fontWeight(.medium)
                                    .frame(width: 120, alignment: .leading)
                                Text(entry.messageSummary)
                                    .foregroundStyle(.primary)
                                Spacer()
                                Text("[\(entry.rawBytesHex)]")
                                    .foregroundStyle(.secondary)
                            }
                            .font(.caption.monospaced())
                        }
                    }
                }
            }
            .frame(height: 85)
        }
        .padding(10)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
    }
}
