import Foundation
import Darwin

/// Lector de puerto serie USB nativo en macOS (POSIX termios) sin dependencias externas
@MainActor
public final class SerialPortManager: ObservableObject {
    @Published public private(set) var availablePorts: [String] = []
    @Published public var selectedPort: String = ""
    @Published public var baudRate: Int = 115200
    @Published public private(set) var isConnected: Bool = false
    @Published public private(set) var statusMessage: String = "Desconectado (Usa el Simulador o conecta el Arduino/ESP32 por USB)"
    @Published public private(set) var lastRawLine: String = ""

    public var onPedalValuesReceived: ((Int, Int, Int) -> Void)?
    /// Every line from the board that is not a reading.
    public var onBoardMessage: ((String) -> Void)?

    private var fileDescriptor: Int32 = -1
    private var readSource: DispatchSourceRead?
    private let serialQueue = DispatchQueue(label: "com.microbians.kawaipedal.serial", qos: .userInteractive)

    public init() {
        refreshPorts()
    }

    public func refreshPorts() {
        let fm = FileManager.default
        guard let devContents = try? fm.contentsOfDirectory(atPath: "/dev") else {
            availablePorts = []
            return
        }

        let prefixes = ["cu.usbmodem", "cu.usbserial", "cu.SLAB_USBtoUART", "cu.wchusbserial"]
        let filtered = devContents
            .filter { name in prefixes.contains(where: { name.hasPrefix($0) }) }
            .map { "/dev/\($0)" }
            .sorted()

        availablePorts = filtered
        if selectedPort.isEmpty, let first = filtered.first {
            selectedPort = first
        }
    }

    public func toggleConnection() {
        if isConnected {
            disconnect()
        } else {
            connect()
        }
    }

    public func connect() {
        guard !selectedPort.isEmpty else {
            statusMessage = "Selecciona un puerto /dev/cu.usb* primero"
            return
        }

        disconnect()

        let fd = open(selectedPort, O_RDWR | O_NOCTTY | O_NONBLOCK)
        guard fd >= 0 else {
            let errStr = String(cString: strerror(errno))
            statusMessage = "Error abriendo \(selectedPort): \(errStr)"
            return
        }

        var options = termios()
        tcgetattr(fd, &options)
        cfmakeraw(&options)

        let speed: speed_t
        switch baudRate {
        case 9600:   speed = speed_t(B9600)
        case 57600:  speed = speed_t(B57600)
        case 115200: speed = speed_t(B115200)
        case 230400: speed = speed_t(B230400)
        default:     speed = speed_t(B115200)
        }
        cfsetspeed(&options, speed)

        options.c_cflag |= tcflag_t(CS8 | CREAD | CLOCAL)
        options.c_cflag &= ~tcflag_t(PARENB | CSTOPB)
        tcsetattr(fd, TCSANOW, &options)

        fileDescriptor = fd
        isConnected = true
        statusMessage = "Conectado a \(selectedPort) (\(baudRate) baud)"

        let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: serialQueue)
        var lineBuffer = ""

        let debugSerial = ProcessInfo.processInfo.environment["DEBUG_SERIAL"] != nil
        source.setEventHandler { [weak self] in
            var buffer = [UInt8](repeating: 0, count: 512)
            let bytesRead = read(fd, &buffer, buffer.count)
            if debugSerial && bytesRead > 0 && String(bytes: buffer[0..<bytesRead], encoding: .utf8) == nil {
                print("SERIAL non-UTF8 chunk read=\(bytesRead) \(String(decoding: buffer[0..<min(bytesRead, 60)], as: UTF8.self).debugDescription)")
            }
            if bytesRead > 0 {
                if let chunk = String(bytes: buffer[0..<bytesRead], encoding: .utf8) {
                    lineBuffer.append(chunk)
                    while let newlineRange = lineBuffer.rangeOfCharacter(from: .newlines) {
                        let line = String(lineBuffer[..<newlineRange.lowerBound])
                            .trimmingCharacters(in: .whitespacesAndNewlines)
                        lineBuffer.removeSubrange(..<newlineRange.upperBound)
                        if debugSerial && !line.hasPrefix("RAW:") { print("SERIAL <- \(line.debugDescription)") }
                        if !line.isEmpty {
                            self?.handleIncomingLine(line)
                        }
                    }
                    if lineBuffer.count > 2048 {
                        lineBuffer.removeAll()
                    }
                }
            } else if bytesRead == 0 || (bytesRead < 0 && errno != EAGAIN && errno != EWOULDBLOCK) {
                Task { @MainActor in
                    self?.disconnect()
                }
            }
        }

        source.setCancelHandler {
            close(fd)
        }

        readSource = source
        source.resume()
    }

    public func disconnect() {
        if let source = readSource {
            source.cancel()
            readSource = nil
        } else if fileDescriptor >= 0 {
            close(fileDescriptor)
        }
        fileDescriptor = -1
        lastRawLine = ""
        if isConnected {
            isConnected = false
            statusMessage = "Desconectado"
        }
    }

    /// Sends one command line to the board (e.g. `CAL:0`). Ignored when not connected.
    public func sendLine(_ line: String) {
        guard isConnected, fileDescriptor >= 0 else { return }
        if ProcessInfo.processInfo.environment["DEBUG_SERIAL"] != nil { print("SERIAL -> \(line)") }
        let bytes = Array((line + "\n").utf8)
        _ = bytes.withUnsafeBufferPointer { write(fileDescriptor, $0.baseAddress, $0.count) }
    }

    /// Readings come as `RAW:p1,p2,p3|CC:c1,c2,c3`; any other line (`OK:…`, `SLOT:n`, …) goes to `onBoardMessage`.
    nonisolated private func handleIncomingLine(_ line: String) {
        guard line.hasPrefix("RAW:") else {
            Task { @MainActor [weak self] in self?.onBoardMessage?(line) }
            return
        }
        let payload = line.dropFirst(4).prefix { $0 != "|" }
        let parts = payload.split(separator: ",").compactMap { Int($0.trimmingCharacters(in: .whitespaces)) }
        guard parts.count == 3 else { return }

        let p1 = parts[0]
        let p2 = parts[1]
        let p3 = parts[2]

        Task { @MainActor [weak self] in
            self?.lastRawLine = line
            self?.onPedalValuesReceived?(p1, p2, p3)
        }
    }
}
