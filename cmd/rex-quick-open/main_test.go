package main

import (
	"bytes"
	"os"
	"path/filepath"
	"runtime"
	"testing"
)

func TestOpenFlagsWithOrWithoutSubcommand(t *testing.T) {
	if runtime.GOOS == "windows" {
		t.Skip("shell fixture is Unix-specific")
	}
	dir := t.TempDir()
	rex, output := filepath.Join(dir, "rex"), filepath.Join(dir, "args")
	if err := os.WriteFile(rex, []byte("#!/bin/sh\nprintf '%s\\n' \"$@\" > \"$REX_TEST_ARGS\"\n"), 0755); err != nil {
		t.Fatal(err)
	}
	t.Setenv("REX_TEST_ARGS", output)
	flags := []string{"--rex", rex, "--path", "a b.md", "--viewer", "bat"}
	for _, args := range [][]string{flags, append([]string{"open"}, flags...)} {
		if err := run(args); err != nil {
			t.Fatal(err)
		}
		out, err := os.ReadFile(output)
		if err != nil || !bytes.Contains(out, []byte(`{"path":"a b.md","viewer":"bat"}`)) {
			t.Fatalf("unexpected Rex arguments: %q, %v", out, err)
		}
	}
	if err := run([]string{"open", "--rex", rex, "--path", "a b.md", "--action", "finder"}); err != nil {
		t.Fatal(err)
	}
	out, err := os.ReadFile(output)
	if err != nil || !bytes.Contains(out, []byte(`{"path":"a b.md","action":"finder"}`)) {
		t.Fatalf("unexpected Rex action arguments: %q, %v", out, err)
	}
	if err := run([]string{"open", "--rex", rex, "--start-line", "3", "--end-line", "5"}); err != nil {
		t.Fatal(err)
	}
	out, err = os.ReadFile(output)
	if err != nil || !bytes.Contains(out, []byte(`{"start_line":3,"end_line":5}`)) {
		t.Fatalf("unexpected Rex preview arguments: %q, %v", out, err)
	}
	for _, args := range [][]string{
		{"--action", "finder"},
		{"--path", "file", "--action", "finder", "--viewer", "bat"},
		{"--path", "file", "--action", "unknown"},
		{"--path", "file", "--viewer", "bat", "--start-line", "1"},
		{"--end-line", "1"},
		{"--start-line", "2", "--end-line", "1"},
	} {
		if err := run(append([]string{"open", "--rex", rex}, args...)); err == nil {
			t.Fatalf("accepted invalid open flags: %v", args)
		}
	}
}
