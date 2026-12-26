package ritual

import (
	"sync"
	"testing"
)

func TestStoreLifecycleAndPulse(t *testing.T) {
	store := NewStore()
	session, err := store.StartSession("lotus-4-4-6", 0)
	if err != nil {
		t.Fatal(err)
	}
	if session.Status != StatusActive || session.Cycles != 4 || session.PlannedSeconds != 56 {
		t.Fatalf("unexpected session: %+v", session)
	}
	pulse := store.Pulse()
	if pulse.ActiveSessions != 1 || pulse.CompletedSessions != 0 {
		t.Fatalf("pulse after start: %+v", pulse)
	}
	done, err := store.CompleteSession(session.ID)
	if err != nil {
		t.Fatal(err)
	}
	if done.Status != StatusCompleted || done.MindfulSeconds != 56 || done.CompletedAt == nil {
		t.Fatalf("completed session: %+v", done)
	}
	again, err := store.CompleteSession(session.ID)
	if err != nil {
		t.Fatal(err)
	}
	if again.MindfulSeconds != 56 {
		t.Fatalf("idempotent complete changed mindful seconds: %+v", again)
	}
	pulse = store.Pulse()
	if pulse.ActiveSessions != 0 || pulse.CompletedSessions != 1 || pulse.TotalMindfulSeconds != 56 {
		t.Fatalf("pulse after complete: %+v", pulse)
	}
}

func TestStoreUnknownPresetAndSession(t *testing.T) {
	store := NewStore()
	if _, err := store.StartSession("missing", 1); err == nil {
		t.Fatal("expected unknown preset error")
	}
	if _, err := store.GetSession("nope"); err == nil {
		t.Fatal("expected missing session error")
	}
	if _, err := store.StartSession("lotus-4-4-6", 99); err == nil {
		t.Fatal("expected cycles validation error")
	}
}

func TestStoreConcurrentAccess(t *testing.T) {
	store := NewStore()
	const workers = 32
	var wg sync.WaitGroup
	ids := make(chan string, workers)
	for i := 0; i < workers; i++ {
		wg.Add(1)
		go func() {
			defer wg.Done()
			session, err := store.StartSession("box-4-4-4-4", 2)
			if err != nil {
				t.Errorf("start: %v", err)
				return
			}
			ids <- session.ID
			if _, err := store.GetSession(session.ID); err != nil {
				t.Errorf("get: %v", err)
			}
			_ = store.ListSessions()
			_ = store.Pulse()
		}()
	}
	wg.Wait()
	close(ids)
	for id := range ids {
		if _, err := store.CompleteSession(id); err != nil {
			t.Errorf("complete: %v", err)
		}
	}
	pulse := store.Pulse()
	if pulse.CompletedSessions != workers || pulse.ActiveSessions != 0 {
		t.Fatalf("concurrent pulse: %+v", pulse)
	}
	if pulse.TotalMindfulSeconds != workers*32 {
		t.Fatalf("mindful seconds = %d, want %d", pulse.TotalMindfulSeconds, workers*32)
	}
	if len(store.ListSessions()) != workers {
		t.Fatalf("listed %d sessions", len(store.ListSessions()))
	}
}
