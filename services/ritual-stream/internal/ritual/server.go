package ritual

import (
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"strconv"
	"strings"
	"time"
)

// Server exposes the ritual stream HTTP API.
type Server struct {
	store        *Store
	tickInterval time.Duration
	corsOrigin   string
	now          func() time.Time
}

// NewServer builds an HTTP handler around an in-memory store.
func NewServer(store *Store, tickInterval time.Duration, corsOrigin string) *Server {
	if store == nil {
		store = NewStore()
	}
	if tickInterval <= 0 {
		tickInterval = time.Second
	}
	if strings.TrimSpace(corsOrigin) == "" {
		corsOrigin = "*"
	}
	return &Server{
		store:        store,
		tickInterval: tickInterval,
		corsOrigin:   corsOrigin,
		now:          func() time.Time { return time.Now().UTC() },
	}
}

// Handler returns the routed HTTP handler.
func (s *Server) Handler() http.Handler {
	mux := http.NewServeMux()
	mux.HandleFunc("GET /healthz", s.handleHealth)
	mux.HandleFunc("GET /api/v1/presets", s.handlePresets)
	mux.HandleFunc("GET /api/v1/pulse", s.handlePulse)
	mux.HandleFunc("GET /api/v1/sessions", s.handleListSessions)
	mux.HandleFunc("POST /api/v1/sessions", s.handleStartSession)
	mux.HandleFunc("GET /api/v1/sessions/{id}", s.handleGetSession)
	mux.HandleFunc("POST /api/v1/sessions/{id}/complete", s.handleCompleteSession)
	mux.HandleFunc("GET /api/v1/sessions/{id}/stream", s.handleStream)
	mux.HandleFunc("POST /api/v1/schedules/evaluate", s.handleEvaluateSchedule)
	mux.HandleFunc("OPTIONS /", s.handleOptions)
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		s.writeCORS(w)
		mux.ServeHTTP(w, r)
	})
}

func (s *Server) writeCORS(w http.ResponseWriter) {
	w.Header().Set("X-Content-Type-Options", "nosniff")
	w.Header().Set("Cache-Control", "no-store")
	w.Header().Set("Access-Control-Allow-Origin", s.corsOrigin)
	w.Header().Set("Access-Control-Allow-Methods", "GET, POST, PUT, OPTIONS")
	w.Header().Set("Access-Control-Allow-Headers", "Content-Type, If-None-Match")
}

func (s *Server) handleOptions(w http.ResponseWriter, r *http.Request) {
	w.WriteHeader(http.StatusNoContent)
}

type errorBody struct {
	Error string `json:"error"`
}

func writeJSON(w http.ResponseWriter, status int, payload any) {
	w.Header().Set("Content-Type", "application/json; charset=utf-8")
	w.WriteHeader(status)
	_ = json.NewEncoder(w).Encode(payload)
}

func writeError(w http.ResponseWriter, status int, message string) {
	writeJSON(w, status, errorBody{Error: message})
}

func (s *Server) handleHealth(w http.ResponseWriter, r *http.Request) {
	writeJSON(w, http.StatusOK, map[string]string{
		"status":  "ok",
		"service": "ritual-stream",
	})
}

func (s *Server) handlePresets(w http.ResponseWriter, r *http.Request) {
	writeJSON(w, http.StatusOK, map[string]any{
		"presets": DefaultPresets(),
	})
}

func (s *Server) handlePulse(w http.ResponseWriter, r *http.Request) {
	writeJSON(w, http.StatusOK, s.store.Pulse())
}

func (s *Server) handleListSessions(w http.ResponseWriter, r *http.Request) {
	writeJSON(w, http.StatusOK, map[string]any{
		"sessions": s.store.ListSessions(),
	})
}

type startSessionRequest struct {
	Preset string `json:"preset"`
	Cycles *int   `json:"cycles"`
}

func decodeJSON(r *http.Request, dst any) error {
	defer r.Body.Close()
	dec := json.NewDecoder(io.LimitReader(r.Body, 1<<20))
	dec.DisallowUnknownFields()
	if err := dec.Decode(dst); err != nil {
		return err
	}
	if err := dec.Decode(&struct{}{}); err != io.EOF {
		return errors.New("request body must contain a single JSON object")
	}
	return nil
}

func (s *Server) handleStartSession(w http.ResponseWriter, r *http.Request) {
	var req startSessionRequest
	if err := decodeJSON(r, &req); err != nil {
		writeError(w, http.StatusBadRequest, "invalid JSON body")
		return
	}
	if strings.TrimSpace(req.Preset) == "" {
		writeError(w, http.StatusBadRequest, "preset is required")
		return
	}
	cycles := 0
	if req.Cycles != nil {
		cycles = *req.Cycles
		if cycles < 1 || cycles > 30 {
			writeError(w, http.StatusBadRequest, "cycles must be between 1 and 30")
			return
		}
	}
	session, err := s.store.StartSession(req.Preset, cycles)
	if err != nil {
		if errors.Is(err, ErrInvalidSession) && strings.Contains(err.Error(), "unknown preset") {
			writeError(w, http.StatusNotFound, err.Error())
			return
		}
		writeError(w, http.StatusBadRequest, err.Error())
		return
	}
	writeJSON(w, http.StatusCreated, session)
}

func (s *Server) handleGetSession(w http.ResponseWriter, r *http.Request) {
	session, err := s.store.GetSession(r.PathValue("id"))
	if err != nil {
		writeError(w, http.StatusNotFound, "session not found")
		return
	}
	writeJSON(w, http.StatusOK, session)
}

func (s *Server) handleCompleteSession(w http.ResponseWriter, r *http.Request) {
	session, err := s.store.CompleteSession(r.PathValue("id"))
	if err != nil {
		writeError(w, http.StatusNotFound, "session not found")
		return
	}
	writeJSON(w, http.StatusOK, session)
}

type evaluateRequest struct {
	At              string `json:"at"`
	Timezone        string `json:"timezone"`
	QuietHoursStart string `json:"quiet_hours_start"`
	QuietHoursEnd   string `json:"quiet_hours_end"`
	RitualTime      string `json:"ritual_time"`
	Enabled         *bool  `json:"enabled"`
}

func (s *Server) handleEvaluateSchedule(w http.ResponseWriter, r *http.Request) {
	var req evaluateRequest
	if err := decodeJSON(r, &req); err != nil {
		writeError(w, http.StatusBadRequest, "invalid JSON body")
		return
	}
	query := ScheduleQuery{
		Timezone:        req.Timezone,
		QuietHoursStart: req.QuietHoursStart,
		QuietHoursEnd:   req.QuietHoursEnd,
		RitualTime:      req.RitualTime,
		Enabled:         true,
	}
	if req.Enabled != nil {
		query.Enabled = *req.Enabled
	}
	if strings.TrimSpace(req.At) != "" {
		at, err := time.Parse(time.RFC3339, req.At)
		if err != nil {
			writeError(w, http.StatusBadRequest, "at must be an RFC3339 timestamp")
			return
		}
		query.At = at
	} else {
		query.At = s.now()
	}
	decision, err := EvaluateSchedule(query)
	if err != nil {
		writeError(w, http.StatusBadRequest, err.Error())
		return
	}
	writeJSON(w, http.StatusOK, decision)
}

type phaseEvent struct {
	SessionID string `json:"session_id"`
	Preset    string `json:"preset"`
	PhaseWindow
}

func (s *Server) handleStream(w http.ResponseWriter, r *http.Request) {
	session, err := s.store.GetSession(r.PathValue("id"))
	if err != nil {
		writeError(w, http.StatusNotFound, "session not found")
		return
	}
	preset, ok := LookupPreset(session.Preset)
	if !ok {
		writeError(w, http.StatusInternalServerError, "session preset is unavailable")
		return
	}

	maxEvents := 0
	if raw := strings.TrimSpace(r.URL.Query().Get("max_events")); raw != "" {
		n, err := strconv.Atoi(raw)
		if err != nil || n < 1 || n > 10000 {
			writeError(w, http.StatusBadRequest, "max_events must be an integer between 1 and 10000")
			return
		}
		maxEvents = n
	}

	flusher, ok := w.(http.Flusher)
	if !ok {
		writeError(w, http.StatusInternalServerError, "streaming is not supported")
		return
	}

	w.Header().Set("Content-Type", "text/event-stream")
	w.Header().Set("Cache-Control", "no-cache")
	w.Header().Set("Connection", "keep-alive")
	w.Header().Set("X-Accel-Buffering", "no")
	w.WriteHeader(http.StatusOK)
	flusher.Flush()

	tick := s.tickInterval
	if raw := strings.TrimSpace(r.URL.Query().Get("tick_ms")); raw != "" {
		n, err := strconv.Atoi(raw)
		if err == nil && n >= 1 && n <= 60000 {
			tick = time.Duration(n) * time.Millisecond
		}
	}

	started := session.StartedAt
	emit := func(name string, payload any) bool {
		data, err := json.Marshal(payload)
		if err != nil {
			return false
		}
		if _, err := fmt.Fprintf(w, "event: %s\ndata: %s\n\n", name, data); err != nil {
			return false
		}
		flusher.Flush()
		return true
	}

	phaseEvents := 0
	sendSnapshot := func() (done bool, ok bool) {
		current, err := s.store.GetSession(session.ID)
		if err != nil {
			return true, false
		}
		elapsed := int(s.now().Sub(started).Seconds())
		if elapsed < 0 {
			elapsed = 0
		}
		window := preset.PhaseAt(elapsed, current.Cycles)
		if current.Status == StatusCompleted || window.Complete {
			if current.Status != StatusCompleted {
				completed, err := s.store.CompleteSession(current.ID)
				if err == nil {
					current = completed
				}
			}
			payload := map[string]any{
				"session_id":      current.ID,
				"preset":          current.Preset,
				"status":          current.Status,
				"mindful_seconds": current.MindfulSeconds,
				"cycles":          current.Cycles,
			}
			return true, emit("complete", payload)
		}
		phaseEvents++
		payload := phaseEvent{
			SessionID:   current.ID,
			Preset:      current.Preset,
			PhaseWindow: window,
		}
		if !emit("phase", payload) {
			return true, false
		}
		if maxEvents > 0 && phaseEvents >= maxEvents {
			return true, true
		}
		return false, true
	}

	done, ok := sendSnapshot()
	if done || !ok {
		return
	}

	ticker := time.NewTicker(tick)
	defer ticker.Stop()
	for {
		select {
		case <-r.Context().Done():
			return
		case <-ticker.C:
			done, ok := sendSnapshot()
			if done || !ok {
				return
			}
		}
	}
}
