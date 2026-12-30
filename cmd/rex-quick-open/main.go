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

//go:embed third-party-licenses.txt
var thirdPartyLicenses string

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
	case "plugin-info":
		return pluginInfo()
	case "viewer-path":
		path, err := loginViewerPath(ctx)
		if err != nil {
			return err
		}
		if len(args) == 2 && args[1] == "--json" {
			return jsonOut(loginInfo(path))
		}
		fmt.Print(path)
		return nil
	case "codex-context":
		switch len(args) {
		case 2:
			return jsonOut(resumedCodexContext(ctx, args[1], "", ""))
		case 4:
			return jsonOut(resumedCodexContext(ctx, args[1], args[2], args[3]))
		default:
			return errors.New("usage: codex-context PID [THREAD SHELL_CWD]")
		}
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
	case "search", "search-mentioned":
		if len(args) != 3 && len(args) != 4 {
			return errors.New("usage: search QUERY LIMIT [OFFSET] (NUL-delimited inventory on stdin)")
		}
		limit, err := strconv.Atoi(args[2])
		if err != nil || limit < 1 {
			return errors.New("invalid search limit")
		}
		offset := 0
		if len(args) == 4 {
			offset, err = strconv.Atoi(args[3])
			if err != nil || offset < 0 {
				return errors.New("invalid search offset")
			}
		}
		data, err := io.ReadAll(os.Stdin)
		if err != nil {
			return err
		}
		if args[0] == "search-mentioned" {
			var mentioned []fileMention
			if err := json.Unmarshal(data, &mentioned); err != nil {
				return err
			}
			matches, count := searchMentions(mentioned, args[1], limit, offset)
			return jsonOut(map[string]any{"matches": matches, "count": count})
		}
		results, count := search(paths(data), args[1], limit, offset)
		return jsonOut(map[string]any{"matches": results, "count": count})
	case "mentions":
		if len(args) != 3 && len(args) != 4 {
			return errors.New("usage: mentions ROOT CWD [CODEX_THREAD] (Rex terminal capture on stdin)")
		}
		data, err := io.ReadAll(os.Stdin)
		if err != nil {
			return err
		}
		inventory, err := listAllFiles(ctx, args[1])
		if err != nil {
			return err
		}
		var saved []mentionCandidate
		if len(args) == 4 {
			saved = codexMentionLinks(args[3])
		}
		return jsonOut(mentionedFiles(args[1], args[2], terminalMentions(string(data)), saved, paths(inventory)))
	case "file-path", "preview-path", "viewers", "viewer-menu", "preview", "reveal",
		"linked-path", "linked-viewers", "linked-viewer-menu", "linked-preview", "linked-reveal":
		return runFileCommand(ctx, args)
	case "clipboard":
		if len(args) != 2 {
			return errors.New("usage: clipboard PATH")
		}
		return copyPath(ctx, args[1])
	case "open":
		return invoke(args[1:])
	case "register":
		return register(args[1:])
	case "skill":
		return showSkill(args[1:], os.Stdout)
	case "version", "--version", "-v":
		fmt.Printf("rex-quick-open %s\n", strings.TrimSpace(version))
		return nil
	case "--licenses":
		_, err := fmt.Print(thirdPartyLicenses)
		return err
	case "help", "--help", "-h":
		fmt.Println("rex-quick-open [open] [--server HOST] [--session ID] [--block ID] [--query TEXT] [--path FILE] [--viewer ID | --action finder|copy-path] [--start-line N [--end-line N]]\nrex-quick-open register [--config PATH]\nrex-quick-open skill [show]\nrex-quick-open --version\nrex-quick-open --licenses")
		return nil
	default:
		if strings.HasPrefix(args[0], "-") {
			return invoke(args)
		}
		return fmt.Errorf("unknown command %q; see --help", args[0])
	}
}

func runFileCommand(ctx context.Context, args []string) error {
	operation, linked := strings.CutPrefix(args[0], "linked-")
	want, usage := 3, operation+" ROOT FILE"
	switch operation {
	case "preview":
		want++
		usage += " VIEWER"
	case "viewer-menu":
		usage += " [VIEWER]"
		if len(args) == 4 {
			want++
		}
	}
	if len(args) != want {
		if linked && operation != "viewer-menu" {
			return fmt.Errorf("invalid arguments for %s", args[0])
		}
		return fmt.Errorf("usage: %s", usage)
	}
	root, relative := args[1], args[2]
	var path string
	var value any
	var err error
	switch operation {
	case "viewer-menu":
		var requested string
		if len(args) == 4 {
			requested = args[3]
		}
		value, err = viewerMenu(root, relative, linked, requested)
	case "viewers":
		value, err = viewers(root, relative, linked)
	case "preview":
		return launchViewer(root, relative, args[3], linked)
	case "reveal":
		path, err = revealFile(ctx, root, relative, linked)
	case "preview-path":
		path, err = previewPath(root, relative)
	default:
		path, err = resolveFile(root, relative, linked)
	}
	if err != nil {
		return err
	}
	if value == nil {
		value = map[string]string{"path": path}
	}
	return jsonOut(value)
}

func invoke(args []string) error {
	f := flag.NewFlagSet("open", flag.ContinueOnError)
	server := f.String("server", "", "Rex host or endpoint")
	session := f.String("session", "", "Rex session")
	block := f.String("block", "", "origin pane")
	query := f.String("query", "", "initial query")
	path := f.String("path", "", "worktree-relative path")
	viewer := f.String("viewer", "", "viewer ID")
	action := f.String("action", "", "file action: finder or copy-path")
	startLine := f.Int("start-line", 0, "first line in the selection metadata")
	endLine := f.Int("end-line", 0, "last line in the selection metadata")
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
	if *action != "" && (*viewer != "" || *path == "" || (*action != "finder" && *action != "copy-path")) {
		return errors.New("--action finder|copy-path requires --path and excludes --viewer")
	}
	if (*startLine != 0 || *endLine != 0) && (*action != "" || (*path != "" && *viewer != "") || *startLine < 1 || (*endLine != 0 && *endLine < *startLine)) {
		return errors.New("a line range requires a picker and a positive start line with an optional end line at or after it")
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
	requested := *action
	if requested == "copy-path" {
		requested = "path"
	}
	data, err := json.Marshal(struct {
		Query     string `json:"query,omitempty"`
		Path      string `json:"path,omitempty"`
		Viewer    string `json:"viewer,omitempty"`
		Action    string `json:"action,omitempty"`
		StartLine int    `json:"start_line,omitempty"`
		EndLine   int    `json:"end_line,omitempty"`
	}{*query, *path, *viewer, requested, *startLine, *endLine})
	if err != nil {
		return err
	}
	argv = append(argv, "--args", string(data))
	cmd := exec.Command(*rex, argv...)
	cmd.Stdin = os.Stdin
	cmd.Stderr = os.Stderr
	if *action == "copy-path" {
		out, err := cmd.Output()
		if err != nil {
			return err
		}
		var result struct {
			Path string `json:"path"`
		}
		if err := json.Unmarshal(out, &result); err != nil {
			return err
		}
		ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
		defer cancel()
		if err := copyPath(ctx, result.Path); err != nil {
			return err
		}
		return jsonOut(map[string]string{"action": *action, "path": result.Path})
	}
	cmd.Stdout = os.Stdout
	return cmd.Run()
}

func main() {
	if err := run(os.Args[1:]); err != nil {
		fmt.Fprintln(os.Stderr, "Quick Open:", err)
		os.Exit(1)
	}
}
