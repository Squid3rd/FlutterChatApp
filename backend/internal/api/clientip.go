package api

import (
	"fmt"
	"net/http"
	"net/netip"
	"slices"
	"strings"
)

// ParseTrustedProxies reads TRUSTED_PROXIES: a comma-separated list of CIDRs or single addresses of
// the reverse proxies in front of this server. An empty list trusts no one.
func ParseTrustedProxies(list string) ([]netip.Prefix, error) {
	var out []netip.Prefix
	for _, part := range strings.Split(list, ",") {
		part = strings.TrimSpace(part)
		if part == "" {
			continue
		}
		if strings.Contains(part, "/") {
			p, err := netip.ParsePrefix(part)
			if err != nil {
				return nil, fmt.Errorf("trusted proxy %q: %w", part, err)
			}
			out = append(out, p.Masked())
			continue
		}
		ip, err := netip.ParseAddr(part)
		if err != nil {
			return nil, fmt.Errorf("trusted proxy %q: %w", part, err)
		}
		ip = normalizeIP(ip)
		out = append(out, netip.PrefixFrom(ip, ip.BitLen()))
	}
	return out, nil
}

// clientAddr identifies the peer for rate limiting. IPv6 is cut to its /64, since one host usually
// controls all of it. X-Forwarded-For counts only when the connection comes from a trusted proxy:
// anyone else could forge it.
func clientAddr(r *http.Request, trusted []netip.Prefix) string {
	ap, err := netip.ParseAddrPort(r.RemoteAddr)
	if err != nil {
		return r.RemoteAddr
	}
	ip := normalizeIP(ap.Addr())
	if isTrusted(ip, trusted) {
		ip = forwardedClient(r.Header.Values("X-Forwarded-For"), ip, trusted)
	}
	if ip.Is6() {
		return netip.PrefixFrom(ip, 64).Masked().String()
	}
	return ip.String()
}

// forwardedClient walks X-Forwarded-For from the right, past trusted proxies, and returns the first
// address that isn't one: the client a trusted proxy saw connect. Entries further left were written
// by that client and may be forged. An unreadable entry stops the walk at the last good address.
func forwardedClient(headers []string, peer netip.Addr, trusted []netip.Prefix) netip.Addr {
	client := peer
	for i := len(headers) - 1; i >= 0; i-- {
		hops := strings.Split(headers[i], ",")
		for j := len(hops) - 1; j >= 0; j-- {
			ip, ok := parseHop(hops[j])
			if !ok {
				return client
			}
			client = ip
			if !isTrusted(ip, trusted) {
				return client
			}
		}
	}
	return client
}

// parseHop reads one X-Forwarded-For entry, which some proxies write with a port.
func parseHop(s string) (netip.Addr, bool) {
	s = strings.TrimSpace(s)
	if ip, err := netip.ParseAddr(s); err == nil {
		return normalizeIP(ip), true
	}
	if ap, err := netip.ParseAddrPort(s); err == nil {
		return normalizeIP(ap.Addr()), true
	}
	return netip.Addr{}, false
}

func isTrusted(ip netip.Addr, trusted []netip.Prefix) bool {
	return slices.ContainsFunc(trusted, func(p netip.Prefix) bool { return p.Contains(ip) })
}

func normalizeIP(ip netip.Addr) netip.Addr {
	return ip.Unmap().WithZone("")
}
