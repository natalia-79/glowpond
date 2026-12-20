package com.glowpond.ui

import com.glowpond.core.BreathSnapshot
import com.glowpond.core.ColorPalette
import com.glowpond.core.MotionLevel
import com.glowpond.core.SanctuaryUiState
import com.glowpond.core.TextDensity
import kotlin.math.roundToInt

data class PaletteTokens(
    val backgroundHex: String,
    val surfaceHex: String,
    val textPrimaryHex: String,
    val textSecondaryHex: String,
    val accentHex: String,
    val ringTrackHex: String
)

data class TypographyTokens(
    val bodySp: Float,
    val titleSp: Float,
    val lineHeightMultiplier: Float,
    val letterSpacingEm: Float,
    val minTouchTargetDp: Int = 48
)

data class SanctuaryScreenSpec(
    val sceneLabel: String,
    val stageTitle: String,
    val progressPercent: Int,
    val daysVisitedLabel: String,
    val lotusContentDescription: String,
    val breathCueText: String?,
    val quietAllContentDescription: String,
    val animationsEnabled: Boolean,
    val palette: PaletteTokens,
    val typography: TypographyTokens
)

/**
 * Declarative UI specification builder for GlowPond's Jetpack Compose screen.
 */
object SanctuaryScreenSpecBuilder {

    fun paletteFor(theme: ColorPalette): PaletteTokens = when (theme) {
        ColorPalette.MIST -> PaletteTokens(
            backgroundHex = "#1C2B29",
            surfaceHex = "#253835",
            textPrimaryHex = "#E8F0EC",
            textSecondaryHex = "#B7C9C2",
            accentHex = "#A5CCBD",
            ringTrackHex = "#39524D"
        )
        ColorPalette.PAPER -> PaletteTokens(
            backgroundHex = "#F3EFE6",
            surfaceHex = "#E8E2D5",
            textPrimaryHex = "#243530",
            textSecondaryHex = "#4B615A",
            accentHex = "#3F7060",
            ringTrackHex = "#CFC7B6"
        )
        ColorPalette.CONTRAST -> PaletteTokens(
            backgroundHex = "#0E1514",
            surfaceHex = "#172422",
            textPrimaryHex = "#FFFFFF",
            textSecondaryHex = "#DCECE6",
            accentHex = "#B7EAD6",
            ringTrackHex = "#4A6661"
        )
    }

    fun typographyFor(density: TextDensity): TypographyTokens = when (density) {
        TextDensity.STANDARD -> TypographyTokens(
            bodySp = 16f,
            titleSp = 22f,
            lineHeightMultiplier = 1.45f,
            letterSpacingEm = 0.01f
        )
        TextDensity.SPACIOUS -> TypographyTokens(
            bodySp = 19f,
            titleSp = 26f,
            lineHeightMultiplier = 1.7f,
            letterSpacingEm = 0.04f
        )
    }

    fun build(
        state: SanctuaryUiState,
        breathElapsedSeconds: Double = 0.0
    ): SanctuaryScreenSpec {
        val lotus = state.lotus
        val progressPercent = (lotus.progress * 100.0).roundToInt().coerceIn(0, 100)
        val stageTitle = lotus.stage.title
        val daysVisitedLabel = "Days visited: ${lotus.daysVisited}"

        val intentionSegment = if (lotus.intention.isNotBlank()) " Intention: ${lotus.intention}." else ""
        val lotusDescription =
            "Lotus stage $stageTitle, ${lotus.wholeMinutesToday} of ${lotus.target} minutes today ($progressPercent percent).$intentionSegment"

        val breathCue = if (state.breathingActive) {
            val sample = BreathSnapshot.sample(breathElapsedSeconds, state.breathPace, state.breathingPaused)
            "${sample.label} · ${sample.remainingSeconds}s"
        } else {
            null
        }

        val quietDescription = if (state.soundsEnabled && !lotus.volumes.isQuiet) {
            "Quiet all sounds. Ambient audio is currently playing."
        } else {
            "Quiet all sounds. Audio is currently off."
        }

        return SanctuaryScreenSpec(
            sceneLabel = lotus.scene.label,
            stageTitle = stageTitle,
            progressPercent = progressPercent,
            daysVisitedLabel = daysVisitedLabel,
            lotusContentDescription = lotusDescription,
            breathCueText = breathCue,
            quietAllContentDescription = quietDescription,
            animationsEnabled = state.comfort.motion != MotionLevel.STILL,
            palette = paletteFor(state.comfort.theme),
            typography = typographyFor(state.comfort.text)
        )
    }
}
