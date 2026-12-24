// Package realtime keeps track of connected WebSocket clients per user and fans out events.
package realtime

import (
	"encoding/json"
	"log/slog"
	"sync"
)

// Conn is one connected socket. Outgoing frames are queued on Send and written by the owner.
type Conn struct {
	UserID string
	Send   chan []byte
}

func NewConn(userID string) *Conn {
	return &Conn{UserID: userID, Send: make(chan []byte, 64)}
}

type Hub struct {
	mu    sync.RWMutex
	conns map[string]map[*Conn]struct{}
}

func NewHub() *Hub { return &Hub{conns: map[string]map[*Conn]struct{}{}} }

// Add registers c and reports whether this is the user's first live connection.
func (h *Hub) Add(c *Conn) (first bool) {
	h.mu.Lock()
	defer h.mu.Unlock()
	set, ok := h.conns[c.UserID]
	if !ok {
		set = map[*Conn]struct{}{}
		h.conns[c.UserID] = set
	}
	set[c] = struct{}{}
	return len(set) == 1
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

// Send delivers v (JSON-encoded) to every connection of the given users.
func (h *Hub) Send(v any, userIDs ...string) {
	b, err := json.Marshal(v)
	if err != nil {
		slog.Error("marshal event", "err", err)
		return
	}
	h.mu.RLock()
	defer h.mu.RUnlock()
	for _, id := range userIDs {
		for c := range h.conns[id] {
			h.push(c, b)
		}
	}
}

// Broadcast delivers v to every connected client except those of skipUser.
func (h *Hub) Broadcast(v any, skipUser string) {
	b, err := json.Marshal(v)
	if err != nil {
		return
	}
	h.mu.RLock()
	defer h.mu.RUnlock()
	for id, set := range h.conns {
		if id == skipUser {
			continue
		}
		for c := range set {
			h.push(c, b)
		}
	}
}

func (h *Hub) push(c *Conn, b []byte) {
	select {
	case c.Send <- b:
	default: // slow client: drop the frame rather than block everyone
		slog.Warn("dropping frame for slow client", "user", c.UserID)
	}
}
