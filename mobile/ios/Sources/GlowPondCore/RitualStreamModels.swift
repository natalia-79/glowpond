import Foundation

/// One step of a ritual-stream breath cadence.
public enum CadencePhase: String, Codable, Equatable, Sendable {
    case inhale
    case hold
    case exhale
    case rest

    public var label: String {
        switch self {
        case .inhale: return "Breathe in slowly"
        case .hold: return "Hold gently"
        case .exhale: return "Breathe out slowly"
        case .rest: return "Rest softly"
        }
    }
}

/// Breath preset served by ritual-stream `GET /api/v1/presets`.
public struct BreathPreset: Codable, Equatable, Sendable {
    public var slug: String
    public var name: String
    public var inhaleSeconds: Int
    public var holdSeconds: Int
    public var exhaleSeconds: Int
    public var restSeconds: Int
    public var cycles: Int
    public var description: String
    public var isDefault: Bool
    public var cycleSeconds: Int?
    public var totalSeconds: Int?

    enum CodingKeys: String, CodingKey {
        case slug, name, inhaleSeconds, holdSeconds, exhaleSeconds, restSeconds
        case cycles, description
        case isDefault = "default"
        case cycleSeconds, totalSeconds
    }

    public init(
        slug: String,
        name: String,
        inhaleSeconds: Int,
        holdSeconds: Int = 0,
        exhaleSeconds: Int,
        restSeconds: Int = 0,
        cycles: Int = 4,
        description: String = "",
        isDefault: Bool = false
    ) {
        self.slug = slug
        self.name = name
        self.inhaleSeconds = inhaleSeconds
        self.holdSeconds = holdSeconds
        self.exhaleSeconds = exhaleSeconds
        self.restSeconds = restSeconds
        self.cycles = cycles
        self.description = description
        self.isDefault = isDefault
    }

    /// Built-in presets matching ritual-stream and migration 003.
    public static let builtIn: [BreathPreset] = [
        BreathPreset(slug: "lotus-4-4-6", name: "Lotus Breath", inhaleSeconds: 4, holdSeconds: 4, exhaleSeconds: 6, cycles: 4,
                     description: "Breathe in for 4, hold gently for 4, and breathe out slowly for 6.", isDefault: true),
        BreathPreset(slug: "box-4-4-4-4", name: "Box Breath", inhaleSeconds: 4, holdSeconds: 4, exhaleSeconds: 4, restSeconds: 4, cycles: 4,
                     description: "Even box cadence: inhale, hold, exhale, and rest for 4 seconds each."),
        BreathPreset(slug: "evening-4-7-8", name: "Evening Unwind", inhaleSeconds: 4, holdSeconds: 7, exhaleSeconds: 8, cycles: 4,
                     description: "A slower evening rhythm: inhale for 4, hold for 7, exhale for 8."),
        BreathPreset(slug: "soft-ripple-5-5", name: "Soft Ripple", inhaleSeconds: 5, exhaleSeconds: 5, cycles: 6,
                     description: "Equal inhale and exhale of 5 seconds, like a slow ripple across the pond."),
    ]

    /// Mirrors ritual-stream preset validation bounds.
    public var isValid: Bool {
        !slug.trimmingCharacters(in: .whitespaces).isEmpty
            && !name.trimmingCharacters(in: .whitespaces).isEmpty
            && (1...30).contains(inhaleSeconds)
            && (1...30).contains(exhaleSeconds)
            && (0...30).contains(holdSeconds)
            && (0...30).contains(restSeconds)
            && (1...30).contains(cycles)
    }

    public var cycleDurationSeconds: Int {
        inhaleSeconds + holdSeconds + exhaleSeconds + restSeconds
    }

    public func sessionDurationSeconds(cycles planned: Int? = nil) -> Int {
        let count = (planned ?? 0) > 0 ? planned! : cycles
        return cycleDurationSeconds * count
    }
}

/// Cadence position at a whole elapsed second, matching ritual-stream `PhaseWindow`.
public struct PhaseWindow: Codable, Equatable, Sendable {
    public var phase: CadencePhase?
    public var cycle: Int
    public var cycles: Int
    public var phaseElapsedSeconds: Int
    public var phaseRemainingSeconds: Int
    public var phaseDurationSeconds: Int
    public var elapsedSeconds: Int
    public var complete: Bool

    public init(
        phase: CadencePhase?,
        cycle: Int,
        cycles: Int,
        phaseElapsedSeconds: Int = 0,
        phaseRemainingSeconds: Int = 0,
        phaseDurationSeconds: Int = 0,
        elapsedSeconds: Int,
        complete: Bool
    ) {
        self.phase = phase
        self.cycle = cycle
        self.cycles = cycles
        self.phaseElapsedSeconds = phaseElapsedSeconds
        self.phaseRemainingSeconds = phaseRemainingSeconds
        self.phaseDurationSeconds = phaseDurationSeconds
        self.elapsedSeconds = elapsedSeconds
        self.complete = complete
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        // ritual-stream encodes an empty phase string once the session is complete.
        if let raw = try c.decodeIfPresent(String.self, forKey: .phase), !raw.isEmpty {
            phase = CadencePhase(rawValue: raw)
        } else {
            phase = nil
        }
        cycle = try c.decodeIfPresent(Int.self, forKey: .cycle) ?? 0
        cycles = try c.decodeIfPresent(Int.self, forKey: .cycles) ?? 0
        phaseElapsedSeconds = try c.decodeIfPresent(Int.self, forKey: .phaseElapsedSeconds) ?? 0
        phaseRemainingSeconds = try c.decodeIfPresent(Int.self, forKey: .phaseRemainingSeconds) ?? 0
        phaseDurationSeconds = try c.decodeIfPresent(Int.self, forKey: .phaseDurationSeconds) ?? 0
        elapsedSeconds = try c.decodeIfPresent(Int.self, forKey: .elapsedSeconds) ?? 0
        complete = try c.decodeIfPresent(Bool.self, forKey: .complete) ?? false
    }
}

/// Breath session returned by ritual-stream.
public struct RitualSession: Codable, Equatable, Sendable {
    public var id: String
    public var preset: String
    public var status: String
    public var cycles: Int
    public var cycleSeconds: Int
    public var plannedSeconds: Int
    public var mindfulSeconds: Int
    public var startedAt: String
    public var completedAt: String?
}

/// A `phase` event from the ritual-stream SSE endpoint.
public struct RitualPhaseEvent: Equatable, Sendable {
    public var sessionId: String
    public var preset: String
    public var window: PhaseWindow
}

extension RitualPhaseEvent: Decodable {
    enum CodingKeys: String, CodingKey {
        case sessionId, preset
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        sessionId = try c.decode(String.self, forKey: .sessionId)
        preset = try c.decode(String.self, forKey: .preset)
        window = try PhaseWindow(from: decoder)
    }
}

/// The final `complete` event from the ritual-stream SSE endpoint.
public struct RitualCompleteEvent: Codable, Equatable, Sendable {
    public var sessionId: String
    public var preset: String
    public var status: String
    public var mindfulSeconds: Int
    public var cycles: Int
}

/// Body for `POST /api/v1/sessions` on ritual-stream.
public struct StartRitualRequest: Codable, Equatable, Sendable {
    public var preset: String
    public var cycles: Int?

    public init(preset: String, cycles: Int? = nil) {
        self.preset = preset
        self.cycles = cycles
    }
}

/// Body for `POST /api/v1/schedules/evaluate`.
public struct ScheduleEvaluationRequest: Codable, Equatable, Sendable {
    public var at: String?
    public var timezone: String
    public var quietHoursStart: String
    public var quietHoursEnd: String
    public var ritualTime: String
    public var enabled: Bool

    public init(
        at: String? = nil,
        timezone: String = "UTC",
        quietHoursStart: String = "22:00",
        quietHoursEnd: String = "07:00",
        ritualTime: String = "08:00",
        enabled: Bool = true
    ) {
        self.at = at
        self.timezone = timezone
        self.quietHoursStart = quietHoursStart
        self.quietHoursEnd = quietHoursEnd
        self.ritualTime = ritualTime
        self.enabled = enabled
    }
}

/// Decision returned by ritual-stream schedule evaluation.
public struct ScheduleDecision: Codable, Equatable, Sendable {
    public var shouldNotify: Bool
    public var inQuietHours: Bool
    public var nextWindowUtc: String
    public var localTime: String
    public var timezone: String
    public var enabled: Bool
}
