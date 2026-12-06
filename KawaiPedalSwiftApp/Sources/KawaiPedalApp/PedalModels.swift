import Foundation

/// The pedal's response: a cubic Bézier from (0, 0) to (1, 1), like CSS `cubic-bezier`
/// (like a pen-tablet pressure curve); x = pedal travel past the rest threshold, y = output.
/// The firmware evaluates the same curve (`curveValue` in the .ino) for Bluetooth.
public struct ResponseCurve: Codable, Equatable, Sendable {
    public var x1, y1, x2, y2: Double

    /// y for `x`: finds the curve's t at x (x(t) only grows while x1, x2 stay in 0…1), then y(t).
    public func value(at x: Double) -> Double {
        var low = 0.0, high = 1.0
        for _ in 0..<24 {
            let t = (low + high) / 2
            if Self.bezier(t, x1, x2) < x { low = t } else { high = t }
        }
        return min(max(Self.bezier((low + high) / 2, y1, y2), 0), 1)
    }

    private static func bezier(_ t: Double, _ a: Double, _ b: Double) -> Double {
        let u = 1 - t
        return 3 * u * u * t * a + 3 * u * t * t * b + t * t * t
    }

    /// Control points in thousandths, as the board receives them.
    public var boardFields: [Int] { [x1, y1, x2, y2].map { Int(($0 * 1000).rounded()) } }
}

/// Curve presets. Quasi-linear, linear, soft and fast are Bézier fits (max error ≤ 2 MIDI steps) of
/// the 5-point curves of Costis's project (Hackster.io). Foot control was tuned by hand on the pedal
/// for fine, soft control when pressing with the feet.
public enum CurvePreset: String, CaseIterable, Identifiable, Sendable {
    case costisQuasiLinear = "Quasi-linear (Costis Hall KY-035)"
    case footControl       = "Foot Control (fine, soft)"
    case linear            = "Linear (1:1)"
    case softHalfPedal     = "Soft (finer half-pedal)"
    case fastAttack        = "Fast (immediate response)"
    case switchOnOff       = "On/Off switch (threshold at 100)"
    case custom            = "Custom"

    public var id: String { rawValue }

    /// nil for `.custom`.
    public var curve: ResponseCurve? {
        switch self {
        case .costisQuasiLinear: return ResponseCurve(x1: 0.081, y1: 0.634, x2: 0.369, y2: 0.572)
        case .footControl:       return ResponseCurve(x1: 0.513, y1: 0.507, x2: 0, y2: 0)
        case .linear:            return ResponseCurve(x1: 0.333, y1: 0.333, x2: 0.667, y2: 0.667)
        case .softHalfPedal:     return ResponseCurve(x1: 0.669, y1: 0.509, x2: 0.859, y2: 0.809)
        case .fastAttack:        return ResponseCurve(x1: 0.05, y1: 0.1, x2: 0.1, y2: 0.75)
        case .switchOnOff:       return ResponseCurve(x1: 0.787, y1: 0, x2: 0.787, y2: 1)
        case .custom:            return nil
        }
    }

    /// The preset a curve is, or `.custom`.
    public static func matching(_ curve: ResponseCurve) -> CurvePreset {
        allCases.first { $0.curve == curve } ?? .custom
    }
}

/// Smoothing the board applies to the reading (pen-tablet stroke stabilizers, in one dimension).
/// `rawValue` is the firmware code (`SmoothingKind` in the .ino).
public enum SmoothingKind: Int, CaseIterable, Codable, Identifiable, Sendable {
    case none = 0, streamline, average, motion, string

    public var id: Int { rawValue }

    public var title: String {
        switch self {
        case .none: return "None"
        case .streamline: return "StreamLine"
        case .average: return "Moving average"
        case .motion: return "By motion"
        case .string: return "String"
        }
    }

    public var help: String {
        switch self {
        case .none: return "The reading as is (already averaged on the board)."
        case .streamline: return "The value follows the pedal with a lag: higher level, smoother and slower."
        case .average: return "Average of the latest readings."
        case .motion: return "Average over the last stretch of travel: filters the same at fast or slow presses; at rest it doesn't drift."
        case .string: return "The value only moves when the pedal pulls further than the string: at rest, it doesn't jitter."
        }
    }

    /// Valid levels; nil when the kind has no level.
    public var levelRange: ClosedRange<Int>? {
        switch self {
        case .none: return nil
        case .streamline: return 0...95
        case .average: return 2...32
        case .motion: return 2...100
        case .string: return 1...80
        }
    }

    public var levelStep: Int { self == .streamline ? 5 : 1 }

    public var levelUnit: String {
        switch self {
        case .none: return ""
        case .streamline: return "%"
        case .average: return "readings"
        case .motion: return "steps"
        case .string: return "units"
        }
    }

    public var defaultLevel: Int {
        switch self {
        case .none: return 0
        case .streamline: return 50
        case .average: return 8
        case .motion: return 20
        case .string: return 14  // measured: stable rest (±1) with the ESP32 noise
        }
    }
}

/// Persistent configuration of each of the 3 pedals
public struct PedalConfiguration: Codable, Equatable, Sendable {
    public var id: Int
    public var name: String
    public var subtitle: String
    /// 0..127 = MIDI CC, 128 = Mono Aftertouch, 129 = Pitch Bend Up, 130 = Pitch Bend Down
    public var controllerNumber: Int
    /// MIDI channel (1..16)
    public var channel: Int
    /// Lower safety threshold (avoids jitter at rest)
    public var lowThreshold: Int
    /// Upper safety threshold (avoids jitter when fully pressed)
    public var highThreshold: Int
    /// Minimum range required to complete the initial auto-calibration
    public var minRange: Int
    /// Inverts the reading in case the magnet was placed with its north pole facing the sensor
    public var invertPolarity: Bool
    /// Smoothing the board applies, and its level (range from `smoothing.levelRange`)
    public var smoothing: SmoothingKind
    public var smoothingLevel: Int
    /// Response curve (Bézier)
    public var curve: ResponseCurve

    public var curvePreset: CurvePreset { .matching(curve) }

    public var outputRange: Int {
        controllerNumber > 128 ? 8191 : 127
    }

    public var controllerLabel: String {
        switch controllerNumber {
        case 64: return "CC 64 (Sustain / Hold)"
        case 66: return "CC 66 (Sostenuto)"
        case 67: return "CC 67 (Una Corda / Soft)"
        case 11: return "CC 11 (Expression)"
        case 1:  return "CC 1 (Modulation)"
        case 0...127: return "CC \(controllerNumber)"
        case 128: return "Aftertouch (128)"
        case 129: return "Pitch Bend + (129)"
        case 130: return "Pitch Bend - (130)"
        default: return "CC \(controllerNumber)"
        }
    }

    /// The board's copy of this config in slot `slot` (0 = A, 1 = B), in the firmware's `CFG:` command format.
    public func boardCommand(slot: Int, pedal: Int) -> String {
        let fields = [slot, pedal, controllerNumber, channel, lowThreshold, highThreshold, invertPolarity ? 1 : 0,
                      smoothing.rawValue, smoothingLevel] + curve.boardFields
        return "CFG:" + fields.map(String.init).joined(separator: ",")
    }

    public static let defaultConfigs: [PedalConfiguration] = [
        PedalConfiguration(
            id: 0,
            name: "Left Pedal",
            subtitle: "Una Corda / Soft (Pin A0 / GPIO 32)",
            controllerNumber: 1,
            channel: 1,
            lowThreshold: 15,
            highThreshold: 15,
            minRange: 200,
            invertPolarity: false,
            smoothing: .string,
            smoothingLevel: 14,
            curve: CurvePreset.costisQuasiLinear.curve!
        ),
        PedalConfiguration(
            id: 1,
            name: "Center Pedal",
            subtitle: "Sostenuto (Pin A1 / GPIO 33)",
            controllerNumber: 21,
            channel: 1,
            lowThreshold: 80,  // absorbs the left pedal's magnet and the center pedal's slow return
            highThreshold: 15,
            minRange: 200,
            invertPolarity: false,
            smoothing: .string,
            smoothingLevel: 14,
            curve: CurvePreset.costisQuasiLinear.curve!
        ),
        PedalConfiguration(
            id: 2,
            name: "Right Pedal",
            subtitle: "Sustain / Damper (Pin A2 / GPIO 34)",
            controllerNumber: 11,
            channel: 1,
            lowThreshold: 15,
            highThreshold: 15,
            minRange: 200,
            invertPolarity: false,
            smoothing: .string,
            smoothingLevel: 14,
            curve: CurvePreset.costisQuasiLinear.curve!
        )
    ]
}

/// A named set of the three pedals' configs. Two profiles sit in the board's slots A and B;
/// holding the three pedals down switches between them.
public struct PedalProfile: Codable, Equatable, Identifiable, Sendable {
    public var id = UUID()
    public var name: String
    public var pedals: [PedalConfiguration]
}

/// Runtime state and math engine (based on Costis' original algorithm + Rob Tillaart's multiMap)
public struct PedalRuntimeState: Sendable {
    public var rawValue: Int = 200
    public var pedalMin: Int = 4095
    public var pedalMax: Int = 0
    public var pedalPressed: Bool = false
    public var controllerValue: Int = 0
    public var previousControllerValue: Int = 0
    /// Normalized input position (0..127) to draw the live dot on the curve
    public var normalizedInput127: Int = 0

    public init() {}

    public mutating func resetCalibration() {
        pedalMin = 4095
        pedalMax = 0
        pedalPressed = false
        controllerValue = 0
        previousControllerValue = 0
        normalizedInput127 = 0
    }

    /// Processes a new analog reading and returns the controller value to send if it changed
    public mutating func processReading(_ rawInput: Int, config: PedalConfiguration) -> Int? {
        rawValue = rawInput
        previousControllerValue = controllerValue

        var shouldSendMaxCalibrationPulse = false
        let outRange = config.outputRange

        // Auto-calibration: the first reading after (re)calibrating is the rest position and stays fixed,
        // so a neighbouring pedal's magnet can't shift it. The first time each pedal is pressed
        // it exceeds `minRange` and becomes calibrated.
        if pedalMin > pedalMax {
            pedalMin = rawInput
        }
        if rawInput > pedalMax {
            pedalMax = rawInput
            if !pedalPressed && (pedalMax - pedalMin > config.minRange) {
                pedalPressed = true
                shouldSendMaxCalibrationPulse = true
            }
        }

        // Rest tracking (same as the firmware): inside the ±rest-threshold band, the rest position
        // follows the reading one unit per frame, so a pedal that comes back slightly higher
        // or lower still reads 0. Presses and neighbouring magnets fall outside the band.
        if pedalPressed && abs(rawInput - pedalMin) < config.lowThreshold {
            pedalMin += rawInput > pedalMin ? 1 : (rawInput < pedalMin ? -1 : 0)
        }

        let pedalUp = pedalMin + config.lowThreshold
        let pedalDown = pedalMax - config.highThreshold

        guard pedalPressed, pedalDown > pedalUp else {
            controllerValue = 0
            normalizedInput127 = 0
            return nil
        }

        let constrained = min(max(rawInput, pedalUp), pedalDown)
        let effectiveInput = config.invertPolarity
            ? (pedalDown - (constrained - pedalUp))
            : constrained

        normalizedInput127 = Self.arduinoMap(effectiveInput, inMin: pedalUp, inMax: pedalDown, outMin: 0, outMax: 127)

        let travel = Double(effectiveInput - pedalUp) / Double(pedalDown - pedalUp)
        controllerValue = Int((config.curve.value(at: travel) * Double(outRange)).rounded())

        if shouldSendMaxCalibrationPulse {
            return outRange
        }

        if controllerValue != previousControllerValue && pedalPressed {
            return controllerValue
        }
        return nil
    }

    /// Exact equivalent of Arduino's `map()` with integer arithmetic
    public static func arduinoMap(_ x: Int, inMin: Int, inMax: Int, outMin: Int, outMax: Int) -> Int {
        guard inMax != inMin else { return outMin }
        return (x - inMin) * (outMax - outMin) / (inMax - inMin) + outMin
    }
}
