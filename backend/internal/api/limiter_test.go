package api

import (
	"errors"
	"net/http"
	"testing"
	"time"
)

func TestLimiter(t *testing.T) {
	now := time.Unix(0, 0)
	l := newLimiter(2, time.Minute)
	l.now = func() time.Time { return now }

	if !l.take("a") || !l.take("a") {
		t.Fatal("first two attempts should pass")
	}
	if l.take("a") {
		t.Fatal("third attempt should be blocked")
	}
	if !l.take("b") {
		t.Fatal("keys must be independent")
	}
	l.refund("a")
	if !l.take("a") || l.take("a") {
		t.Fatal("refund should allow exactly one more")
	}
	now = now.Add(time.Minute)
	if !l.take("a") {
		t.Fatal("window should reset")
	}
	l.take("a")
	l.clear("a")
	if !l.take("a") {
		t.Fatal("clear should reset the key")
	}
}

func TestClientAddr(t *testing.T) {
	for remote, want := range map[string]string{
		"203.0.113.7:5000":          "203.0.113.7",
		"[::ffff:203.0.113.7]:5000": "203.0.113.7",
		"[2001:db8:1:2:aaaa::1]:1":  "2001:db8:1:2::/64",
		"[2001:db8:1:2:bbbb::9]:2":  "2001:db8:1:2::/64",
	} {
		if got := clientAddr(&http.Request{RemoteAddr: remote}, nil); got != want {
			t.Errorf("%s: got %s, want %s", remote, got, want)
		}
	}
}

func TestLimiterRetryAfter(t *testing.T) {
	now := time.Unix(0, 0)
	l := newLimiter(1, 10*time.Second)
	l.now = func() time.Time { return now }

	if d := l.wait("a"); d != 0 {
		t.Fatalf("first attempt should pass, got wait %v", d)
	}
	now = now.Add(3 * time.Second)
	if d := l.wait("a"); d != 7*time.Second {
		t.Fatalf("blocked attempt should wait out the window: got %v, want 7s", d)
	}
	if d := l.retryAfter("b"); d != 0 {
		t.Fatalf("unknown key has its full budget, got %v", d)
	}
	now = now.Add(7 * time.Second)
	if d := l.wait("a"); d != 0 {
		t.Fatalf("new window should allow, got %v", d)
	}
}

func TestRetrySeconds(t *testing.T) {
	for d, want := range map[time.Duration]int{0: 1, 300 * time.Millisecond: 1, time.Second: 1, 1500 * time.Millisecond: 2, time.Hour: 3600} {
		if got := retrySeconds(d); got != want {
			t.Errorf("retrySeconds(%v) = %d, want %d", d, got, want)
		}
	}
}

func TestThrottleFrame(t *testing.T) {
	s := &Server{
		messagesByUser: newLimiter(1, time.Minute),
		typingByUser:   newLimiter(1, time.Minute),
		readsByUser:    newLimiter(1, time.Minute),
	}
	conv := "0123456789abcdef01234567"
	for _, typ := range []string{"message.send", "typing", "read"} {
		if s.throttleFrame("u", clientFrame{Type: typ, ConversationID: conv}) != 0 {
			t.Fatalf("first %s frame should pass: each type has its own budget", typ)
		}
	}
	if s.throttleFrame("u", clientFrame{Type: "message.send"}) == 0 {
		t.Error("second message should be throttled")
	}
	if s.throttleFrame("u", clientFrame{Type: "typing", ConversationID: "0123456789abcdef0123456a"}) == 0 {
		t.Error("a new conversation id must not give typing a fresh budget")
	}
	if s.throttleFrame("u", clientFrame{Type: "read", ConversationID: conv}) == 0 {
		t.Error("second read frame should be throttled")
	}
	if s.throttleFrame("v", clientFrame{Type: "typing", ConversationID: conv}) != 0 {
		t.Error("budgets are per user")
	}
}

func TestFrameBudgetThrottlesThenCloses(t *testing.T) {
	b := newFrameBudget()
	for i := range framesPerWindow {
		if wait, err := b.take(); wait != 0 || err != nil {
			t.Fatalf("frame %d within budget: wait %v, err %v", i, wait, err)
		}
	}
	for i := range framesPerWindow {
		if wait, err := b.take(); wait <= 0 || err != nil {
			t.Fatalf("over-budget frame %d: wait %v, err %v, want a wait", i, wait, err)
		}
	}
	if _, err := b.take(); !errors.Is(err, errFrameFlood) {
		t.Fatalf("frame past the grace budget: err %v, want errFrameFlood", err)
	}
}
