package main

import (
	"os"
	"path/filepath"
	"strings"
	"testing"
)

func TestManifestCoversAllPlatformsAndRejectsTampering(t *testing.T) {
	dir := t.TempDir()
	if err := manifest(dir, false); err == nil {
		t.Fatal("missing assets accepted")
	}
	for _, name := range artifacts {
		if err := os.WriteFile(filepath.Join(dir, name), []byte(name), 0755); err != nil {
			t.Fatal(err)
		}
	}
	if err := manifest(dir, false); err != nil {
		t.Fatal(err)
	}
	if err := manifest(dir, true); err != nil {
		t.Fatal(err)
	}
	data, err := os.ReadFile(filepath.Join(dir, "SHA256SUMS"))
	if err != nil {
		t.Fatal(err)
	}
	if lines := strings.Split(strings.TrimSpace(string(data)), "\n"); len(lines) != 6 {
		t.Fatalf("manifest lines = %d", len(lines))
	}
	if err := os.WriteFile(filepath.Join(dir, artifacts[0]), []byte("changed"), 0755); err != nil {
		t.Fatal(err)
	}
	if err := manifest(dir, true); err == nil {
		t.Fatal("tampered binary accepted")
	}
}
