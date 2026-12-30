package api

import (
	"net/http"
	"net/netip"
	"testing"
)

func TestParseTrustedProxies(t *testing.T) {
	got, err := ParseTrustedProxies(" 10.0.0.0/8, 192.168.1.10 ,,fd00::/8, 172.16.5.9/12")
	if err != nil {
		t.Fatal(err)
	}
	want := []string{"10.0.0.0/8", "192.168.1.10/32", "fd00::/8", "172.16.0.0/12"}
	if len(got) != len(want) {
		t.Fatalf("got %v, want %v", got, want)
	}
	for i := range want {
		if got[i].String() != want[i] {
			t.Errorf("entry %d: got %s, want %s", i, got[i], want[i])
		}
	}
	if got, err := ParseTrustedProxies(""); err != nil || len(got) != 0 {
		t.Errorf("empty list: %v, %v", got, err)
	}
	for _, bad := range []string{"10.0.0.0/33", "proxy.local", "10.0.0.1/8/8"} {
		if _, err := ParseTrustedProxies(bad); err == nil {
			t.Errorf("%q: want an error", bad)
		}
	}
}

func TestClientAddrBehindTrustedProxies(t *testing.T) {
	trusted := []netip.Prefix{netip.MustParsePrefix("10.0.0.0/8"), netip.MustParsePrefix("fd00::/8")}
	cases := []struct {
		name, remote string
		xff          []string
		want         string
	}{
		{"untrusted peer: header ignored", "203.0.113.7:1", []string{"198.51.100.1"}, "203.0.113.7"},
		{"no proxies configured", "10.0.0.2:1", nil, "10.0.0.2"},
		{"trusted peer: client from header", "10.0.0.2:1", []string{"198.51.100.1"}, "198.51.100.1"},
		{"forged left entry ignored", "10.0.0.2:1", []string{"1.2.3.4, 198.51.100.1"}, "198.51.100.1"},
		{"skips trusted hops", "10.0.0.2:1", []string{"198.51.100.1, 10.0.0.3, 10.0.0.4"}, "198.51.100.1"},
		{"several headers, last is rightmost", "10.0.0.2:1", []string{"1.2.3.4", "198.51.100.1"}, "198.51.100.1"},
		{"entry with port", "10.0.0.2:1", []string{"198.51.100.1:4433"}, "198.51.100.1"},
		{"IPv6 client cut to /64", "[fd00::1]:1", []string{"2001:db8:1:2:aaaa::1"}, "2001:db8:1:2::/64"},
		{"garbage stops at last good hop", "10.0.0.2:1", []string{"198.51.100.1, nonsense, 10.0.0.3"}, "10.0.0.3"},
		{"all hops trusted", "10.0.0.2:1", []string{"10.0.0.9"}, "10.0.0.9"},
		{"no header from trusted peer", "10.0.0.2:1", nil, "10.0.0.2"},
	}
	for _, c := range cases {
		r := &http.Request{RemoteAddr: c.remote, Header: http.Header{}}
		for _, v := range c.xff {
			r.Header.Add("X-Forwarded-For", v)
		}
		proxies := trusted
		if c.name == "no proxies configured" {
			r.Header.Set("X-Forwarded-For", "198.51.100.1")
			proxies = nil
		}
		if got := clientAddr(r, proxies); got != c.want {
			t.Errorf("%s: got %s, want %s", c.name, got, c.want)
		}
	}
}
