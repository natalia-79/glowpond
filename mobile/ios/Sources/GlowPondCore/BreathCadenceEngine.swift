import Foundation

/// Offline breath timer engine that reproduces ritual-stream cadence timing,
/// including skipped zero-length hold/rest phases and a final completion state.
public struct BreathCadenceEngine: Equatable, Sendable {
    public let preset: BreathPreset
    public let cycles: Int

    public init(preset: BreathPreset, cycles: Int? = nil) {
        self.preset = preset
        if let cycles, cycles > 0 {
            self.cycles = min(30, cycles)
        } else {
            self.cycles = preset.cycles
        }
    }

    public var cycleDurationSeconds: Int { preset.cycleDurationSeconds }
    public var plannedSeconds: Int { preset.sessionDurationSeconds(cycles: cycles) }

    private var spans: [(CadencePhase, Int)] {
        let raw: [(CadencePhase, Int)] = [
            (.inhale, preset.inhaleSeconds),
            (.hold, preset.holdSeconds),
            (.exhale, preset.exhaleSeconds),
            (.rest, preset.restSeconds),
        ]
        return raw.filter { $0.1 > 0 }
    }

    /// Cadence window at a whole elapsed second, matching `Preset.PhaseAt` in ritual-stream.
    public func window(atElapsedSeconds elapsed: Int) -> PhaseWindow {
        let elapsed = max(0, elapsed)
        let total = plannedSeconds
        if elapsed >= total || cycleDurationSeconds <= 0 {
            return PhaseWindow(phase: nil, cycle: cycles, cycles: cycles, elapsedSeconds: elapsed, complete: true)
        }
        let cycleIndex = elapsed / cycleDurationSeconds
        var offset = elapsed % cycleDurationSeconds
        for (phase, duration) in spans {
            if offset < duration {
                return PhaseWindow(
                    phase: phase,
                    cycle: cycleIndex + 1,
                    cycles: cycles,
                    phaseElapsedSeconds: offset,
                    phaseRemainingSeconds: duration - offset,
                    phaseDurationSeconds: duration,
                    elapsedSeconds: elapsed,
                    complete: false
                )
            }
            offset -= duration
        }
        return PhaseWindow(phase: nil, cycle: cycleIndex + 1, cycles: cycles, elapsedSeconds: elapsed, complete: true)
    }

    /// Smooth 0...1 lotus openness for animation at a fractional elapsed time.
    /// Inhale opens, hold stays open, exhale and rest close.
    public func openness(atElapsedSeconds elapsed: Double) -> Double {
        let whole = Int(floor(max(0, elapsed)))
        let window = window(atElapsedSeconds: whole)
        guard !window.complete, let phase = window.phase, window.phaseDurationSeconds > 0 else {
            return 0
        }
        let fraction = min(1, max(0, (Double(window.phaseElapsedSeconds) + (max(0, elapsed) - Double(whole))) / Double(window.phaseDurationSeconds)))
        let eased = fraction * fraction * (3 - 2 * fraction)
        switch phase {
        case .inhale: return eased
        case .hold: return 1
        case .exhale, .rest: return 1 - eased
        }
    }

    /// Number of fully finished cycles at an elapsed second.
    public func completedCycles(atElapsedSeconds elapsed: Int) -> Int {
        guard cycleDurationSeconds > 0 else { return 0 }
        return min(cycles, max(0, elapsed) / cycleDurationSeconds)
    }
}

/// Pausable breath session clock driven by an injected time source.
public struct BreathSessionClock: Equatable, Sendable {
    public let engine: BreathCadenceEngine
    public private(set) var accumulatedSeconds: Double
    public private(set) var runningSince: Double?
    public private(set) var isPaused: Bool

    public init(engine: BreathCadenceEngine) {
        self.engine = engine
        self.accumulatedSeconds = 0
        self.runningSince = nil
        self.isPaused = true
    }

    public var isRunning: Bool { runningSince != nil && !isPaused }

    public mutating func start(at now: Double) {
        guard runningSince == nil else { return }
        runningSince = now
        isPaused = false
    }

    public mutating func pause(at now: Double) {
        guard let since = runningSince, !isPaused else { return }
        accumulatedSeconds += max(0, now - since)
        runningSince = nil
        isPaused = true
    }

    public mutating func resume(at now: Double) {
        guard isPaused else { return }
        runningSince = now
        isPaused = false
    }

    public func elapsed(at now: Double) -> Double {
        if let since = runningSince, !isPaused {
            return accumulatedSeconds + max(0, now - since)
        }
        return accumulatedSeconds
    }

    public func window(at now: Double) -> PhaseWindow {
        engine.window(atElapsedSeconds: Int(floor(elapsed(at: now))))
    }

    public func isComplete(at now: Double) -> Bool {
        elapsed(at: now) >= Double(engine.plannedSeconds)
    }
}
