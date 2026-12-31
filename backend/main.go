package main

import (
	"context"
	"errors"
	"log/slog"
	"net"
	"net/http"
	"os"
	"os/signal"
	"regexp"
	"strconv"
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

// envInt reads a whole number, falling back on a missing or malformed value (which is logged).
func envInt(key string, fallback int) int {
	v := os.Getenv(key)
	if v == "" {
		return fallback
	}
	n, err := strconv.Atoi(v)
	if err != nil {
		slog.Warn("ignoring malformed env var", "key", key, "value", v)
		return fallback
	}
	return n
}

// checkSecret rejects missing or short secrets: whoever knows the secret can log in as anyone,
// and every placeholder that has ever been in this repo is shorter than 32 characters.
func checkSecret(s string) error {
	if len(s) < 32 {
		return errors.New("JWT_SECRET must be at least 32 characters, e.g. from: openssl rand -hex 32")
	}
	return nil
}

var uriCredentials = regexp.MustCompile(`//.*@`)

// redactURI hides the user name and password of a Mongo URI, for logging.
func redactURI(uri string) string { return uriCredentials.ReplaceAllString(uri, "//***@") }

func main() {
	addr := ":" + env("PORT", "8088")
	mongoURI := env("MONGO_URI", "mongodb://localhost:27027")
	dbName := env("MONGO_DB", "chatapp")
	secret := os.Getenv("JWT_SECRET")
	if err := checkSecret(secret); err != nil {
		slog.Error("refusing to start", "err", err)
		os.Exit(1)
	}

	proxies, err := api.ParseTrustedProxies(os.Getenv("TRUSTED_PROXIES"))
	if err != nil { // guessing would put every client behind the proxy under one rate-limit key
		slog.Error("refusing to start", "err", err)
		os.Exit(1)
	}

	ctx, stop := signal.NotifyContext(context.Background(), os.Interrupt, syscall.SIGTERM)
	defer stop()

	st, err := store.New(ctx, mongoURI, dbName)
	if err != nil {
		slog.Error("connect mongo", "uri", redactURI(mongoURI), "err", err)
		os.Exit(1)
	}
	defer st.Close(context.Background())

	cfg := api.Config{RegistersPerHour: envInt("REGISTER_LIMIT_PER_HOUR", 0), TrustedProxies: proxies}
	srv := &http.Server{
		Addr:    addr,
		Handler: api.New(st, auth.New(secret), realtime.NewHub(), cfg).Routes(),
		// Against slowloris: a request must arrive, and its response leave, in bounded time.
		// /ws clears both deadlines for its own connection after the upgrade request.
		ReadHeaderTimeout: 10 * time.Second,
		ReadTimeout:       30 * time.Second,
		WriteTimeout:      30 * time.Second,
		IdleTimeout:       120 * time.Second,
		MaxHeaderBytes:    16 << 10,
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
