package main

import (
	"os"
	"path/filepath"
	"runtime"
	"strings"
	"testing"
)

func TestRegisterPreservesConfig(t *testing.T) {
	if runtime.GOOS == "windows" {
		t.Skip("shell fixture is Unix-specific")
	}
	root := t.TempDir()
	tools := filepath.Join(root, "tools")
	if err := os.Mkdir(tools, 0755); err != nil {
		t.Fatal(err)
	}
	rex := filepath.Join(tools, "rex")
	if err := os.WriteFile(rex, []byte("#!/bin/sh\n[ \"$1\" = config ] && [ \"$2\" = check ]\n"), 0755); err != nil {
		t.Fatal(err)
	}
	t.Setenv("PATH", tools+string(os.PathListSeparator)+os.Getenv("PATH"))
	t.Setenv("HOME", root)
	config := filepath.Join(root, "init.lua")
	const original = "-- user's existing configuration\n"
	if err := os.WriteFile(config, []byte(original), 0600); err != nil {
		t.Fatal(err)
	}
	exe, err := os.Executable()
	if err != nil {
		t.Fatal(err)
	}
	args := []string{"--config", config}
	for i := 0; i < 2; i++ {
		if err := register(args); err != nil {
			t.Fatal(err)
		}
		data, err := os.ReadFile(config)
		if err != nil {
			t.Fatal(err)
		}
		if !strings.HasPrefix(string(data), original) || strings.Count(string(data), "-- rex-quick-open:start") != 1 || !strings.Contains(string(data), "helper = "+luaString(exe)) {
			t.Fatal("config did not preserve the original and register the existing executable exactly once")
		}
	}
	if _, err := os.Stat(filepath.Join(root, ".local", "bin")); !os.IsNotExist(err) {
		t.Fatal("register created a separate installation directory")
	}
	before, err := os.ReadFile(config)
	if err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(rex, []byte("#!/bin/sh\nexit 1\n"), 0755); err != nil {
		t.Fatal(err)
	}
	if err := register([]string{"--config", config}); err == nil {
		t.Fatal("invalid configuration was registered")
	}
	after, err := os.ReadFile(config)
	if err != nil || string(before) != string(after) {
		t.Fatal("config changed after validation failure")
	}
}

func TestRegisterReloadsPalette(t *testing.T) {
	if runtime.GOOS == "windows" {
		t.Skip("shell fixture is Unix-specific")
	}
	root := t.TempDir()
	toolDir := filepath.Join(root, "tools")
	if err := os.Mkdir(toolDir, 0755); err != nil {
		t.Fatal(err)
	}
	stub := `#!/bin/sh
if [ "$1" = config ] && [ "$2" = check ]; then exit 0; fi
if [ "$1" = --autostart=false ] && [ "$2" = config ] && [ "$3" = reload ]; then
  touch "$REX_TEST_RELOAD"
  exit 0
fi
exit 1
`
	if err := os.WriteFile(filepath.Join(toolDir, "rex"), []byte(stub), 0755); err != nil {
		t.Fatal(err)
	}
	t.Setenv("PATH", toolDir+string(os.PathListSeparator)+os.Getenv("PATH"))
	t.Setenv("HOME", root)
	t.Setenv("XDG_CONFIG_HOME", filepath.Join(root, "config"))
	t.Setenv("REX_CONFIG", "")
	marker := filepath.Join(root, "reloaded")
	t.Setenv("REX_TEST_RELOAD", marker)
	if err := run([]string{"register"}); err != nil {
		t.Fatal(err)
	}
	for _, path := range []string{filepath.Join(root, "config", "rex", "init.lua"), marker} {
		if _, err := os.Stat(path); err != nil {
			t.Fatal(err)
		}
	}
}
