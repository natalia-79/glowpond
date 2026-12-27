package com.glowpond.core

import java.time.DateTimeException
import java.time.Instant
import java.time.ZoneId
import java.time.ZoneOffset
import java.time.ZonedDateTime
import java.time.format.DateTimeFormatter
import java.time.temporal.ChronoUnit

/** Errors raised while evaluating a ritual schedule locally. */
sealed class RitualScheduleException(message: String) : IllegalArgumentException(message) {
    class InvalidTime(val value: String) : RitualScheduleException("time '$value' must use HH:MM")
    class UnknownTimezone(val value: String) : RitualScheduleException("unknown timezone '$value'")
    object UnpairedQuietHours : RitualScheduleException("quiet_hours_start and quiet_hours_end must be provided together")
    object NoWindowFound : RitualScheduleException("could not find the next ritual window")
}

/**
 * Local mirror of ritual-stream `POST /api/v1/schedules/evaluate`, so reminders
 * can be planned offline with the same quiet-hours rules.
 */
object RitualScheduleEvaluator {
    private data class Clock(val hour: Int, val minute: Int) {
        val minutes: Int get() = hour * 60 + minute
    }

    private val utcFormat: DateTimeFormatter = DateTimeFormatter.ofPattern("yyyy-MM-dd'T'HH:mm:ss'Z'")

    private fun parseClock(value: String): Clock {
        val text = value.trim()
        if (text.length != 5 || text[2] != ':' ||
            listOf(0, 1, 3, 4).any { text[it] !in '0'..'9' }
        ) {
            throw RitualScheduleException.InvalidTime(value)
        }
        val hour = text.substring(0, 2).toInt()
        val minute = text.substring(3, 5).toInt()
        if (hour > 23 || minute > 59) throw RitualScheduleException.InvalidTime(value)
        return Clock(hour, minute)
    }

    /** Start inclusive, end exclusive. Overnight windows wrap past midnight. Equal start and end disables quiet hours. */
    fun inQuietHours(localMinute: Int, start: Int, end: Int): Boolean {
        if (start == end) return false
        if (start < end) return localMinute in start until end
        return localMinute >= start || localMinute < end
    }

    private fun minuteOfDay(t: ZonedDateTime): Int = t.hour * 60 + t.minute

    private fun atClock(day: ZonedDateTime, clock: Clock, zone: ZoneId): ZonedDateTime =
        day.toLocalDate().atTime(clock.hour, clock.minute).atZone(zone)

    private fun quietEndAfter(candidate: ZonedDateTime, start: Clock, end: Clock, zone: ZoneId): ZonedDateTime {
        val local = candidate.withZoneSameInstant(zone)
        val endToday = atClock(local, end, zone)
        if (start.minutes < end.minutes) return endToday
        // Overnight window: if we are at or after the evening start, quiet ends tomorrow.
        return if (minuteOfDay(local) >= start.minutes) endToday.plusDays(1) else endToday
    }

    private fun effectiveNotifyInstant(candidate: ZonedDateTime, hasQuiet: Boolean, start: Clock, end: Clock, zone: ZoneId): ZonedDateTime {
        if (!hasQuiet) return candidate
        val local = candidate.withZoneSameInstant(zone)
        return if (inQuietHours(minuteOfDay(local), start.minutes, end.minutes)) {
            quietEndAfter(candidate, start, end, zone)
        } else {
            candidate
        }
    }

    internal fun formatUtc(t: ZonedDateTime): String =
        t.withZoneSameInstant(ZoneOffset.UTC).truncatedTo(ChronoUnit.SECONDS).format(utcFormat)

    /** Evaluates whether a ritual reminder should fire at [at]. */
    fun evaluate(
        at: Instant = Instant.now(),
        timezone: String = "UTC",
        quietHoursStart: String = "",
        quietHoursEnd: String = "",
        ritualTime: String = "",
        enabled: Boolean = true,
    ): ScheduleDecision {
        var tzName = timezone.trim()
        if (tzName.isEmpty()) tzName = "UTC"
        val zone = try {
            ZoneId.of(tzName)
        } catch (e: DateTimeException) {
            throw RitualScheduleException.UnknownTimezone(tzName)
        }
        val local = at.atZone(zone)

        val startText = quietHoursStart.trim()
        val endText = quietHoursEnd.trim()
        var hasQuiet = startText.isNotEmpty() || endText.isNotEmpty()
        var start = Clock(0, 0)
        var end = Clock(0, 0)
        if (hasQuiet) {
            if (startText.isEmpty() || endText.isEmpty()) throw RitualScheduleException.UnpairedQuietHours
            start = parseClock(startText)
            end = parseClock(endText)
            if (start.minutes == end.minutes) hasQuiet = false
        }

        val localMinute = minuteOfDay(local)
        val inQuiet = hasQuiet && inQuietHours(localMinute, start.minutes, end.minutes)

        val ritualText = ritualTime.trim()
        val hasRitual = ritualText.isNotEmpty()
        val ritual = if (hasRitual) parseClock(ritualText) else Clock(0, 0)

        var shouldNotify = false
        if (enabled && !inQuiet) {
            if (!hasRitual) {
                shouldNotify = true
            } else {
                var effective = ritual
                if (hasQuiet && inQuietHours(ritual.minutes, start.minutes, end.minutes)) {
                    effective = end
                }
                shouldNotify = localMinute == effective.minutes
            }
        }

        val next = nextWindow(local, zone, hasQuiet, start, end, hasRitual, ritual)
        return ScheduleDecision(
            shouldNotify = shouldNotify,
            inQuietHours = inQuiet,
            nextWindowUtc = formatUtc(next),
            localTime = "%02d:%02d".format(local.hour, local.minute),
            timezone = tzName,
            enabled = enabled,
        )
    }

    private fun nextWindow(
        local: ZonedDateTime,
        zone: ZoneId,
        hasQuiet: Boolean,
        start: Clock,
        end: Clock,
        hasRitual: Boolean,
        ritual: Clock,
    ): ZonedDateTime {
        if (!hasRitual) {
            if (hasQuiet && inQuietHours(minuteOfDay(local), start.minutes, end.minutes)) {
                return quietEndAfter(local, start, end, zone)
            }
            return local
        }
        // Compare against the start of the current local minute so a reminder
        // that falls in this minute is still treated as the current window.
        val minuteStart = local.truncatedTo(ChronoUnit.MINUTES)
        for (offset in 0 until 8) {
            val day = local.plusDays(offset.toLong())
            val candidate = atClock(day, ritual, zone)
            val eligible = effectiveNotifyInstant(candidate, hasQuiet, start, end, zone)
            if (!eligible.toInstant().isBefore(minuteStart.toInstant())) {
                return eligible
            }
        }
        throw RitualScheduleException.NoWindowFound
    }
}
