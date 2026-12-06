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

/// Real travel of a pedal. The Hall sensor's reading is not proportional to how far the pedal moves
/// (the magnet's field grows fast as it gets close), so the reading's position between rest and
/// bottom (0…1) is captured at 1/4, 1/2 and 3/4 of the real travel, and readings are mapped back to
/// real travel piece by piece before the curve. A property of the physical pedal, not of a profile.
/// The firmware does the same (`TravelMap`, `realTravel` in the .ino).
public struct TravelMap: Codable, Equatable, Sendable {
    /// The reading's position at 1/4, 1/2 and 3/4 of the real travel, in thousandths, strictly growing in 1…999.
    public var points: [Int]

    public static let linear = TravelMap(points: [250, 500, 750])

    public var isValid: Bool {
        points.count == 3 && 0 < points[0] && points[0] < points[1] && points[1] < points[2] && points[2] < 1000
    }

    /// Real travel (0…1) for a reading's position `x` (0…1) between rest and bottom.
    public func realTravel(_ x: Double) -> Double {
        let at = [0.0] + points.map { Double($0) / 1000 } + [1.0]
        for k in 1..<at.count where x <= at[k] {
            return (Double(k - 1) + (x - at[k - 1]) / (at[k] - at[k - 1])) / 4
        }
        return 1
    }

    /// The board's copy, in the firmware's `MAP:` command format.
    public func boardCommand(pedal: Int) -> String {
        "MAP:\(pedal)," + points.map(String.init).joined(separator: ",")
    }
}

/// Works out a pedal's travel map from several natural presses, without measuring anything.
/// A deliberate press follows a minimum-jerk path in time (x = 10τ³ − 15τ⁴ + 6τ⁵: slow start,
/// fast middle, slow arrival), so each full stroke is the sensor's response g traced at known
/// travels, once its start and end in time are known. Those can't be read off the sensor (near
/// rest it barely changes), so they come from g itself: for a candidate g, the times the stroke
/// crosses 3 % and 97 % of the range fix where the stroke starts and ends. g is modeled on the
/// physics (a magnet's field, two parameters) and fitted so the strokes match their samples best.
/// It is fitted on the whole reading range (no thresholds: they would hide where the press starts).
/// Presses and releases are both needed: the board's smoothing lags the reading one way going
/// down and the other way coming up, and fitting both cancels it. The sample index is the time
/// (telemetry arrives at a steady rate).
public struct TravelRecorder: Sendable {
    public let pedal: Int
    public private(set) var presses = 0
    public private(set) var releases = 0
    /// The fitted sensor response; nil until there are enough strokes.
    private var response: Response?
    /// Each stroke's readings, ordered rest → bottom: the last one at rest, then every reading
    /// until the first one at the bottom.
    private var strokes: [[Double]] = []
    private var stroke: [Double] = []
    private var goingDown = true

    public static let minStrokesEachWay = 3
    /// Below / above these the pedal is taken as at rest / at the bottom.
    private static let restEdge = 0.03, bottomEdge = 0.97
    /// A stroke shorter than this (~0.1 s) is too fast to sample.
    private static let minSamples = 8

    public init(pedal: Int) { self.pedal = pedal }

    public var isComplete: Bool { presses >= Self.minStrokesEachWay && releases >= Self.minStrokesEachWay }

    /// The next reading, between rest and bottom with no thresholds (0…1, `PedalRuntimeState.rangePosition`).
    public mutating func add(_ r: Double) {
        if goingDown {
            if r < Self.restEdge { stroke = [r]; return }
            stroke.append(r)
            guard r >= Self.bottomEdge else { return }
            if stroke.count >= Self.minSamples { strokes.append(stroke); presses += 1 }
        } else {
            if r > Self.bottomEdge { stroke = [r]; return }
            stroke.append(r)
            guard r <= Self.restEdge else { return }
            if stroke.count >= Self.minSamples { strokes.append(stroke.reversed()); releases += 1 }
        }
        goingDown.toggle()
        stroke = [r]
        if isComplete { response = Self.fit(strokes) }
    }

    private static func minimumJerk(_ t: Double) -> Double { t * t * t * (10 - 15 * t + 6 * t * t) }

    private static func inverseMinimumJerk(_ x: Double) -> Double {
        var low = 0.0, high = 1.0
        for _ in 0..<30 { let t = (low + high) / 2; if minimumJerk(t) < x { low = t } else { high = t } }
        return (low + high) / 2
    }

    /// The sensor's response: reading (0…1) at real travel x for a magnet whose field grows as
    /// 1 / distanceⁿ, with the closest distance `gap` times the travel. Normalized to 0 at rest, 1 at the bottom.
    private struct Response {
        let gap, power: Double

        func reading(_ x: Double) -> Double {
            let field = { (x: Double) in pow(gap + 1 - x, -power) }
            return (field(x) - field(0)) / (field(1) - field(0))
        }

        func travel(_ r: Double) -> Double {
            var low = 0.0, high = 1.0
            for _ in 0..<30 { let x = (low + high) / 2; if reading(x) < r { low = x } else { high = x } }
            return (low + high) / 2
        }
    }

    /// Fractional sample index where the stroke crosses reading `edge` between samples i and i + 1.
    private static func crossing(_ s: [Double], _ i: Int, _ edge: Double) -> Double {
        Double(i) + (edge - s[i]) / max(s[i + 1] - s[i], 1e-6)
    }

    /// How badly a candidate response explains the strokes (sum of squared reading errors).
    private static func misfit(_ response: Response, _ strokes: [[Double]]) -> Double {
        let start = inverseMinimumJerk(response.travel(restEdge))
        let end = inverseMinimumJerk(response.travel(bottomEdge))
        var total = 0.0
        for s in strokes {
            let n = s.count
            let tStart = crossing(s, 0, restEdge), tEnd = crossing(s, n - 2, bottomEdge)
            let scale = (end - start) / max(tEnd - tStart, 1e-6)
            for k in 1..<(n - 1) {
                let tau = min(max(start + (Double(k) - tStart) * scale, 0), 1)
                let error = s[k] - response.reading(minimumJerk(tau))
                total += error * error
            }
        }
        return total
    }

    /// The travel map for the fitted response. The map works between the rest and full-press
    /// thresholds (`restCut`, `bottomCut`: where they sit in the 0…1 range), so it is the response
    /// at 1/4, 1/2 and 3/4 of the real travel between the two, as a position between them.
    public func travelMap(restCut: Double, bottomCut: Double) -> TravelMap? {
        guard let response, restCut < bottomCut else { return nil }
        let from = response.travel(restCut), to = response.travel(bottomCut)
        let points = [0.25, 0.5, 0.75].map { f -> Int in
            let r = response.reading(from + f * (to - from))
            return Int(((r - restCut) / (bottomCut - restCut) * 1000).rounded())
        }
        let map = TravelMap(points: points)
        return map.isValid ? map : nil
    }

    /// Searches gap (log scale) and power coarse to fine for the response that fits the strokes best.
    private static func fit(_ strokes: [[Double]]) -> Response {
        var logGap = 0.0, power = 3.0
        var bestMisfit = misfit(Response(gap: exp(logGap), power: power), strokes)
        var gapStep = 1.0, powerStep = 1.0
        while gapStep > 0.002 {
            let before = (logGap, power)
            for dg in -2...2 { for dp in -2...2 {
                let g = before.0 + Double(dg) * gapStep, p = before.1 + Double(dp) * powerStep
                guard (-4.0...3.0).contains(g), (0.5...6.0).contains(p) else { continue }
                let m = misfit(Response(gap: exp(g), power: p), strokes)
                if m < bestMisfit { bestMisfit = m; logGap = g; power = p }
            } }
            if before == (logGap, power) { gapStep /= 2; powerStep /= 2 }
        }
        return Response(gap: exp(logGap), power: power)
    }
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
        case .streamline: return 0...99
        case .average: return 2...100
        case .motion: return 2...200
        case .string: return 1...200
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
    /// The reading between rest and bottom with no thresholds (0…1): what the travel calibration records.
    public var rangePosition: Double {
        guard pedalPressed, pedalMax > pedalMin else { return 0 }
        return min(max(Double(rawValue - pedalMin) / Double(pedalMax - pedalMin), 0), 1)
    }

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
    public mutating func processReading(_ rawInput: Int, config: PedalConfiguration, travelMap: TravelMap) -> Int? {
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
        let real = travelMap.realTravel(Double(constrained - pedalUp) / Double(pedalDown - pedalUp))
        let travel = config.invertPolarity ? 1 - real : real

        normalizedInput127 = Int((travel * 127).rounded())
        controllerValue = Int((config.curve.value(at: travel) * Double(outRange)).rounded())

        if shouldSendMaxCalibrationPulse {
            return outRange
        }

        if controllerValue != previousControllerValue && pedalPressed {
            return controllerValue
        }
        return nil
    }
}
