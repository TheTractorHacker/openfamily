package netpolicy

import (
	"net"
	"net/netip"
	"net/url"
	"testing"
)

func TestClassify(t *testing.T) {
	for addr, want := range map[string]Class{
		// real push/webhook targets
		"8.8.8.8": Public, "1.1.1.1": Public, "159.203.148.75": Public,
		"2606:4700::1111": Public, "2a01:4f8::1": Public, "::ffff:8.8.8.8": Public,
		// DNS64 answer for a public server on an IPv6-only host
		"64:ff9b::808:808": Public,
		// local networks
		"10.0.0.5": Private, "172.16.4.2": Private, "192.168.1.9": Private, "100.64.0.7": Private,
		"fd12::1": Private, "::ffff:192.168.0.1": Private, "64:ff9b::c0a8:1": Private,
		// never
		"127.0.0.1": Blocked, "::1": Blocked, "0.0.0.0": Blocked, "0.1.2.3": Blocked, "::": Blocked,
		"169.254.169.254": Blocked, "fe80::1": Blocked, "224.0.0.1": Blocked, "ff02::1": Blocked,
		"255.255.255.255": Blocked, "240.0.0.1": Blocked, "192.0.0.192": Blocked, "168.63.129.16": Blocked,
		"100.100.100.200": Blocked, "fd00:ec2::254": Blocked, "fd20:ce::254": Blocked, "198.18.0.1": Blocked,
		"64:ff9b::7f00:1": Blocked, "64:ff9b:1::7f00:1": Blocked, "2002:7f00:1::": Blocked, "2001:0:808:808::1": Blocked,
		"::127.0.0.1": Blocked, "::8.8.8.8": Blocked, "fec0::1": Blocked, "2001:db8::1": Blocked, "100::1": Blocked,
	} {
		if got := Classify(netip.MustParseAddr(addr)); got != want {
			t.Errorf("Classify(%s) = %d, want %d", addr, got, want)
		}
		if got := ClassifyIP(net.ParseIP(addr)); got != want {
			t.Errorf("ClassifyIP(%s) = %d, want %d", addr, got, want)
		}
	}
	if Classify(netip.Addr{}) != Blocked || ClassifyIP(nil) != Blocked {
		t.Error("an invalid address must be blocked")
	}
}

func TestIsLinkLocalOrMetadata(t *testing.T) {
	for addr, want := range map[string]bool{
		"169.254.169.254": true, "::ffff:169.254.169.254": true, "64:ff9b::a9fe:a9fe": true, "::a9fe:a9fe": true,
		"fe80::1": true, "100.100.100.200": true, "fd00:ec2::254": true, "168.63.129.16": true, "192.0.0.192": true, "0.0.0.0": true,
		"127.0.0.1": false, "::1": false, "192.168.1.50": false, "100.64.0.7": false, "8.8.8.8": false, "fd12::1": false,
	} {
		if got := IsLinkLocalOrMetadata(netip.MustParseAddr(addr)); got != want {
			t.Errorf("IsLinkLocalOrMetadata(%s) = %v, want %v", addr, got, want)
		}
	}
}

func TestHTTPSOrigin(t *testing.T) {
	for in, want := range map[string]string{
		"https://tiles.example.com/s.json":    "https://tiles.example.com",
		"https://tiles.example.com:8443/s":    "https://tiles.example.com:8443",
		"https://my_tiles.example.com/s":      "https://my_tiles.example.com",
		"https://[2606:4700::1111]:8443/s":    "https://[2606:4700::1111]:8443",
		"http://tiles.example.com/s":          "",
		"https://x;sandbox/s":                 "",
		"https://x.test'/s":                   "",
		"https://a,b/s":                       "",
		"https://*.example.com/s":             "",
		"https://k\u00e4se.example/s":         "",
		"https://tiles.example.com:99999/s":   "",
		"https://user:pw@tiles.example.com/s": "https://tiles.example.com",
		"https:///s":                          "",
	} {
		u, err := url.Parse(in)
		if err != nil {
			if want != "" {
				t.Errorf("%s: %v", in, err)
			}
			continue
		}
		got, ok := HTTPSOrigin(u)
		if got != want || ok != (want != "") {
			t.Errorf("HTTPSOrigin(%s) = %q, %v; want %q", in, got, ok, want)
		}
	}
}
