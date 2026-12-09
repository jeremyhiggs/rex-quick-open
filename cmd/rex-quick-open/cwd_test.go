package main

import (
	"context"
	"path/filepath"
	"testing"
)

func TestLsofCWD(t *testing.T) {
	cwd, err := filepath.Abs("worktree with spaces 世界")
	if err != nil {
		t.Fatal(err)
	}
	if got := lsofCWD([]byte("p123\x00\nf cwd\x00n" + cwd + "\x00\n")); got != cwd {
		t.Fatalf("cwd = %q, want %q", got, cwd)
	}
	if got := lsofCWD([]byte("p123\x00\nf cwd\x00nrelative\x00\n")); got != "" {
		t.Fatalf("accepted relative cwd: %q", got)
	}
	if _, err := loginCWD(context.Background(), "-1"); err == nil {
		t.Fatal("invalid process ID accepted")
	}
}
