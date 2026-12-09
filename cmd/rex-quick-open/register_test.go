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
	const original = "-- user's existing configuration mentions -- rex-quick-open:start\n"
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
		if !strings.HasPrefix(string(data), original) || strings.Count(string(data), "\n-- rex-quick-open:start\n") != 1 || !strings.Contains(string(data), "helper = "+luaString(exe)) {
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
	// Keep any edit that the user saves while we check the new config.
	if err := os.WriteFile(rex, []byte("#!/bin/sh\nprintf 'editor save\\n' > \"$REX_TEST_CONFIG\"\n"), 0755); err != nil {
		t.Fatal(err)
	}
	t.Setenv("REX_TEST_CONFIG", config)
	if err := register(args); err == nil || !strings.Contains(err.Error(), "changed during validation") {
		t.Fatalf("concurrent edit not detected: %v", err)
	}
	if after, err := os.ReadFile(config); err != nil || string(after) != "editor save\n" {
		t.Fatal("concurrent edit was overwritten")
	}

	const ambiguous = "-- rex-quick-open:start\n-- rex-quick-open:end\n-- rex-quick-open:start\n-- rex-quick-open:end\n"
	if err := os.WriteFile(config, []byte(ambiguous), 0600); err != nil {
		t.Fatal(err)
	}
	if err := register(args); err == nil || !strings.Contains(err.Error(), "ambiguous") {
		t.Fatalf("ambiguous markers accepted: %v", err)
	}
	if after, err := os.ReadFile(config); err != nil || string(after) != ambiguous {
		t.Fatal("ambiguous configuration was changed")
	}
	link := filepath.Join(root, "dangling.lua")
	if err := os.Symlink(filepath.Join(root, "missing.lua"), link); err != nil {
		t.Fatal(err)
	}
	if err := register([]string{"--config", link}); err == nil {
		t.Fatal("unresolved config symlink accepted")
	}
	if info, err := os.Lstat(link); err != nil || info.Mode()&os.ModeSymlink == 0 {
		t.Fatal("unresolved symlink was replaced")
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
if [ "$1" = --autostart=false ] && [ "$2" = api ] && [ "$3" = call ] && [ "$4" = client.action ] && [ "$5" = '{"action":"quick_open_backend","args":{"operation":"registration"}}' ]; then
  printf '{"result":{"config_file":"%s","helper":"%s"},"client_actions":[]}\n' "$REX_TEST_CONFIG" "$REX_TEST_EXE"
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
	config := filepath.Join(root, "config", "rex", "init.lua")
	t.Setenv("REX_TEST_CONFIG", config)
	exe, err := os.Executable()
	if err != nil {
		t.Fatal(err)
	}
	t.Setenv("REX_TEST_EXE", exe)
	if err := run([]string{"register"}); err != nil {
		t.Fatal(err)
	}
	for _, path := range []string{config, marker} {
		if _, err := os.Stat(path); err != nil {
			t.Fatal(err)
		}
	}
	t.Setenv("REX_TEST_CONFIG", filepath.Join(root, "other.lua"))
	if err := run([]string{"register"}); err == nil || !strings.Contains(err.Error(), "did not load this") {
		t.Fatalf("wrong active config reported as success: %v", err)
	}
}
