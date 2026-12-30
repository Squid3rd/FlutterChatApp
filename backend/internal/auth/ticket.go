package auth

import (
	"crypto/rand"
	"crypto/sha256"
	"encoding/base64"
	"errors"
	"sync"
	"time"
)

// Ticket limits. A ticket only has to live from POST /api/ws/ticket to the socket upgrade.
const (
	TicketTTL             = 30 * time.Second
	ticketBytes           = 32
	maxTicketsPerUser     = 5
	maxOutstandingTickets = 100_000 // bounds memory if many accounts request tickets at once
)

var (
	ErrTooManyTickets = errors.New("too many open socket tickets, try again shortly")
	ErrInvalidTicket  = errors.New("invalid or expired ticket")
)

// Tickets holds short-lived, single-use socket tickets in memory. A ticket stands in for the JWT
// in the /ws query string, where proxies and access logs would record it. Only the SHA-256 of
// each ticket is kept, so a memory dump doesn't yield usable tickets.
type Tickets struct {
	mu        sync.Mutex
	byHash    map[[sha256.Size]byte]ticket
	perUser   map[string]int
	lastSweep time.Time
	now       func() time.Time
}

type ticket struct {
	identity  Identity
	expiresAt time.Time
}

func NewTickets() *Tickets { return newTickets(time.Now) }

func newTickets(now func() time.Time) *Tickets {
	return &Tickets{byHash: map[[sha256.Size]byte]ticket{}, perUser: map[string]int{}, now: now}
}

// Issue returns a new ticket for id. It fails with ErrTooManyTickets while the user already holds
// maxTicketsPerUser unexpired tickets.
func (t *Tickets) Issue(id Identity) (string, error) {
	raw := make([]byte, ticketBytes)
	if _, err := rand.Read(raw); err != nil {
		return "", err
	}
	t.mu.Lock()
	defer t.mu.Unlock()
	now := t.now()
	if t.atCap(id.UserID) || now.Sub(t.lastSweep) >= TicketTTL {
		t.sweep(now) // drops expired tickets, which still count; at most once per TTL unless at the cap
	}
	if t.atCap(id.UserID) {
		return "", ErrTooManyTickets
	}
	t.byHash[sha256.Sum256(raw)] = ticket{identity: id, expiresAt: now.Add(TicketTTL)}
	t.perUser[id.UserID]++
	return base64.RawURLEncoding.EncodeToString(raw), nil
}

// Redeem consumes value and returns who it was issued to. A ticket works once, and only before it expires.
func (t *Tickets) Redeem(value string) (Identity, error) {
	raw, err := base64.RawURLEncoding.DecodeString(value)
	if err != nil || len(raw) != ticketBytes {
		return Identity{}, ErrInvalidTicket
	}
	hash := sha256.Sum256(raw)
	t.mu.Lock()
	defer t.mu.Unlock()
	tk, ok := t.byHash[hash]
	if !ok {
		return Identity{}, ErrInvalidTicket
	}
	t.remove(hash, tk)
	if !t.now().Before(tk.expiresAt) {
		return Identity{}, ErrInvalidTicket
	}
	return tk.identity, nil
}

func (t *Tickets) atCap(userID string) bool {
	return t.perUser[userID] >= maxTicketsPerUser || len(t.byHash) >= maxOutstandingTickets
}

func (t *Tickets) sweep(now time.Time) {
	t.lastSweep = now
	for hash, tk := range t.byHash {
		if !now.Before(tk.expiresAt) {
			t.remove(hash, tk)
		}
	}
}

func (t *Tickets) remove(hash [sha256.Size]byte, tk ticket) {
	delete(t.byHash, hash)
	if t.perUser[tk.identity.UserID]--; t.perUser[tk.identity.UserID] <= 0 {
		delete(t.perUser, tk.identity.UserID)
	}
}
