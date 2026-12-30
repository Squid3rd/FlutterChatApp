package auth

import (
	"errors"
	"strings"
	"testing"
	"time"
)

type fakeClock struct{ t time.Time }

func (c *fakeClock) now() time.Time { return c.t }

func newTestTickets() (*Tickets, *fakeClock) {
	clock := &fakeClock{t: time.Date(2026, 12, 30, 12, 0, 0, 0, time.UTC)}
	return newTickets(clock.now), clock
}

var alice = Identity{UserID: "alice", TokenVersion: 3}

func TestTicketRedeemsToItsIdentity(t *testing.T) {
	tickets, _ := newTestTickets()
	value, err := tickets.Issue(alice)
	if err != nil {
		t.Fatal(err)
	}
	got, err := tickets.Redeem(value)
	if err != nil || got != alice {
		t.Fatalf("Redeem = %+v, %v; want %+v", got, err, alice)
	}
}

func TestTicketWorksOnlyOnce(t *testing.T) {
	tickets, _ := newTestTickets()
	value, _ := tickets.Issue(alice)
	tickets.Redeem(value)
	if _, err := tickets.Redeem(value); !errors.Is(err, ErrInvalidTicket) {
		t.Fatalf("second Redeem err = %v, want ErrInvalidTicket", err)
	}
}

func TestTicketExpiresAfterTTL(t *testing.T) {
	tickets, clock := newTestTickets()
	fresh, _ := tickets.Issue(alice)
	stale, _ := tickets.Issue(alice)

	clock.t = clock.t.Add(TicketTTL - time.Millisecond)
	if _, err := tickets.Redeem(fresh); err != nil {
		t.Fatalf("ticket just inside its TTL was rejected: %v", err)
	}
	clock.t = clock.t.Add(time.Millisecond)
	if _, err := tickets.Redeem(stale); !errors.Is(err, ErrInvalidTicket) {
		t.Fatalf("expired ticket err = %v, want ErrInvalidTicket", err)
	}
}

func TestTicketCapPerUser(t *testing.T) {
	tickets, clock := newTestTickets()
	var first string
	for i := range maxTicketsPerUser {
		v, err := tickets.Issue(alice)
		if err != nil {
			t.Fatalf("ticket %d: %v", i+1, err)
		}
		if i == 0 {
			first = v
		}
	}
	if _, err := tickets.Issue(alice); !errors.Is(err, ErrTooManyTickets) {
		t.Fatalf("ticket over the cap err = %v, want ErrTooManyTickets", err)
	}
	if _, err := tickets.Issue(Identity{UserID: "bob"}); err != nil {
		t.Fatalf("another user is not affected by alice's cap: %v", err)
	}

	tickets.Redeem(first)
	if _, err := tickets.Issue(alice); err != nil {
		t.Fatalf("redeeming frees a slot: %v", err)
	}

	clock.t = clock.t.Add(TicketTTL)
	if _, err := tickets.Issue(alice); err != nil {
		t.Fatalf("expired tickets free their slots: %v", err)
	}
	if n := len(tickets.byHash); n != 1 { // every expired ticket, bob's too, was swept
		t.Fatalf("outstanding tickets = %d, want only the new one", n)
	}
}

func TestTicketRejectsMalformedValues(t *testing.T) {
	tickets, _ := newTestTickets()
	for _, v := range []string{"", "not base64!", "c2hvcnQ", strings.Repeat("A", 44)} {
		if _, err := tickets.Redeem(v); !errors.Is(err, ErrInvalidTicket) {
			t.Errorf("Redeem(%q) err = %v, want ErrInvalidTicket", v, err)
		}
	}
}

func TestTicketsStoreOnlyHashes(t *testing.T) {
	tickets, _ := newTestTickets()
	value, _ := tickets.Issue(alice)
	if len(value) != 43 { // 32 bytes, unpadded base64url
		t.Fatalf("ticket length = %d, want 43", len(value))
	}
	for hash := range tickets.byHash {
		if strings.Contains(string(hash[:]), value) {
			t.Fatal("the ticket value itself is kept in memory")
		}
	}
}
