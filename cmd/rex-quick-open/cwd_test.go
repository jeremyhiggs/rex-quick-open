package main

import (
	"context"
	"os"
	"os/exec"
	"path/filepath"
	"runtime"
	"strconv"
	"strings"
	"testing"
)

func TestLsofCWD(t *testing.T) {
	cwd, err := filepath.Abs("worktree with spaces 世界")
	if err != nil {
		t.Fatal(err)
	}
	if got := lsofCWD([]byte("p123\x00\nf cwd\x00n" + strings.ReplaceAll(cwd, `\`, `\\`) + "\x00\n")); got != cwd {
		t.Fatalf("cwd = %q, want %q", got, cwd)
	}
	if got := lsofCWD([]byte("p123\x00\nf cwd\x00nrelative\x00\n")); got != "" {
		t.Fatalf("accepted relative cwd: %q", got)
	}
	if _, err := loginCWD(context.Background(), "-1"); err == nil {
		t.Fatal("invalid process ID accepted")
	}
}

func TestDecodeLsofPath(t *testing.T) {
	for input, want := range map[string]string{
		`/worktree/a\\b\n世界`:     "/worktree/a\\b\n世界",
		`/worktree/\xe4\xb8\x96`: "/worktree/世",
		`/worktree/^`:            "/worktree/^",
		`/worktree/^A`:           "",
		`/worktree/\q`:           "",
	} {
		if got := decodeLsofPath(input); got != want {
			t.Errorf("decodeLsofPath(%q) = %q, want %q", input, got, want)
		}
	}
}

func TestLsofCWDActual(t *testing.T) {
	if runtime.GOOS != "darwin" {
		t.Skip("macOS login wrapper fallback")
	}
	dir := filepath.Join(t.TempDir(), "space\\name\n世界")
	if err := os.Mkdir(dir, 0700); err != nil {
		t.Fatal(err)
	}
	t.Chdir(dir)
	want, err := filepath.EvalSymlinks(dir)
	if err != nil {
		t.Fatal(err)
	}
	out, err := exec.Command("/usr/sbin/lsof", "-a", "-p", strconv.Itoa(os.Getpid()), "-d", "cwd", "-F0n").Output()
	if err != nil {
		t.Fatal(err)
	}
	if got := lsofCWD(out); got != want {
		t.Fatalf("cwd = %q, want %q", got, want)
	}
}
