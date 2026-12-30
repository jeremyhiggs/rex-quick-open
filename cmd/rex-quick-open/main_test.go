package main

import (
	"bytes"
	"encoding/json"
	"os"
	"os/exec"
	"path/filepath"
	"runtime"
	"strings"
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

func TestPluginInfo(t *testing.T) {
	if os.Getenv("REX_QO_TEST_PLUGIN_INFO") == "1" {
		if err := run([]string{"plugin-info"}); err != nil {
			t.Fatal(err)
		}
		return
	}
	home := t.TempDir()
	exe, err := os.Executable()
	if err != nil {
		t.Fatal(err)
	}
	link := filepath.Join(home, "quick-open")
	if err := os.Symlink(exe, link); err != nil {
		t.Fatal(err)
	}
	real, err := filepath.EvalSymlinks(exe)
	if err != nil {
		t.Fatal(err)
	}
	rex := filepath.Join(home, "rex")
	shell := filepath.Join(home, "shell")
	if err := os.WriteFile(rex, []byte("#!/bin/sh\nexit 0\n"), 0755); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(shell, []byte("#!/bin/sh\necho yes > \"$HOME/probe\"\nexport PATH=\"$HOME\"; exec /bin/sh -c \"$2\"\n"), 0755); err != nil {
		t.Fatal(err)
	}
	t.Setenv("REX_QO_TEST_PLUGIN_INFO", "1")
	t.Setenv("HOME", home)
	t.Setenv("SHELL", shell)
	for _, tc := range []struct{ path, clean, cli string }{{".:" + home + ":bin::", home, rex}, {"/missing", "/missing", ""}, {"", "", ""}} {
		t.Setenv("PATH", tc.path)
		cmd := exec.Command(link, "-test.run=^TestPluginInfo$")
		cmd.Dir = home
		out, err := cmd.CombinedOutput()
		if err != nil {
			t.Fatalf("plugin-info: %v: %s", err, out)
		}
		var info map[string]string
		if err := json.NewDecoder(bytes.NewReader(out)).Decode(&info); err != nil {
			t.Fatal(err)
		}
		if info["helper"] != real || info["rex"] != tc.cli || info["version"] != strings.TrimSpace(version) || info["path"] != tc.clean || info["platform"] != runtime.GOOS {
			t.Fatalf("wrong plugin metadata: %v", info)
		}
	}
	if _, err := os.Stat(filepath.Join(home, "probe")); !os.IsNotExist(err) {
		t.Fatal("plugin-info ran shell startup files")
	}
	path, err := loginViewerPath(t.Context())
	if err != nil {
		t.Fatal(err)
	}
	if got := pathInfo(path); got["rex"] != rex || got["path"] != home {
		t.Fatalf("login lookup: %v", got)
	}
	if err := os.Remove(rex); err != nil {
		t.Fatal(err)
	}
	if got := pathInfo(path); got["rex"] != "" || got["path"] != home {
		t.Fatalf("missing CLI must not hide viewers: %v", got)
	}
}
