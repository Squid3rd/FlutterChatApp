package api

import (
	"compress/gzip"
	"net/http"
	"strings"
	"sync"
)

// minGzipBytes is the smallest response worth compressing; below it gzip's overhead outweighs the gain.
const minGzipBytes = 1 << 10

// withSecurityHeaders sets headers that are safe for a JSON API: nothing here is ever rendered as a page.
func withSecurityHeaders(next http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		h := w.Header()
		h.Set("X-Content-Type-Options", "nosniff")
		h.Set("Referrer-Policy", "no-referrer")
		h.Set("X-Frame-Options", "DENY")
		h.Set("Content-Security-Policy", "default-src 'none'; frame-ancestors 'none'")
		if strings.HasPrefix(r.URL.Path, "/api/") {
			h.Set("Cache-Control", "no-store") // per-user data must not sit in shared or browser caches
		}
		next.ServeHTTP(w, r)
	})
}

var gzipWriters = sync.Pool{New: func() any { return gzip.NewWriter(nil) }}

// withGzip compresses JSON responses of at least minGzipBytes for clients that accept gzip.
// The socket is left alone: it hijacks the connection and needs the original ResponseWriter.
func withGzip(next http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Path == "/ws" {
			next.ServeHTTP(w, r)
			return
		}
		w.Header().Add("Vary", "Accept-Encoding")
		if !acceptsGzip(r.Header.Get("Accept-Encoding")) {
			next.ServeHTTP(w, r)
			return
		}
		gw := &gzipResponseWriter{ResponseWriter: w}
		defer gw.finish()
		next.ServeHTTP(gw, r)
	})
}

func acceptsGzip(header string) bool {
	for part := range strings.SplitSeq(header, ",") {
		name, params, _ := strings.Cut(strings.TrimSpace(part), ";")
		if strings.EqualFold(strings.TrimSpace(name), "gzip") && strings.ReplaceAll(params, " ", "") != "q=0" {
			return true
		}
	}
	return false
}

// gzipResponseWriter holds the first minGzipBytes back to decide whether compressing is worth it.
type gzipResponseWriter struct {
	http.ResponseWriter
	status  int
	pending []byte
	gz      *gzip.Writer
	decided bool // headers went out; from now on writes go to gz, or straight through when gz is nil
}

func (g *gzipResponseWriter) WriteHeader(status int) {
	if g.status == 0 {
		g.status = status
	}
}

func (g *gzipResponseWriter) Write(p []byte) (int, error) {
	if g.decided {
		if g.gz != nil {
			return g.gz.Write(p)
		}
		return g.ResponseWriter.Write(p)
	}
	g.pending = append(g.pending, p...)
	if len(g.pending) >= minGzipBytes {
		if err := g.decide(); err != nil {
			return 0, err
		}
	}
	return len(p), nil
}

// Unwrap lets http.ResponseController reach the connection underneath.
func (g *gzipResponseWriter) Unwrap() http.ResponseWriter { return g.ResponseWriter }

// decide sends the headers, compressing when the body is large JSON that isn't encoded already.
func (g *gzipResponseWriter) decide() error {
	g.decided = true
	h := g.Header()
	compress := len(g.pending) >= minGzipBytes &&
		strings.HasPrefix(h.Get("Content-Type"), "application/json") &&
		h.Get("Content-Encoding") == ""
	if compress {
		h.Set("Content-Encoding", "gzip")
		h.Del("Content-Length")
		g.gz = gzipWriters.Get().(*gzip.Writer)
		g.gz.Reset(g.ResponseWriter)
	}
	if g.status != 0 {
		g.ResponseWriter.WriteHeader(g.status)
	}
	body := g.pending
	g.pending = nil
	if g.gz != nil {
		_, err := g.gz.Write(body)
		return err
	}
	_, err := g.ResponseWriter.Write(body)
	return err
}

// finish flushes a small held-back body, or closes the gzip stream.
func (g *gzipResponseWriter) finish() {
	if !g.decided {
		if g.status == 0 && len(g.pending) == 0 {
			return // the handler wrote nothing; net/http sends its default 200
		}
		g.decide()
	}
	if g.gz != nil {
		g.gz.Close()
		g.gz.Reset(nil)
		gzipWriters.Put(g.gz)
		g.gz = nil
	}
}
