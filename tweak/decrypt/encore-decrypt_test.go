package main

import (
	"crypto/sha256"
	"encoding/hex"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"testing"
)

func TestReason(t *testing.T) {
	for text, want := range map[string]string{
		"load runtime FairPlay profile: open pinned restore image: open remote image: server returned 403 Forbidden without byte-range support": "refuses Apple's download server",
		`Get "https://p22-buy.itunes.apple.com/x?guid=SECRET": dial tcp: lookup p22-buy.itunes.apple.com: no such host`:                         "check the connection",
		"the authenticated Apple Account does not own this IPA; retry with the account used to download the app":                                "another Apple ID",
		`something new at https://a.example/b?token=SECRET happened`:                                                                            "something new at https://a.example/b happened",
	} {
		if got := reason(text); !strings.Contains(got, want) || strings.Contains(got, "SECRET") {
			t.Errorf("%q: %q", text, got)
		}
	}
	said := tail{}
	said.Write([]byte("decrypting app\nerror: one\nerror: two: three\n"))
	if said.lastError() != "two: three" {
		t.Errorf("%q", said.lastError())
	}
}

func TestEnsureHermes(t *testing.T) {
	asked, broken := 0, 1
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) {
		if asked++; asked <= broken {
			w.WriteHeader(http.StatusBadGateway)
			return
		}
		w.Write([]byte("new"))
	}))
	defer server.Close()
	sum := sha256.Sum256([]byte("new"))
	bin := filepath.Join(t.TempDir(), "lib/hermes")
	t.Setenv("HERMES_BIN", bin)
	t.Setenv("HERMES_URL", server.URL)
	t.Setenv("HERMES_SHA256", hex.EncodeToString(sum[:]))
	check := func(what, content string, times int) {
		t.Helper()
		_, err := ensureHermes()
		data, _ := os.ReadFile(bin)
		if err != nil || string(data) != content || asked != times {
			t.Fatalf("%s: %v, %q, asked %d times", what, err, data, asked)
		}
	}
	check("a failed download is tried again", "new", 2)
	check("nothing is downloaded twice", "new", 2)
	os.WriteFile(bin, []byte("old"), 0o755)
	check("an older one is replaced", "new", 3)
	os.WriteFile(bin, []byte("old"), 0o755)
	broken = 100
	check("an older one is kept if there is no new one", "old", 6)
}
