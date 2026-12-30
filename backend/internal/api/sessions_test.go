package api

import (
	"errors"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"

	"go.mongodb.org/mongo-driver/v2/bson"

	"github.com/flutterchatapp/backend/internal/auth"
	"github.com/flutterchatapp/backend/internal/realtime"
)

type testClock struct{ t time.Time }

func (c *testClock) now() time.Time { return c.t }

// newAuthServer has no store: the cache answers every token version lookup.
func newAuthServer(uid bson.ObjectID, version int) *Server {
	s := &Server{
		auth:     auth.New(strings.Repeat("s", 32)),
		hub:      realtime.NewHub(),
		versions: newVersionCache(time.Now),
		tickets:  auth.NewTickets(),

		ticketsByUser: newLimiter(ticketsPerWindow, ticketWindow),
	}
	s.versions.set(uid, version)
	return s
}

func callProtected(s *Server, token string) int {
	h := s.requireAuth(func(w http.ResponseWriter, _ *http.Request, _ bson.ObjectID) {
		w.WriteHeader(http.StatusNoContent)
	})
	rec := httptest.NewRecorder()
	req := httptest.NewRequest(http.MethodGet, "/api/me", nil)
	req.Header.Set("Authorization", "Bearer "+token)
	h.ServeHTTP(rec, req)
	return rec.Code
}

func TestRequireAuthChecksTokenVersion(t *testing.T) {
	uid := bson.NewObjectID()
	s := newAuthServer(uid, 2)
	current, _ := s.auth.Issue(uid.Hex(), 2)
	stale, _ := s.auth.Issue(uid.Hex(), 1)

	if got := callProtected(s, current); got != http.StatusNoContent {
		t.Errorf("token at the current version: status %d, want 204", got)
	}
	if got := callProtected(s, stale); got != http.StatusUnauthorized {
		t.Errorf("token at an older version: status %d, want 401", got)
	}
}

func TestRevokedRejectsOldTokensAtOnce(t *testing.T) {
	uid := bson.NewObjectID()
	s := newAuthServer(uid, 0)
	old, _ := s.auth.Issue(uid.Hex(), 0)

	s.revoked(uid, 1)

	if got := callProtected(s, old); got != http.StatusUnauthorized {
		t.Fatalf("token from before the bump: status %d, want 401", got)
	}
}

func TestTicketRedeemRechecksVersion(t *testing.T) {
	uid := bson.NewObjectID()
	s := newAuthServer(uid, 0)
	ticket, _ := s.tickets.Issue(auth.Identity{UserID: uid.Hex(), TokenVersion: 0})

	s.revoked(uid, 1) // logout-all between issuing and connecting

	if _, _, err := s.userFromTicket(t.Context(), ticket); !errors.Is(err, errUnauthorized) {
		t.Fatalf("ticket issued before logout-all: err = %v, want errUnauthorized", err)
	}
}

func TestAdmitRechecksVersionAfterRegistering(t *testing.T) {
	uid := bson.NewObjectID()
	s := newAuthServer(uid, 0)
	ticket, _ := s.tickets.Issue(auth.Identity{UserID: uid.Hex(), TokenVersion: 0})
	_, version, err := s.userFromTicket(t.Context(), ticket)
	if err != nil {
		t.Fatal(err)
	}

	s.revoked(uid, 1) // logout-all after redeeming, before the socket joins the hub

	conn := realtime.NewConn(uid.Hex())
	if _, err := s.admit(t.Context(), conn, uid, version); !errors.Is(err, errUnauthorized) {
		t.Fatalf("admit after a revoke: err = %v, want errUnauthorized", err)
	}
	if s.hub.Online(uid.Hex()) {
		t.Fatal("a revoked socket must not stay registered")
	}
}

func TestAdmitRegistersCurrentSession(t *testing.T) {
	uid := bson.NewObjectID()
	s := newAuthServer(uid, 3)
	first, err := s.admit(t.Context(), realtime.NewConn(uid.Hex()), uid, 3)
	if err != nil || !first || !s.hub.Online(uid.Hex()) {
		t.Fatalf("admit: first=%v err=%v online=%v", first, err, s.hub.Online(uid.Hex()))
	}
}

func TestWSTicketIssueIsRateLimited(t *testing.T) {
	uid := bson.NewObjectID()
	s := newAuthServer(uid, 0)
	s.ticketsByUser = newLimiter(1, time.Minute)
	issue := func() *httptest.ResponseRecorder {
		rec := httptest.NewRecorder()
		s.issueWSTicket(rec, httptest.NewRequest(http.MethodPost, "/api/ws/ticket", nil), uid)
		return rec
	}

	if rec := issue(); rec.Code != http.StatusOK {
		t.Fatalf("first ticket: status %d", rec.Code)
	}
	rec := issue()
	if rec.Code != http.StatusTooManyRequests || rec.Header().Get("Retry-After") != "60" {
		t.Fatalf("second ticket: status %d, Retry-After %q", rec.Code, rec.Header().Get("Retry-After"))
	}
	if !strings.Contains(rec.Body.String(), "reconnecting too often") {
		t.Fatalf("body %s: want the reconnect limit, not the open-ticket cap", rec.Body)
	}
}

func TestVersionCacheExpires(t *testing.T) {
	clock := &testClock{t: time.Now()}
	c := newVersionCache(clock.now)
	uid := bson.NewObjectID()
	c.set(uid, 4)

	clock.t = clock.t.Add(versionCacheTTL - time.Millisecond)
	if v, ok := c.get(uid); !ok || v != 4 {
		t.Fatalf("get inside TTL = %d, %v", v, ok)
	}
	clock.t = clock.t.Add(time.Millisecond)
	if _, ok := c.get(uid); ok {
		t.Fatal("entry must expire after the TTL")
	}
}

func TestVersionCacheNeverGoesBack(t *testing.T) {
	c := newVersionCache(time.Now)
	uid := bson.NewObjectID()
	c.set(uid, 5) // the bump
	c.set(uid, 4) // a request that read the version just before the bump
	if v, _ := c.get(uid); v != 5 {
		t.Fatalf("cached version = %d, want 5", v)
	}
}

func TestVersionCacheIsBounded(t *testing.T) {
	c := newVersionCache(time.Now)
	for range maxCachedVersion + 5 {
		c.set(bson.NewObjectID(), 0)
	}
	if n := len(c.entries); n != maxCachedVersion {
		t.Fatalf("entries = %d, want %d", n, maxCachedVersion)
	}
}
