import Foundation
import CoreMIDI

public struct MIDIDestinationItem: Identifiable, Hashable, Sendable {
    public let id: MIDIEndpointRef
    public let name: String
}

public struct MIDILogEntry: Identifiable, Sendable {
    public let id = UUID()
    public let timestamp: String
    public let pedalName: String
    public let messageSummary: String
    public let rawBytesHex: String
}

@MainActor
public final class MIDIManager: ObservableObject {
    @Published public private(set) var virtualSourceCreated: Bool = false
    @Published public private(set) var virtualSourceName: String = "Kawai F-30 Virtual Pedal"
    @Published public private(set) var availableDestinations: [MIDIDestinationItem] = []
    @Published public var selectedDestinationID: MIDIEndpointRef? = nil
    @Published public private(set) var midiLogs: [MIDILogEntry] = []
    @Published public private(set) var totalMessagesSent: Int = 0

    private var midiClient: MIDIClientRef = 0
    private var virtualSource: MIDIEndpointRef = 0
    private var outputPort: MIDIPortRef = 0
    private var inputPort: MIDIPortRef = 0
    private var boardSources = Set<MIDIEndpointRef>()

    /// The board's SysEx text received over Bluetooth MIDI (e.g. `SLOT:1`).
    public var onBoardMessage: ((String) -> Void)?

    private let timeFormatter: DateFormatter = {
        let df = DateFormatter()
        df.dateFormat = "HH:mm:ss.SSS"
        return df
    }()

    public init() {
        setupCoreMIDI()
        refreshDestinations()
    }

    private func setupCoreMIDI() {
        let clientStatus = MIDIClientCreateWithBlock("KawaiF30PedalClient" as CFString, &midiClient) { [weak self] _ in
            Task { @MainActor in
                self?.refreshDestinations()
            }
        }
        guard clientStatus == noErr else {
            virtualSourceCreated = false
            return
        }

        let sourceStatus = MIDISourceCreate(
            midiClient,
            virtualSourceName as CFString,
            &virtualSource
        )
        virtualSourceCreated = (sourceStatus == noErr)

        MIDIOutputPortCreate(midiClient, "KawaiF30OutputPort" as CFString, &outputPort)

        // The board's SysEx replies over Bluetooth: F0 7D <text> F7.
        var sysex: [UInt8] = []
        let debugMIDI = ProcessInfo.processInfo.environment["DEBUG_SERIAL"] != nil
        MIDIInputPortCreateWithBlock(midiClient, "KawaiF30InputPort" as CFString, &inputPort) { [weak self] list, _ in
            for packet in list.unsafeSequence() {
                if debugMIDI { print("MIDI <- \(MIDIPacket.ByteCollection(packet).map { String(format: "%02X", $0) }.joined(separator: " "))") }
                for byte in MIDIPacket.ByteCollection(packet) {
                    if byte == 0xF0 { sysex = [byte] } else if !sysex.isEmpty { sysex.append(byte) }
                    guard byte == 0xF7, sysex.count >= 3 else { continue }
                    if sysex[1] == 0x7D {
                        let text = String(decoding: sysex[2..<sysex.count - 1], as: UTF8.self)
                        Task { @MainActor in self?.onBoardMessage?(text) }
                    }
                    sysex = []
                }
            }
        }
    }

    /// Listens to the board's Bluetooth MIDI source whenever it is there.
    private func connectBoardSources() {
        guard inputPort != 0 else { return }
        for i in 0..<MIDIGetNumberOfSources() {
            let source = MIDIGetSource(i)
            var nameRef: Unmanaged<CFString>?
            guard MIDIObjectGetStringProperty(source, kMIDIPropertyDisplayName, &nameRef) == noErr,
                  let name = nameRef?.takeRetainedValue() as String?,
                  name.contains(Self.boardDestinationName),
                  !boardSources.contains(source) else { continue }
            let status = MIDIPortConnectSource(inputPort, source, nil)
            if ProcessInfo.processInfo.environment["DEBUG_SERIAL"] != nil { print("MIDI connect source \(name) status=\(status)") }
            if status == noErr { boardSources.insert(source) }
        }
    }

    public func refreshDestinations() {
        var items: [MIDIDestinationItem] = []
        let count = MIDIGetNumberOfDestinations()
        for i in 0..<count {
            let endpoint = MIDIGetDestination(i)
            var nameRef: Unmanaged<CFString>?
            let status = MIDIObjectGetStringProperty(endpoint, kMIDIPropertyDisplayName, &nameRef)
            let name: String
            if status == noErr, let cfStr = nameRef?.takeRetainedValue() {
                name = cfStr as String
            } else {
                name = "MIDI Destination #\(i + 1)"
            }
            items.append(MIDIDestinationItem(id: endpoint, name: name))
        }
        connectBoardSources()
        availableDestinations = items
    }

    /// Equivalent to `sendPedalOutput(int number, int value, int channel)` in Costis' project
    public func sendPedalOutput(pedalName: String, controllerNumber: Int, value: Int, channel: Int) {
        let ch = UInt8(clamping: max(1, min(16, channel)) - 1)
        let bytes: [UInt8]
        let summary: String

        if controllerNumber < 128 {
            // Control Change (0xB0 | ch, cc, val)
            let cc = UInt8(clamping: max(0, min(127, controllerNumber)))
            let val = UInt8(clamping: max(0, min(127, value)))
            bytes = [0xB0 | ch, cc, val]
            summary = "CC \(cc) → \(val) (Channel \(channel))"
        } else if controllerNumber == 128 {
            // Monophonic Channel Aftertouch (0xD0 | ch, val)
            let val = UInt8(clamping: max(0, min(127, value)))
            bytes = [0xD0 | ch, val]
            summary = "Aftertouch → \(val) (Channel \(channel))"
        } else if controllerNumber == 129 {
            // Pitch Bend Up (0..+8191 -> centro 8192 + valor)
            let clamped = max(0, min(8191, value))
            let bend14 = UInt16(8192 + clamped)
            let lsb = UInt8(bend14 & 0x7F)
            let msb = UInt8((bend14 >> 7) & 0x7F)
            bytes = [0xE0 | ch, lsb, msb]
            summary = "PitchBend + → +\(clamped) (Channel \(channel))"
        } else {
            // Pitch Bend Down (130: 0..-8191 -> centro 8192 - valor)
            let clamped = max(0, min(8191, value))
            let bend14 = UInt16(max(0, 8192 - clamped))
            let lsb = UInt8(bend14 & 0x7F)
            let msb = UInt8((bend14 >> 7) & 0x7F)
            bytes = [0xE0 | ch, lsb, msb]
            summary = "PitchBend - → -\(clamped) (Channel \(channel))"
        }

        dispatchMIDIBytes(bytes)
        totalMessagesSent += 1

        let hex = bytes.map { String(format: "%02X", $0) }.joined(separator: " ")
        let entry = MIDILogEntry(
            timestamp: timeFormatter.string(from: Date()),
            pedalName: pedalName,
            messageSummary: summary,
            rawBytesHex: hex
        )
        midiLogs.insert(entry, at: 0)
        if midiLogs.count > 60 {
            midiLogs.removeLast(midiLogs.count - 60)
        }
    }

    /// Name of the pedal board when connected over Bluetooth MIDI.
    public static let boardDestinationName = "Kawai F-30 BLE"

    public var boardDestination: MIDIDestinationItem? {
        availableDestinations.first { $0.name.contains(Self.boardDestinationName) }
    }

    /// Sends a board command (e.g. `CFG:0,67,1`) as SysEx `F0 7D <text> F7` over Bluetooth MIDI.
    public func sendBoardCommand(_ command: String) {
        guard let dest = boardDestination, outputPort != 0 else { return }
        let bytes: [UInt8] = [0xF0, 0x7D] + Array(command.utf8).map { $0 & 0x7F } + [0xF7]
        var packetList = MIDIPacketList()
        let packet = MIDIPacketListInit(&packetList)
        _ = MIDIPacketListAdd(&packetList, MemoryLayout<MIDIPacketList>.size, packet, mach_absolute_time(), bytes.count, bytes)
        MIDISend(outputPort, dest.id, &packetList)
    }

    public func clearLogs() {
        midiLogs.removeAll()
    }

    private func dispatchMIDIBytes(_ bytes: [UInt8]) {
        guard !bytes.isEmpty else { return }
        var packetList = MIDIPacketList()
        let packet = MIDIPacketListInit(&packetList)
        _ = MIDIPacketListAdd(&packetList, MemoryLayout<MIDIPacketList>.size, packet, mach_absolute_time(), bytes.count, bytes)

        if virtualSourceCreated && virtualSource != 0 {
            MIDIReceived(virtualSource, &packetList)
        }

        if let dest = selectedDestinationID, outputPort != 0 {
            MIDISend(outputPort, dest, &packetList)
        }
    }
}
