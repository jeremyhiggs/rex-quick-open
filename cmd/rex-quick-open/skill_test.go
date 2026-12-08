package main

import (
	"bytes"
	"testing"
)

func TestShowSkill(t *testing.T) {
	for _, args := range [][]string{nil, {"show"}} {
		var output bytes.Buffer
		if err := showSkill(args, &output); err != nil {
			t.Fatal(err)
		}
		if !bytes.Equal(output.Bytes(), skill) || !bytes.Contains(output.Bytes(), []byte("name: rex-quick-open")) {
			t.Fatal("skill command did not print the embedded skill exactly")
		}
	}
	var output bytes.Buffer
	if err := showSkill([]string{"install"}, &output); err == nil || output.Len() != 0 {
		t.Fatal("unexpected skill subcommand accepted")
	}
}
