// Package realtime keeps track of connected WebSocket clients per user and fans out events.
package realtime

import (
	"encoding/json"
	"errors"
	"log/slog"
	"sync"
)

const (
	// sendQueueSize is how many frames a socket may fall behind before it is closed.
	sendQueueSize = 64
	// MaxConnsPerUser bounds the sockets (and goroutines) one account can hold open.
	MaxConnsPerUser = 10
)

var ErrTooManyConns = errors.New("too many connections")

// Conn is one connected socket. Outgoing frames are queued on Send and written by the owner.
type Conn struct {
	UserID string
	Send   chan []byte

	overflow     chan struct{}
	overflowOnce sync.Once
	revoked      chan struct{}
	revokeOnce   sync.Once
}

func NewConn(userID string) *Conn {
	return &Conn{
		UserID: userID, Send: make(chan []byte, sendQueueSize),
		overflow: make(chan struct{}), revoked: make(chan struct{}),
	}
}

// Revoked is closed once the user's tokens were revoked. The owner must then close the socket.
func (c *Conn) Revoked() <-chan struct{} { return c.revoked }

// Overflowed is closed once a frame could not be queued. The owner must then close the socket:
// the client has missed an event, and only a reconnect (which resyncs) makes its state right again.
func (c *Conn) Overflowed() <-chan struct{} { return c.overflow }

func (c *Conn) markOverflow() {
	c.overflowOnce.Do(func() {
		slog.Warn("closing slow client", "user", c.UserID)
		close(c.overflow)
	})
}

type Hub struct {
	mu       sync.RWMutex
	conns    map[string]map[*Conn]struct{}
	maxConns int
}

func NewHub() *Hub {
	return &Hub{conns: map[string]map[*Conn]struct{}{}, maxConns: MaxConnsPerUser}
}

// Add registers c and reports whether this is the user's first live connection.
// It returns ErrTooManyConns, without registering c, when the user is at the limit.
func (h *Hub) Add(c *Conn) (first bool, err error) {
	h.mu.Lock()
	defer h.mu.Unlock()
	set, ok := h.conns[c.UserID]
	if !ok {
		set = map[*Conn]struct{}{}
		h.conns[c.UserID] = set
	}
	if len(set) >= h.maxConns {
		return false, ErrTooManyConns
	}
	set[c] = struct{}{}
	return len(set) == 1, nil
}

// Remove unregisters c and reports whether the user has no connections left.
func (h *Hub) Remove(c *Conn) (last bool) {
	h.mu.Lock()
	defer h.mu.Unlock()
	set := h.conns[c.UserID]
	delete(set, c)
	if len(set) == 0 {
		delete(h.conns, c.UserID)
		return true
	}
	return false
}

func (h *Hub) Online(userID string) bool {
	h.mu.RLock()
	defer h.mu.RUnlock()
	return len(h.conns[userID]) > 0
}

// Revoke tells every live connection of the user to close, e.g. after a logout-all.
func (h *Hub) Revoke(userID string) {
	h.mu.RLock()
	defer h.mu.RUnlock()
	for c := range h.conns[userID] {
		c.revokeOnce.Do(func() { close(c.revoked) })
	}
}

// Send delivers v (JSON-encoded) to every connection of the given users.
func (h *Hub) Send(v any, userIDs ...string) {
	b, ok := encode(v)
	if !ok {
		return
	}
	h.mu.RLock()
	defer h.mu.RUnlock()
	for _, id := range userIDs {
		for c := range h.conns[id] {
			push(c, b)
		}
	}
}

// SendConn delivers v to one connection only, e.g. an error about a frame that socket sent.
func (h *Hub) SendConn(c *Conn, v any) {
	if b, ok := encode(v); ok {
		push(c, b)
	}
}

func encode(v any) ([]byte, bool) {
	b, err := json.Marshal(v)
	if err != nil {
		slog.Error("marshal event", "err", err)
		return nil, false
	}
	return b, true
}

// push never blocks: a slow client must not hold up everyone else's fan-out.
func push(c *Conn, b []byte) {
	select {
	case c.Send <- b:
	default:
		c.markOverflow()
	}
}
