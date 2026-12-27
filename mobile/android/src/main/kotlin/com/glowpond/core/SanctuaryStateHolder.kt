package com.glowpond.core

import kotlin.math.max
import kotlin.math.min

data class SanctuaryUiState(
    val lotus: LotusState,
    val comfort: ComfortSettings,
    val soundsEnabled: Boolean = false,
    val breathingActive: Boolean = false,
    val breathingPaused: Boolean = false,
    val breathPace: BreathPace = BreathPace.STANDARD
)

/**
 * Unidirectional state holder for GlowPond's Android companion.
 */
class SanctuaryStateHolder(
    initialDay: String,
    reduceMotion: Boolean = false,
    initialLotus: LotusState = LotusState(day = initialDay),
    initialComfort: ComfortSettings = ComfortSettings.defaults(reduceMotion = reduceMotion)
) {
    var state: SanctuaryUiState = SanctuaryUiState(
        lotus = initialLotus,
        comfort = initialComfort,
        soundsEnabled = false
    )
        private set

    fun recordVisit(day: String): SanctuaryUiState {
        val current = state.lotus
        val updatedDaysVisited = if (current.lastVisit != day) current.daysVisited + 1 else current.daysVisited
        val updatedTodayMs = if (current.day != day) 0L else current.todayMs
        state = state.copy(
            lotus = current.copy(
                day = day,
                todayMs = updatedTodayMs,
                daysVisited = updatedDaysVisited,
                lastVisit = day
            )
        )
        return state
    }

    fun tendMinute(day: String): SanctuaryUiState = addCalm(60_000L, day)

    fun addCalm(milliseconds: Long, day: String): SanctuaryUiState {
        if (milliseconds <= 0L) return state
        rolloverIfNeeded(day)
        val current = state.lotus
        val nextMs = min(LotusState.MAX_DAILY_MS, current.todayMs + milliseconds)
        val nextLotus = current.copy(todayMs = nextMs)
        val completedDay = if (nextLotus.progress >= 1.0 && nextLotus.completedDay != nextLotus.day) {
            nextLotus.day
        } else {
            nextLotus.completedDay
        }
        state = state.copy(lotus = nextLotus.copy(completedDay = completedDay))
        return state
    }

    fun markTodayComplete(day: String): SanctuaryUiState {
        rolloverIfNeeded(day)
        val current = state.lotus
        val nextMs = max(current.todayMs, current.targetMs)
        state = state.copy(
            lotus = current.copy(
                todayMs = nextMs,
                completedDay = current.day
            )
        )
        return state
    }

    fun setIntention(rawText: String): SanctuaryUiState {
        val sanitized = rawText.trim().take(LotusState.MAX_INTENTION_LENGTH)
        state = state.copy(lotus = state.lotus.copy(intention = sanitized))
        return state
    }

    fun setTargetMinutes(minutes: Int): Boolean {
        if (minutes !in LotusState.VALID_TARGETS) return false
        val updated = state.lotus.copy(target = minutes)
        val completedDay = if (updated.progress >= 1.0 && updated.completedDay != updated.day) {
            updated.day
        } else {
            updated.completedDay
        }
        state = state.copy(lotus = updated.copy(completedDay = completedDay))
        return true
    }

    fun cycleScene(): SanctuaryUiState {
        state = state.copy(lotus = state.lotus.copy(scene = state.lotus.scene.next()))
        return state
    }

    fun setScene(scene: PondScene): SanctuaryUiState {
        state = state.copy(lotus = state.lotus.copy(scene = scene))
        return state
    }

    fun updateComfort(
        motion: MotionLevel = state.comfort.motion,
        theme: ColorPalette = state.comfort.theme,
        text: TextDensity = state.comfort.text
    ): SanctuaryUiState {
        state = state.copy(
            comfort = ComfortSettings(motion = motion, theme = theme, text = text)
        )
        return state
    }

    fun applyReducedMotionOverride(reduceMotion: Boolean): SanctuaryUiState {
        if (!reduceMotion) return state
        return updateComfort(motion = MotionLevel.STILL)
    }

    fun setSoundsEnabled(enabled: Boolean): SanctuaryUiState {
        state = state.copy(soundsEnabled = enabled)
        return state
    }

    fun setSoundMix(
        pad: Int = state.lotus.volumes.pad,
        water: Int = state.lotus.volumes.water,
        chime: Int = state.lotus.volumes.chime
    ): SanctuaryUiState {
        state = state.copy(
            lotus = state.lotus.copy(volumes = SoundMix.clamped(pad, water, chime))
        )
        return state
    }

    fun quietAll(): SanctuaryUiState {
        state = state.copy(
            soundsEnabled = false,
            lotus = state.lotus.copy(volumes = SoundMix.SILENT)
        )
        return state
    }

    fun setBreathing(active: Boolean, paused: Boolean = false, pace: BreathPace = state.breathPace): SanctuaryUiState {
        state = state.copy(
            breathingActive = active,
            breathingPaused = if (active) paused else false,
            breathPace = pace
        )
        return state
    }

    /** Applies lotus and comfort state reconciled with the Sanctuary API. Audio stays off. */
    fun applyReconciled(lotus: LotusState, comfort: ComfortSettings): SanctuaryUiState {
        state = state.copy(lotus = lotus, comfort = comfort, soundsEnabled = false)
        return state
    }

    fun evaluateBreath(elapsedSeconds: Double): BreathSnapshot =
        BreathSnapshot.sample(elapsedSeconds, state.breathPace, state.breathingPaused)

    private fun rolloverIfNeeded(day: String) {
        if (state.lotus.day != day || state.lotus.lastVisit != day) {
            recordVisit(day)
        }
    }
}
