package main

import (
	"bytes"
	"os"
	"os/exec"
	"path/filepath"
	"runtime"
	"strings"
	"testing"
)

const pickerConfigReport = `actions=$(sed -n 's/^[[:space:]]*require("\([^"]*\)").*/\1/p' "$3" | grep '^rex_quick_open_')
test -s "${3%/*}/$actions.lua" || exit 1
module=$(sed -n 's/.*module = "\([^"]*\)".*/\1/p' "$3")
test -s "${3%/*}/$module.lua" || exit 1
printf '{"plugins":[{"name":"quick-open-block","module":"%s","enabled":true}]}\n' "$module"
`

const rexVersionReport = `if [ "$1" = version ] && [ "$2" = --json ]; then
  printf '{"rex_version":"%s"}\n' "${REX_TEST_CLI_VERSION:-1.1.0-preview.3}"
  exit 0
fi
`

const guardedRegistration = "\n-- rex-quick-open:start\nif rex.plugin then\n"

func TestRexVersionSupported(t *testing.T) {
	for _, tc := range []struct {
		version string
		want    bool
	}{
		{"1.0.10", false},
		{"1.0.99-preview.10", false},
		{"1.1.0-preview.1", true},
		{"1.1.0-preview.2", true},
		{"1.1.0-preview.3", true},
		{"1.1.0-preview.3+build.65", true},
		{"1.1.0-preview.10", true},
		{"1.1.0-rc.1", true},
		{"1.1.0", true},
		{"1.2.0-preview.1", true},
		{"2.0.0", true},
		{"1.1.0-preview..3", false},
		{"1.1.0-", false},
		{"", false},
	} {
		if got := rexVersionSupported(tc.version); got != tc.want {
			t.Errorf("rexVersionSupported(%q) = %v, want %v", tc.version, got, tc.want)
		}
	}
}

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
	if err := os.WriteFile(rex, []byte("#!/bin/sh\n"+rexVersionReport+"printf 'sample Rex warning\\n' >&2\n"+pickerConfigReport), 0755); err != nil {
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
	t.Setenv("REX_TEST_CLI_VERSION", "1.0.10")
	if err := register(args); err == nil || !strings.Contains(err.Error(), "Rex CLI "+minimumRexVersion) {
		t.Fatalf("expected rejection of an old Rex CLI, got %v", err)
	}
	if data, err := os.ReadFile(config); err != nil || string(data) != original {
		t.Fatal("config changed with an old Rex CLI")
	}
	if modules, err := filepath.Glob(filepath.Join(root, "rex_quick_open_block_*.lua")); err != nil || len(modules) != 0 {
		t.Fatal("picker module was written with an old Rex CLI")
	}
	t.Setenv("REX_TEST_CLI_VERSION", "1.1.0-preview.1")
	for i := 0; i < 2; i++ {
		if err := register(args); err != nil {
			t.Fatal(err)
		}
		data, err := os.ReadFile(config)
		if err != nil {
			t.Fatal(err)
		}
		if !strings.HasPrefix(string(data), original) ||
			strings.Count(string(data), "\n-- rex-quick-open:start\n") != 1 ||
			!strings.Contains(string(data), guardedRegistration) ||
			!strings.Contains(string(data), `require("rex_quick_open_`) ||
			strings.Contains(string(data), "helper = ") || len(data) > len(original)+300 {
			t.Fatal("expected one guarded registration with the existing executable and user configuration")
		}
	}
	release := strings.ReplaceAll(strings.TrimSpace(version), ".", "_")
	actionFile := filepath.Join(root, "rex_quick_open_"+release+".lua")
	source, err := os.ReadFile(actionFile)
	if err != nil || !bytes.Contains(source, plugin) || !bytes.Contains(source, []byte("helper = "+luaString(exe))) {
		t.Fatalf("action module missing code or helper: %v", err)
	}
	t.Run("migrate the former picker plugin name", func(t *testing.T) {
		current, err := os.ReadFile(config)
		if err != nil {
			t.Fatal(err)
		}
		old := strings.NewReplacer("quick-open-block", "quick-open-picker", "rex_quick_open_block_", "rex_quick_open_picker_").Replace(string(current))
		if old == string(current) {
			t.Fatal("missing block declaration")
		}
		if err := os.WriteFile(config, []byte(old), 0600); err != nil {
			t.Fatal(err)
		}
		if err := register(args); err != nil {
			t.Fatal(err)
		}
		if got, err := os.ReadFile(config); err != nil || !bytes.Equal(got, current) {
			t.Fatal("did not replace the former picker declaration")
		}
	})
	t.Run("upgrade inline registrations in place", func(t *testing.T) {
		const suffix = "-- configuration after the registration\n"
		for _, guard := range []string{"do", "if rex.plugin then"} {
			old := original + "-- rex-quick-open:start\n" + guard + "\nlocal setup = (function()\n" + string(plugin) + "\nend)()\nsetup({helper = 'old'})\nend\n-- rex-quick-open:end\n" + suffix
			if err := os.WriteFile(config, []byte(old), 0600); err != nil {
				t.Fatal(err)
			}
			if err := register(args); err != nil {
				t.Fatal(err)
			}
			got, err := os.ReadFile(config)
			if err != nil || !bytes.HasPrefix(got, []byte(original)) || !bytes.HasSuffix(got, []byte(suffix)) || bytes.Contains(got, plugin) || bytes.Count(got, []byte("require(")) != 1 {
				t.Fatalf("migration did not preserve surrounding config: %v", err)
			}
		}
	})
	t.Run("config checks for a callable plugin", func(t *testing.T) {
		lua, err := exec.LookPath("lua")
		if err != nil {
			t.Skip("Lua is unavailable")
		}
		cmd := exec.Command(lua, "-", config)
		cmd.Dir = root
		cmd.Stdin = strings.NewReader(`
local load_config = assert(loadfile(arg[1]))
rex = {}
load_config()

local actions, bindings, plugins = 0, 0, 0
rex.action = function() actions = actions + 1 end
rex.bind = function() bindings = bindings + 1 end
rex.plugin = setmetatable({}, {
  __call = function(_, spec)
    assert(spec.name == "quick-open-block")
    plugins = plugins + 1
  end,
})
load_config()
assert(actions > 0 and bindings > 0 and plugins == 1)
`)
		if out, err := cmd.CombinedOutput(); err != nil {
			t.Fatalf("load Quick Open config: %v\n%s", err, out)
		}
	})
	if _, err := os.Stat(filepath.Join(root, ".local", "bin")); !os.IsNotExist(err) {
		t.Fatal("register created a separate installation directory")
	}
	blockFile := filepath.Join(root, "rex_quick_open_block_"+release+".lua")
	data, err := os.ReadFile(blockFile)
	if err != nil || string(data) != generatedHeader+string(blockPlugin) {
		t.Fatal("register did not install the embedded picker")
	}
	t.Run("replace only generated modules from this release", func(t *testing.T) {
		for _, file := range []string{actionFile, blockFile} {
			if err := os.WriteFile(file, []byte(generatedHeader+"-- old build"), 0600); err != nil {
				t.Fatal(err)
			}
		}
		if err := register(args); err != nil {
			t.Fatal(err)
		}
		for file, want := range map[string][]byte{actionFile: source, blockFile: data} {
			if got, err := os.ReadFile(file); err != nil || !bytes.Equal(got, want) {
				t.Fatalf("module did not update: %s", file)
			}
		}
		if err := os.WriteFile(actionFile, []byte("-- user file"), 0600); err != nil {
			t.Fatal(err)
		}
		if err := register(args); err == nil {
			t.Fatal("accepted an unrelated file")
		}
		if got, err := os.ReadFile(actionFile); err != nil || string(got) != "-- user file" {
			t.Fatal("changed a user file")
		}
		if err := os.WriteFile(actionFile, source, 0600); err != nil {
			t.Fatal(err)
		}
	})
	t.Run("config symlink", func(t *testing.T) {
		dotfiles := t.TempDir()
		target := filepath.Join(dotfiles, "init.lua")
		if err := os.WriteFile(target, []byte(original), 0600); err != nil {
			t.Fatal(err)
		}
		link := filepath.Join(root, "linked.lua")
		if err := os.Symlink(target, link); err != nil {
			t.Fatal(err)
		}
		if err := register([]string{"--config", link}); err != nil {
			t.Fatal(err)
		}
		if got, err := os.ReadFile(actionFile); err != nil || !bytes.Equal(got, source) {
			t.Fatal("alternate config replaced the live action module")
		}
		if err := register([]string{"--config", link}); err != nil {
			t.Fatal(err)
		}
		if got, err := os.Readlink(link); err != nil || got != target {
			t.Fatalf("config link = %q, %v", got, err)
		}
		if data, err := os.ReadFile(target); err != nil ||
			!bytes.HasPrefix(data, []byte(original)) || !bytes.Contains(data, []byte(guardedRegistration)) {
			t.Fatalf("registration was not written through the symlink: %v", err)
		}
		if misplaced, err := filepath.Glob(filepath.Join(dotfiles, "rex_quick_open_*.lua")); err != nil || len(misplaced) != 0 {
			t.Fatalf("picker modules in symlink target directory: %v, %v", misplaced, err)
		}
	})
	before, err := os.ReadFile(config)
	if err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(rex, []byte("#!/bin/sh\n"+rexVersionReport+"printf '{\"plugins\":[]}\\n'\n"), 0755); err != nil {
		t.Fatal(err)
	}
	for _, file := range []string{actionFile, blockFile} {
		if err := os.WriteFile(file, []byte(generatedHeader+"-- working build"), 0600); err != nil {
			t.Fatal(err)
		}
	}
	if err := register([]string{"--config", config}); err == nil {
		t.Fatal("invalid configuration was registered")
	}
	for _, file := range []string{actionFile, blockFile} {
		if got, err := os.ReadFile(file); err != nil || string(got) != generatedHeader+"-- working build" {
			t.Fatalf("changed %s after a failed check", file)
		}
	}
	if staged, err := filepath.Glob(filepath.Join(root, "rex_quick_open_check_*.lua")); err != nil || len(staged) > 0 {
		t.Fatalf("staging cleanup failed: %v %v", staged, err)
	}
	after, err := os.ReadFile(config)
	if err != nil || string(before) != string(after) {
		t.Fatal("config changed after validation failure")
	}
	// Keep any edit that the user saves while we check the new config.
	if err := os.WriteFile(rex, []byte("#!/bin/sh\n"+rexVersionReport+"printf 'editor save\\n' > \"$REX_TEST_CONFIG\"\n"+pickerConfigReport), 0755); err != nil {
		t.Fatal(err)
	}
	for _, file := range []string{actionFile, blockFile} {
		t.Setenv("REX_TEST_CONFIG", file)
		if file == actionFile {
			if err := os.Remove(file); err != nil {
				t.Fatal(err)
			}
		}
		if err := register(args); err == nil {
			t.Fatal("missed concurrent module write")
		}
		if got, err := os.ReadFile(file); err != nil || string(got) != "editor save\n" {
			t.Fatal("overwrote concurrent module change")
		}
		if file == actionFile {
			if got, err := os.ReadFile(blockFile); err != nil || string(got) != generatedHeader+"-- working build" {
				t.Fatal("partially installed modules")
			}
		}
		if err := os.WriteFile(file, []byte(generatedHeader+"-- working build"), 0600); err != nil {
			t.Fatal(err)
		}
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

func TestRegisterReloadsConfig(t *testing.T) {
	if runtime.GOOS == "windows" {
		t.Skip("shell fixture is Unix-specific")
	}
	root, err := filepath.EvalSymlinks(t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	toolDir := filepath.Join(root, "tools")
	if err := os.Mkdir(toolDir, 0755); err != nil {
		t.Fatal(err)
	}
	stub := "#!/bin/sh\n" + rexVersionReport + `
if [ "$1" = config ] && [ "$2" = check ]; then
` + pickerConfigReport + `
  exit 0
fi
if [ "$1" = --autostart=false ] && [ "$2" = server ] && [ "$3" = status ] && [ "$4" = --json ]; then
  printf '{"rex_version":"%s","plugins":' "$REX_TEST_SERVER_VERSION"
  if [ -n "$REX_TEST_UPGRADE" ]; then
    pid=1234
    if [ -f "$REX_TEST_RELOAD" ]; then
      if [ -f "$REX_TEST_UPGRADE" ]; then
        pid=2345
      else
        touch "$REX_TEST_UPGRADE"
      fi
    fi
    printf '[{"name":"quick-open-block","pid":%s,"creators":["com.github.jeremyhiggs.quick-open"]}]' "$pid"
  elif [ -f "$REX_TEST_RELOAD" ]; then
    printf '[{"name":"quick-open-block","pid":1234,"creators":["com.github.jeremyhiggs.quick-open"]}]'
  else
    printf '[]'
  fi
  printf '}\n'
  exit 0
fi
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
	t.Setenv("REX_TEST_SERVER_VERSION", "1.0.10")
	if err := run([]string{"register"}); err == nil || !strings.Contains(err.Error(), "Rex Server "+minimumRexVersion) {
		t.Fatalf("expected rejection of an old running Rex server, got %v", err)
	}
	if _, err := os.Stat(filepath.Dir(config)); !os.IsNotExist(err) {
		t.Fatalf("registration created the config directory before checking the server: %v", err)
	}
	const original = "-- existing Rex config\n"
	if err := os.MkdirAll(filepath.Dir(config), 0700); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(config, []byte(original), 0600); err != nil {
		t.Fatal(err)
	}
	t.Setenv("REX_TEST_SERVER_VERSION", "v1.1.0-preview.1+sample")
	if err := run([]string{"register"}); err == nil || !strings.Contains(err.Error(), minimumRexServerPreview) {
		t.Fatalf("expected rejection of preview 1 with a compatible CLI, got %v", err)
	}
	if data, err := os.ReadFile(config); err != nil || string(data) != original {
		t.Fatal("registration changed the config for preview 1")
	}
	if entries, err := os.ReadDir(filepath.Dir(config)); err != nil || len(entries) != 1 {
		t.Fatalf("registration added files for preview 1: %v, %v", entries, err)
	}
	if _, err := os.Stat(marker); !os.IsNotExist(err) {
		t.Fatalf("registration attempted a reload on preview 1: %v", err)
	}
	t.Setenv("REX_TEST_SERVER_VERSION", "1.1.0-preview.2")
	if err := run([]string{"register"}); err != nil {
		t.Fatal(err)
	}
	for _, path := range []string{config, marker} {
		if _, err := os.Stat(path); err != nil {
			t.Fatal(err)
		}
	}
	current, err := os.ReadFile(config)
	if err != nil {
		t.Fatal(err)
	}
	release := strings.ReplaceAll(strings.TrimSpace(version), ".", "_")
	old := bytes.ReplaceAll(current, []byte("_"+release), []byte("_0_0_1"))
	if bytes.Equal(current, old) {
		t.Fatal("test config has no picker module declaration")
	}
	if err := os.WriteFile(config, old, 0600); err != nil {
		t.Fatal(err)
	}
	if err := os.Remove(marker); err != nil {
		t.Fatal(err)
	}
	upgrade := filepath.Join(root, "waiting-for-upgrade")
	t.Setenv("REX_TEST_UPGRADE", upgrade)
	if err := run([]string{"register"}); err != nil {
		t.Fatal(err)
	}
	if _, err := os.Stat(upgrade); err != nil {
		t.Fatal("registration did not wait for the old picker process to be replaced")
	}
	if updated, err := os.ReadFile(config); err != nil || !bytes.Equal(updated, current) {
		t.Fatalf("registration did not replace the old block with the guarded block: %v", err)
	}
	if err := os.Remove(marker); err != nil {
		t.Fatal(err)
	}
	if err := os.Remove(upgrade); err != nil {
		t.Fatal(err)
	}
	blockFile := filepath.Join(filepath.Dir(config), "rex_quick_open_block_"+release+".lua")
	if err := os.WriteFile(blockFile, []byte(generatedHeader+"-- prior build"), 0600); err != nil {
		t.Fatal(err)
	}
	if err := run([]string{"register"}); err != nil {
		t.Fatal(err)
	}
	if _, err := os.Stat(upgrade); err != nil {
		t.Fatal("did not wait for a new block process after a same-version update")
	}
	t.Setenv("REX_TEST_UPGRADE", "")
	former := strings.NewReplacer("quick-open-block", "quick-open-picker", "rex_quick_open_block_", "rex_quick_open_picker_").Replace(string(current))
	if err := os.WriteFile(config, []byte(former), 0600); err != nil {
		t.Fatal(err)
	}
	if err := os.Remove(marker); err != nil {
		t.Fatal(err)
	}
	if err := run([]string{"register"}); err != nil {
		t.Fatal(err)
	}
	if got, err := os.ReadFile(config); err != nil || !bytes.Equal(got, current) {
		t.Fatal("live registration retained old picker")
	}
	t.Setenv("REX_TEST_CONFIG", filepath.Join(root, "other.lua"))
	if err := run([]string{"register"}); err == nil || !strings.Contains(err.Error(), "did not load this") {
		t.Fatalf("wrong active config reported as success: %v", err)
	}
}
