package main

import (
	"regexp"
	"testing"
)

func TestEmbeddedReleaseVersionFormat(t *testing.T) {
	if !regexp.MustCompile(`^[0-9]+\.[0-9]+\.[0-9]+\n$`).MatchString(version) {
		t.Fatalf("invalid embedded release version: %q", version)
	}
}
