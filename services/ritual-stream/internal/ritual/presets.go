package ritual

import (
	"errors"
	"fmt"
	"strings"
)

// Phase is one step of a breath cadence.
type Phase string

const (
	PhaseInhale Phase = "inhale"
	PhaseHold   Phase = "hold"
	PhaseExhale Phase = "exhale"
	PhaseRest   Phase = "rest"
)

// Preset describes a calm breath cadence and its default cycle count.
type Preset struct {
	Slug          string `json:"slug"`
	Name          string `json:"name"`
	InhaleSeconds int    `json:"inhale_seconds"`
	HoldSeconds   int    `json:"hold_seconds"`
	ExhaleSeconds int    `json:"exhale_seconds"`
	RestSeconds   int    `json:"rest_seconds"`
	Cycles        int    `json:"cycles"`
	Description   string `json:"description"`
	Default       bool   `json:"default"`
	CycleSeconds  int    `json:"cycle_seconds"`
	TotalSeconds  int    `json:"total_seconds"`
}

// PhaseWindow is the cadence phase at a given elapsed second.
type PhaseWindow struct {
	Phase                 Phase `json:"phase"`
	Cycle                 int   `json:"cycle"`
	Cycles                int   `json:"cycles"`
	PhaseElapsedSeconds   int   `json:"phase_elapsed_seconds"`
	PhaseRemainingSeconds int   `json:"phase_remaining_seconds"`
	PhaseDurationSeconds  int   `json:"phase_duration_seconds"`
	ElapsedSeconds        int   `json:"elapsed_seconds"`
	Complete              bool  `json:"complete"`
}

var defaultPresets = []Preset{
	{
		Slug: "lotus-4-4-6", Name: "Lotus Breath",
		InhaleSeconds: 4, HoldSeconds: 4, ExhaleSeconds: 6, RestSeconds: 0,
		Cycles: 4, Description: "Breathe in for 4, hold gently for 4, and breathe out slowly for 6.",
		Default: true,
	},
	{
		Slug: "box-4-4-4-4", Name: "Box Breath",
		InhaleSeconds: 4, HoldSeconds: 4, ExhaleSeconds: 4, RestSeconds: 4,
		Cycles: 4, Description: "Even box cadence: inhale, hold, exhale, and rest for 4 seconds each.",
	},
	{
		Slug: "evening-4-7-8", Name: "Evening Unwind",
		InhaleSeconds: 4, HoldSeconds: 7, ExhaleSeconds: 8, RestSeconds: 0,
		Cycles: 4, Description: "A slower evening rhythm: inhale for 4, hold for 7, exhale for 8.",
	},
	{
		Slug: "soft-ripple-5-5", Name: "Soft Ripple",
		InhaleSeconds: 5, HoldSeconds: 0, ExhaleSeconds: 5, RestSeconds: 0,
		Cycles: 6, Description: "Equal inhale and exhale of 5 seconds, like a slow ripple across the pond.",
	},
}

// ErrInvalidPreset is returned when a breath preset fails validation.
var ErrInvalidPreset = errors.New("invalid breath preset")

// Validate checks cadence bounds used by the sanctuary breath presets.
func (p Preset) Validate() error {
	if strings.TrimSpace(p.Slug) == "" {
		return fmt.Errorf("%w: slug is required", ErrInvalidPreset)
	}
	if strings.TrimSpace(p.Name) == "" {
		return fmt.Errorf("%w: name is required", ErrInvalidPreset)
	}
	if p.InhaleSeconds < 1 || p.InhaleSeconds > 30 {
		return fmt.Errorf("%w: inhale_seconds must be between 1 and 30", ErrInvalidPreset)
	}
	if p.ExhaleSeconds < 1 || p.ExhaleSeconds > 30 {
		return fmt.Errorf("%w: exhale_seconds must be between 1 and 30", ErrInvalidPreset)
	}
	if p.HoldSeconds < 0 || p.HoldSeconds > 30 {
		return fmt.Errorf("%w: hold_seconds must be between 0 and 30", ErrInvalidPreset)
	}
	if p.RestSeconds < 0 || p.RestSeconds > 30 {
		return fmt.Errorf("%w: rest_seconds must be between 0 and 30", ErrInvalidPreset)
	}
	if p.Cycles < 1 || p.Cycles > 30 {
		return fmt.Errorf("%w: cycles must be between 1 and 30", ErrInvalidPreset)
	}
	return nil
}

// CycleDurationSeconds is the length of one inhale/hold/exhale/rest cycle.
func (p Preset) CycleDurationSeconds() int {
	return p.InhaleSeconds + p.HoldSeconds + p.ExhaleSeconds + p.RestSeconds
}

// SessionDurationSeconds is the full cadence length for the given cycle count.
func (p Preset) SessionDurationSeconds(cycles int) int {
	if cycles <= 0 {
		cycles = p.Cycles
	}
	return p.CycleDurationSeconds() * cycles
}

func (p Preset) withDurations() Preset {
	p.CycleSeconds = p.CycleDurationSeconds()
	p.TotalSeconds = p.SessionDurationSeconds(p.Cycles)
	return p
}

// DefaultPresets returns the built-in calm breath presets.
func DefaultPresets() []Preset {
	out := make([]Preset, len(defaultPresets))
	for i, p := range defaultPresets {
		out[i] = p.withDurations()
	}
	return out
}

// LookupPreset finds a built-in preset by slug.
func LookupPreset(slug string) (Preset, bool) {
	slug = strings.TrimSpace(slug)
	for _, p := range defaultPresets {
		if p.Slug == slug {
			return p.withDurations(), true
		}
	}
	return Preset{}, false
}

type phaseSpan struct {
	phase    Phase
	duration int
}

func (p Preset) spans() []phaseSpan {
	raw := []phaseSpan{
		{PhaseInhale, p.InhaleSeconds},
		{PhaseHold, p.HoldSeconds},
		{PhaseExhale, p.ExhaleSeconds},
		{PhaseRest, p.RestSeconds},
	}
	out := make([]phaseSpan, 0, 4)
	for _, span := range raw {
		if span.duration > 0 {
			out = append(out, span)
		}
	}
	return out
}

// PhaseAt returns the breath phase at elapsedSeconds from the start of the session.
// Zero-length hold or rest phases are skipped. When elapsedSeconds reaches the
// planned duration, Complete is true and Phase is empty.
func (p Preset) PhaseAt(elapsedSeconds, cycles int) PhaseWindow {
	if cycles <= 0 {
		cycles = p.Cycles
	}
	if elapsedSeconds < 0 {
		elapsedSeconds = 0
	}
	total := p.SessionDurationSeconds(cycles)
	if elapsedSeconds >= total {
		return PhaseWindow{
			Cycle:          cycles,
			Cycles:         cycles,
			ElapsedSeconds: elapsedSeconds,
			Complete:       true,
		}
	}
	cycleLen := p.CycleDurationSeconds()
	cycleIndex := elapsedSeconds / cycleLen
	offset := elapsedSeconds % cycleLen
	for _, span := range p.spans() {
		if offset < span.duration {
			return PhaseWindow{
				Phase:                 span.phase,
				Cycle:                 cycleIndex + 1,
				Cycles:                cycles,
				PhaseElapsedSeconds:   offset,
				PhaseRemainingSeconds: span.duration - offset,
				PhaseDurationSeconds:  span.duration,
				ElapsedSeconds:        elapsedSeconds,
			}
		}
		offset -= span.duration
	}
	return PhaseWindow{
		Cycle:          cycleIndex + 1,
		Cycles:         cycles,
		ElapsedSeconds: elapsedSeconds,
		Complete:       true,
	}
}
