package main

import (
	"strings"
	"testing"
)

func TestInitialPushAcceptsGitHashFormats(t *testing.T) {
	for _, size := range []int{40, 64} {
		if initial, err := initialPush(strings.Repeat("0", size)); err != nil || !initial {
			t.Fatalf("zero hash of length %d: %v, %v", size, initial, err)
		}
		if initial, err := initialPush(strings.Repeat("a", size)); err != nil || initial {
			t.Fatalf("nonzero hash of length %d: %v, %v", size, initial, err)
		}
	}
	if _, err := initialPush(strings.Repeat("a", 41)); err == nil {
		t.Fatal("invalid hash accepted")
	}
}

func TestReleasePlan(t *testing.T) {
	const changelog = "# Changelog\r\n\r\n## 0.10.0\r\n\r\n### Added\r\n\r\n- A feature.\r\n\r\n## 0.9.0\r\n\r\n- Earlier change.\r\n"
	for _, tt := range []struct {
		name, before, after, changelog, tag, notes string
		wantErr                                    bool
	}{
		{"bump", "0.9.9", "0.10.0", changelog, "v0.10.0", "### Added\n\n- A feature.", false},
		{"unchanged", "0.10.0", "0.10.0", "", "", "", false},
		{"downgrade", "0.10.0", "0.9.0", changelog, "", "", false},
		{"first version", "", "0.9.0", changelog, "v0.9.0", "- Earlier change.", false},
		{"missing notes", "0.10.0", "0.11.0", changelog, "", "", true},
		{"empty notes", "0.10.0", "0.11.0", "## 0.11.0\n\n## 0.10.0\n", "", "", true},
		{"invalid version", "0.10.0", "0.11.0-rc.1", changelog, "", "", true},
		{"leading zero", "0.10.0", "0.011.0", changelog, "", "", true},
	} {
		t.Run(tt.name, func(t *testing.T) {
			tag, notes, err := releasePlan(tt.before, tt.after, tt.changelog)
			if (err != nil) != tt.wantErr || tag != tt.tag || notes != tt.notes {
				t.Fatalf("releasePlan() = %q, %q, %v; want %q, %q, error=%v", tag, notes, err, tt.tag, tt.notes, tt.wantErr)
			}
		})
	}
}
