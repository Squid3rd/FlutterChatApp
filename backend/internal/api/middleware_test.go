package api

import (
	"compress/gzip"
	"context"
	"io"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"

	"github.com/coder/websocket"
)

func serveGzip(t *testing.T, path, acceptEncoding string, h http.HandlerFunc) *http.Response {
	t.Helper()
	req := httptest.NewRequest(http.MethodGet, path, nil)
	if acceptEncoding != "" {
		req.Header.Set("Accept-Encoding", acceptEncoding)
	}
	rec := httptest.NewRecorder()
	withGzip(h).ServeHTTP(rec, req)
	return rec.Result()
}

func jsonOfSize(n int) http.HandlerFunc {
	return func(w http.ResponseWriter, _ *http.Request) {
		writeJSON(w, http.StatusCreated, map[string]string{"x": strings.Repeat("a", n)})
	}
}

func TestGzipCompressesLargeJSON(t *testing.T) {
	res := serveGzip(t, "/api/conversations", "br, gzip", jsonOfSize(4*minGzipBytes))
	if res.Header.Get("Content-Encoding") != "gzip" || res.StatusCode != http.StatusCreated {
		t.Fatalf("encoding=%q status=%d", res.Header.Get("Content-Encoding"), res.StatusCode)
	}
	zr, err := gzip.NewReader(res.Body)
	if err != nil {
		t.Fatal(err)
	}
	body, err := io.ReadAll(zr)
	if err != nil || !strings.Contains(string(body), strings.Repeat("a", 4*minGzipBytes)) {
		t.Fatalf("body did not round-trip: %v", err)
	}
}

func TestGzipLeavesSmallOrUnwantedResponsesAlone(t *testing.T) {
	for name, res := range map[string]*http.Response{
		"small body":          serveGzip(t, "/api/me", "gzip", jsonOfSize(10)),
		"client without gzip": serveGzip(t, "/api/me", "", jsonOfSize(4*minGzipBytes)),
		"gzip refused":        serveGzip(t, "/api/me", "gzip;q=0", jsonOfSize(4*minGzipBytes)),
		"not JSON": serveGzip(t, "/healthz", "gzip", func(w http.ResponseWriter, _ *http.Request) {
			w.Header().Set("Content-Type", "text/plain")
			w.Write([]byte(strings.Repeat("o", 4*minGzipBytes)))
		}),
	} {
		if res.Header.Get("Content-Encoding") != "" {
			t.Errorf("%s: must not be compressed", name)
		}
		if b, _ := io.ReadAll(res.Body); len(b) == 0 {
			t.Errorf("%s: body lost", name)
		}
	}
}

func TestGzipKeepsStatusOfEmptyResponses(t *testing.T) {
	res := serveGzip(t, "/api/x", "gzip", func(w http.ResponseWriter, _ *http.Request) {
		w.WriteHeader(http.StatusNoContent)
	})
	if res.StatusCode != http.StatusNoContent {
		t.Fatalf("status = %d, want 204", res.StatusCode)
	}
}

func TestSecurityHeaders(t *testing.T) {
	rec := httptest.NewRecorder()
	withSecurityHeaders(http.NotFoundHandler()).ServeHTTP(rec, httptest.NewRequest(http.MethodGet, "/api/me", nil))
	for k, want := range map[string]string{
		"X-Content-Type-Options": "nosniff",
		"X-Frame-Options":        "DENY",
		"Referrer-Policy":        "no-referrer",
		"Cache-Control":          "no-store",
	} {
		if got := rec.Header().Get(k); got != want {
			t.Errorf("%s = %q, want %q", k, got, want)
		}
	}
	if !strings.Contains(rec.Header().Get("Content-Security-Policy"), "frame-ancestors 'none'") {
		t.Error("CSP must forbid framing")
	}
}

// A socket must outlive the server's WriteTimeout, which is meant for plain requests.
func TestSocketOutlivesServerWriteTimeout(t *testing.T) {
	const timeout = 100 * time.Millisecond
	srv := httptest.NewUnstartedServer(withGzip(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		clearDeadlines(w)
		ws, err := websocket.Accept(w, r, nil)
		if err != nil {
			return
		}
		defer ws.CloseNow()
		time.Sleep(3 * timeout) // past both deadlines set for the upgrade request
		ws.Write(r.Context(), websocket.MessageText, []byte("still here"))
		ws.Read(r.Context()) // wait for the client to hang up
	})))
	srv.Config.ReadTimeout, srv.Config.WriteTimeout = timeout, timeout
	srv.Start()
	defer srv.Close()

	ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
	defer cancel()
	ws, _, err := websocket.Dial(ctx, "ws"+strings.TrimPrefix(srv.URL, "http")+"/ws", nil)
	if err != nil {
		t.Fatal(err)
	}
	defer ws.CloseNow()
	_, msg, err := ws.Read(ctx)
	if err != nil || string(msg) != "still here" {
		t.Fatalf("socket died at the server timeout: %v", err)
	}
}
