package ritual

import "testing"

func TestDefaultPresets(t *testing.T) {
	presets := DefaultPresets()
	if len(presets) != 4 {
		t.Fatalf("expected 4 presets, got %d", len(presets))
	}
	want := map[string][5]int{
		"lotus-4-4-6":     {4, 4, 6, 0, 4},
		"box-4-4-4-4":     {4, 4, 4, 4, 4},
		"evening-4-7-8":   {4, 7, 8, 0, 4},
		"soft-ripple-5-5": {5, 0, 5, 0, 6},
	}
	for _, p := range presets {
		if err := p.Validate(); err != nil {
			t.Errorf("%s: %v", p.Slug, err)
		}
		exp, ok := want[p.Slug]
		if !ok {
			t.Errorf("unexpected preset %s", p.Slug)
			continue
		}
		got := [5]int{p.InhaleSeconds, p.HoldSeconds, p.ExhaleSeconds, p.RestSeconds, p.Cycles}
		if got != exp {
			t.Errorf("%s cadence = %v, want %v", p.Slug, got, exp)
		}
		if p.CycleSeconds != p.InhaleSeconds+p.HoldSeconds+p.ExhaleSeconds+p.RestSeconds {
			t.Errorf("%s cycle seconds mismatch", p.Slug)
		}
		if p.TotalSeconds != p.CycleSeconds*p.Cycles {
			t.Errorf("%s total seconds mismatch", p.Slug)
		}
	}
}

func TestPhaseAtLotus(t *testing.T) {
	p, ok := LookupPreset("lotus-4-4-6")
	if !ok {
		t.Fatal("missing lotus preset")
	}
	cases := []struct {
		elapsed int
		phase   Phase
		cycle   int
	}{
		{0, PhaseInhale, 1},
		{3, PhaseInhale, 1},
		{4, PhaseHold, 1},
		{7, PhaseHold, 1},
		{8, PhaseExhale, 1},
		{13, PhaseExhale, 1},
		{14, PhaseInhale, 2},
	}
	for _, tc := range cases {
		got := p.PhaseAt(tc.elapsed, 4)
		if got.Phase != tc.phase || got.Cycle != tc.cycle || got.Complete {
			t.Errorf("elapsed %d: got phase=%s cycle=%d complete=%v", tc.elapsed, got.Phase, got.Cycle, got.Complete)
		}
	}
	done := p.PhaseAt(p.SessionDurationSeconds(4), 4)
	if !done.Complete {
		t.Fatalf("expected completion at end of session, got %+v", done)
	}
}

func TestPhaseAtSkipsZeroHold(t *testing.T) {
	p, ok := LookupPreset("soft-ripple-5-5")
	if !ok {
		t.Fatal("missing soft ripple preset")
	}
	if p.CycleDurationSeconds() != 10 {
		t.Fatalf("cycle = %d, want 10", p.CycleDurationSeconds())
	}
	if got := p.PhaseAt(4, 2); got.Phase != PhaseInhale {
		t.Errorf("elapsed 4 phase = %s", got.Phase)
	}
	if got := p.PhaseAt(5, 2); got.Phase != PhaseExhale {
		t.Errorf("elapsed 5 phase = %s, want exhale", got.Phase)
	}
	if got := p.PhaseAt(10, 2); got.Phase != PhaseInhale || got.Cycle != 2 {
		t.Errorf("elapsed 10 = %+v", got)
	}
}

func TestBoxBreathIncludesRest(t *testing.T) {
	p, _ := LookupPreset("box-4-4-4-4")
	if got := p.PhaseAt(12, 1); got.Phase != PhaseRest || got.PhaseRemainingSeconds != 4 {
		t.Errorf("rest phase = %+v", got)
	}
	if p.CycleDurationSeconds() != 16 {
		t.Errorf("box cycle = %d", p.CycleDurationSeconds())
	}
}

func TestPresetValidation(t *testing.T) {
	bad := Preset{Slug: "x", Name: "x", InhaleSeconds: 0, ExhaleSeconds: 4, Cycles: 1}
	if err := bad.Validate(); err == nil {
		t.Fatal("expected invalid inhale to fail")
	}
	bad = Preset{Slug: "", Name: "x", InhaleSeconds: 4, ExhaleSeconds: 4, Cycles: 1}
	if err := bad.Validate(); err == nil {
		t.Fatal("expected empty slug to fail")
	}
}
