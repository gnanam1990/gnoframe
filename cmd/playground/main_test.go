package main

import (
	"os"
	"path/filepath"
	"strings"
	"testing"
)

func TestServeTakesOnlyLoopback(t *testing.T) {
	for _, ok := range []string{"127.0.0.1:8090", "localhost:8090", "[::1]:8090"} {
		if err := loopback(ok); err != nil {
			t.Errorf("%s refused: %v", ok, err)
		}
	}
	for _, bad := range []string{":8090", "0.0.0.0:8090", "192.168.1.5:8090", "example.com:80", "8090"} {
		if err := loopback(bad); err == nil {
			t.Errorf("%s accepted", bad)
		}
	}
}

func TestWriteThenCheck(t *testing.T) {
	out := t.TempDir()
	if err := run("../..", out, false, ""); err != nil {
		t.Fatal(err)
	}
	if err := run("../..", out, true, ""); err != nil {
		t.Fatalf("fresh page fails -check: %v", err)
	}
	path := filepath.Join(out, "index.html")
	if err := os.WriteFile(path, []byte("stale"), 0o644); err != nil {
		t.Fatal(err)
	}
	if err := run("../..", out, true, ""); err == nil || !strings.Contains(err.Error(), "out of date") {
		t.Fatalf("stale page passes -check: %v", err)
	}
}
