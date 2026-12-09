package main

import (
	"context"
	_ "embed"
	"encoding/json"
	"errors"
	"flag"
	"fmt"
	"io"
	"os"
	"os/exec"
	"strconv"
	"strings"
	"time"
	"unicode/utf8"
)

//go:embed version.txt
var version string

//go:embed skills/rex-quick-open/SKILL.md
var skill []byte

func showSkill(args []string, output io.Writer) error {
	if len(args) > 1 || (len(args) == 1 && args[0] != "show") {
		return errors.New("usage: rex-quick-open skill [show]")
	}
	_, err := output.Write(skill)
	return err
}

func jsonOut(value any) error { return json.NewEncoder(os.Stdout).Encode(value) }

func run(args []string) error {
	if len(args) == 0 {
		return invoke(nil)
	}
	ctx, cancel := context.WithTimeout(context.Background(), 25*time.Second)
	defer cancel()
	switch args[0] {
	case "root":
		var cwd string
		if len(args) == 3 && args[1] == "--login-pid" {
			var err error
			cwd, err = loginCWD(ctx, args[2])
			if err != nil {
				return err
			}
		} else if len(args) == 2 {
			cwd = args[1]
		} else {
			return errors.New("usage: root CWD | root --login-pid PID")
		}
		root, err := worktree(ctx, cwd)
		if errors.Is(err, errNotWorktree) {
			return jsonOut(map[string]bool{"not_worktree": true})
		}
		if err != nil {
			return err
		}
		return jsonOut(map[string]string{"root": root})
	case "scan":
		if len(args) != 3 || (args[2] != "tracked" && args[2] != "untracked" && args[2] != "all") {
			return errors.New("usage: scan ROOT tracked|untracked|all")
		}
		var data []byte
		var err error
		if args[2] == "all" {
			data, err = discoverAll(ctx, args[1])
		} else {
			data, err = discover(ctx, args[1], args[2] == "tracked")
		}
		if err != nil {
			return err
		}
		_, err = os.Stdout.Write(data)
		return err
	case "search":
		if len(args) != 3 {
			return errors.New("usage: search QUERY LIMIT (NUL-delimited inventory on stdin)")
		}
		limit, err := strconv.Atoi(args[2])
		if err != nil || limit < 1 || limit > pickerLimit {
			return errors.New("invalid search limit")
		}
		data, err := io.ReadAll(os.Stdin)
		if err != nil {
			return err
		}
		results, count := search(paths(data), args[1], limit)
		return jsonOut(map[string]any{"matches": results, "count": count})
	case "viewers":
		if len(args) != 3 {
			return errors.New("usage: viewers ROOT FILE")
		}
		vs, err := viewers(args[1], args[2])
		if err != nil {
			return err
		}
		return jsonOut(vs)
	case "preview":
		if len(args) != 4 {
			return errors.New("usage: preview ROOT FILE VIEWER")
		}
		return launchViewer(args[1], args[2], args[3])
	case "open":
		return invoke(args[1:])
	case "register":
		return register(args[1:])
	case "skill":
		return showSkill(args[1:], os.Stdout)
	case "version", "--version", "-v":
		fmt.Printf("rex-quick-open %s\n", strings.TrimSpace(version))
		return nil
	case "help", "--help", "-h":
		fmt.Println("rex-quick-open [open] [--server HOST] [--session ID] [--block ID] [--query TEXT] [--path FILE] [--viewer ID]\nrex-quick-open register [--config PATH]\nrex-quick-open skill [show]\nrex-quick-open --version")
		return nil
	default:
		if strings.HasPrefix(args[0], "-") {
			return invoke(args)
		}
		return fmt.Errorf("unknown command %q; see --help", args[0])
	}
}

func invoke(args []string) error {
	f := flag.NewFlagSet("open", flag.ContinueOnError)
	server := f.String("server", "", "Rex host or endpoint")
	session := f.String("session", "", "Rex session")
	block := f.String("block", "", "origin pane")
	query := f.String("query", "", "initial query")
	path := f.String("path", "", "worktree-relative path")
	viewer := f.String("viewer", "", "viewer ID")
	rex := f.String("rex", "rex", "Rex CLI path")
	if err := f.Parse(args); err != nil {
		return err
	}
	if f.NArg() != 0 {
		return errors.New("unexpected arguments")
	}
	if !utf8.ValidString(*path) {
		return errors.New("file path is not valid UTF-8")
	}
	argv := []string{"--autostart=false", "--timeout", "360s"}
	if *server != "" {
		argv = append(argv, "-S", *server)
	}
	argv = append(argv, "do", "quick_open_file", "--json")
	if *session != "" {
		argv = append(argv, "-s", *session)
	}
	if *block != "" {
		argv = append(argv, "-b", *block)
	}
	data, err := json.Marshal(struct {
		Query  string `json:"query,omitempty"`
		Path   string `json:"path,omitempty"`
		Viewer string `json:"viewer,omitempty"`
	}{*query, *path, *viewer})
	if err != nil {
		return err
	}
	argv = append(argv, "--args", string(data))
	cmd := exec.Command(*rex, argv...)
	cmd.Stdin = os.Stdin
	cmd.Stdout = os.Stdout
	cmd.Stderr = os.Stderr
	return cmd.Run()
}

func main() {
	if err := run(os.Args[1:]); err != nil {
		fmt.Fprintln(os.Stderr, "Quick Open:", err)
		os.Exit(1)
	}
}
