package api

import (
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
		if got := clientAddr(&http.Request{RemoteAddr: remote}); got != want {
			t.Errorf("%s: got %s, want %s", remote, got, want)
		}
	}
}
