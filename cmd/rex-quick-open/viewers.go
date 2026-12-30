package main

import (
	"bytes"
	"context"
	"fmt"
	"io"
	"os"
	"os/exec"
	"os/signal"
	"path/filepath"
	"runtime"
	"slices"
	"strings"
	"syscall"
	"time"
)

type viewer struct {
	ID        string `json:"id"`
	Title     string `json:"title"`
	Available bool   `json:"available"`
	Reason    string `json:"reason,omitempty"`
	command   []string
}

type viewerSpec struct {
	id, title string
	programs  []string
	args      func(file string, text bool, header []byte) []string
}

var registry = []viewerSpec{
	{"bat", "bat", []string{"bat", "batcat"}, func(p string, text bool, _ []byte) []string {
		if !text {
			return nil
		}
		return []string{"--no-config", "--paging=always", "--pager=less -R", "--", p}
	}},
	{"leaf", "leaf", []string{"leaf"}, leafArgs},
	{"jless", "jless", []string{"jless"}, func(p string, text bool, _ []byte) []string {
		if !text {
			return nil
		}
		switch strings.ToLower(filepath.Ext(p)) {
		case ".json", ".jsonl", ".ndjson":
			return []string{"--", p}
		case ".yaml", ".yml":
			return []string{"--yaml", "--", p}
		}
		return nil
	}},
	{"csvlens", "csvlens", []string{"csvlens"}, func(p string, text bool, _ []byte) []string {
		if !text {
			return nil
		}
		switch strings.ToLower(filepath.Ext(p)) {
		case ".csv":
			return []string{"--", p}
		case ".tsv":
			return []string{"--tab-separated", "--", p}
		}
		return nil
	}},
	{"icat", "icat (Kitty)", []string{"kitten"}, func(p string, _ bool, _ []byte) []string {
		switch strings.ToLower(filepath.Ext(p)) {
		case ".png", ".jpg", ".jpeg", ".gif", ".bmp", ".tif", ".tiff", ".webp":
			// Stream pixels through Rex on remote hosts and wait until the user
			// dismisses the image; otherwise icat exits and closes the pane.
			return []string{"icat", "--hold", "--transfer-mode=stream", "--stdin=no", "--engine=builtin", "--fit=both", p}
		}
		return nil
	}},
	{"timg", "timg (Video)", []string{"timg"}, func(p string, _ bool, _ []byte) []string {
		switch strings.ToLower(filepath.Ext(p)) {
		case ".mp4", ".mov", ".webm", ".mkv", ".m4v", ".avi", ".wmv", ".mpeg", ".mpg", ".ogv", ".3gp", ".flv", ".mts", ".m2ts", ".vob":
			// Play the video once with Kitty graphics.
			return []string{"-V", "-pk", "--upscale", "--center", "--loops=1", "--", p}
		}
		return nil
	}},
	{"less", "less", []string{"less"}, func(p string, text bool, _ []byte) []string {
		if !text {
			return nil
		}
		return []string{"--", p}
	}},
}

// Match Leaf Reader v0.21's own documented formats. Its CSV/TSV grid is
// editable, so explicitly use the read-only text reader for those files.
func leafArgs(p string, text bool, header []byte) []string {
	ext := strings.ToLower(filepath.Ext(p))
	switch ext {
	case ".md", ".markdown", ".mdx", ".mdown":
		if text {
			return []string{"open", "--type", "md", p}
		}
		return nil
	case ".csv", ".tsv", ".excalidraw", ".rtf":
		if text {
			return []string{"open", "--type", "txt", p}
		}
		return nil
	case ".pdf", ".epub",
		".docx", ".docm", ".dotx", ".dotm", ".pptx", ".pptm", ".ppsx", ".ppsm", ".potx", ".potm",
		".xlsx", ".xlsm", ".xlsb", ".xls", ".xla", ".xlam", ".ods",
		".png", ".jpg", ".jpeg", ".jpe", ".jfif", ".gif", ".webp", ".bmp", ".ico", ".tif", ".tiff", ".tga", ".pnm",
		".pbm", ".pgm", ".ppm", ".pam", ".qoi", ".hdr", ".exr", ".dds", ".ff", ".svg",
		".db", ".db3", ".sqlite", ".sqlite3":
		return []string{"open", p}
	case ".heic", ".heif", ".avif", ".jxl":
		if runtime.GOOS == "darwin" {
			return []string{"open", p}
		}
		return nil
	case ".obj", ".stl", ".ply", ".gltf", ".glb", ".fbx", ".dae", ".3ds", ".3mf", ".blend", ".ifc", ".off", ".wrl", ".x3d", ".usd", ".usda", ".usdc", ".usdz", ".scn":
		if runtime.GOOS == "darwin" || runtime.GOOS == "linux" {
			return []string{"open", "--model", p}
		}
		return nil
	case ".mp3", ".m4a", ".m4b", ".aac", ".alac", ".flac", ".wav", ".wave", ".ogg", ".oga", ".aif", ".aiff", ".aifc", ".caf", ".mka":
		return nil // Audio output stays on the checkout host.
	}
	if text || bytes.HasPrefix(header, []byte("SQLite format 3\x00")) {
		return []string{"open", p}
	}
	return nil
}

// Read only PATH. Shell startup files may print banners or set private variables.
func loginViewerPath(ctx context.Context) (string, error) {
	shell := os.Getenv("SHELL")
	home, err := os.UserHomeDir()
	if err != nil || !filepath.IsAbs(home) || !filepath.IsAbs(shell) {
		return "", fmt.Errorf("expected absolute HOME and SHELL")
	}
	ctx, cancel := context.WithTimeout(ctx, 2*time.Second)
	defer cancel()
	cmd := exec.CommandContext(ctx, shell, "-lic", `printf '\000%s\000' "$PATH"`)
	cmd.Dir = home
	// Let the shell build PATH from its defaults and login files.
	cmd.Env = slices.DeleteFunc(cmd.Environ(), func(s string) bool { return strings.HasPrefix(s, "PATH=") })
	cmd.WaitDelay = 250 * time.Millisecond
	out, err := cmd.Output()
	if err != nil {
		return "", err
	}
	_, rest, _ := strings.Cut(string(out), "\x00")
	path, _, ok := strings.Cut(rest, "\x00")
	if !ok {
		return "", fmt.Errorf("missing login shell PATH")
	}
	path = absolutePathList(path)
	if path == "" {
		return "", fmt.Errorf("empty login shell PATH")
	}
	return path, nil
}

func absolutePathList(path string) string {
	var dirs []string
	for _, dir := range filepath.SplitList(path) {
		// Skip paths that could run code from the worktree.
		if filepath.IsAbs(dir) && !strings.ContainsAny(dir, "\r\n") {
			dirs = append(dirs, dir)
		}
	}
	return strings.Join(dirs, string(os.PathListSeparator))
}

func viewerCommand(ctx context.Context, exe string, args ...string) *exec.Cmd {
	cmd := exec.CommandContext(ctx, exe, args...)
	// Use the host's home for both checks and launches. PATH shims can
	// change behavior in a checkout. Every viewer gets an absolute file path.
	if home, err := os.UserHomeDir(); err == nil && filepath.IsAbs(home) {
		cmd.Dir = home
	}
	return cmd
}

func probeCommand(ctx context.Context, exe string, args ...string) *exec.Cmd {
	cmd := viewerCommand(ctx, exe, args...)
	// A wrapper's child may keep the captured pipes open after cancellation.
	cmd.WaitDelay = 250 * time.Millisecond
	return cmd
}

// More than one program uses the name leaf. Check that this is Leaf Reader
// and that its version meets our requirements.
func leafUnavailable(ctx context.Context, exe string) string {
	help, err := probeCommand(ctx, exe, "--help").Output()
	if err != nil {
		return "Cannot run Leaf Reader from PATH"
	}
	if !bytes.Contains(help, []byte("leaf [open]")) || !bytes.Contains(help, []byte("--type")) {
		return "Leaf Reader not installed"
	}
	version, err := probeCommand(ctx, exe, "version").Output()
	var major, minor, patch int
	if err != nil {
		return "Cannot verify Leaf Reader version"
	}
	if n, _ := fmt.Sscanf(string(version), "leaf %d.%d.%d", &major, &minor, &patch); n != 3 || (major == 0 && minor < 21) {
		return "Leaf Reader 0.21.0 or newer required"
	}
	return ""
}

func icatUnavailable(ctx context.Context, exe string) string {
	help, err := probeCommand(ctx, exe, "icat", "--help").CombinedOutput()
	if err != nil {
		return "Kitty icat not available"
	}
	for _, flag := range []string{"--hold", "--transfer-mode", "--stdin", "--engine", "--fit"} {
		if !bytes.Contains(help, []byte(flag)) {
			return "Kitty icat version lacks required preview options"
		}
	}
	return ""
}

func timgUnavailable(ctx context.Context, exe string) string {
	// Some timg builds lack FFmpeg. The version output lists Video decoding
	// when the build has video support.
	version, err := probeCommand(ctx, exe, "--version").CombinedOutput()
	if err != nil || !bytes.Contains(version, []byte("Video decoding ")) {
		return "timg with video decoding required"
	}
	return ""
}

func selectedFile(root, relative string) (string, error) {
	if !filepath.IsLocal(relative) || relative == "." {
		return "", fmt.Errorf("invalid worktree file")
	}
	p := filepath.Join(root, filepath.FromSlash(relative))
	info, err := os.Stat(p)
	if err != nil {
		return "", fmt.Errorf("file is no longer available: %w", err)
	}
	if !info.Mode().IsRegular() {
		return "", fmt.Errorf("not a regular file: %s", relative)
	}
	return p, nil
}

func inventoryFile(root, relative string) (string, error) {
	p, err := selectedFile(root, relative)
	if err != nil {
		return "", err
	}
	ctx, cancel := context.WithTimeout(context.Background(), 4*time.Second)
	listed, err := gitOutput(ctx, root, "--literal-pathspecs", "ls-files", "-z", "--cached", "--others", "--exclude-standard", "--", relative)
	cancel()
	if err != nil {
		return "", err
	}
	if !slices.Contains(paths(listed), filepath.ToSlash(relative)) {
		return "", fmt.Errorf("file is not in the current Git inventory: %s", relative)
	}
	return p, nil
}

func previewPath(root, relative string) (string, error) {
	p, err := inventoryFile(root, relative)
	if err != nil {
		return "", err
	}
	return resolvePreviewPath(root, p)
}

func resolvePreviewPath(root, path string) (string, error) {
	resolvedRoot, err := filepath.EvalSymlinks(root)
	if err != nil {
		return "", err
	}
	resolvedPath, err := filepath.EvalSymlinks(path)
	if err != nil {
		return "", err
	}
	relativeToRoot, err := filepath.Rel(resolvedRoot, resolvedPath)
	if err != nil || !filepath.IsLocal(relativeToRoot) {
		return "", fmt.Errorf("file resolves outside the worktree: %s", path)
	}
	return resolvedPath, nil
}

func resolveFile(root, relative string, linked bool) (string, error) {
	if linked {
		return linkedFile(root, relative)
	}
	return inventoryFile(root, relative)
}

func viewers(root, relative string, linked bool) ([]viewer, error) {
	p, err := resolveFile(root, relative, linked)
	if err != nil {
		return nil, err
	}
	return viewersForPath(p, "")
}

type viewerMenuResult struct {
	Choices      []viewer `json:"choices"`
	PreviewError string   `json:"preview_error,omitempty"`
}

func viewerMenu(root, relative string, linked bool, requested string) (viewerMenuResult, error) {
	path, err := resolveFile(root, relative, linked)
	if err != nil {
		return viewerMenuResult{}, err
	}
	if !linked {
		if _, err := resolvePreviewPath(root, path); err != nil {
			return viewerMenuResult{PreviewError: err.Error()}, nil
		}
	}
	choices, err := viewersForPath(path, requested)
	return viewerMenuResult{Choices: choices}, err
}

func viewersForPath(p, requested string) ([]viewer, error) {
	// Rex adds its own bin directory to PATH when it starts a pane.
	// Restore the same search path for both checks and launches.
	if path := os.Getenv("REX_QUICK_OPEN_VIEWER_PATH"); path != "" {
		if err := os.Setenv("PATH", absolutePathList(path)); err != nil {
			return nil, err
		}
	}

	p, err := filepath.Abs(p)
	if err != nil {
		return nil, err
	}
	f, err := os.Open(p)
	if err != nil {
		return nil, err
	}
	defer f.Close()
	buf := make([]byte, 8192)
	n, err := f.Read(buf)
	if err != nil && err != io.EOF {
		return nil, err
	}
	text := !bytes.ContainsRune(buf[:n], 0)
	result := make([]viewer, 0, len(registry))
	for _, spec := range registry {
		if requested != "" && spec.id != requested {
			continue
		}
		args := spec.args(p, text, buf[:n])
		if args == nil {
			continue
		}
		v := viewer{ID: spec.id, Title: spec.title, Reason: "Not installed"}
		for _, program := range spec.programs {
			if exe, e := exec.LookPath(program); e == nil {
				var reason string
				// Give each viewer its own time limit. A slow Leaf check must
				// not make another viewer look missing.
				probe, done := context.WithTimeout(context.Background(), 2*time.Second)
				switch spec.id {
				case "leaf":
					reason = leafUnavailable(probe, exe)
				case "icat":
					reason = icatUnavailable(probe, exe)
				case "timg":
					reason = timgUnavailable(probe, exe)
				}
				done()
				if reason != "" {
					v.Reason = reason
					continue
				}
				v.Available = true
				v.Reason = ""
				v.command = append([]string{exe}, args...)
				break
			}
		}
		if spec.id == "bat" && v.Available {
			if _, e := exec.LookPath("less"); e != nil {
				v.command = []string{v.command[0], "--no-config", "--paging=never", "--", p}
			}
		}
		result = append(result, v)
	}
	return result, nil
}

func launchViewer(root, relative, id string, linked bool) error {
	p, err := resolveFile(root, relative, linked)
	if err != nil {
		return err
	}
	if !linked {
		if _, err := resolvePreviewPath(root, p); err != nil {
			return err
		}
	}
	vs, err := viewersForPath(p, id)
	if err != nil {
		return err
	}
	for _, v := range vs {
		if v.ID != id {
			continue
		}
		if !v.Available {
			return fmt.Errorf("%s: %s", id, v.Reason)
		}
		// Rex may close the pane before the viewer quits. Catch SIGHUP and
		// SIGTERM to clean up the private config. Leave Ctrl-C to the viewer.
		ctx, stop := signal.NotifyContext(context.Background(), syscall.SIGHUP, syscall.SIGTERM)
		defer stop()
		cmd := viewerCommand(ctx, v.command[0], v.command[1:]...)
		cmd.Stdin = os.Stdin
		cmd.Stdout = os.Stdout
		cmd.Stderr = os.Stderr
		// Block less from running commands, editing files, writing logs or
		// using input filters.
		cmd.Env = viewerEnvironment(cmd.Environ())
		if id == "leaf" {
			config, err := leafReadOnlyConfig()
			if err != nil {
				return err
			}
			defer os.RemoveAll(config)
			cmd.Env = leafPreviewEnvironment(cmd.Env, config)
		}
		if id == "timg" || id == "icat" {
			return showMedia(ctx, cmd, id == "timg")
		}
		return cmd.Run()
	}
	return fmt.Errorf("no compatible viewer %q", id)
}

func leafReadOnlyConfig() (string, error) {
	dir, err := os.MkdirTemp("", "rex-quick-open-leaf-*")
	if err != nil {
		return "", err
	}
	leafDir := filepath.Join(dir, "leaf")
	if err := os.Mkdir(leafDir, 0700); err != nil {
		os.RemoveAll(dir)
		return "", err
	}
	// Do not load the user's translate commands or allow agent prompts.
	// Turn off marks, dictation, and spreadsheet edits in previews.
	const config = `[keys.reader]
ask = []
translate = []
read_aloud = []
highlight = []
pen = []
eraser = []
move_ink = []
bookmark = []
color_1 = []
color_2 = []
color_3 = []
color_4 = []
color_5 = []
color_6 = []

[keys.sheet]
ask = []
edit = []
clear = []
insert_row_below = []
insert_row_above = []
delete_rows = []
insert_column = []
delete_columns = []
undo = []
redo = []
save = []
`
	if err := os.WriteFile(filepath.Join(leafDir, "config.toml"), []byte(config), 0600); err != nil {
		os.RemoveAll(dir)
		return "", err
	}
	return dir, nil
}

func viewerEnvironment(env []string) []string {
	clean := make([]string, 0, len(env)+1)
	for _, entry := range env {
		key, _, _ := strings.Cut(entry, "=")
		key = strings.ToUpper(key)
		if strings.HasPrefix(key, "LESS") || strings.HasPrefix(key, "BAT_") || key == "PAGER" || key == "VISUAL" || key == "EDITOR" {
			continue
		}
		clean = append(clean, entry)
	}
	return append(clean, "LESSSECURE=1")
}

func leafEnvironment(env []string) []string {
	// Leaf can invoke Ask through its built-in remote command path even
	// without an Ask key binding. Without pane identity, it cannot deliver
	// the prompt or launch an agent via Rex, Herdr or tmux.
	return slices.DeleteFunc(env, func(entry string) bool {
		key, _, _ := strings.Cut(entry, "=")
		switch strings.ToUpper(key) {
		case "REX_SESSION", "REX_BLOCK", "HERDR_ENV", "HERDR_PANE_ID", "TMUX", "TMUX_PANE", "LEAF_AGENT_PANE":
			return true
		}
		return false
	})
}

func leafPreviewEnvironment(env []string, config string) []string {
	// Keep the shim's config and tools available while Leaf uses private XDG directories.
	home := os.Getenv("MISE_TILDE_HOME")
	if !filepath.IsAbs(home) {
		home, _ = os.UserHomeDir()
	}
	dataHome := filepath.Join(home, ".local", "share")
	if runtime.GOOS == "windows" {
		dataHome = os.Getenv("LOCALAPPDATA")
	}
	env = leafEnvironment(env)
	env = preserveMiseDir(env, "MISE_CONFIG_DIR", "XDG_CONFIG_HOME", filepath.Join(home, ".config"))
	env = preserveMiseDir(env, "MISE_DATA_DIR", "XDG_DATA_HOME", dataHome)
	return append(env, "XDG_CONFIG_HOME="+config, "XDG_DATA_HOME="+config)
}

func preserveMiseDir(env []string, miseKey, xdgKey, defaultHome string) []string {
	if os.Getenv(miseKey) != "" {
		return env
	}
	home := os.Getenv(xdgKey)
	if !filepath.IsAbs(home) {
		home = defaultHome
	}
	if filepath.IsAbs(home) {
		return append(env, miseKey+"="+filepath.Join(home, "mise"))
	}
	return env
}
