import Foundation
import Combine

@MainActor
public final class PedalEngine: ObservableObject {
    /// The app is the source of truth for the profiles; the board keeps a copy of the two in its slots.
    @Published public private(set) var profiles: [PedalProfile] {
        didSet { saveProfiles(); followBoardState(profiles: oldValue, slotProfiles: slotProfiles, activeSlot: activeSlot) }
    }
    /// The profile in slot A (0) and in slot B (1).
    @Published public private(set) var slotProfiles: [UUID] {
        didSet { saveProfiles(); followBoardState(profiles: profiles, slotProfiles: oldValue, activeSlot: activeSlot) }
    }
    /// The slot the pedals play. The board holds it (the pedals switch it); the app follows its reports.
    @Published public private(set) var activeSlot = 0 {
        didSet { followBoardState(profiles: profiles, slotProfiles: slotProfiles, activeSlot: oldValue) }
    }

    /// Each physical pedal's real-travel map. Belongs to the pedals, not to a profile; the board keeps a copy.
    @Published public private(set) var travelMaps: [TravelMap] {
        didSet {
            saveTravelMaps()
            for i in 0..<3 where travelMaps[i] != oldValue[i] {
                sendBoardCommand(travelMaps[i].boardCommand(pedal: i))
                updatePedalReading(index: i, rawValue: runtimeStates[i].rawValue)
            }
        }
    }

    /// The travel calibration in progress, fed with every USB reading of its pedal.
    @Published public private(set) var travelRecorder: TravelRecorder?

    @Published public var runtimeStates: [PedalRuntimeState] = [
        PedalRuntimeState(),
        PedalRuntimeState(),
        PedalRuntimeState()
    ]
    /// Switching between simulated and real readings starts a fresh calibration,
    /// so the simulator's fake range never leaks into real sensor data.
    @Published public var simulatorMode: Bool = true {
        didSet {
            if simulatorMode != oldValue { startCalibration() }
        }
    }

    /// MIDI the app sends to its virtual port (and the forward destination), fed by the USB readings.
    @Published public var usbMidiOutput: Bool = UserDefaults.standard.object(forKey: "usbMidiOutput") as? Bool ?? true {
        didSet { UserDefaults.standard.set(usbMidiOutput, forKey: "usbMidiOutput") }
    }

    /// MIDI the board sends over Bluetooth. The app holds the setting; the board keeps a copy.
    @Published public var bleMidiOutput: Bool = UserDefaults.standard.object(forKey: "bleMidiOutput") as? Bool ?? true {
        didSet {
            UserDefaults.standard.set(bleMidiOutput, forKey: "bleMidiOutput")
            sendBoardCommand(bleOutputCommand)
        }
    }

    private var bleOutputCommand: String { "BLE:\(bleMidiOutput ? 1 : 0)" }

    /// Raw ADC range the simulator sliders move through.
    public static let simulatorRange: ClosedRange<Int> = 150...850

    public static let slotNames = ["A", "B"]

    public let midiManager = MIDIManager()
    public let serialManager = SerialPortManager()

    private static let profilesKey = "com.microbians.kawaipedal.profiles"
    private static let slotProfilesKey = "com.microbians.kawaipedal.slotProfiles"
    private static let travelMapsKey = "com.microbians.kawaipedal.travelMaps"
    /// The single pedal set saved before profiles existed; becomes the first profiles once.
    private static let legacyConfigsKey = "com.microbians.kawaipedal.configs.v1"
    private var boardLinkSubscriptions = Set<AnyCancellable>()

    public init() {
        let defaults = UserDefaults.standard
        let loaded: [PedalProfile]
        if let data = defaults.data(forKey: Self.profilesKey),
           let decoded = try? JSONDecoder().decode([PedalProfile].self, from: data),
           !decoded.isEmpty, decoded.allSatisfy({ $0.pedals.count == 3 }) {
            loaded = decoded
        } else {
            var pedals = PedalConfiguration.defaultConfigs
            if let data = defaults.data(forKey: Self.legacyConfigsKey),
               let decoded = try? JSONDecoder().decode([PedalConfiguration].self, from: data),
               decoded.count == 3 {
                pedals = decoded
            }
            loaded = [PedalProfile(name: "Profile 1", pedals: pedals), PedalProfile(name: "Profile 2", pedals: pedals)]
        }
        let savedSlots = (defaults.stringArray(forKey: Self.slotProfilesKey) ?? []).compactMap(UUID.init)
        if let data = defaults.data(forKey: Self.travelMapsKey),
           let decoded = try? JSONDecoder().decode([TravelMap].self, from: data),
           decoded.count == 3, decoded.allSatisfy(\.isValid) {
            travelMaps = decoded
        } else {
            travelMaps = Array(repeating: .linear, count: 3)
        }
        profiles = loaded
        slotProfiles = savedSlots.count == 2 && savedSlots.allSatisfy({ id in loaded.contains { $0.id == id } })
            ? savedSlots
            : [loaded[0].id, loaded[min(1, loaded.count - 1)].id]
        saveProfiles()
        defaults.removeObject(forKey: Self.legacyConfigsKey)

        startCalibration()

        serialManager.onPedalValuesReceived = { [weak self] p1, p2, p3 in
            guard let self = self else { return }
            if self.simulatorMode {
                self.simulatorMode = false
            }
            self.updatePedalReading(index: 0, rawValue: p1)
            self.updatePedalReading(index: 1, rawValue: p2)
            self.updatePedalReading(index: 2, rawValue: p3)
            if let pedal = self.travelRecorder?.pedal {
                self.travelRecorder?.add(self.runtimeStates[pedal].rangePosition)
            }
        }
        serialManager.onBoardMessage = { [weak self] in self?.handleBoardMessage($0) }
        midiManager.onBoardMessage = { [weak self] in self?.handleBoardMessage($0) }

        // Whenever the board becomes reachable (first USB reading after connecting, or its
        // Bluetooth MIDI port appearing), hand it the full config and ask for its active slot.
        serialManager.$lastRawLine
            .map { !$0.isEmpty }
            .removeDuplicates()
            .filter { $0 }
            .sink { [weak self] _ in self?.sendConfigToBoard() }
            .store(in: &boardLinkSubscriptions)
        midiManager.$availableDestinations
            .map { $0.contains { $0.name.contains(MIDIManager.boardDestinationName) } }
            .removeDuplicates()
            .filter { $0 }
            .sink { [weak self] _ in self?.sendConfigToBoard() }
            .store(in: &boardLinkSubscriptions)
    }

    // MARK: - Profiles

    private func profileIndex(_ id: UUID) -> Int {
        profiles.firstIndex { $0.id == id } ?? 0
    }

    public func profile(inSlot slot: Int) -> PedalProfile {
        profiles[profileIndex(slotProfiles[slot])]
    }

    /// The profile the pedals play now, the one the pedal columns edit.
    public var activeProfile: PedalProfile { profile(inSlot: activeSlot) }

    /// The active profile's three pedals.
    public var configs: [PedalConfiguration] {
        get { activeProfile.pedals }
        set { profiles[profileIndex(slotProfiles[activeSlot])].pedals = newValue }
    }

    /// Plays slot A or B: the board switches and reports it back; without a board the app switches alone.
    public func selectSlot(_ slot: Int) {
        if serialManager.isConnected || midiManager.boardDestination != nil {
            sendBoardCommand("SLOT:\(slot)")
        } else {
            activeSlot = slot
        }
    }

    /// Puts a profile in the active slot.
    public func assignProfile(_ id: UUID) {
        slotProfiles[activeSlot] = id
    }

    public func renameActiveProfile(_ name: String) {
        profiles[profileIndex(slotProfiles[activeSlot])].name = name
    }

    /// A copy of the active profile, put in the active slot.
    public func duplicateActiveProfile() {
        var copy = activeProfile
        copy.id = UUID()
        copy.name = "\(copy.name) copy"
        profiles.append(copy)
        assignProfile(copy.id)
    }

    /// Deletes the active profile; a slot holding it takes the first remaining profile.
    public func deleteActiveProfile() {
        guard profiles.count > 1 else { return }
        let deleted = slotProfiles[activeSlot]
        let replacement = profiles.first { $0.id != deleted }!.id
        slotProfiles = slotProfiles.map { $0 == deleted ? replacement : $0 }
        profiles.removeAll { $0.id == deleted }
    }

    // MARK: - Board

    /// Sends a command to the board over USB when connected, otherwise over Bluetooth MIDI.
    private func sendBoardCommand(_ command: String) {
        if serialManager.isConnected {
            serialManager.sendLine(command)
        } else {
            midiManager.sendBoardCommand(command)
        }
    }

    /// The board's copy of the two slots' profiles: slot A's three pedals, then slot B's.
    private static func slotCommands(profiles: [PedalProfile], slotProfiles: [UUID]) -> [String] {
        slotProfiles.enumerated().flatMap { slot, id in
            (profiles.first { $0.id == id } ?? profiles[0]).pedals.enumerated().map { pedal, config in
                config.boardCommand(slot: slot, pedal: pedal)
            }
        }
    }

    private func activePedals(profiles: [PedalProfile], slotProfiles: [UUID], activeSlot: Int) -> [PedalConfiguration] {
        (profiles.first { $0.id == slotProfiles[activeSlot] } ?? profiles[0]).pedals
    }

    /// After any change to the profiles, the slots or the active slot (the arguments are the state
    /// before it): the board gets the slot configs that changed, and each pedal goes on with its
    /// new active config — a control it no longer sends is released, so a held sustain can't stay stuck.
    private func followBoardState(profiles oldProfiles: [PedalProfile], slotProfiles oldSlots: [UUID], activeSlot oldSlot: Int) {
        let old = Self.slotCommands(profiles: oldProfiles, slotProfiles: oldSlots)
        for (command, oldCommand) in zip(Self.slotCommands(profiles: profiles, slotProfiles: slotProfiles), old)
        where command != oldCommand {
            sendBoardCommand(command)
        }

        let was = activePedals(profiles: oldProfiles, slotProfiles: oldSlots, activeSlot: oldSlot)
        let now = configs
        guard was != now else { return }
        for i in 0..<3 {
            if (was[i].controllerNumber, was[i].channel) != (now[i].controllerNumber, now[i].channel) {
                if usbMidiOutput && runtimeStates[i].controllerValue != 0 {
                    midiManager.sendPedalOutput(pedalName: was[i].name, controllerNumber: was[i].controllerNumber,
                                                value: 0, channel: was[i].channel)
                }
                runtimeStates[i].controllerValue = -1
            }
            updatePedalReading(index: i, rawValue: runtimeStates[i].rawValue)
        }
    }

    /// Everything the board keeps: both slots, the travel maps, the Bluetooth output switch; then asks for its active slot.
    private func sendConfigToBoard() {
        for command in Self.slotCommands(profiles: profiles, slotProfiles: slotProfiles) {
            sendBoardCommand(command)
        }
        for (i, map) in travelMaps.enumerated() {
            sendBoardCommand(map.boardCommand(pedal: i))
        }
        sendBoardCommand(bleOutputCommand)
        sendBoardCommand("SLOT?")
    }

    /// A line from the board (USB) or its SysEx text (Bluetooth): only the active slot report matters here.
    private func handleBoardMessage(_ message: String) {
        if ProcessInfo.processInfo.environment["DEBUG_SERIAL"] != nil { print("BOARD message \(message.debugDescription) activeSlot=\(activeSlot)") }
        guard message.hasPrefix("SLOT:"), let slot = Int(message.dropFirst(5)),
              Self.slotNames.indices.contains(slot), slot != activeSlot else { return }
        activeSlot = slot
    }

    // MARK: - Pedals

    public func updatePedalReading(index: Int, rawValue: Int) {
        guard index >= 0 && index < 3 else { return }
        let config = configs[index]
        if let outputValue = runtimeStates[index].processReading(rawValue, config: config, travelMap: travelMaps[index]), usbMidiOutput {
            midiManager.sendPedalOutput(
                pedalName: config.name,
                controllerNumber: config.controllerNumber,
                value: outputValue,
                channel: config.channel
            )
        }
    }

    public func applyPreset(_ preset: CurvePreset, forPedal index: Int) {
        guard let curve = preset.curve else { return }
        setCurve(curve, forPedal: index)
    }

    /// Sets a pedal's response curve. Control points are kept in 0…1 (so the curve keeps going up)
    /// and in thousandths, the precision the board stores, so app and board compute the same curve.
    public func setCurve(_ curve: ResponseCurve, forPedal index: Int) {
        guard index >= 0 && index < 3 else { return }
        let snap = { (v: Double) in (min(max(v, 0), 1) * 1000).rounded() / 1000 }
        configs[index].curve = ResponseCurve(x1: snap(curve.x1), y1: snap(curve.y1), x2: snap(curve.x2), y2: snap(curve.y2))
    }

    /// Changes the board's smoothing for a pedal, starting from that kind's default level.
    public func setSmoothing(_ kind: SmoothingKind, forPedal index: Int) {
        guard index >= 0 && index < 3, configs[index].smoothing != kind else { return }
        configs[index].smoothing = kind
        configs[index].smoothingLevel = kind.defaultLevel
    }

    /// Recalibrates one pedal (or all) here and on the board, so Bluetooth uses the same calibration.
    public func resetCalibration(forPedal index: Int? = nil) {
        let indices = index.map { [$0] } ?? [0, 1, 2]
        for i in indices {
            runtimeStates[i].resetCalibration()
            sendBoardCommand("CAL:\(i)")
        }
    }

    public func startTravelRecording(forPedal index: Int) {
        travelRecorder = TravelRecorder(pedal: index)
    }

    public func stopTravelRecording() {
        travelRecorder = nil
    }

    /// The travel map the calibration in progress has worked out so far, for its pedal's thresholds.
    public var recordedTravelMap: TravelMap? {
        guard let recorder = travelRecorder else { return nil }
        let state = runtimeStates[recorder.pedal], config = configs[recorder.pedal]
        let range = Double(state.pedalMax - state.pedalMin)
        guard range > 0 else { return nil }
        return recorder.travelMap(restCut: Double(config.lowThreshold) / range,
                                  bottomCut: 1 - Double(config.highThreshold) / range)
    }

    /// Sets a pedal's real-travel map (an invalid one is ignored).
    public func setTravelMap(_ map: TravelMap, forPedal index: Int) {
        guard index >= 0 && index < 3, map.isValid else { return }
        travelMaps[index] = map
    }

    /// Real sensors calibrate from scratch; the simulator starts pre-calibrated over its slider range.
    private func startCalibration() {
        for i in 0..<3 {
            runtimeStates[i].resetCalibration()
            if simulatorMode {
                runtimeStates[i].pedalMin = Self.simulatorRange.lowerBound
                runtimeStates[i].pedalMax = Self.simulatorRange.upperBound
                runtimeStates[i].rawValue = Self.simulatorRange.lowerBound
                runtimeStates[i].pedalPressed = true
            }
        }
    }

    /// Factory pedals for the active profile.
    public func restoreDefaults() {
        configs = PedalConfiguration.defaultConfigs
    }

    private func saveTravelMaps() {
        if let data = try? JSONEncoder().encode(travelMaps) {
            UserDefaults.standard.set(data, forKey: Self.travelMapsKey)
        }
    }

    private func saveProfiles() {
        let defaults = UserDefaults.standard
        if let data = try? JSONEncoder().encode(profiles) {
            defaults.set(data, forKey: Self.profilesKey)
        }
        defaults.set(slotProfiles.map(\.uuidString), forKey: Self.slotProfilesKey)
    }
}
