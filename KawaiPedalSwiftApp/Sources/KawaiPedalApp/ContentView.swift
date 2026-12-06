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
                          ? "Virtual MIDI port \"\(midi.virtualSourceName)\" · \(serial.statusMessage)"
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
                .help("MIDI the app sends through \"Kawai F-30 Virtual Pedal\" (and to the forward destination)")

                Toggle(isOn: $engine.bleMidiOutput) {
                    Label("MIDI Bluetooth", systemImage: "dot.radiowaves.left.and.right")
                        .font(.subheadline.weight(.medium))
                }
                .toggleStyle(.switch)
                .fixedSize()
                .help("MIDI the board sends over Bluetooth (\"Kawai F-30 BLE\"). Stored on the board.")

                Toggle(isOn: $engine.simulatorMode) {
                    Label("Simulator Mode", systemImage: "slider.horizontal.below.rectangle")
                        .font(.subheadline.weight(.medium))
                }
                .toggleStyle(.switch)
                .fixedSize()
            }

            Divider()

            ProfileBarView(engine: engine)

            Divider()

            HStack(spacing: 12) {
                Label("USB Serial Port:", systemImage: "cable.connector")
                    .font(.subheadline.weight(.medium))

                Picker("Port", selection: $serial.selectedPort) {
                    if serial.availablePorts.isEmpty {
                        Text("No USB port found").tag("")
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
                .help("Scan for USB serial ports (/dev/cu.usb*)")

                Picker("Baud rate", selection: $serial.baudRate) {
                    Text("9600 baud").tag(9600)
                    Text("57600 baud").tag(57600)
                    Text("115200 baud").tag(115200)
                    Text("230400 baud").tag(230400)
                }
                .labelsHidden()
                .frame(width: 120)

                Button(serial.isConnected ? "Disconnect USB" : "Connect USB") {
                    serial.toggleConnection()
                }
                .buttonStyle(.borderedProminent)
                .tint(serial.isConnected ? .red : .accentColor)
                .disabled(serial.availablePorts.isEmpty && !serial.isConnected)

                Spacer()

                Label("Also forward to:", systemImage: "arrow.triangle.branch")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)

                Picker("MIDI Destination", selection: $midi.selectedDestinationID) {
                    Text("Virtual Port Only (Recommended)").tag(MIDIEndpointRef?.none)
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
            Label("Profile:", systemImage: "square.stack")
                .font(.subheadline.weight(.medium))
                .fixedSize()

            Picker("Slot", selection: Binding(get: { engine.activeSlot }, set: { engine.selectSlot($0) })) {
                ForEach(PedalEngine.slotNames.indices, id: \.self) { slot in
                    Text("\(PedalEngine.slotNames[slot]) · \(engine.profile(inSlot: slot).name)").tag(slot)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: 300)
            .help("On the pedal: hold all three pedals down for 1.5 s to switch from A to B and back")

            Picker("Profile in slot", selection: Binding(get: { engine.activeProfile.id }, set: { engine.assignProfile($0) })) {
                ForEach(engine.profiles) { profile in
                    Text(profile.name).tag(profile.id)
                }
            }
            .labelsHidden()
            .frame(width: 180)
            .help("Profile playing in slot \(PedalEngine.slotNames[engine.activeSlot])")

            Menu {
                Button("Duplicate Profile") { engine.duplicateActiveProfile() }
                Button("Rename…") {
                    newName = engine.activeProfile.name
                    renaming = true
                }
                Divider()
                Button("Delete Profile…", role: .destructive) { confirmingDelete = true }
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
                Label("Calibrate 3 Pedals", systemImage: "scope")
            }
            .fixedSize()
            .help("With the pedals released, click, then press each one all the way once. Also calibrates the ESP32 (Bluetooth).")

            Button {
                engine.restoreDefaults()
            } label: {
                Label("Defaults", systemImage: "arrow.counterclockwise")
            }
            .fixedSize()
            .help("Resets the active profile's pedals to factory values")
        }
        .alert("Rename Profile", isPresented: $renaming) {
            TextField("Name", text: $newName)
            Button("Rename") {
                let name = newName.trimmingCharacters(in: .whitespaces)
                if !name.isEmpty { engine.renameActiveProfile(name) }
            }
            Button("Cancel", role: .cancel) {}
        }
        .confirmationDialog("Delete profile \"\(engine.activeProfile.name)\"?", isPresented: $confirmingDelete) {
            Button("Delete", role: .destructive) { engine.deleteActiveProfile() }
        }
    }
}

struct PedalColumnCardView: View {
    let index: Int
    @ObservedObject var engine: PedalEngine
    @Binding var config: PedalConfiguration
    let state: PedalRuntimeState
    @State private var calibratingTravel = false

    private var accentColor: Color {
        switch index {
        case 0: return .orange
        case 1: return .yellow
        default: return .green
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            // Pedal header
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
                Text(state.pedalPressed ? "Calibrated" : "Press to calibrate")
                    .font(.caption2.weight(.semibold))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(
                        (state.pedalPressed ? Color.green : Color.orange).opacity(0.2),
                        in: Capsule()
                    )
                    .foregroundStyle(state.pedalPressed ? .green : .orange)
            }

            // Curve graph + live meters
            HStack(spacing: 12) {
                PedalCurveEditor(
                    curve: config.curve,
                    onChange: { engine.setCurve($0, forPedal: index) },
                    liveInput127: state.normalizedInput127,
                    liveOutput127: min(127, max(0, state.controllerValue * 127 / max(1, config.outputRange))),
                    accentColor: accentColor
                )
                .frame(height: 150)

                // Vertical bars: input vs MIDI output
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

            // Quick simulation slider
            if engine.simulatorMode {
                VStack(alignment: .leading, spacing: 2) {
                    HStack {
                        Text("Pedal Simulator (drag to press):")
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

            // MIDI CC controller and channel
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("MIDI CC Message / Type")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Picker("CC", selection: $config.controllerNumber) {
                        Text("CC 64 - Sustain (Hold)").tag(64)
                        Text("CC 66 - Sostenuto").tag(66)
                        Text("CC 67 - Una Corda (Soft)").tag(67)
                        Text("CC 11 - Expression").tag(11)
                        Text("CC 1 - Modulation Wheel").tag(1)
                        Divider()
                        Text("Mono Aftertouch (128)").tag(128)
                        Text("Pitch Bend Up (129)").tag(129)
                        Text("Pitch Bend Down (130)").tag(130)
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
                    Text("Channel")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Picker("Channel", selection: $config.channel) {
                        ForEach(1...16, id: \.self) { ch in
                            Text("Ch \(ch)").tag(ch)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 76)
                }
            }

            // Curve
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("Response Curve")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text("Drag the two handles on the graph")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }

                Picker("Curve", selection: Binding(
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

            // Calibration and thresholds (Costis' thresholds)
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("Min: \(state.pedalMin <= state.pedalMax ? "\(state.pedalMin)" : "--")")
                    Spacer()
                    Text("Max: \(state.pedalMin <= state.pedalMax ? "\(state.pedalMax)" : "--")")
                    Spacer()
                    Button {
                        engine.resetCalibration(forPedal: index)
                    } label: {
                        Label("Calibrate", systemImage: "scope")
                    }
                    .controlSize(.small)
                    .help("With the pedal released, click, then press it all the way once. Also calibrates the ESP32 (Bluetooth).")
                    Button {
                        calibratingTravel = true
                    } label: {
                        Label(engine.travelMaps[index] == .linear ? "Travel…" : "Travel ✓", systemImage: "ruler")
                    }
                    .controlSize(.small)
                    .disabled(!state.pedalPressed)
                    .help("Calibrates the pedal's real travel: the reading is captured at 1/4, 1/2 and 3/4 of the way down, so the curve follows your foot instead of the magnet.")
                }
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)

                HStack(spacing: 10) {
                    Stepper("Rest threshold: \(config.lowThreshold)", value: $config.lowThreshold, in: 0...150)
                        .font(.caption)
                    Stepper("Full-press threshold: \(config.highThreshold)", value: $config.highThreshold, in: 0...150)
                        .font(.caption)
                }

                Toggle("Invert sensor polarity (127 ↔ 0)", isOn: $config.invertPolarity)
                    .font(.caption)
                    .controlSize(.small)

                HStack(spacing: 10) {
                    Picker("Smoothing", selection: Binding(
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
                            "Level: \(config.smoothingLevel) \(config.smoothing.levelUnit)",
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
        .sheet(isPresented: $calibratingTravel) {
            TravelCalibrationView(index: index, engine: engine, accentColor: accentColor)
        }
    }

    private var normalizedRawFraction: Double {
        guard state.pedalPressed, state.pedalMax > state.pedalMin else { return 0.0 }
        let clamped = min(max(state.rawValue, state.pedalMin), state.pedalMax)
        return Double(clamped - state.pedalMin) / Double(state.pedalMax - state.pedalMin)
    }
}

/// Guided real-travel calibration of one pedal: hold it at 1/4, 1/2 and 3/4 of its travel and
/// capture the reading's position at each; saving sets the pedal's travel map (app and board).
struct TravelCalibrationView: View {
    let index: Int
    @ObservedObject var engine: PedalEngine
    let accentColor: Color
    @Environment(\.dismiss) private var dismiss
    @State private var captured: [Int] = []

    private static let targets = ["1/4", "1/2", "3/4"]

    private var position: Double { engine.runtimeStates[index].readingPosition }
    private var positionThousandths: Int { Int((position * 1000).rounded()) }
    private var draft: TravelMap { TravelMap(points: captured) }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Calibrate Real Travel · \(engine.configs[index].name)")
                .font(.headline)
            Text("Press the pedal by hand to each mark and hold it still, then click Capture. Measure the travel at the pedal tip with a ruler, or stack equal spacers under it.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            VStack(alignment: .leading, spacing: 4) {
                Text("Sensor reading: \(positionThousandths / 10) % of its range")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        RoundedRectangle(cornerRadius: 4).fill(Color.secondary.opacity(0.2))
                        RoundedRectangle(cornerRadius: 4).fill(accentColor)
                            .frame(width: geo.size.width * position)
                        ForEach(captured, id: \.self) { point in
                            Rectangle().fill(Color.primary)
                                .frame(width: 2)
                                .offset(x: geo.size.width * Double(point) / 1000 - 1)
                        }
                    }
                }
                .frame(height: 14)
            }

            ForEach(Self.targets.indices, id: \.self) { k in
                HStack {
                    Image(systemName: k < captured.count ? "checkmark.circle.fill" : (k == captured.count ? "circle.dotted" : "circle"))
                        .foregroundStyle(k < captured.count ? .green : .secondary)
                    Text("Hold at \(Self.targets[k]) of the travel")
                    Spacer()
                    if k < captured.count {
                        Text("\(captured[k] / 10) %").monospacedDigit().foregroundStyle(.secondary)
                    } else if k == captured.count {
                        Button("Capture") { captured.append(positionThousandths) }
                            .keyboardShortcut(.defaultAction)
                    }
                }
            }

            if captured.count == 3 && !draft.isValid {
                Text("Each mark must read higher than the one before. Start again.")
                    .font(.caption)
                    .foregroundStyle(.red)
            }

            HStack {
                Button("Reset to Linear") {
                    engine.setTravelMap(.linear, forPedal: index)
                    dismiss()
                }
                Spacer()
                Button("Start Again") { captured = [] }
                    .disabled(captured.isEmpty)
                Button("Cancel", role: .cancel) { dismiss() }
                Button("Save") {
                    engine.setTravelMap(draft, forPedal: index)
                    dismiss()
                }
                .disabled(!draft.isValid)
            }
        }
        .padding(20)
        .frame(width: 440)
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
                Label("Live MIDI CC Monitor (\(midi.totalMessagesSent) sent)", systemImage: "waveform.path.ecg")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                if !serial.lastRawLine.isEmpty {
                    Text("Last serial frame: \(serial.lastRawLine)")
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                }
                Button("Clear Log") {
                    midi.clearLogs()
                }
                .controlSize(.small)
            }

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 3) {
                    if midi.midiLogs.isEmpty {
                        Text("Move a pedal (or use the Simulator Mode sliders) to send MIDI CC messages...")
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
