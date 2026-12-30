package realtime

import (
	"errors"
	"testing"
)

func isClosed(ch <-chan struct{}) bool {
	select {
	case <-ch:
		return true
	default:
		return false
	}
}

func TestFullQueueMarksConnForClosing(t *testing.T) {
	h := NewHub()
	c := NewConn("u1")
	if _, err := h.Add(c); err != nil {
		t.Fatal(err)
	}
	for range sendQueueSize {
		h.Send("frame", "u1")
	}
	if isClosed(c.Overflowed()) {
		t.Fatal("a full but not overflowing queue must keep the socket")
	}

	h.Send("one too many", "u1")
	h.SendConn(c, "and another") // must neither block nor panic on the second overflow

	if !isClosed(c.Overflowed()) {
		t.Fatal("overflow must signal the owner to close the socket")
	}
	if len(c.Send) != sendQueueSize {
		t.Fatalf("queue holds %d frames, want %d", len(c.Send), sendQueueSize)
	}
}

func TestSlowConnDoesNotAffectOthers(t *testing.T) {
	h := NewHub()
	slow, fast := NewConn("u1"), NewConn("u1")
	h.Add(slow)
	h.Add(fast)
	for range sendQueueSize {
		h.SendConn(slow, "frame")
	}
	h.Send("event", "u1")
	<-fast.Send // fast got the event
	if !isClosed(slow.Overflowed()) || isClosed(fast.Overflowed()) {
		t.Fatal("only the slow socket should be closed")
	}
}

func TestAddCapsConnectionsPerUser(t *testing.T) {
	h := NewHub()
	for i := range MaxConnsPerUser {
		first, err := h.Add(NewConn("u1"))
		if err != nil || first != (i == 0) {
			t.Fatalf("conn %d: first=%v err=%v", i, first, err)
		}
	}
	extra := NewConn("u1")
	if _, err := h.Add(extra); !errors.Is(err, ErrTooManyConns) {
		t.Fatalf("got %v, want ErrTooManyConns", err)
	}
	if _, err := h.Add(NewConn("u2")); err != nil {
		t.Fatalf("other users are not limited: %v", err)
	}
	if h.Remove(extra) {
		t.Fatal("a rejected conn was never registered, so removing it must not empty the user")
	}
}

func TestRevokeClosesOnlyThatUsersConns(t *testing.T) {
	h := NewHub()
	a1, a2, b := NewConn("a"), NewConn("a"), NewConn("b")
	for _, c := range []*Conn{a1, a2, b} {
		h.Add(c)
	}

	h.Revoke("a")
	h.Revoke("a") // a second revoke must not panic on a closed channel

	if !isClosed(a1.Revoked()) || !isClosed(a2.Revoked()) {
		t.Fatal("every socket of the revoked user must be told to close")
	}
	if isClosed(b.Revoked()) {
		t.Fatal("other users' sockets stay open")
	}
}
