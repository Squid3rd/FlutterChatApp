package api

import (
	"context"
	"errors"
	"net/http"
	"strings"
	"sync"
	"time"

	"go.mongodb.org/mongo-driver/v2/bson"

	"github.com/flutterchatapp/backend/internal/auth"
	"github.com/flutterchatapp/backend/internal/realtime"
	"github.com/flutterchatapp/backend/internal/store"
)

const (
	// versionCacheTTL bounds how long another process could accept a revoked token. This process
	// updates its own entry on every bump, so here revocation is immediate.
	versionCacheTTL  = 10 * time.Second
	maxCachedVersion = 10_000
)

// errUnauthorized means the credential is bad (401), as opposed to a store failure (500).
var errUnauthorized = errors.New("unauthorized")

// requireAuth admits requests whose bearer token is signed, unexpired and at the user's current
// token version, and passes the user id on.
func (s *Server) requireAuth(h authedHandler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		token, ok := strings.CutPrefix(r.Header.Get("Authorization"), "Bearer ")
		if !ok {
			writeError(w, http.StatusUnauthorized, "missing token")
			return
		}
		uid, err := s.authenticate(r.Context(), token)
		if errors.Is(err, errUnauthorized) {
			writeError(w, http.StatusUnauthorized, "invalid or expired token")
			return
		}
		if err != nil {
			s.internal(w, err) // not a 401: the client would sign out over a database hiccup
			return
		}
		h(w, r, uid)
	})
}

func (s *Server) authenticate(ctx context.Context, token string) (bson.ObjectID, error) {
	id, err := s.auth.Verify(token)
	if err != nil {
		return bson.ObjectID{}, errUnauthorized
	}
	return s.checkIdentity(ctx, id)
}

// checkIdentity rejects identities whose token version was bumped since (or whose user is gone).
func (s *Server) checkIdentity(ctx context.Context, id auth.Identity) (bson.ObjectID, error) {
	uid, err := bson.ObjectIDFromHex(id.UserID)
	if err != nil {
		return bson.ObjectID{}, errUnauthorized
	}
	current, err := s.tokenVersion(ctx, uid)
	if errors.Is(err, store.ErrNotFound) {
		return bson.ObjectID{}, errUnauthorized
	}
	if err != nil {
		return bson.ObjectID{}, err
	}
	if id.TokenVersion != current {
		return bson.ObjectID{}, errUnauthorized
	}
	return uid, nil
}

func (s *Server) tokenVersion(ctx context.Context, uid bson.ObjectID) (int, error) {
	if v, ok := s.versions.get(uid); ok {
		return v, nil
	}
	v, err := s.store.TokenVersion(ctx, uid)
	if err != nil {
		return 0, err
	}
	s.versions.set(uid, v)
	return v, nil
}

// revoked records a bumped version and closes the user's live sockets, which were admitted with
// tokens that are now stale. Their clients reconnect, which needs a valid token again.
func (s *Server) revoked(uid bson.ObjectID, version int) {
	s.versions.set(uid, version)
	s.hub.Revoke(uid.Hex())
}

// logoutAll revokes every token of the caller, this one included.
func (s *Server) logoutAll(w http.ResponseWriter, r *http.Request, uid bson.ObjectID) {
	v, err := s.store.BumpTokenVersion(r.Context(), uid)
	if errors.Is(err, store.ErrNotFound) {
		writeError(w, http.StatusUnauthorized, "user no longer exists")
		return
	}
	if err != nil {
		s.internal(w, err)
		return
	}
	s.revoked(uid, v)
	w.WriteHeader(http.StatusNoContent)
}

// issueWSTicket trades the bearer token for a one-time ticket, so the long-lived token never
// appears in the /ws URL.
func (s *Server) issueWSTicket(w http.ResponseWriter, r *http.Request, uid bson.ObjectID) {
	if wait := s.ticketsByUser.wait(uid.Hex()); wait > 0 {
		writeRateLimited(w, wait, "reconnecting too often, try again shortly")
		return
	}
	v, err := s.tokenVersion(r.Context(), uid) // requireAuth just checked it, so this is a cache hit
	if err != nil {
		s.internal(w, err)
		return
	}
	ticket, err := s.tickets.Issue(auth.Identity{UserID: uid.Hex(), TokenVersion: v})
	if errors.Is(err, auth.ErrTooManyTickets) {
		writeRateLimited(w, auth.TicketTTL, err.Error())
		return
	}
	if err != nil {
		s.internal(w, err)
		return
	}
	writeJSON(w, http.StatusOK, wsTicketResponse{Ticket: ticket, ExpiresIn: int(auth.TicketTTL / time.Second)})
}

// userFromTicket redeems a /ws ticket and returns the user and the token version it was issued at.
// The version is checked again, in case of a logout-all between issuing and redeeming.
func (s *Server) userFromTicket(ctx context.Context, ticket string) (bson.ObjectID, int, error) {
	id, err := s.tickets.Redeem(ticket)
	if err != nil {
		return bson.ObjectID{}, 0, errUnauthorized
	}
	uid, err := s.checkIdentity(ctx, id)
	return uid, id.TokenVersion, err
}

// admit registers conn with the hub, then checks the token version once more. A logout-all that
// landed between redeeming the ticket and registering called Hub.Revoke before this socket was
// there to close, so it is caught here instead. A revoked session gives errUnauthorized.
func (s *Server) admit(ctx context.Context, conn *realtime.Conn, uid bson.ObjectID, version int) (first bool, err error) {
	first, err = s.hub.Add(conn)
	if err != nil {
		return false, err
	}
	current, err := s.tokenVersion(ctx, uid)
	if errors.Is(err, store.ErrNotFound) || (err == nil && current != version) {
		err = errUnauthorized
	}
	if err != nil {
		s.hub.Remove(conn) // nothing was announced yet, so there is no presence to undo
		return false, err
	}
	return first, nil
}

// versionCache keeps token versions for a few seconds, so most requests skip the extra read.
// Group membership is never cached anywhere; this only holds an int per user.
type versionCache struct {
	mu      sync.Mutex
	entries map[bson.ObjectID]cachedVersion
	now     func() time.Time
}

type cachedVersion struct {
	version   int
	expiresAt time.Time
}

func newVersionCache(now func() time.Time) *versionCache {
	return &versionCache{entries: map[bson.ObjectID]cachedVersion{}, now: now}
}

func (c *versionCache) get(uid bson.ObjectID) (int, bool) {
	c.mu.Lock()
	defer c.mu.Unlock()
	e, ok := c.entries[uid]
	if !ok || !c.now().Before(e.expiresAt) {
		return 0, false
	}
	return e.version, true
}

func (c *versionCache) set(uid bson.ObjectID, version int) {
	c.mu.Lock()
	defer c.mu.Unlock()
	now := c.now()
	// Versions only grow. A request that read the old version before a bump must not overwrite it.
	if e, ok := c.entries[uid]; ok && now.Before(e.expiresAt) && e.version > version {
		return
	}
	if _, ok := c.entries[uid]; !ok && len(c.entries) >= maxCachedVersion {
		c.dropExpired(now)
	}
	if _, ok := c.entries[uid]; !ok && len(c.entries) >= maxCachedVersion {
		return // still full of live entries: skip caching rather than grow without bound
	}
	c.entries[uid] = cachedVersion{version: version, expiresAt: now.Add(versionCacheTTL)}
}

func (c *versionCache) dropExpired(now time.Time) {
	for uid, e := range c.entries {
		if !now.Before(e.expiresAt) {
			delete(c.entries, uid)
		}
	}
}
