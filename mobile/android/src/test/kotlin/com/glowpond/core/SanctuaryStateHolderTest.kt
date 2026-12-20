package com.glowpond.core

import com.glowpond.ui.SanctuaryScreenSpecBuilder
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertNotNull
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test

class SanctuaryStateHolderTest {

    @Test
    fun lotusProgressesThroughAllSixStages() {
        val holder = SanctuaryStateHolder(initialDay = "2026-12-20")
        assertEquals(LotusStage.RESTING_BUD, holder.state.lotus.stage)

        holder.tendMinute("2026-12-20") // 1/5 = 0.20
        assertEquals(LotusStage.AWAKENING, holder.state.lotus.stage)

        holder.tendMinute("2026-12-20") // 2/5 = 0.40
        assertEquals(LotusStage.UNFURLING, holder.state.lotus.stage)

        holder.tendMinute("2026-12-20") // 3/5 = 0.60
        assertEquals(LotusStage.BLOOMING, holder.state.lotus.stage)

        holder.tendMinute("2026-12-20") // 4/5 = 0.80
        assertEquals(LotusStage.FULL_BLOOM, holder.state.lotus.stage)

        holder.tendMinute("2026-12-20") // 5/5 = 1.00
        assertEquals(LotusStage.RADIANT, holder.state.lotus.stage)
        assertTrue(holder.state.lotus.completedToday)
    }

    @Test
    fun dailyRolloverResetsTodayMsAndPreservesDaysVisited() {
        val holder = SanctuaryStateHolder(initialDay = "2026-12-20")
        holder.tendMinute("2026-12-20")
        assertEquals(1, holder.state.lotus.daysVisited)
        assertEquals(60_000L, holder.state.lotus.todayMs)

        holder.recordVisit("2026-12-24")
        assertEquals(2, holder.state.lotus.daysVisited)
        assertEquals(0L, holder.state.lotus.todayMs)
        assertEquals("2026-12-24", holder.state.lotus.day)

        holder.recordVisit("2026-12-24")
        assertEquals(2, holder.state.lotus.daysVisited)
    }

    @Test
    fun comfortSettingsHonorReducedMotionOverride() {
        val reducedHolder = SanctuaryStateHolder(initialDay = "2026-12-20", reduceMotion = true)
        assertEquals(MotionLevel.STILL, reducedHolder.state.comfort.motion)

        val standardHolder = SanctuaryStateHolder(initialDay = "2026-12-20", reduceMotion = false)
        assertEquals(MotionLevel.GENTLE, standardHolder.state.comfort.motion)

        standardHolder.updateComfort(theme = ColorPalette.PAPER, text = TextDensity.SPACIOUS)
        assertEquals(ColorPalette.PAPER, standardHolder.state.comfort.theme)
        assertEquals(TextDensity.SPACIOUS, standardHolder.state.comfort.text)

        standardHolder.applyReducedMotionOverride(true)
        assertEquals(MotionLevel.STILL, standardHolder.state.comfort.motion)
    }

    @Test
    fun quietAllSilencesSoundMixAndDisablesPlayback() {
        val holder = SanctuaryStateHolder(initialDay = "2026-12-20")
        assertFalse(holder.state.soundsEnabled)

        holder.setSoundsEnabled(true)
        holder.setSoundMix(pad = 55, water = 35, chime = 15)
        assertTrue(holder.state.soundsEnabled)
        assertFalse(holder.state.lotus.volumes.isQuiet)

        holder.quietAll()
        assertFalse(holder.state.soundsEnabled)
        assertTrue(holder.state.lotus.volumes.isQuiet)
        assertEquals(SoundMix.SILENT, holder.state.lotus.volumes)
    }

    @Test
    fun targetValidationAcceptsOnlySupportedDailyPaces() {
        val holder = SanctuaryStateHolder(initialDay = "2026-12-20")
        assertTrue(holder.setTargetMinutes(2))
        assertEquals(2, holder.state.lotus.target)
        assertTrue(holder.setTargetMinutes(20))
        assertEquals(20, holder.state.lotus.target)

        assertFalse(holder.setTargetMinutes(7))
        assertFalse(holder.setTargetMinutes(0))
        assertEquals(20, holder.state.lotus.target)
    }

    @Test
    fun screenSpecMapsPalettesTypographyAndBreathingCues() {
        val holder = SanctuaryStateHolder(initialDay = "2026-12-20", reduceMotion = true)
        holder.setIntention("Read peacefully")
        holder.updateComfort(theme = ColorPalette.CONTRAST, text = TextDensity.SPACIOUS)
        holder.tendMinute("2026-12-20")

        val idleSpec = SanctuaryScreenSpecBuilder.build(holder.state)
        assertFalse(idleSpec.animationsEnabled)
        assertEquals("#0E1514", idleSpec.palette.backgroundHex)
        assertEquals(19f, idleSpec.typography.bodySp)
        assertEquals(48, idleSpec.typography.minTouchTargetDp)
        assertNull(idleSpec.breathCueText)
        assertTrue(idleSpec.lotusContentDescription.contains("Read peacefully"))

        holder.setBreathing(active = true, pace = BreathPace.SLOWER)
        val breathingSpec = SanctuaryScreenSpecBuilder.build(holder.state, breathElapsedSeconds = 7.0)
        assertNotNull(breathingSpec.breathCueText)
        assertTrue(breathingSpec.breathCueText!!.startsWith("Hold gently"))
    }
}
