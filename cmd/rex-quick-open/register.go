package main

import (
	"bytes"
	_ "embed"
	"encoding/json"
	"errors"
	"flag"
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
)

//go:embed rex/quick_open.lua
var plugin []byte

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
	// Explicit alternate configs are used for isolated installs. Never reload
	// the live server when the user hasn't selected its normal configuration.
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
		return fmt.Errorf("Rex CLI not found: %w", err)
	}
	if err = os.MkdirAll(filepath.Dir(path), 0700); err != nil {
		return err
	}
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
	content := string(original)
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
		managed := strings.ReplaceAll(content[a:b], "\r\n", "\n")
		if !strings.HasPrefix(managed, start+"\ndo\nlocal setup = (function()\n") ||
			!strings.Contains(managed, "\nend)()\nsetup({helper = ") {
			return errors.New("Quick Open configuration markers do not enclose a recognized registration")
		}
		content = content[:a] + content[b:]
	}
	loader := fmt.Sprintf("\n%s\ndo\nlocal setup = (function()\n%s\nend)()\nsetup({helper = %s, rex = %s, path = %s, config_file = %s})\nend\n%s\n", start, plugin, luaString(exe), luaString(rexPath), luaString(bin+string(os.PathListSeparator)+os.Getenv("PATH")), luaString(path), end)
	// Validate a candidate beside the real config before replacing anything.
	candidate, err := os.CreateTemp(filepath.Dir(path), ".quick-open-*.lua")
	if err != nil {
		return err
	}
	defer os.Remove(candidate.Name())
	_, writeErr := candidate.WriteString(strings.TrimRight(content, "\n") + loader)
	closeErr := candidate.Close()
	if writeErr != nil {
		return writeErr
	}
	if closeErr != nil {
		return closeErr
	}
	if info, e := os.Stat(path); e == nil {
		if err := os.Chmod(candidate.Name(), info.Mode().Perm()); err != nil {
			return err
		}
	}
	cmd := exec.Command(rexPath, "config", "check", candidate.Name())
	out, err := cmd.CombinedOutput()
	if err != nil {
		return fmt.Errorf("config check failed: %s", strings.TrimSpace(string(out)))
	}
	current, err := os.ReadFile(path)
	if err != nil && !os.IsNotExist(err) {
		return err
	}
	if existed != (err == nil) || !bytes.Equal(current, original) {
		return errors.New("Rex configuration changed during validation; retry registration")
	}
	if err := os.Rename(candidate.Name(), path); err != nil {
		return err
	}
	fmt.Printf("Using existing CLI: %s\nRegistered Quick Open File in %s\n", exe, path)
	if reload {
		cmd := exec.Command(rexPath, "--autostart=false", "config", "reload")
		out, err := cmd.CombinedOutput()
		if err != nil {
			return fmt.Errorf("registered, but Rex reload failed: %s. Run rex config reload on this host", strings.TrimSpace(string(out)))
		}
		// The server can use a custom config not visible in this process's
		// environment. Do not claim registration succeeded in that server
		// until its loaded action identifies this config and executable.
		result, err := exec.Command(rexPath, "--autostart=false", "api", "call", "client.action", `{"action":"quick_open_backend","args":{"operation":"registration"}}`).Output()
		var loaded struct {
			Result struct {
				ConfigFile string `json:"config_file"`
				Helper     string `json:"helper"`
			} `json:"result"`
		}
		if err != nil || json.Unmarshal(result, &loaded) != nil || loaded.Result.ConfigFile != path || loaded.Result.Helper != exe {
			return errors.New("Rex did not load this Quick Open registration; register with --config PATH for the active server configuration, then reload it")
		}
		fmt.Printf("Rex command palette reloaded: %s\n", strings.TrimSpace(string(out)))
	} else {
		fmt.Println("Alternate configuration installed; reload the server that uses it.")
	}
	return nil
}
