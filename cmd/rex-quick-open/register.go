package main

import (
	"bytes"
	"context"
	"crypto/sha256"
	_ "embed"
	"encoding/json"
	"errors"
	"flag"
	"fmt"
	goversion "go/version"
	"os"
	"os/exec"
	"path/filepath"
	"regexp"
	"runtime"
	"slices"
	"strconv"
	"strings"
	"time"
)

//go:embed rex/quick_open.lua
var plugin []byte

//go:embed rex/quick_open_picker.lua
var pickerPlugin []byte

const pickerPluginName = "quick-open-picker"
const pickerCreatorName = "com.github.jeremyhiggs.quick-open"
const minimumRexVersion = "1.1.0"
const minimumRexServerPreview = minimumRexVersion + "-preview.2"

var rexVersionPattern = regexp.MustCompile(`^v?([0-9]+\.[0-9]+\.[0-9]+)(?:-[0-9A-Za-z-]+(?:\.[0-9A-Za-z-]+)*)?(?:\+[0-9A-Za-z-]+(?:\.[0-9A-Za-z-]+)*)?$`)

func rexVersionSupported(value string) bool {
	match := rexVersionPattern.FindStringSubmatch(value)
	// The release number admits its previews. Rex checks Lua block support separately.
	return match != nil && goversion.Compare("go"+match[1], "go"+minimumRexVersion) >= 0
}

func rexServerVersionSupported(value string) bool {
	if !rexVersionSupported(value) {
		return false
	}
	version, _, _ := strings.Cut(strings.TrimPrefix(value, "v"), "+")
	preview, ok := strings.CutPrefix(version, minimumRexVersion+"-preview.")
	if !ok {
		return true
	}
	number, _, _ := strings.Cut(preview, ".")
	build, err := strconv.ParseUint(number, 10, 64)
	return err == nil && build >= 2
}

type rexStatus struct {
	Version string `json:"rex_version"`
	Plugins []struct {
		Name     string
		PID      int
		Creators []string
	}
}

func (status rexStatus) pickerPID(ready bool) int {
	for _, plugin := range status.Plugins {
		if plugin.Name == pickerPluginName && plugin.PID > 0 && (!ready || slices.Contains(plugin.Creators, pickerCreatorName)) {
			return plugin.PID
		}
	}
	return 0
}

func checkRexVersion(component, executable string, args ...string) (rexStatus, error) {
	var report rexStatus
	cmd := exec.Command(executable, args...)
	out, err := cmd.Output()
	if err != nil {
		var exit *exec.ExitError
		if errors.As(err, &exit) && len(exit.Stderr) > 0 {
			return report, fmt.Errorf("cannot check %s version: %s", component, strings.TrimSpace(string(exit.Stderr)))
		}
		return report, fmt.Errorf("cannot check %s version: %w", component, err)
	}
	if err := json.Unmarshal(out, &report); err != nil {
		return report, fmt.Errorf("read %s version: %w", component, err)
	}
	if !rexVersionSupported(report.Version) {
		return report, fmt.Errorf("requires %s %s or later, found %q", component, minimumRexVersion, report.Version)
	}
	return report, nil
}

func installPicker(dir string) (string, error) {
	// Keep the old module in place while Rex checks the new config.
	digest := sha256.Sum256(pickerPlugin)
	module := fmt.Sprintf("rex_quick_open_picker_%x", digest[:12])
	path := filepath.Join(dir, module+".lua")
	file, err := os.OpenFile(path, os.O_WRONLY|os.O_CREATE|os.O_EXCL, 0600)
	if errors.Is(err, os.ErrExist) {
		existing, err := os.ReadFile(path)
		if err != nil {
			return "", err
		}
		if !bytes.Equal(existing, pickerPlugin) {
			return "", fmt.Errorf("different contents at Rex picker module path %s", path)
		}
		return module, nil
	}
	if err != nil {
		return "", err
	}
	_, writeErr := file.Write(pickerPlugin)
	if err := errors.Join(writeErr, file.Close()); err != nil {
		_ = os.Remove(path)
		return "", err
	}
	return module, nil
}

func checkPickerConfig(rexPath, candidate, module string) error {
	cmd := exec.Command(rexPath, "config", "check", candidate, "--json")
	out, err := cmd.Output()
	if err != nil {
		var exit *exec.ExitError
		if errors.As(err, &exit) && len(exit.Stderr) > 0 {
			return fmt.Errorf("config check failed: %s", strings.TrimSpace(string(exit.Stderr)))
		}
		if len(out) > 0 {
			return fmt.Errorf("config check failed: %s", strings.TrimSpace(string(out)))
		}
		return fmt.Errorf("config check failed: %w", err)
	}
	var report struct {
		Plugins []struct {
			Name    string
			Module  string
			Enabled bool
		}
	}
	if err := json.Unmarshal(out, &report); err != nil {
		return fmt.Errorf("read Rex config report: %w", err)
	}
	for _, entry := range report.Plugins {
		if entry.Name == pickerPluginName && entry.Module == module && entry.Enabled {
			return nil
		}
	}
	return errors.New("could not enable the Quick Open Lua block plugin. Check that this Rex build supports Lua blocks and remove any separate quick-open-picker declaration")
}

func waitForPicker(rexPath string, previousPID int) error {
	ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
	defer cancel()
	retry := time.NewTicker(100 * time.Millisecond)
	defer retry.Stop()
	startupError := errors.New("config reloaded but the Quick Open Lua block plugin did not start. Check rex server status")
	for {
		out, err := exec.CommandContext(ctx, rexPath, "--autostart=false", "server", "status", "--json").Output()
		if err != nil {
			if ctx.Err() != nil {
				return startupError
			}
			return fmt.Errorf("could not check the Quick Open plugin after reload: %w", err)
		}
		var status rexStatus
		if err := json.Unmarshal(out, &status); err != nil {
			return fmt.Errorf("read Rex plugin status: %w", err)
		}
		if pid := status.pickerPID(true); pid > 0 && pid != previousPID {
			return nil
		}
		select {
		case <-ctx.Done():
			return startupError
		case <-retry.C:
		}
	}
}

func stageConfig(dir, content string) (string, error) {
	file, err := os.CreateTemp(dir, ".quick-open-*.lua")
	if err != nil {
		return "", err
	}
	_, writeErr := file.WriteString(content)
	if err := errors.Join(writeErr, file.Close()); err != nil {
		_ = os.Remove(file.Name())
		return "", err
	}
	return file.Name(), nil
}

func luaString(s string) string {
	return `"` + strings.NewReplacer(`\`, `\\`, `"`, `\"`, "\n", `\n`, "\r", `\r`).Replace(s) + `"`
}

func register(args []string) error {
	f := flag.NewFlagSet("register", flag.ContinueOnError)
	config := f.String("config", "", "Rex init.lua path")
	if err := f.Parse(args); err != nil {
		return err
	}
	if f.NArg() != 0 {
		return errors.New("unexpected arguments")
	}
	// Use a separate config for test installs. Do not reload the live server
	// unless the user chose its normal config.
	reload := *config == "" && os.Getenv("REX_CONFIG") == ""
	if *config == "" {
		if p := os.Getenv("REX_CONFIG"); p != "" {
			*config = p
		} else {
			base, err := os.UserConfigDir()
			if err != nil {
				return err
			}
			if os.Getenv("XDG_CONFIG_HOME") != "" {
				base = os.Getenv("XDG_CONFIG_HOME")
			} else if home, e := os.UserHomeDir(); e == nil && os.PathSeparator == '/' {
				base = filepath.Join(home, ".config")
			}
			*config = filepath.Join(base, "rex", "init.lua")
		}
	}
	path, err := filepath.Abs(*config)
	if err != nil {
		return err
	}
	exe, err := os.Executable()
	if err != nil {
		return err
	}
	bin := filepath.Dir(exe)
	rexPath, err := exec.LookPath("rex")
	if err != nil {
		return fmt.Errorf("cannot find Rex CLI: %w", err)
	}
	if _, err := checkRexVersion("Rex CLI", rexPath, "version", "--json"); err != nil {
		return err
	}
	var previousPID int
	if reload {
		status, err := checkRexVersion("Rex Server", rexPath, "--autostart=false", "server", "status", "--json")
		if err != nil {
			return err
		}
		if !rexServerVersionSupported(status.Version) {
			return fmt.Errorf("requires Rex Server %s or later, found %q", minimumRexServerPreview, status.Version)
		}
		previousPID = status.pickerPID(false)
	}
	if err := os.MkdirAll(filepath.Dir(path), 0700); err != nil {
		return err
	}
	configDir, err := filepath.EvalSymlinks(filepath.Dir(path))
	if err != nil {
		return err
	}
	entry := filepath.Join(configDir, filepath.Base(path))
	path = entry
	if resolved, e := filepath.EvalSymlinks(path); e == nil {
		path = resolved
	} else if info, statErr := os.Lstat(path); statErr == nil && info.Mode()&os.ModeSymlink != 0 {
		return fmt.Errorf("cannot resolve Rex configuration symlink: %w", e)
	}
	original, err := os.ReadFile(path)
	if err != nil && !os.IsNotExist(err) {
		return err
	}
	existed := err == nil
	const start = "-- rex-quick-open:start"
	const end = "-- rex-quick-open:end"
	const guard = "if rex.plugin then"
	const setup = "\nlocal setup = (function()\n"
	content := string(original)
	var managed string
	a, b, offset := -1, -1, 0
	for _, line := range strings.SplitAfter(content, "\n") {
		switch strings.TrimRight(line, "\r\n") {
		case start:
			if a >= 0 {
				return errors.New("ambiguous Quick Open configuration markers")
			}
			a = offset
		case end:
			if a < 0 || b >= 0 {
				return errors.New("ambiguous Quick Open configuration markers")
			}
			b = offset + len(line)
		}
		offset += len(line)
	}
	if a >= 0 {
		if b < 0 {
			return errors.New("incomplete Quick Open configuration markers")
		}
		managed = strings.ReplaceAll(content[a:b], "\r\n", "\n")
		legacy := strings.HasPrefix(managed, start+"\ndo"+setup)
		guarded := strings.HasPrefix(managed, start+"\n"+guard+setup)
		if (!legacy && !guarded) || !strings.Contains(managed, "\nend)()\nsetup({helper = ") {
			return errors.New("configuration markers do not enclose a recognized Quick Open registration")
		}
		content = content[:a] + content[b:]
	}
	module, err := installPicker(configDir)
	if err != nil {
		return err
	}
	declaration := fmt.Sprintf("rex.plugin({ name = %q, module = %q })", pickerPluginName, module)
	if strings.Contains(managed, "\n"+declaration+"\n") {
		previousPID = 0
	}
	loader := fmt.Sprintf("\n%s\n%s%s%s\nend)()\nsetup({helper = %s, rex = %s, path = %s, config_file = %s, platform = %s})\n%s\nend\n%s\n", start, guard, setup, plugin, luaString(exe), luaString(rexPath), luaString(bin+string(os.PathListSeparator)+os.Getenv("PATH")), luaString(path), luaString(runtime.GOOS), declaration, end)
	content = strings.TrimRight(content, "\n") + loader
	// Rex loads modules from the directory of the config entry point.
	candidate, err := stageConfig(configDir, content)
	if err != nil {
		return err
	}
	defer os.Remove(candidate)
	if err := checkPickerConfig(rexPath, candidate, module); err != nil {
		return err
	}
	if targetDir := filepath.Dir(path); targetDir != configDir {
		// Stage the same contents beside the target for an atomic rename.
		candidate, err = stageConfig(targetDir, content)
		if err != nil {
			return err
		}
		defer os.Remove(candidate)
	}
	if info, e := os.Stat(path); e == nil {
		if err := os.Chmod(candidate, info.Mode().Perm()); err != nil {
			return err
		}
	}
	current, err := os.ReadFile(path)
	if err != nil && !os.IsNotExist(err) {
		return err
	}
	if existed != (err == nil) || !bytes.Equal(current, original) {
		return errors.New("configuration changed during validation; retry registration")
	}
	if existed {
		resolved, err := filepath.EvalSymlinks(entry)
		if err != nil || resolved != path {
			return errors.New("configuration path changed during validation; retry registration")
		}
	}
	if err := os.Rename(candidate, path); err != nil {
		return err
	}
	fmt.Printf("Using existing CLI: %s\nRegistered Quick Open File in %s\n", exe, path)
	if reload {
		cmd := exec.Command(rexPath, "--autostart=false", "config", "reload")
		out, err := cmd.CombinedOutput()
		if err != nil {
			return fmt.Errorf("registered, but Rex reload failed: %s. Run rex config reload on this host", strings.TrimSpace(string(out)))
		}
		// The server may use a config this process cannot see. Check that the
		// loaded action points to the config and binary we just set up.
		result, err := exec.Command(rexPath, "--autostart=false", "api", "call", "client.action", `{"action":"quick_open_backend","args":{"operation":"registration"}}`).Output()
		var loaded struct {
			Result struct {
				ConfigFile string `json:"config_file"`
				Helper     string `json:"helper"`
			} `json:"result"`
		}
		if err != nil || json.Unmarshal(result, &loaded) != nil || loaded.Result.ConfigFile != path || loaded.Result.Helper != exe {
			return errors.New("server did not load this Quick Open registration; use --config PATH for the active Rex configuration, then reload it")
		}
		if err := waitForPicker(rexPath, previousPID); err != nil {
			return err
		}
		fmt.Printf("Rex configuration reloaded: %s\n", strings.TrimSpace(string(out)))
	} else {
		fmt.Println("Alternate configuration installed; reload the server that uses it.")
	}
	return nil
}
