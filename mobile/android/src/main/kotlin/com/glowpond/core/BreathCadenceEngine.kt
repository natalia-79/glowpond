package com.glowpond.core

import kotlin.math.floor
import kotlin.math.max
import kotlin.math.min

/**
 * Offline breath timer engine that reproduces ritual-stream cadence timing,
 * including skipped zero-length hold/rest phases and a final completion state.
 */
data class BreathCadenceEngine(
    val preset: BreathPreset,
    val cycles: Int = preset.cycles,
) {
    companion object {
        fun of(preset: BreathPreset, cycles: Int? = null): BreathCadenceEngine {
            val count = if (cycles != null && cycles > 0) min(30, cycles) else preset.cycles
            return BreathCadenceEngine(preset, count)
        }
    }

    val cycleDurationSeconds: Int get() = preset.cycleDurationSeconds
    val plannedSeconds: Int get() = preset.sessionDurationSeconds(cycles)

    private val spans: List<Pair<CadencePhase, Int>>
        get() = listOf(
            CadencePhase.INHALE to preset.inhaleSeconds,
            CadencePhase.HOLD to preset.holdSeconds,
            CadencePhase.EXHALE to preset.exhaleSeconds,
            CadencePhase.REST to preset.restSeconds,
        ).filter { it.second > 0 }

    /** Cadence window at a whole elapsed second, matching `Preset.PhaseAt` in ritual-stream. */
    fun window(elapsedSeconds: Int): PhaseWindow {
        val elapsed = max(0, elapsedSeconds)
        val total = plannedSeconds
        if (elapsed >= total || cycleDurationSeconds <= 0) {
            return PhaseWindow(phase = null, cycle = cycles, cycles = cycles, elapsedSeconds = elapsed, complete = true)
        }
        val cycleIndex = elapsed / cycleDurationSeconds
        var offset = elapsed % cycleDurationSeconds
        for ((phase, duration) in spans) {
            if (offset < duration) {
                return PhaseWindow(
                    phase = phase,
                    cycle = cycleIndex + 1,
                    cycles = cycles,
                    phaseElapsedSeconds = offset,
                    phaseRemainingSeconds = duration - offset,
                    phaseDurationSeconds = duration,
                    elapsedSeconds = elapsed,
                    complete = false,
                )
            }
            offset -= duration
        }
        return PhaseWindow(phase = null, cycle = cycleIndex + 1, cycles = cycles, elapsedSeconds = elapsed, complete = true)
    }

    /**
     * Smooth 0...1 lotus openness for animation at a fractional elapsed time.
     * Inhale opens, hold stays open, exhale and rest close.
     */
    fun openness(elapsedSeconds: Double): Double {
        val safe = max(0.0, elapsedSeconds)
        val whole = floor(safe).toInt()
        val window = window(whole)
        val phase = window.phase
        if (window.complete || phase == null || window.phaseDurationSeconds <= 0) return 0.0
        val fraction = ((window.phaseElapsedSeconds + (safe - whole)) / window.phaseDurationSeconds).coerceIn(0.0, 1.0)
        val eased = fraction * fraction * (3 - 2 * fraction)
        return when (phase) {
            CadencePhase.INHALE -> eased
            CadencePhase.HOLD -> 1.0
            CadencePhase.EXHALE, CadencePhase.REST -> 1.0 - eased
        }
    }

    /** Number of fully finished cycles at an elapsed second. */
    fun completedCycles(elapsedSeconds: Int): Int {
        if (cycleDurationSeconds <= 0) return 0
        return min(cycles, max(0, elapsedSeconds) / cycleDurationSeconds)
    }
}

/** Pausable breath session clock driven by an injected time source (seconds). */
class BreathSessionClock(val engine: BreathCadenceEngine) {
    var accumulatedSeconds: Double = 0.0
        private set
    var runningSince: Double? = null
        private set
    var isPaused: Boolean = true
        private set

    val isRunning: Boolean get() = runningSince != null && !isPaused

    fun start(now: Double) {
        if (runningSince != null) return
        runningSince = now
        isPaused = false
    }

    fun pause(now: Double) {
        val since = runningSince ?: return
        if (isPaused) return
        accumulatedSeconds += max(0.0, now - since)
        runningSince = null
        isPaused = true
    }

    fun resume(now: Double) {
        if (!isPaused) return
        runningSince = now
        isPaused = false
    }

    fun elapsed(now: Double): Double {
        val since = runningSince
        return if (since != null && !isPaused) accumulatedSeconds + max(0.0, now - since) else accumulatedSeconds
    }

    fun window(now: Double): PhaseWindow = engine.window(floor(elapsed(now)).toInt())

    fun isComplete(now: Double): Boolean = elapsed(now) >= engine.plannedSeconds.toDouble()
}
