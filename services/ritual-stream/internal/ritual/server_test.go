package ritual

import (
	"bufio"
	"bytes"
	"context"
	"encoding/json"
	"io"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"
)

func newTestServer() (*Server, *Store) {
	store := NewStore()
	return NewServer(store, 15*time.Millisecond, "*"), store
}

func doJSON(t *testing.T, handler http.Handler, method, path string, body any) *httptest.ResponseRecorder {
	t.Helper()
	var reader io.Reader
	if body != nil {
		raw, err := json.Marshal(body)
		if err != nil {
			t.Fatal(err)
		}
		reader = bytes.NewReader(raw)
	}
	req := httptest.NewRequest(method, path, reader)
	if body != nil {
		req.Header.Set("Content-Type", "application/json")
	}
	rec := httptest.NewRecorder()
	handler.ServeHTTP(rec, req)
	return rec
}

func TestHealthAndPresets(t *testing.T) {
	srv, _ := newTestServer()
	h := srv.Handler()
	rec := doJSON(t, h, http.MethodGet, "/healthz", nil)
	if rec.Code != http.StatusOK {
		t.Fatalf("health status %d", rec.Code)
	}
	if rec.Header().Get("Access-Control-Allow-Origin") != "*" {
		t.Fatal("missing CORS origin")
	}
	rec = doJSON(t, h, http.MethodGet, "/api/v1/presets", nil)
	if rec.Code != http.StatusOK {
		t.Fatalf("presets status %d", rec.Code)
	}
	var payload struct {
		Presets []Preset `json:"presets"`
	}
	if err := json.Unmarshal(rec.Body.Bytes(), &payload); err != nil {
		t.Fatal(err)
	}
	if len(payload.Presets) != 4 {
		t.Fatalf("presets = %d", len(payload.Presets))
	}
}

func TestSessionHTTPFlow(t *testing.T) {
	srv, _ := newTestServer()
	h := srv.Handler()

	rec := doJSON(t, h, http.MethodPost, "/api/v1/sessions", map[string]any{"preset": "evening-4-7-8", "cycles": 2})
	if rec.Code != http.StatusCreated {
		t.Fatalf("start status %d body %s", rec.Code, rec.Body.String())
	}
	var session Session
	if err := json.Unmarshal(rec.Body.Bytes(), &session); err != nil {
		t.Fatal(err)
	}
	if session.ID == "" || session.Cycles != 2 || session.PlannedSeconds != 38 {
		t.Fatalf("started session %+v", session)
	}

	rec = doJSON(t, h, http.MethodGet, "/api/v1/sessions/"+session.ID, nil)
	if rec.Code != http.StatusOK {
		t.Fatalf("get status %d", rec.Code)
	}
	rec = doJSON(t, h, http.MethodGet, "/api/v1/sessions", nil)
	if rec.Code != http.StatusOK || !strings.Contains(rec.Body.String(), session.ID) {
		t.Fatalf("list status %d body %s", rec.Code, rec.Body.String())
	}
	rec = doJSON(t, h, http.MethodPost, "/api/v1/sessions/"+session.ID+"/complete", nil)
	if rec.Code != http.StatusOK {
		t.Fatalf("complete status %d body %s", rec.Code, rec.Body.String())
	}
	rec = doJSON(t, h, http.MethodGet, "/api/v1/pulse", nil)
	if rec.Code != http.StatusOK {
		t.Fatalf("pulse status %d", rec.Code)
	}
	var pulse Pulse
	if err := json.Unmarshal(rec.Body.Bytes(), &pulse); err != nil {
		t.Fatal(err)
	}
	if pulse.CompletedSessions != 1 || pulse.TotalMindfulSeconds != 38 {
		t.Fatalf("pulse %+v", pulse)
	}
}

func TestSessionHTTPErrors(t *testing.T) {
	srv, _ := newTestServer()
	h := srv.Handler()

	rec := doJSON(t, h, http.MethodPost, "/api/v1/sessions", map[string]any{})
	if rec.Code != http.StatusBadRequest {
		t.Fatalf("missing preset status %d", rec.Code)
	}
	rec = doJSON(t, h, http.MethodPost, "/api/v1/sessions", map[string]any{"preset": "nope"})
	if rec.Code != http.StatusNotFound {
		t.Fatalf("unknown preset status %d body %s", rec.Code, rec.Body.String())
	}
	rec = doJSON(t, h, http.MethodPost, "/api/v1/sessions", map[string]any{"preset": "lotus-4-4-6", "cycles": 0})
	if rec.Code != http.StatusBadRequest {
		t.Fatalf("bad cycles status %d", rec.Code)
	}
	req := httptest.NewRequest(http.MethodPost, "/api/v1/sessions", strings.NewReader("{"))
	rec = httptest.NewRecorder()
	h.ServeHTTP(rec, req)
	if rec.Code != http.StatusBadRequest {
		t.Fatalf("invalid json status %d", rec.Code)
	}
	rec = doJSON(t, h, http.MethodGet, "/api/v1/sessions/missing", nil)
	if rec.Code != http.StatusNotFound {
		t.Fatalf("missing session status %d", rec.Code)
	}
	rec = doJSON(t, h, http.MethodPost, "/api/v1/sessions/missing/complete", nil)
	if rec.Code != http.StatusNotFound {
		t.Fatalf("missing complete status %d", rec.Code)
	}
	rec = doJSON(t, h, http.MethodGet, "/api/v1/sessions/missing/stream", nil)
	if rec.Code != http.StatusNotFound {
		t.Fatalf("missing stream status %d", rec.Code)
	}
}

func TestScheduleEvaluateHTTP(t *testing.T) {
	srv, _ := newTestServer()
	h := srv.Handler()
	rec := doJSON(t, h, http.MethodPost, "/api/v1/schedules/evaluate", map[string]any{
		"at":                "2026-12-26T03:00:00Z",
		"timezone":          "UTC",
		"quiet_hours_start": "22:00",
		"quiet_hours_end":   "07:00",
		"ritual_time":       "08:00",
	})
	if rec.Code != http.StatusOK {
		t.Fatalf("evaluate status %d body %s", rec.Code, rec.Body.String())
	}
	var decision ScheduleDecision
	if err := json.Unmarshal(rec.Body.Bytes(), &decision); err != nil {
		t.Fatal(err)
	}
	if !decision.InQuietHours || decision.ShouldNotify || decision.NextWindowUTC != "2026-12-26T08:00:00Z" {
		t.Fatalf("decision %+v", decision)
	}

	rec = doJSON(t, h, http.MethodPost, "/api/v1/schedules/evaluate", map[string]any{
		"at":       "not-a-time",
		"timezone": "UTC",
	})
	if rec.Code != http.StatusBadRequest {
		t.Fatalf("bad timestamp status %d", rec.Code)
	}
	rec = doJSON(t, h, http.MethodPost, "/api/v1/schedules/evaluate", map[string]any{
		"timezone": "Nowhere/Missing",
	})
	if rec.Code != http.StatusBadRequest {
		t.Fatalf("bad timezone status %d", rec.Code)
	}
}

func TestOptionsCORS(t *testing.T) {
	srv, _ := newTestServer()
	rec := doJSON(t, srv.Handler(), http.MethodOptions, "/api/v1/sessions", nil)
	if rec.Code != http.StatusNoContent {
		t.Fatalf("options status %d", rec.Code)
	}
	if rec.Header().Get("Access-Control-Allow-Methods") == "" {
		t.Fatal("missing allow methods")
	}
}

func TestSSEStreamMaxEvents(t *testing.T) {
	srv, store := newTestServer()
	session, err := store.StartSession("lotus-4-4-6", 1)
	if err != nil {
		t.Fatal(err)
	}
	ts := httptest.NewServer(srv.Handler())
	defer ts.Close()

	ctx, cancel := context.WithTimeout(context.Background(), 3*time.Second)
	defer cancel()
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, ts.URL+"/api/v1/sessions/"+session.ID+"/stream?max_events=2", nil)
	if err != nil {
		t.Fatal(err)
	}
	resp, err := http.DefaultClient.Do(req)
	if err != nil {
		t.Fatal(err)
	}
	defer resp.Body.Close()
	if resp.StatusCode != http.StatusOK {
		t.Fatalf("stream status %d", resp.StatusCode)
	}
	if !strings.HasPrefix(resp.Header.Get("Content-Type"), "text/event-stream") {
		t.Fatalf("content type %s", resp.Header.Get("Content-Type"))
	}
	body, err := io.ReadAll(resp.Body)
	if err != nil {
		t.Fatal(err)
	}
	text := string(body)
	if strings.Count(text, "event: phase") != 2 {
		t.Fatalf("expected 2 phase events, body:\n%s", text)
	}
	if !strings.Contains(text, "\"phase\":\"inhale\"") {
		t.Fatalf("expected inhale phase, body:\n%s", text)
	}
	stored, err := store.GetSession(session.ID)
	if err != nil {
		t.Fatal(err)
	}
	if stored.Status != StatusActive {
		t.Fatalf("early stream close should leave session active, got %s", stored.Status)
	}
}

func TestSSEStreamCompletes(t *testing.T) {
	srv, store := newTestServer()
	session, err := store.StartSession("soft-ripple-5-5", 1)
	if err != nil {
		t.Fatal(err)
	}
	// Move the start time back so the cadence is already finished.
	store.mu.Lock()
	store.sessions[session.ID].StartedAt = time.Now().UTC().Add(-time.Hour)
	store.mu.Unlock()

	ts := httptest.NewServer(srv.Handler())
	defer ts.Close()
	ctx, cancel := context.WithTimeout(context.Background(), 3*time.Second)
	defer cancel()
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, ts.URL+"/api/v1/sessions/"+session.ID+"/stream", nil)
	if err != nil {
		t.Fatal(err)
	}
	resp, err := http.DefaultClient.Do(req)
	if err != nil {
		t.Fatal(err)
	}
	defer resp.Body.Close()
	body, err := io.ReadAll(resp.Body)
	if err != nil {
		t.Fatal(err)
	}
	if !strings.Contains(string(body), "event: complete") {
		t.Fatalf("expected complete event, body:\n%s", body)
	}
	stored, err := store.GetSession(session.ID)
	if err != nil {
		t.Fatal(err)
	}
	if stored.Status != StatusCompleted {
		t.Fatalf("stream completion status %s", stored.Status)
	}
}

func TestSSEStreamClientCancel(t *testing.T) {
	srv, store := newTestServer()
	session, err := store.StartSession("lotus-4-4-6", 4)
	if err != nil {
		t.Fatal(err)
	}
	ts := httptest.NewServer(srv.Handler())
	defer ts.Close()

	ctx, cancel := context.WithCancel(context.Background())
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, ts.URL+"/api/v1/sessions/"+session.ID+"/stream", nil)
	if err != nil {
		t.Fatal(err)
	}
	resp, err := http.DefaultClient.Do(req)
	if err != nil {
		t.Fatal(err)
	}
	defer resp.Body.Close()
	reader := bufio.NewReader(resp.Body)
	line, err := reader.ReadString('\n')
	if err != nil {
		t.Fatal(err)
	}
	if !strings.HasPrefix(line, "event: phase") {
		t.Fatalf("first line %q", line)
	}
	cancel()
	done := make(chan struct{})
	go func() {
		_, _ = io.Copy(io.Discard, reader)
		close(done)
	}()
	select {
	case <-done:
	case <-time.After(2 * time.Second):
		t.Fatal("stream did not end after client cancellation")
	}
}

func TestSSEInvalidMaxEvents(t *testing.T) {
	srv, store := newTestServer()
	session, err := store.StartSession("lotus-4-4-6", 1)
	if err != nil {
		t.Fatal(err)
	}
	rec := doJSON(t, srv.Handler(), http.MethodGet, "/api/v1/sessions/"+session.ID+"/stream?max_events=0", nil)
	if rec.Code != http.StatusBadRequest {
		t.Fatalf("max_events status %d", rec.Code)
	}
}
