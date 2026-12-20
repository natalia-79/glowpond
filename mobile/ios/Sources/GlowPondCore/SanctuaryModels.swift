import Foundation

/// Painted atmospheric moods available in GlowPond.
public enum PondScene: String, CaseIterable, Codable, Equatable, Sendable {
    case mist
    case dawn
    case dusk
    case moonlit

    public var label: String {
        switch self {
        case .mist: return "Soft Mist"
        case .dawn: return "Warm Dawn"
        case .dusk: return "Quiet Dusk"
        case .moonlit: return "Moonlit Stillness"
        }
    }

    public var next: PondScene {
        let all = Self.allCases
        guard let index = all.firstIndex(of: self) else { return .mist }
        return all[(index + 1) % all.count]
    }
}

/// Six gentle lotus bloom stages matching the GlowPond web sanctuary.
public enum LotusStage: Int, CaseIterable, Codable, Equatable, Sendable {
    case restingBud = 0
    case awakening = 1
    case unfurling = 2
    case blooming = 3
    case fullBloom = 4
    case radiant = 5

    public var title: String {
        switch self {
        case .restingBud: return "Resting Bud"
        case .awakening: return "Awakening"
        case .unfurling: return "Unfurling"
        case .blooming: return "Blooming"
        case .fullBloom: return "Full Bloom"
        case .radiant: return "Radiant"
        }
    }

    /// Maps daily lotus progress (0.0...1.0) to its bloom stage.
    public static func from(progress: Double) -> LotusStage {
        if progress >= 1.0 { return .radiant }
        if progress >= 0.8 { return .fullBloom }
        if progress >= 0.55 { return .blooming }
        if progress >= 0.3 { return .unfurling }
        if progress > 0.001 { return .awakening }
        return .restingBud
    }

    /// Cumulative milestone stage based on total days visited (never resets after a break).
    public static func milestone(daysVisited: Int) -> LotusStage {
        switch max(0, daysVisited) {
        case 0: return .restingBud
        case 1...2: return .awakening
        case 3...6: return .unfurling
        case 7...13: return .blooming
        case 14...29: return .fullBloom
        default: return .radiant
        }
    }
}

/// Motion comfort preference.
public enum MotionLevel: String, CaseIterable, Codable, Equatable, Sendable {
    case still
    case gentle
    case flowing

    public var label: String {
        switch self {
        case .still: return "Still"
        case .gentle: return "Gentle"
        case .flowing: return "Flowing"
        }
    }
}

/// Low-glare colour palette preference.
public enum ColorPalette: String, CaseIterable, Codable, Equatable, Sendable {
    case mist
    case paper
    case contrast

    public var label: String {
        switch self {
        case .mist: return "Soft Mist"
        case .paper: return "Warm Paper"
        case .contrast: return "Clear Contrast"
        }
    }
}

/// Typography spacing preference.
public enum TextDensity: String, CaseIterable, Codable, Equatable, Sendable {
    case standard
    case spacious

    public var label: String {
        switch self {
        case .standard: return "Standard"
        case .spacious: return "Extra Spacious"
        }
    }
}

/// Sensory comfort preferences remembered between visits.
public struct ComfortSettings: Codable, Equatable, Sendable {
    public var motion: MotionLevel
    public var theme: ColorPalette
    public var text: TextDensity

    public init(
        motion: MotionLevel = .gentle,
        theme: ColorPalette = .mist,
        text: TextDensity = .standard
    ) {
        self.motion = motion
        self.theme = theme
        self.text = text
    }

    public static func defaults(reduceMotion: Bool) -> ComfortSettings {
        ComfortSettings(
            motion: reduceMotion ? .still : .gentle,
            theme: .mist,
            text: .standard
        )
    }
}

/// Ambient sound levels (0...100). Sounds always start off until opted in.
public struct SoundMix: Codable, Equatable, Sendable {
    public var pad: Int
    public var water: Int
    public var chime: Int

    public static let defaultMix = SoundMix(pad: 40, water: 30, chime: 20)
    public static let silent = SoundMix(pad: 0, water: 0, chime: 0)

    public init(pad: Int = 40, water: Int = 30, chime: Int = 20) {
        self.pad = Self.clamp(pad)
        self.water = Self.clamp(water)
        self.chime = Self.clamp(chime)
    }

    public var isQuiet: Bool {
        pad == 0 && water == 0 && chime == 0
    }

    private static func clamp(_ value: Int) -> Int {
        min(100, max(0, value))
    }
}

/// Personal lotus state structured to match GlowPond's web JSON format for seamless sync.
public struct LotusGoal: Codable, Equatable, Sendable {
    public static let validTargets: [Int] = [2, 5, 10, 15, 20]
    public static let maxIntentionLength: Int = 40
    public static let maxDailyMilliseconds: Int64 = 24 * 3_600_000

    public var intention: String
    public var target: Int
    public var day: String
    public var todayMs: Int64
    public var completedDay: String?
    public var daysVisited: Int
    public var lastVisit: String?
    public var scene: PondScene
    public var welcomed: Bool
    public var volumes: SoundMix

    public init(
        intention: String = "",
        target: Int = 5,
        day: String,
        todayMs: Int64 = 0,
        completedDay: String? = nil,
        daysVisited: Int = 0,
        lastVisit: String? = nil,
        scene: PondScene = .mist,
        welcomed: Bool = false,
        volumes: SoundMix = .defaultMix
    ) {
        self.intention = String(intention.prefix(Self.maxIntentionLength))
        self.target = Self.validTargets.contains(target) ? target : 5
        self.day = day
        self.todayMs = min(Self.maxDailyMilliseconds, max(0, todayMs))
        self.completedDay = completedDay
        self.daysVisited = max(0, daysVisited)
        self.lastVisit = lastVisit
        self.scene = scene
        self.welcomed = welcomed
        self.volumes = volumes
    }

    public var targetMs: Int64 {
        Int64(target) * 60_000
    }

    public var progress: Double {
        guard targetMs > 0 else { return 0 }
        return min(1.0, Double(todayMs) / Double(targetMs))
    }

    public var stage: LotusStage {
        LotusStage.from(progress: progress)
    }

    public var milestoneStage: LotusStage {
        LotusStage.milestone(daysVisited: daysVisited)
    }

    public var isCompletedToday: Bool {
        completedDay == day
    }

    public var wholeMinutesToday: Int {
        Int(floor((Double(todayMs) / 60_000.0) + 1e-6))
    }
}

/// Guided breathing rhythm matching the web sanctuary (4-2-6 standard, 6-3-9 slower).
public struct BreathingCycle: Codable, Equatable, Sendable {
    public enum Pace: String, CaseIterable, Codable, Equatable, Sendable {
        case standard
        case slower

        public var multiplier: Double {
            switch self {
            case .standard: return 1.0
            case .slower: return 1.5
            }
        }
    }

    public enum Phase: String, Equatable, Sendable {
        case inhale
        case hold
        case exhale

        public var label: String {
            switch self {
            case .inhale: return "Breathe in slowly"
            case .hold: return "Hold gently"
            case .exhale: return "Breathe out slowly"
            }
        }
    }

    public struct Sample: Equatable, Sendable {
        public let phase: Phase
        public let label: String
        public let remainingSeconds: Int
        public let openness: Double
        public let phaseProgress: Double
        public let cyclePosition: Double
    }

    public var pace: Pace
    public var isPaused: Bool

    public init(pace: Pace = .standard, isPaused: Bool = false) {
        self.pace = pace
        self.isPaused = isPaused
    }

    public var inhaleDuration: Double { 4.0 * pace.multiplier }
    public var holdDuration: Double { 2.0 * pace.multiplier }
    public var exhaleDuration: Double { 6.0 * pace.multiplier }
    public var totalDuration: Double { inhaleDuration + holdDuration + exhaleDuration }

    public func sample(atElapsedSeconds elapsedSeconds: Double) -> Sample {
        let safeElapsed = max(0, elapsedSeconds)
        let cycleTime = safeElapsed.truncatingRemainder(dividingBy: totalDuration)
        let cyclePosition = cycleTime / totalDuration

        let phase: Phase
        let phaseElapsed: Double
        let phaseDuration: Double

        if cycleTime < inhaleDuration {
            phase = .inhale
            phaseElapsed = cycleTime
            phaseDuration = inhaleDuration
        } else if cycleTime < inhaleDuration + holdDuration {
            phase = .hold
            phaseElapsed = cycleTime - inhaleDuration
            phaseDuration = holdDuration
        } else {
            phase = .exhale
            phaseElapsed = cycleTime - inhaleDuration - holdDuration
            phaseDuration = exhaleDuration
        }

        let fraction = phaseDuration > 0 ? min(1.0, max(0.0, phaseElapsed / phaseDuration)) : 0
        let eased = Self.smoothstep(fraction)
        let openness: Double
        switch phase {
        case .inhale: openness = eased
        case .hold: openness = 1.0
        case .exhale: openness = 1.0 - eased
        }

        let remain = max(1, Int(ceil(phaseDuration - phaseElapsed)))
        let label = isPaused ? "Paused" : phase.label

        return Sample(
            phase: phase,
            label: label,
            remainingSeconds: remain,
            openness: openness,
            phaseProgress: fraction,
            cyclePosition: cyclePosition
        )
    }

    private static func smoothstep(_ x: Double) -> Double {
        x * x * (3.0 - 2.0 * x)
    }
}

/// Complete portable snapshot for syncing GlowPond state across devices.
public struct SanctuarySnapshot: Codable, Equatable, Sendable {
    public var schemaVersion: Int
    public var lotus: LotusGoal
    public var comfort: ComfortSettings

    public init(
        schemaVersion: Int = 2,
        lotus: LotusGoal,
        comfort: ComfortSettings
    ) {
        self.schemaVersion = schemaVersion
        self.lotus = lotus
        self.comfort = comfort
    }
}
