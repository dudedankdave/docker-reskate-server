package main

import (
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"testing"
)

func redirectServer(t *testing.T) *httptest.Server {
	t.Helper()
	mux := http.NewServeMux()
	mux.HandleFunc("/moved", func(w http.ResponseWriter, r *http.Request) { http.Redirect(w, r, "/file", http.StatusFound) })
	mux.HandleFunc("/to-http", func(w http.ResponseWriter, r *http.Request) {
		http.Redirect(w, r, "http://example.invalid/file", http.StatusFound)
	})
	mux.HandleFunc("/file", func(w http.ResponseWriter, r *http.Request) { w.Write([]byte("payload")) })
	srv := httptest.NewTLSServer(mux)
	t.Cleanup(srv.Close)
	// the shim uses http.DefaultTransport's settings through a new client; trust the test certificate
	old := http.DefaultTransport
	http.DefaultTransport = srv.Client().Transport
	t.Cleanup(func() { http.DefaultTransport = old })
	return srv
}

func TestCurlFollowsRedirectsWithLocationIntoOutput(t *testing.T) {
	srv := redirectServer(t)
	out := filepath.Join(t.TempDir(), "x.bin")
	code := curlMain([]string{"--silent", "--show-error", "--fail", "--location", "--max-time", "20", "--max-filesize", "100",
		"--proto", "=https", "--proto-redir", "=https", "--output", out, srv.URL + "/moved"})
	if code != 0 {
		t.Fatalf("exit %d", code)
	}
	if b, _ := os.ReadFile(out); string(b) != "payload" {
		t.Fatalf("got %q", b)
	}
}

func TestCurlShortFlagsWithLocation(t *testing.T) {
	srv := redirectServer(t)
	out := filepath.Join(t.TempDir(), "x.bin")
	if code := curlMain([]string{"-fsSL", "-o", out, srv.URL + "/moved"}); code != 0 {
		t.Fatalf("exit %d", code)
	}
}

func TestCurlWithoutLocationKeepsTheRedirect(t *testing.T) {
	srv := redirectServer(t)
	out := filepath.Join(t.TempDir(), "x.bin")
	if code := curlMain([]string{"--silent", "--output", out, srv.URL + "/moved"}); code != 0 {
		t.Fatalf("exit %d", code)
	}
	if b, _ := os.ReadFile(out); string(b) == "payload" {
		t.Fatal("followed a redirect without --location")
	}
}

func TestCurlProtoRedirRefusesHTTP(t *testing.T) {
	srv := redirectServer(t)
	if code := curlMain([]string{"--silent", "--location", "--proto-redir", "=https", srv.URL + "/to-http"}); code != 1 {
		t.Fatalf("exit %d, want 1", code)
	}
}

func TestCurlURLOption(t *testing.T) {
	srv := redirectServer(t)
	out := filepath.Join(t.TempDir(), "x.bin")
	if code := curlMain([]string{"-fsSL", "-o", out, "--url", srv.URL + "/file"}); code != 0 {
		t.Fatalf("exit %d", code)
	}
	if b, _ := os.ReadFile(out); string(b) != "payload" {
		t.Fatalf("got %q", b)
	}
}

func TestCurlStillRefusesUnknownOptions(t *testing.T) {
	if code := curlMain([]string{"--insecure", "https://example.invalid/"}); code != 2 {
		t.Fatalf("exit %d, want 2", code)
	}
}
