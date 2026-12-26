package ritual

import (
	"testing"
	"time"
)

func mustEval(t *testing.T, q ScheduleQuery) ScheduleDecision {
	t.Helper()
	got, err := EvaluateSchedule(q)
	if err != nil {
		t.Fatalf("evaluate: %v", err)
	}
	return got
}

func TestOvernightQuietHours(t *testing.T) {
	// 2026-12-26 03:00 UTC is inside 22:00-07:00.
	at := time.Date(2026, 12, 26, 3, 0, 0, 0, time.UTC)
	got := mustEval(t, ScheduleQuery{
		At: at, Timezone: "UTC",
		QuietHoursStart: "22:00", QuietHoursEnd: "07:00",
		RitualTime: "08:00", Enabled: true,
	})
	if !got.InQuietHours {
		t.Fatalf("expected quiet hours, got %+v", got)
	}
	if got.ShouldNotify {
		t.Fatalf("should not notify during quiet hours: %+v", got)
	}
	if got.NextWindowUTC != "2026-12-26T08:00:00Z" {
		t.Fatalf("next window = %s", got.NextWindowUTC)
	}
}

func TestQuietHoursBoundaries(t *testing.T) {
	start := time.Date(2026, 12, 26, 22, 0, 0, 0, time.UTC)
	got := mustEval(t, ScheduleQuery{
		At: start, Timezone: "UTC",
		QuietHoursStart: "22:00", QuietHoursEnd: "07:00",
		Enabled: true,
	})
	if !got.InQuietHours {
		t.Fatal("22:00 should be inside overnight quiet hours")
	}
	if got.NextWindowUTC != "2026-12-27T07:00:00Z" {
		t.Fatalf("next window from 22:00 = %s", got.NextWindowUTC)
	}

	end := time.Date(2026, 12, 26, 7, 0, 0, 0, time.UTC)
	got = mustEval(t, ScheduleQuery{
		At: end, Timezone: "UTC",
		QuietHoursStart: "22:00", QuietHoursEnd: "07:00",
		Enabled: true,
	})
	if got.InQuietHours {
		t.Fatal("07:00 should be outside quiet hours")
	}
	if !got.ShouldNotify {
		t.Fatal("expected notify at quiet-hours end when no ritual time is set")
	}
}

func TestRitualInsideQuietHoursDefersToQuietEnd(t *testing.T) {
	at := time.Date(2026, 12, 26, 23, 30, 0, 0, time.UTC)
	got := mustEval(t, ScheduleQuery{
		At: at, Timezone: "UTC",
		QuietHoursStart: "22:00", QuietHoursEnd: "07:00",
		RitualTime: "23:00", Enabled: true,
	})
	if got.ShouldNotify || !got.InQuietHours {
		t.Fatalf("late ritual should stay quiet: %+v", got)
	}
	if got.NextWindowUTC != "2026-12-27T07:00:00Z" {
		t.Fatalf("deferred window = %s", got.NextWindowUTC)
	}

	morning := time.Date(2026, 12, 27, 7, 0, 0, 0, time.UTC)
	got = mustEval(t, ScheduleQuery{
		At: morning, Timezone: "UTC",
		QuietHoursStart: "22:00", QuietHoursEnd: "07:00",
		RitualTime: "23:00", Enabled: true,
	})
	if !got.ShouldNotify || got.InQuietHours {
		t.Fatalf("deferred ritual should notify at quiet end: %+v", got)
	}
}

func TestTimezoneEvaluation(t *testing.T) {
	// 2026-12-26 02:00 UTC is 2026-12-25 22:00 in America/Port_of_Spain (UTC-4).
	at := time.Date(2026, 12, 26, 2, 0, 0, 0, time.UTC)
	got := mustEval(t, ScheduleQuery{
		At: at, Timezone: "America/Port_of_Spain",
		QuietHoursStart: "22:00", QuietHoursEnd: "07:00",
		RitualTime: "22:00", Enabled: true,
	})
	if got.LocalTime != "22:00" {
		t.Fatalf("local time = %s", got.LocalTime)
	}
	if !got.InQuietHours || got.ShouldNotify {
		t.Fatalf("22:00 local should be quiet: %+v", got)
	}
}

func TestRitualMinuteNotifies(t *testing.T) {
	at := time.Date(2026, 12, 26, 8, 0, 30, 0, time.UTC)
	got := mustEval(t, ScheduleQuery{
		At: at, Timezone: "UTC",
		QuietHoursStart: "22:00", QuietHoursEnd: "07:00",
		RitualTime: "08:00", Enabled: true,
	})
	if !got.ShouldNotify || got.InQuietHours {
		t.Fatalf("expected notify at ritual minute: %+v", got)
	}
	if got.NextWindowUTC != "2026-12-26T08:00:00Z" {
		t.Fatalf("current ritual minute should be the next window, got %s", got.NextWindowUTC)
	}

	later := time.Date(2026, 12, 26, 8, 1, 0, 0, time.UTC)
	got = mustEval(t, ScheduleQuery{
		At: later, Timezone: "UTC",
		QuietHoursStart: "22:00", QuietHoursEnd: "07:00",
		RitualTime: "08:00", Enabled: true,
	})
	if got.ShouldNotify {
		t.Fatal("should not notify after the ritual minute")
	}
	if got.NextWindowUTC != "2026-12-27T08:00:00Z" {
		t.Fatalf("next day window = %s", got.NextWindowUTC)
	}
}

func TestDisabledSchedule(t *testing.T) {
	at := time.Date(2026, 12, 26, 8, 0, 0, 0, time.UTC)
	got := mustEval(t, ScheduleQuery{
		At: at, Timezone: "UTC", RitualTime: "08:00", Enabled: false,
	})
	if got.ShouldNotify {
		t.Fatal("disabled schedule should not notify")
	}
}

func TestSameDayQuietHours(t *testing.T) {
	at := time.Date(2026, 12, 26, 14, 0, 0, 0, time.UTC)
	got := mustEval(t, ScheduleQuery{
		At: at, Timezone: "UTC",
		QuietHoursStart: "13:00", QuietHoursEnd: "15:00",
		RitualTime: "14:00", Enabled: true,
	})
	if !got.InQuietHours || got.ShouldNotify {
		t.Fatalf("afternoon quiet hours: %+v", got)
	}
	if got.NextWindowUTC != "2026-12-26T15:00:00Z" {
		t.Fatalf("same-day quiet end = %s", got.NextWindowUTC)
	}
}

func TestInvalidScheduleInputs(t *testing.T) {
	_, err := EvaluateSchedule(ScheduleQuery{Timezone: "Not/AZone", Enabled: true})
	if err == nil {
		t.Fatal("expected unknown timezone error")
	}
	_, err = EvaluateSchedule(ScheduleQuery{Timezone: "UTC", QuietHoursStart: "22:00", Enabled: true})
	if err == nil {
		t.Fatal("expected unpaired quiet hours error")
	}
	_, err = EvaluateSchedule(ScheduleQuery{Timezone: "UTC", RitualTime: "25:00", Enabled: true})
	if err == nil {
		t.Fatal("expected invalid ritual time error")
	}
}
