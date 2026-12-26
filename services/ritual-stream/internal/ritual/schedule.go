package ritual

import (
	"errors"
	"fmt"
	"strings"
	"time"
	_ "time/tzdata"
)

// ErrInvalidSchedule is returned when a schedule evaluation request is invalid.
var ErrInvalidSchedule = errors.New("invalid ritual schedule")

// ScheduleQuery is the input to a quiet-hours and daily ritual evaluation.
type ScheduleQuery struct {
	At              time.Time
	Timezone        string
	QuietHoursStart string
	QuietHoursEnd   string
	RitualTime      string
	Enabled         bool
}

// ScheduleDecision describes whether a ritual reminder should fire.
type ScheduleDecision struct {
	ShouldNotify  bool   `json:"should_notify"`
	InQuietHours  bool   `json:"in_quiet_hours"`
	NextWindowUTC string `json:"next_window_utc"`
	LocalTime     string `json:"local_time"`
	Timezone      string `json:"timezone"`
	Enabled       bool   `json:"enabled"`
}

type clockMinute struct {
	hour   int
	minute int
}

func (c clockMinute) minutes() int {
	return c.hour*60 + c.minute
}

func (c clockMinute) String() string {
	return fmt.Sprintf("%02d:%02d", c.hour, c.minute)
}

func parseClock(value string) (clockMinute, error) {
	value = strings.TrimSpace(value)
	if len(value) != 5 || value[2] != ':' {
		return clockMinute{}, fmt.Errorf("%w: time %q must use HH:MM", ErrInvalidSchedule, value)
	}
	var hour, minute int
	if _, err := fmt.Sscanf(value, "%02d:%02d", &hour, &minute); err != nil {
		return clockMinute{}, fmt.Errorf("%w: time %q must use HH:MM", ErrInvalidSchedule, value)
	}
	if value[0] < '0' || value[0] > '9' || value[1] < '0' || value[1] > '9' || value[3] < '0' || value[3] > '9' || value[4] < '0' || value[4] > '9' {
		return clockMinute{}, fmt.Errorf("%w: time %q must use HH:MM", ErrInvalidSchedule, value)
	}
	if hour > 23 || minute > 59 {
		return clockMinute{}, fmt.Errorf("%w: time %q is outside 00:00-23:59", ErrInvalidSchedule, value)
	}
	return clockMinute{hour: hour, minute: minute}, nil
}

// InQuietHours reports whether localMinute falls inside the quiet window.
// The start is inclusive and the end is exclusive. A window whose start is
// later than its end crosses midnight, for example 22:00-07:00.
// Equal start and end means quiet hours are disabled.
func InQuietHours(localMinute, start, end int) bool {
	if start == end {
		return false
	}
	if start < end {
		return localMinute >= start && localMinute < end
	}
	return localMinute >= start || localMinute < end
}

func localClock(t time.Time) clockMinute {
	return clockMinute{hour: t.Hour(), minute: t.Minute()}
}

func atLocalClock(day time.Time, clock clockMinute, loc *time.Location) time.Time {
	return time.Date(day.Year(), day.Month(), day.Day(), clock.hour, clock.minute, 0, 0, loc)
}

func quietEndAfter(candidate time.Time, start, end clockMinute, loc *time.Location) time.Time {
	local := candidate.In(loc)
	minute := localClock(local).minutes()
	endToday := atLocalClock(local, end, loc)
	if start.minutes() < end.minutes() {
		return endToday
	}
	// Overnight window: if we are at or after the evening start, quiet ends tomorrow.
	if minute >= start.minutes() {
		return endToday.AddDate(0, 0, 1)
	}
	return endToday
}

func effectiveNotifyInstant(candidate time.Time, hasQuiet bool, start, end clockMinute, loc *time.Location) time.Time {
	if !hasQuiet {
		return candidate
	}
	local := candidate.In(loc)
	if InQuietHours(localClock(local).minutes(), start.minutes(), end.minutes()) {
		return quietEndAfter(candidate, start, end, loc)
	}
	return candidate
}

// EvaluateSchedule decides whether a ritual reminder should fire at the given instant.
func EvaluateSchedule(q ScheduleQuery) (ScheduleDecision, error) {
	tz := strings.TrimSpace(q.Timezone)
	if tz == "" {
		tz = "UTC"
	}
	loc, err := time.LoadLocation(tz)
	if err != nil {
		return ScheduleDecision{}, fmt.Errorf("%w: unknown timezone %q", ErrInvalidSchedule, tz)
	}

	at := q.At
	if at.IsZero() {
		at = time.Now()
	}
	local := at.In(loc)

	startText := strings.TrimSpace(q.QuietHoursStart)
	endText := strings.TrimSpace(q.QuietHoursEnd)
	hasQuiet := startText != "" || endText != ""
	var start, end clockMinute
	if hasQuiet {
		if startText == "" || endText == "" {
			return ScheduleDecision{}, fmt.Errorf("%w: quiet_hours_start and quiet_hours_end must be provided together", ErrInvalidSchedule)
		}
		start, err = parseClock(startText)
		if err != nil {
			return ScheduleDecision{}, err
		}
		end, err = parseClock(endText)
		if err != nil {
			return ScheduleDecision{}, err
		}
		if start.minutes() == end.minutes() {
			hasQuiet = false
		}
	}

	inQuiet := false
	if hasQuiet {
		inQuiet = InQuietHours(localClock(local).minutes(), start.minutes(), end.minutes())
	}

	ritualText := strings.TrimSpace(q.RitualTime)
	var ritual clockMinute
	hasRitual := ritualText != ""
	if hasRitual {
		ritual, err = parseClock(ritualText)
		if err != nil {
			return ScheduleDecision{}, err
		}
	}

	shouldNotify := false
	if q.Enabled && !inQuiet {
		if !hasRitual {
			shouldNotify = true
		} else {
			effective := ritual
			if hasQuiet && InQuietHours(ritual.minutes(), start.minutes(), end.minutes()) {
				effective = end
			}
			shouldNotify = localClock(local).minutes() == effective.minutes()
		}
	}

	next, err := nextWindow(at, local, loc, hasQuiet, start, end, hasRitual, ritual)
	if err != nil {
		return ScheduleDecision{}, err
	}

	return ScheduleDecision{
		ShouldNotify:  shouldNotify,
		InQuietHours:  inQuiet,
		NextWindowUTC: next.UTC().Format(time.RFC3339),
		LocalTime:     local.Format("15:04"),
		Timezone:      tz,
		Enabled:       q.Enabled,
	}, nil
}

func nextWindow(at, local time.Time, loc *time.Location, hasQuiet bool, start, end clockMinute, hasRitual bool, ritual clockMinute) (time.Time, error) {
	if !hasRitual {
		if hasQuiet && InQuietHours(localClock(local).minutes(), start.minutes(), end.minutes()) {
			return quietEndAfter(at, start, end, loc), nil
		}
		return at, nil
	}

	// Compare against the start of the current local minute so a reminder
	// that falls in this minute is still treated as the current window.
	minuteStart := time.Date(local.Year(), local.Month(), local.Day(), local.Hour(), local.Minute(), 0, 0, loc)
	for dayOffset := 0; dayOffset < 8; dayOffset++ {
		day := local.AddDate(0, 0, dayOffset)
		candidate := atLocalClock(day, ritual, loc)
		eligible := effectiveNotifyInstant(candidate, hasQuiet, start, end, loc)
		if !eligible.Before(minuteStart) {
			return eligible, nil
		}
	}
	return time.Time{}, fmt.Errorf("%w: could not find the next ritual window", ErrInvalidSchedule)
}
