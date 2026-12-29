// Package netpolicy is the shared address policy for requests the server makes
// on behalf of somebody else (push endpoints, webhooks, map styles) and for the
// parts of a user-supplied URL that end up in a response header.
package netpolicy

import (
	"net"
	"net/netip"
	"net/url"
	"regexp"
	"strconv"
	"strings"
)

// Class says who may make the server connect to an address.
type Class int

const (
	// Public is an ordinary internet address.
	Public Class = iota
	// Private is RFC 1918, ULA or CGNAT (Tailscale): only for a feature whose
	// operator explicitly allowed the local network.
	Private
	// Blocked is never a valid target: loopback, link-local (cloud metadata),
	// unspecified, multicast, broadcast, reserved and tunnelling ranges.
	Blocked
)

func prefixes(s ...string) []netip.Prefix {
	out := make([]netip.Prefix, 0, len(s))
	for _, p := range s {
		out = append(out, netip.MustParsePrefix(p))
	}
	return out
}

var (
	metadata = prefixes(
		"100.100.100.200/32", // Alibaba Cloud (inside CGNAT)
		"fd00:ec2::/32",      // AWS IPv6 (inside ULA)
		"fd20:ce::254/128",   // Google Cloud IPv6 (inside ULA)
		"168.63.129.16/32",   // Azure wire server
		"192.0.0.192/32",     // Oracle Cloud
	)
	blocked = prefixes(
		"0.0.0.0/8",     // "this network"
		"192.0.0.0/24",  // IETF protocol assignments
		"198.18.0.0/15", // benchmarking
		"240.0.0.0/4",   // reserved, includes broadcast
		"2002::/16",     // 6to4 (embeds an arbitrary IPv4 address)
		"2001::/32",     // Teredo
		"2001:db8::/32", // documentation
	)
	nat64    = netip.MustParsePrefix("64:ff9b::/96")
	v4Compat = netip.MustParsePrefix("::/96")
	cgnat    = netip.MustParsePrefix("100.64.0.0/10")
	globalV6 = netip.MustParsePrefix("2000::/3")
)

func in(a netip.Addr, ps []netip.Prefix) bool {
	for _, p := range ps {
		if p.Contains(a) {
			return true
		}
	}
	return false
}

func last4(a netip.Addr) netip.Addr {
	b := a.As16()
	return netip.AddrFrom4([4]byte{b[12], b[13], b[14], b[15]})
}

// Classify applies the policy. A NAT64 address (64:ff9b::/96, what DNS64
// answers on an IPv6-only host) is judged by the IPv4 address it stands for.
// IPv6 is an allowlist: only global unicast and ULA are usable at all.
func Classify(a netip.Addr) Class {
	if !a.IsValid() {
		return Blocked
	}
	a = a.Unmap().WithZone("")
	if nat64.Contains(a) {
		a = last4(a)
	}
	if a.IsUnspecified() || a.IsLoopback() || a.IsLinkLocalUnicast() || a.IsMulticast() ||
		in(a, metadata) || in(a, blocked) {
		return Blocked
	}
	if a.IsPrivate() || cgnat.Contains(a) {
		return Private
	}
	if a.Is6() && !globalV6.Contains(a) {
		return Blocked
	}
	return Public
}

// ClassifyIP is Classify for a net.IP; an unparseable address is Blocked.
func ClassifyIP(ip net.IP) Class {
	a, ok := netip.AddrFromSlice(ip)
	if !ok {
		return Blocked
	}
	return Classify(a)
}

// IsLinkLocalOrMetadata reports the addresses that are refused even for a
// server the operator runs on the same machine or LAN: link-local, multicast,
// unspecified and the known cloud metadata services, in any IPv6 spelling.
func IsLinkLocalOrMetadata(a netip.Addr) bool {
	if !a.IsValid() {
		return true
	}
	a = a.Unmap().WithZone("")
	if nat64.Contains(a) || (v4Compat.Contains(a) && !a.IsLoopback()) {
		a = last4(a)
	}
	return a.IsUnspecified() || a.IsLinkLocalUnicast() || a.IsMulticast() || in(a, metadata)
}

var hostRe = regexp.MustCompile(`^[A-Za-z0-9._-]+$`)

// HTTPSOrigin returns "https://host[:port]" of u, or false when u is not https
// or its host is anything but a plain DNS name or IP literal. Only such an
// origin may be written into a Content-Security-Policy.
func HTTPSOrigin(u *url.URL) (string, bool) {
	if u == nil || u.Scheme != "https" {
		return "", false
	}
	host := u.Hostname()
	if strings.Contains(host, ":") {
		a, err := netip.ParseAddr(host)
		if err != nil || a.Zone() != "" {
			return "", false
		}
		host = "[" + a.String() + "]"
	} else if !hostRe.MatchString(host) {
		return "", false
	}
	if p := u.Port(); p != "" {
		if n, err := strconv.Atoi(p); err != nil || n < 1 || n > 65535 {
			return "", false
		}
		host += ":" + p
	}
	return "https://" + host, true
}
