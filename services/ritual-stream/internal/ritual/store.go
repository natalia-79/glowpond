package ritual

import (
	"crypto/rand"
	"encoding/hex"
	"errors"
	"fmt"
	"sync"
	"time"
)

const (
	StatusActive    = "active"
	StatusCompleted = "completed"
)

// ErrSessionNotFound is returned when a session id is unknown.
var ErrSessionNotFound = errors.New("session not found")

// ErrInvalidSession is returned when a session cannot be started.
var ErrInvalidSession = errors.New("invalid ritual session")

// Session is one started or completed breath ritual.
type Session struct {
	ID             string     `json:"id"`
	Preset         string     `json:"preset"`
	Status         string     `json:"status"`
	Cycles         int        `json:"cycles"`
	CycleSeconds   int        `json:"cycle_seconds"`
	PlannedSeconds int        `json:"planned_seconds"`
	MindfulSeconds int        `json:"mindful_seconds"`
	StartedAt      time.Time  `json:"started_at"`
	CompletedAt    *time.Time `json:"completed_at,omitempty"`
}

// Pulse is the aggregate sanctuary breath activity.
type Pulse struct {
	ActiveSessions      int     `json:"active_sessions"`
	CompletedSessions   int     `json:"completed_sessions"`
	TotalMindfulMinutes float64 `json:"total_mindful_minutes"`
	TotalMindfulSeconds int     `json:"total_mindful_seconds"`
	GeneratedAt         string  `json:"generated_at"`
}

// Store keeps ritual sessions in memory.
type Store struct {
	mu       sync.RWMutex
	sessions map[string]*Session
	order    []string
	now      func() time.Time
}

// NewStore creates an empty thread-safe session store.
func NewStore() *Store {
	return &Store{
		sessions: make(map[string]*Session),
		now:      func() time.Time { return time.Now().UTC() },
	}
}

func newSessionID() (string, error) {
	var buf [8]byte
	if _, err := rand.Read(buf[:]); err != nil {
		return "", err
	}
	return hex.EncodeToString(buf[:]), nil
}

func cloneSession(s *Session) Session {
	out := *s
	if s.CompletedAt != nil {
		t := *s.CompletedAt
		out.CompletedAt = &t
	}
	return out
}

// StartSession records a new active breath session for a known preset.
func (s *Store) StartSession(presetSlug string, cycles int) (Session, error) {
	preset, ok := LookupPreset(presetSlug)
	if !ok {
		return Session{}, fmt.Errorf("%w: unknown preset %q", ErrInvalidSession, presetSlug)
	}
	if cycles == 0 {
		cycles = preset.Cycles
	}
	if cycles < 1 || cycles > 30 {
		return Session{}, fmt.Errorf("%w: cycles must be between 1 and 30", ErrInvalidSession)
	}
	id, err := newSessionID()
	if err != nil {
		return Session{}, err
	}
	session := &Session{
		ID:             id,
		Preset:         preset.Slug,
		Status:         StatusActive,
		Cycles:         cycles,
		CycleSeconds:   preset.CycleDurationSeconds(),
		PlannedSeconds: preset.SessionDurationSeconds(cycles),
		StartedAt:      s.now(),
	}

	s.mu.Lock()
	defer s.mu.Unlock()
	s.sessions[id] = session
	s.order = append(s.order, id)
	return cloneSession(session), nil
}

// GetSession returns a copy of the session with the given id.
func (s *Store) GetSession(id string) (Session, error) {
	s.mu.RLock()
	defer s.mu.RUnlock()
	session, ok := s.sessions[id]
	if !ok {
		return Session{}, ErrSessionNotFound
	}
	return cloneSession(session), nil
}

// ListSessions returns sessions newest first.
func (s *Store) ListSessions() []Session {
	s.mu.RLock()
	defer s.mu.RUnlock()
	out := make([]Session, 0, len(s.order))
	for i := len(s.order) - 1; i >= 0; i-- {
		out = append(out, cloneSession(s.sessions[s.order[i]]))
	}
	return out
}

// CompleteSession marks a session completed. Completing an already completed
// session is idempotent and returns the stored session.
func (s *Store) CompleteSession(id string) (Session, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	session, ok := s.sessions[id]
	if !ok {
		return Session{}, ErrSessionNotFound
	}
	if session.Status != StatusCompleted {
		now := s.now()
		session.Status = StatusCompleted
		session.CompletedAt = &now
		session.MindfulSeconds = session.PlannedSeconds
	}
	return cloneSession(session), nil
}

// Pulse returns aggregate active, completed, and mindful-minute totals.
func (s *Store) Pulse() Pulse {
	s.mu.RLock()
	defer s.mu.RUnlock()
	pulse := Pulse{GeneratedAt: s.now().Format(time.RFC3339)}
	for _, session := range s.sessions {
		switch session.Status {
		case StatusActive:
			pulse.ActiveSessions++
		case StatusCompleted:
			pulse.CompletedSessions++
			pulse.TotalMindfulSeconds += session.MindfulSeconds
		}
	}
	pulse.TotalMindfulMinutes = float64(pulse.TotalMindfulSeconds) / 60.0
	return pulse
}
