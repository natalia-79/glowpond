package main

import (
	"context"
	"errors"
	"fmt"
	"log"
	"net/http"
	"os"
	"os/signal"
	"strconv"
	"strings"
	"syscall"
	"time"

	"github.com/natalia-79/glowpond/services/ritual-stream/internal/ritual"
)

func envOr(key, fallback string) string {
	if value := strings.TrimSpace(os.Getenv(key)); value != "" {
		return value
	}
	return fallback
}

func parsePositiveInt(name, raw string) (int, error) {
	n, err := strconv.Atoi(raw)
	if err != nil || n <= 0 {
		return 0, fmt.Errorf("%s must be a positive integer", name)
	}
	return n, nil
}

func main() {
	if err := run(); err != nil {
		log.Fatal(err)
	}
}

func run() error {
	portRaw := envOr("PORT", "8091")
	port, err := parsePositiveInt("PORT", portRaw)
	if err != nil || port > 65535 {
		return fmt.Errorf("PORT must be an integer between 1 and 65535")
	}
	tickRaw := envOr("TICK_INTERVAL_MS", "1000")
	tickMS, err := parsePositiveInt("TICK_INTERVAL_MS", tickRaw)
	if err != nil {
		return err
	}

	store := ritual.NewStore()
	server := ritual.NewServer(store, time.Duration(tickMS)*time.Millisecond, envOr("CORS_ORIGIN", "*"))
	httpServer := &http.Server{
		Addr:              ":" + strconv.Itoa(port),
		Handler:           server.Handler(),
		ReadHeaderTimeout: 5 * time.Second,
		IdleTimeout:       60 * time.Second,
	}

	errCh := make(chan error, 1)
	go func() {
		log.Printf("ritual-stream listening on :%d", port)
		if err := httpServer.ListenAndServe(); err != nil && !errors.Is(err, http.ErrServerClosed) {
			errCh <- err
		}
		close(errCh)
	}()

	stop := make(chan os.Signal, 1)
	signal.Notify(stop, syscall.SIGINT, syscall.SIGTERM)

	select {
	case err := <-errCh:
		return err
	case sig := <-stop:
		log.Printf("received %s, shutting down", sig)
	}

	ctx, cancel := context.WithTimeout(context.Background(), 10*time.Second)
	defer cancel()
	if err := httpServer.Shutdown(ctx); err != nil {
		return err
	}
	return nil
}
