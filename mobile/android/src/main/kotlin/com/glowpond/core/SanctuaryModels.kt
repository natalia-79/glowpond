package com.glowpond.core

import kotlin.math.ceil
import kotlin.math.floor
import kotlin.math.max
import kotlin.math.min

enum class PondScene(val id: String, val label: String) {
    MIST("mist", "Soft Mist"),
    DAWN("dawn", "Warm Dawn"),
    DUSK("dusk", "Quiet Dusk"),
    MOONLIT("moonlit", "Moonlit Stillness");

    fun next(): PondScene {
        val all = entries
        return all[(ordinal + 1) % all.size]
    }
}

enum class LotusStage(val title: String) {
    RESTING_BUD("Resting Bud"),
    AWAKENING("Awakening"),
    UNFURLING("Unfurling"),
    BLOOMING("Blooming"),
    FULL_BLOOM("Full Bloom"),
    RADIANT("Radiant");

    companion object {
        fun fromProgress(progress: Double): LotusStage = when {
            progress >= 1.0 -> RADIANT
            progress >= 0.8 -> FULL_BLOOM
            progress >= 0.55 -> BLOOMING
            progress >= 0.3 -> UNFURLING
            progress > 0.001 -> AWAKENING
            else -> RESTING_BUD
        }

        fun milestoneForDaysVisited(daysVisited: Int): LotusStage = when (max(0, daysVisited)) {
            0 -> RESTING_BUD
            in 1..2 -> AWAKENING
            in 3..6 -> UNFURLING
            in 7..13 -> BLOOMING
            in 14..29 -> FULL_BLOOM
            else -> RADIANT
        }
    }
}

enum class MotionLevel(val id: String, val label: String) {
    STILL("still", "Still"),
    GENTLE("gentle", "Gentle"),
    FLOWING("flowing", "Flowing")
}

enum class ColorPalette(val id: String, val label: String) {
    MIST("mist", "Soft Mist"),
    PAPER("paper", "Warm Paper"),
    CONTRAST("contrast", "Clear Contrast")
}

enum class TextDensity(val id: String, val label: String) {
    STANDARD("standard", "Standard"),
    SPACIOUS("spacious", "Extra Spacious")
}

data class ComfortSettings(
    val motion: MotionLevel = MotionLevel.GENTLE,
    val theme: ColorPalette = ColorPalette.MIST,
    val text: TextDensity = TextDensity.STANDARD
) {
    companion object {
        fun defaults(reduceMotion: Boolean): ComfortSettings = ComfortSettings(
            motion = if (reduceMotion) MotionLevel.STILL else MotionLevel.GENTLE,
            theme = ColorPalette.MIST,
            text = TextDensity.STANDARD
        )
    }
}

data class SoundMix(
    val pad: Int = 40,
    val water: Int = 30,
    val chime: Int = 20
) {
    init {
        require(pad in 0..100) { "pad volume must be within 0..100" }
        require(water in 0..100) { "water volume must be within 0..100" }
        require(chime in 0..100) { "chime volume must be within 0..100" }
    }

    val isQuiet: Boolean
        get() = pad == 0 && water == 0 && chime == 0

    companion object {
        val DEFAULT = SoundMix(pad = 40, water = 30, chime = 20)
        val SILENT = SoundMix(pad = 0, water = 0, chime = 0)

        fun clamped(pad: Int, water: Int, chime: Int): SoundMix = SoundMix(
            pad = pad.coerceIn(0, 100),
            water = water.coerceIn(0, 100),
            chime = chime.coerceIn(0, 100)
        )
    }
}

data class LotusState(
    val intention: String = "",
    val target: Int = 5,
    val day: String,
    val todayMs: Long = 0L,
    val completedDay: String? = null,
    val daysVisited: Int = 0,
    val lastVisit: String? = null,
    val scene: PondScene = PondScene.MIST,
    val welcomed: Boolean = false,
    val volumes: SoundMix = SoundMix.DEFAULT
) {
    val targetMs: Long
        get() = target.toLong() * 60_000L

    val progress: Double
        get() = if (targetMs <= 0L) 0.0 else min(1.0, todayMs.toDouble() / targetMs.toDouble())

    val stage: LotusStage
        get() = LotusStage.fromProgress(progress)

    val milestoneStage: LotusStage
        get() = LotusStage.milestoneForDaysVisited(daysVisited)

    val completedToday: Boolean
        get() = completedDay == day

    val wholeMinutesToday: Int
        get() = floor((todayMs.toDouble() / 60_000.0) + 1e-6).toInt()

    companion object {
        val VALID_TARGETS: Set<Int> = setOf(2, 5, 10, 15, 20)
        const val MAX_INTENTION_LENGTH: Int = 40
        const val MAX_DAILY_MS: Long = 24L * 3_600_000L
    }
}

enum class BreathPace(val multiplier: Double) {
    STANDARD(1.0),
    SLOWER(1.5);

    val inhaleSeconds: Double get() = 4.0 * multiplier
    val holdSeconds: Double get() = 2.0 * multiplier
    val exhaleSeconds: Double get() = 6.0 * multiplier
    val totalSeconds: Double get() = inhaleSeconds + holdSeconds + exhaleSeconds
}

enum class BreathPhase(val label: String) {
    INHALE("Breathe in slowly"),
    HOLD("Hold gently"),
    EXHALE("Breathe out slowly")
}

data class BreathSnapshot(
    val phase: BreathPhase,
    val label: String,
    val remainingSeconds: Int,
    val openness: Double,
    val phaseProgress: Double,
    val cyclePosition: Double
) {
    companion object {
        fun sample(elapsedSeconds: Double, pace: BreathPace, paused: Boolean = false): BreathSnapshot {
            val safeElapsed = max(0.0, elapsedSeconds)
            val total = pace.totalSeconds
            val cycleTime = safeElapsed % total
            val cyclePosition = cycleTime / total

            val phase: BreathPhase
            val phaseElapsed: Double
            val phaseDuration: Double

            when {
                cycleTime < pace.inhaleSeconds -> {
                    phase = BreathPhase.INHALE
                    phaseElapsed = cycleTime
                    phaseDuration = pace.inhaleSeconds
                }
                cycleTime < pace.inhaleSeconds + pace.holdSeconds -> {
                    phase = BreathPhase.HOLD
                    phaseElapsed = cycleTime - pace.inhaleSeconds
                    phaseDuration = pace.holdSeconds
                }
                else -> {
                    phase = BreathPhase.EXHALE
                    phaseElapsed = cycleTime - pace.inhaleSeconds - pace.holdSeconds
                    phaseDuration = pace.exhaleSeconds
                }
            }

            val fraction = if (phaseDuration > 0.0) (phaseElapsed / phaseDuration).coerceIn(0.0, 1.0) else 0.0
            val eased = fraction * fraction * (3.0 - 2.0 * fraction)
            val openness = when (phase) {
                BreathPhase.INHALE -> eased
                BreathPhase.HOLD -> 1.0
                BreathPhase.EXHALE -> 1.0 - eased
            }
            val remaining = max(1, ceil(phaseDuration - phaseElapsed).toInt())

            return BreathSnapshot(
                phase = phase,
                label = if (paused) "Paused" else phase.label,
                remainingSeconds = remaining,
                openness = openness,
                phaseProgress = fraction,
                cyclePosition = cyclePosition
            )
        }
    }
}
