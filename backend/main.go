package main

import (
	"context"
	"errors"
	"log/slog"
	"net"
	"net/http"
	"os"
	"os/signal"
	"syscall"
	"time"

	"github.com/flutterchatapp/backend/internal/api"
	"github.com/flutterchatapp/backend/internal/auth"
	"github.com/flutterchatapp/backend/internal/realtime"
	"github.com/flutterchatapp/backend/internal/store"
)

func env(key, fallback string) string {
	if v := os.Getenv(key); v != "" {
		return v
	}
	return fallback
}

// checkSecret rejects missing or short secrets: whoever knows the secret can log in as anyone,
// and every placeholder that has ever been in this repo is shorter than 32 characters.
func checkSecret(s string) error {
	if len(s) < 32 {
		return errors.New("JWT_SECRET must be at least 32 characters, e.g. from: openssl rand -hex 32")
	}
	return nil
}

func main() {
	addr := ":" + env("PORT", "8088")
	mongoURI := env("MONGO_URI", "mongodb://localhost:27027")
	dbName := env("MONGO_DB", "chatapp")
	secret := os.Getenv("JWT_SECRET")
	if err := checkSecret(secret); err != nil {
		slog.Error("refusing to start", "err", err)
		os.Exit(1)
	}

	ctx, stop := signal.NotifyContext(context.Background(), os.Interrupt, syscall.SIGTERM)
	defer stop()

	st, err := store.New(ctx, mongoURI, dbName)
	if err != nil {
		slog.Error("connect mongo", "uri", mongoURI, "err", err)
		os.Exit(1)
	}
	defer st.Close(context.Background())

	srv := &http.Server{
		Addr:              addr,
		Handler:           api.New(st, auth.New(secret), realtime.NewHub()).Routes(),
		ReadHeaderTimeout: 10 * time.Second,
		BaseContext:       func(net.Listener) context.Context { return ctx },
	}

	go func() {
		<-ctx.Done()
		shutdownCtx, cancel := context.WithTimeout(context.Background(), 10*time.Second)
		defer cancel()
		srv.Shutdown(shutdownCtx)
	}()

	slog.Info("chat backend listening", "addr", addr, "db", dbName)
	if err := srv.ListenAndServe(); err != nil && !errors.Is(err, http.ErrServerClosed) {
		slog.Error("server", "err", err)
		os.Exit(1)
	}
}
