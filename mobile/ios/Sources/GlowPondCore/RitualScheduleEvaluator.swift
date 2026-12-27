import Foundation

public enum RitualScheduleError: Error, Equatable, Sendable {
    case invalidTime(String)
    case unknownTimezone(String)
    case unpairedQuietHours
    case noWindowFound
}

/// Local mirror of ritual-stream `POST /api/v1/schedules/evaluate`, so reminders
/// can be planned offline with the same quiet-hours rules.
public enum RitualScheduleEvaluator {
    struct Clock: Equatable {
        let hour: Int
        let minute: Int
        var minutes: Int { hour * 60 + minute }
    }

    static func parseClock(_ value: String) throws -> Clock {
        let text = value.trimmingCharacters(in: .whitespaces)
        let chars = Array(text)
        guard chars.count == 5, chars[2] == ":",
              [chars[0], chars[1], chars[3], chars[4]].allSatisfy({ $0.isASCII && $0.isNumber }),
              let hour = Int(String(chars[0...1])), let minute = Int(String(chars[3...4])) else {
            throw RitualScheduleError.invalidTime(value)
        }
        guard hour <= 23, minute <= 59 else {
            throw RitualScheduleError.invalidTime(value)
        }
        return Clock(hour: hour, minute: minute)
    }

    /// Start inclusive, end exclusive. Overnight windows wrap past midnight.
    /// Equal start and end disables quiet hours.
    public static func inQuietHours(localMinute: Int, start: Int, end: Int) -> Bool {
        if start == end { return false }
        if start < end { return localMinute >= start && localMinute < end }
        return localMinute >= start || localMinute < end
    }

    private static func calendar(_ tz: TimeZone) -> Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = tz
        return cal
    }

    private static func minuteOfDay(_ date: Date, _ cal: Calendar) -> Int {
        let c = cal.dateComponents([.hour, .minute], from: date)
        return (c.hour ?? 0) * 60 + (c.minute ?? 0)
    }

    private static func atClock(_ day: Date, _ clock: Clock, _ cal: Calendar) -> Date {
        let d = cal.dateComponents([.year, .month, .day], from: day)
        var c = DateComponents()
        c.year = d.year
        c.month = d.month
        c.day = d.day
        c.hour = clock.hour
        c.minute = clock.minute
        c.second = 0
        return cal.date(from: c) ?? day
    }

    private static func quietEndAfter(_ candidate: Date, start: Clock, end: Clock, cal: Calendar) -> Date {
        let minute = minuteOfDay(candidate, cal)
        let endToday = atClock(candidate, end, cal)
        if start.minutes < end.minutes { return endToday }
        if minute >= start.minutes {
            return cal.date(byAdding: .day, value: 1, to: endToday) ?? endToday
        }
        return endToday
    }

    private static func effectiveNotifyInstant(_ candidate: Date, hasQuiet: Bool, start: Clock, end: Clock, cal: Calendar) -> Date {
        guard hasQuiet else { return candidate }
        if inQuietHours(localMinute: minuteOfDay(candidate, cal), start: start.minutes, end: end.minutes) {
            return quietEndAfter(candidate, start: start, end: end, cal: cal)
        }
        return candidate
    }

    static func formatUTC(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "yyyy-MM-dd'T'HH:mm:ss'Z'"
        return formatter.string(from: date)
    }

    /// Evaluates whether a ritual reminder should fire at `at`.
    public static func evaluate(
        at: Date = Date(),
        timezone: String = "UTC",
        quietHoursStart: String = "",
        quietHoursEnd: String = "",
        ritualTime: String = "",
        enabled: Bool = true
    ) throws -> ScheduleDecision {
        var tzName = timezone.trimmingCharacters(in: .whitespaces)
        if tzName.isEmpty { tzName = "UTC" }
        guard let tz = TimeZone(identifier: tzName) else {
            throw RitualScheduleError.unknownTimezone(tzName)
        }
        let cal = calendar(tz)

        let startText = quietHoursStart.trimmingCharacters(in: .whitespaces)
        let endText = quietHoursEnd.trimmingCharacters(in: .whitespaces)
        var hasQuiet = !startText.isEmpty || !endText.isEmpty
        var start = Clock(hour: 0, minute: 0)
        var end = Clock(hour: 0, minute: 0)
        if hasQuiet {
            guard !startText.isEmpty, !endText.isEmpty else {
                throw RitualScheduleError.unpairedQuietHours
            }
            start = try parseClock(startText)
            end = try parseClock(endText)
            if start.minutes == end.minutes { hasQuiet = false }
        }

        let localMinute = minuteOfDay(at, cal)
        let inQuiet = hasQuiet && inQuietHours(localMinute: localMinute, start: start.minutes, end: end.minutes)

        let ritualText = ritualTime.trimmingCharacters(in: .whitespaces)
        let hasRitual = !ritualText.isEmpty
        var ritual = Clock(hour: 0, minute: 0)
        if hasRitual {
            ritual = try parseClock(ritualText)
        }

        var shouldNotify = false
        if enabled && !inQuiet {
            if !hasRitual {
                shouldNotify = true
            } else {
                var effective = ritual
                if hasQuiet && inQuietHours(localMinute: ritual.minutes, start: start.minutes, end: end.minutes) {
                    effective = end
                }
                shouldNotify = localMinute == effective.minutes
            }
        }

        let next = try nextWindow(at: at, cal: cal, hasQuiet: hasQuiet, start: start, end: end, hasRitual: hasRitual, ritual: ritual)
        let comps = cal.dateComponents([.hour, .minute], from: at)
        return ScheduleDecision(
            shouldNotify: shouldNotify,
            inQuietHours: inQuiet,
            nextWindowUtc: formatUTC(next),
            localTime: String(format: "%02d:%02d", comps.hour ?? 0, comps.minute ?? 0),
            timezone: tzName,
            enabled: enabled
        )
    }

    private static func nextWindow(
        at: Date,
        cal: Calendar,
        hasQuiet: Bool,
        start: Clock,
        end: Clock,
        hasRitual: Bool,
        ritual: Clock
    ) throws -> Date {
        if !hasRitual {
            if hasQuiet && inQuietHours(localMinute: minuteOfDay(at, cal), start: start.minutes, end: end.minutes) {
                return quietEndAfter(at, start: start, end: end, cal: cal)
            }
            return at
        }
        let minuteStart = cal.dateInterval(of: .minute, for: at)?.start ?? at
        for offset in 0..<8 {
            guard let day = cal.date(byAdding: .day, value: offset, to: at) else { continue }
            let candidate = atClock(day, ritual, cal)
            let eligible = effectiveNotifyInstant(candidate, hasQuiet: hasQuiet, start: start, end: end, cal: cal)
            if eligible >= minuteStart {
                return eligible
            }
        }
        throw RitualScheduleError.noWindowFound
    }
}
