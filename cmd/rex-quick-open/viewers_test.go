package main

import (
	"context"
	"os"
	"os/exec"
	"path/filepath"
	"runtime"
	"slices"
	"strings"
	"testing"
	"time"
)

func TestLoginViewerPath(t *testing.T) {
	home := t.TempDir()
	shell := filepath.Join(home, "login shell")
	t.Setenv("SHELL", shell)
	t.Setenv("HOME", home)
	t.Setenv("PATH", "/stale")
	script := "#!/bin/sh\n" +
		"test \"$1\" = -lic && test \"$PWD\" -ef \"$HOME\" || exit 1\n" +
		"printf 'startup message'\n" +
		"case \":$PATH:\" in *:/stale:*) exit 1;; esac\n" +
		"export PATH='/new tools:.:bin::/usr/bin:/bin'\n" +
		"exec /bin/sh -c \"$2\"\n"
	if err := os.WriteFile(shell, []byte(script), 0700); err != nil {
		t.Fatal(err)
	}
	got, err := loginViewerPath(t.Context())
	if err != nil || got != "/new tools:/usr/bin:/bin" {
		t.Fatalf("login PATH: %q, %v", got, err)
	}
	t.Setenv("SHELL", "./shell")
	if _, err := loginViewerPath(t.Context()); err == nil {
		t.Fatal("accepted a checkout-relative shell")
	}
}

func TestViewerPathOverridesPanePrefix(t *testing.T) {
	root, tools := t.TempDir(), t.TempDir()
	git(t, root, "init", "-q")
	put(t, root, "notes.txt")
	output := filepath.Join(root, "seen")
	t.Setenv("SEEN", output)
	t.Setenv("PATH", root+":"+os.Getenv("PATH"))
	t.Setenv("REX_QUICK_OPEN_VIEWER_PATH", ".:bin::"+tools+":")
	if err := os.WriteFile(filepath.Join(root, "bat"), []byte("#!/bin/sh\nexit 1\n"), 0755); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(tools, "bat"), []byte("#!/bin/sh\nprintf %s \"$PATH\" > \"$SEEN\"\n"), 0755); err != nil {
		t.Fatal(err)
	}
	if err := launchViewer(root, "notes.txt", "bat", false); err != nil {
		t.Fatal(err)
	}
	if got, err := os.ReadFile(output); err != nil || string(got) != tools {
		t.Fatalf("viewer PATH: %q, %v", got, err)
	}
}

func TestLeafReadOnlyFormats(t *testing.T) {
	root := t.TempDir()
	git(t, root, "init", "-q")
	for _, test := range []struct {
		file string
		data []byte
		want bool
	}{
		{"source.go", []byte("package main\n"), true},
		{"build.log", []byte("build complete\n"), true},
		{"events.jsonl", []byte("{}\n"), true},
		{"settings.yaml", []byte("version: 1\n"), true},
		{"notes.mdx", []byte("# Notes\n"), true},
		{"document.pdf", []byte("%PDF-1.7\x00"), true},
		{"book.epub", []byte("PK\x00"), true},
		{"slides.pptx", []byte("PK\x00"), true},
		{"sheet.xlsx", []byte("PK\x00"), true},
		{"photo.PNG", []byte("\x89PNG\x00"), true},
		{"data.db", []byte("SQLite format 3\x00"), true},
		{"data.csv", []byte("a,b\n1,2\n"), true},
		{"data.tsv", []byte("a\tb\n1\t2\n"), true},
		{"diagram.svg", []byte("<svg/>"), true},
		{"model.glb", []byte("glTF\x00"), runtime.GOOS == "darwin" || runtime.GOOS == "linux"},
		{"photo.heic", []byte("\x00ftypheic"), runtime.GOOS == "darwin"},
		{"unknown.bin", []byte{0, 1, 2}, false},
	} {
		t.Run(test.file, func(t *testing.T) {
			if err := os.WriteFile(filepath.Join(root, test.file), test.data, 0644); err != nil {
				t.Fatal(err)
			}
			choices, err := viewers(root, test.file, false)
			if err != nil {
				t.Fatal(err)
			}
			found := slices.ContainsFunc(choices, func(v viewer) bool { return v.ID == "leaf" })
			if found != test.want {
				t.Fatalf("Leaf compatibility = %v; want %v", found, test.want)
			}
		})
	}
}

func TestSpecializedViewerCompatibility(t *testing.T) {
	root := t.TempDir()
	git(t, root, "init", "-q")
	for _, test := range []struct {
		file string
		data []byte
		want []string
	}{
		{"input.json", []byte("{}\n"), []string{"jless"}},
		{"events.JSONL", []byte("{}\n{}\n"), []string{"jless"}},
		{"events.ndjson", []byte("{}\n"), []string{"jless"}},
		{"config.yaml", []byte("a: b\n"), []string{"jless"}},
		{"config.yml", []byte("a: b\n"), []string{"jless"}},
		{"table.csv", []byte("a,b\n"), []string{"csvlens"}},
		{"table.TSV", []byte("a\tb\n"), []string{"csvlens"}},
		{"image.jpg", []byte{0xff, 0xd8, 0}, []string{"icat"}},
		{"image.png", []byte("\x89PNG\x00"), []string{"icat"}},
		{"image.webp", []byte("RIFF\x00WEBP"), []string{"icat"}},
		{"clip.MP4", []byte("\x00ftypmp42"), []string{"timg"}},
		{"clip.mov", []byte("\x00ftypqt"), []string{"timg"}},
		{"clip.webm", []byte{0x1a, 0x45, 0xdf, 0xa3, 0}, []string{"timg"}},
		{"clip.mkv", []byte{0x1a, 0x45, 0xdf, 0xa3, 0}, []string{"timg"}},
		{"source.ts", []byte("export {}\n"), nil},
		{"diagram.svg", []byte("<svg/>"), nil},
		{"notes.txt", []byte("notes\n"), nil},
		{"broken.json", []byte{0, 1, 2}, nil},
	} {
		t.Run(test.file, func(t *testing.T) {
			if err := os.WriteFile(filepath.Join(root, test.file), test.data, 0644); err != nil {
				t.Fatal(err)
			}
			choices, err := viewers(root, test.file, false)
			if err != nil {
				t.Fatal(err)
			}
			for _, id := range []string{"jless", "csvlens", "icat", "timg"} {
				got := slices.ContainsFunc(choices, func(v viewer) bool { return v.ID == id })
				if got != slices.Contains(test.want, id) {
					t.Errorf("%s compatibility = %v", id, got)
				}
			}
		})
	}
}

func TestViewerLaunchArgumentsFromHostDirectory(t *testing.T) {
	if runtime.GOOS == "windows" {
		t.Skip("Unix executable fixture")
	}
	gitPath, err := exec.LookPath("git")
	if err != nil {
		t.Fatal(err)
	}
	root := t.TempDir()
	git(t, root, "init", "-q")
	t.Chdir(root)
	home := t.TempDir()
	t.Setenv("HOME", home)
	t.Setenv("REX_QO_VIEWER_DIR", home)
	tools := t.TempDir()
	if err := os.Symlink(gitPath, filepath.Join(tools, "git")); err != nil {
		t.Fatal(err)
	}
	t.Setenv("PATH", tools)
	argsFile := filepath.Join(t.TempDir(), "args")
	t.Setenv("REX_QO_ARGS", argsFile)
	for _, test := range []struct {
		file, id, program string
		args              []string
	}{
		{"-- [世界].md", "leaf", "leaf", []string{"open", "--type", "md"}},
		{"-- [世界].txt", "bat", "bat", []string{"--no-config", "--paging=never", "--"}},
		{"-- [世界].txt", "bat", "batcat", []string{"--no-config", "--paging=never", "--"}},
		{"-- [世界].txt", "less", "less", []string{"--"}},
		{"-- [世界].jsonl", "jless", "jless", []string{"--"}},
		{"-- [世界].yaml", "jless", "jless", []string{"--yaml", "--"}},
		{"-- [世界].tsv", "csvlens", "csvlens", []string{"--tab-separated", "--"}},
		{"-- [世界].png", "icat", "kitten", []string{"icat", "--hold", "--transfer-mode=stream", "--stdin=no", "--engine=builtin", "--fit=both"}},
		{"-- [世界].mp4", "timg", "timg", []string{"-V", "-pk", "--upscale", "--center", "--loops=1", "--"}},
	} {
		t.Run(test.file, func(t *testing.T) {
			put(t, root, test.file)
			choices, err := viewers(root, test.file, false)
			if err != nil {
				t.Fatal(err)
			}
			if !slices.ContainsFunc(choices, func(v viewer) bool { return v.ID == test.id && !v.Available && v.Reason != "" }) {
				t.Fatal("missing viewer was not listed as unavailable")
			}
			program := filepath.Join(tools, test.program)
			if test.id == "icat" {
				if err := os.WriteFile(program, []byte("#!/bin/sh\nprintf '%s\\n' 'old icat'\n"), 0755); err != nil {
					t.Fatal(err)
				}
				choices, err = viewers(root, test.file, false)
				if err != nil || !slices.ContainsFunc(choices, func(v viewer) bool { return v.ID == "icat" && !v.Available && strings.Contains(v.Reason, "version") }) {
					t.Fatal("old icat incorrectly offered")
				}
			}
			if test.id == "timg" {
				if err := os.WriteFile(program, []byte("#!/bin/sh\nprintf '%s\\n' 'timg 1.5.3' 'Image decoding only'\n"), 0755); err != nil {
					t.Fatal(err)
				}
				choices, err = viewers(root, test.file, false)
				if err != nil || !slices.ContainsFunc(choices, func(v viewer) bool {
					return v.ID == "timg" && !v.Available && strings.Contains(v.Reason, "video decoding")
				}) {
					t.Fatal("timg without video support incorrectly offered")
				}
			}
			stub := `#!/bin/sh
[ . -ef "$REX_QO_VIEWER_DIR" ] || exit 1
case "$1" in
  --help) printf '%s\n' 'leaf [open] --type'; exit 0 ;;
  version) printf '%s\n' 'leaf 0.22.2'; exit 0 ;;
esac
if [ "$1" = icat ] && [ "$2" = --help ]; then
  printf '%s\n' '--hold --transfer-mode --stdin --engine --fit'
  exit 0
fi
if [ "$1" = --version ]; then
  printf '%s\n' 'timg 1.5.3' 'Video decoding libavcodec 60.0'
  exit 0
fi
printf '%s\0' "$@" > "$REX_QO_ARGS"
`
			if err := os.WriteFile(program, []byte(stub), 0755); err != nil {
				t.Fatal(err)
			}
			defer os.Remove(program)
			if err := launchViewer(".", test.file, test.id, false); err != nil {
				t.Fatal(err)
			}
			data, err := os.ReadFile(argsFile)
			if err != nil {
				t.Fatal(err)
			}
			got := strings.Split(strings.TrimSuffix(string(data), "\x00"), "\x00")
			want := append(test.args, filepath.Join(root, test.file))
			if !slices.Equal(got, want) {
				t.Fatalf("args = %q; want %q", got, want)
			}
			unchanged, err := os.ReadFile(filepath.Join(root, test.file))
			if err != nil || string(unchanged) != "hello\n" {
				t.Fatal("source file changed")
			}
		})
	}
}

func TestLeafEditableFormatsUseTextReader(t *testing.T) {
	for _, file := range []string{"data.csv", "data.TSV", "diagram.excalidraw", "notes.rtf"} {
		want := []string{"open", "--type", "txt", file}
		if got := leafArgs(file, true, nil); !slices.Equal(got, want) {
			t.Fatalf("%s: args %v; want %v", file, got, want)
		}
	}
}

func TestLeafPreviewCannotIdentifyAgentPane(t *testing.T) {
	env := []string{"TERM=xterm-kitty", "PATH=/bin", "REX_SESSION=session:example", "REX_BLOCK=block:example", "HERDR_ENV=1", "HERDR_PANE_ID=example", "TMUX=socket", "TMUX_PANE=%1", "LEAF_AGENT_PANE=example"}
	if got := leafEnvironment(env); !slices.Equal(got, []string{"TERM=xterm-kitty", "PATH=/bin"}) {
		t.Fatalf("unexpected Leaf environment: %v", got)
	}
}

func TestLeafPathLauncherUsesIsolatedConfig(t *testing.T) {
	if runtime.GOOS == "windows" {
		t.Skip("Unix executable fixture")
	}
	gitPath, err := exec.LookPath("git")
	if err != nil {
		t.Fatal(err)
	}
	root, tools := t.TempDir(), t.TempDir()
	git(t, root, "init", "-q")
	put(t, root, "notes.md")
	leaf := filepath.Join(t.TempDir(), "leaf")
	const fakeLeaf = `#!/bin/sh
case "$1" in
  --help) printf '%s\n' 'leaf [open] --type' ;;
  version) printf '%s\n' 'leaf 0.22.2' ;;
  open)
    [ "$XDG_DATA_HOME/mise" != "$REX_QO_MISE_DATA" ] &&
    [ "$XDG_DATA_HOME" = "$XDG_CONFIG_HOME" ] &&
    [ -f "$XDG_CONFIG_HOME/leaf/config.toml" ] &&
    [ -z "$REX_BLOCK" ] &&
    printf '%s' "$4" > "$REX_QO_LEAF_RESULT"
    ;;
  *) exit 1 ;;
esac
`
	const fakeLauncher = `#!/bin/sh
[ ! . -ef "$REX_QO_CHECKOUT" ] || exit 1
[ "${MISE_CONFIG_DIR:-$XDG_CONFIG_HOME/mise}" = "$REX_QO_MISE_CONFIG" ] &&
[ "${MISE_DATA_DIR:-$XDG_DATA_HOME/mise}" = "$REX_QO_MISE_DATA" ] &&
exec "$REX_QO_LEAF" "$@"
`
	for path, data := range map[string]string{leaf: fakeLeaf, filepath.Join(tools, "leaf"): fakeLauncher} {
		if err := os.WriteFile(path, []byte(data), 0755); err != nil {
			t.Fatal(err)
		}
	}
	if err := os.Symlink(gitPath, filepath.Join(tools, "git")); err != nil {
		t.Fatal(err)
	}
	result := filepath.Join(t.TempDir(), "opened")
	dataHome, configHome := t.TempDir(), t.TempDir()
	t.Setenv("PATH", tools)
	t.Setenv("XDG_DATA_HOME", dataHome)
	t.Setenv("XDG_CONFIG_HOME", configHome)
	t.Setenv("MISE_DATA_DIR", "")
	t.Setenv("MISE_CONFIG_DIR", "")
	t.Setenv("REX_QO_MISE_DATA", filepath.Join(dataHome, "mise"))
	t.Setenv("REX_QO_MISE_CONFIG", filepath.Join(configHome, "mise"))
	t.Setenv("REX_QO_LEAF", leaf)
	t.Setenv("REX_QO_LEAF_RESULT", result)
	t.Setenv("REX_QO_CHECKOUT", root)
	t.Setenv("REX_BLOCK", "block:example")
	menu, err := viewerMenu(root, "notes.md", false, "leaf")
	if err != nil || len(menu.Choices) != 1 || !menu.Choices[0].Available {
		t.Fatalf("Leaf menu = %+v, %v", menu, err)
	}
	t.Chdir(root)
	if err := launchViewer(root, "notes.md", "leaf", false); err != nil {
		t.Fatal(err)
	}
	if opened, err := os.ReadFile(result); err != nil || string(opened) != filepath.Join(root, "notes.md") {
		t.Fatalf("Leaf opened %q, error %v", opened, err)
	}
}

func TestSlowLeafProbeDoesNotDisableKitty(t *testing.T) {
	if runtime.GOOS == "windows" {
		t.Skip("Unix executable fixture")
	}
	root := t.TempDir()
	git(t, root, "init", "-q")
	put(t, root, "photo.png")
	tools := t.TempDir()
	probeFile := filepath.Join(tools, "leaf-probed")
	t.Setenv("REX_QO_PROBE_FILE", probeFile)
	for name, script := range map[string]string{
		"leaf":   "#!/bin/sh\n: > \"$REX_QO_PROBE_FILE\"\nexec /bin/sleep 10\n",
		"kitten": "#!/bin/sh\nprintf '%s\\n' '--hold --transfer-mode --stdin --engine --fit'\n",
	} {
		if err := os.WriteFile(filepath.Join(tools, name), []byte(script), 0755); err != nil {
			t.Fatal(err)
		}
	}
	t.Setenv("PATH", tools+string(os.PathListSeparator)+os.Getenv("PATH"))
	choices, err := viewers(root, "photo.png", false)
	if err != nil || !slices.ContainsFunc(choices, func(v viewer) bool { return v.ID == "icat" && v.Available }) {
		t.Fatalf("Kitty unavailable after slow Leaf probe: %v, %v", choices, err)
	}
	if err := os.Remove(probeFile); err != nil {
		t.Fatal(err)
	}
	menu, err := viewerMenu(root, "photo.png", false, "icat")
	if err != nil || len(menu.Choices) != 1 || !menu.Choices[0].Available || menu.Choices[0].ID != "icat" {
		t.Fatalf("requested Kitty preview = %+v, %v", menu, err)
	}
	if _, err := os.Stat(probeFile); !os.IsNotExist(err) {
		t.Fatalf("requested Kitty preview ran an unrelated probe: %v", err)
	}
}

func TestLeafReadOnlyConfigWhenInstalled(t *testing.T) {
	exe, err := exec.LookPath("leaf")
	if err != nil {
		t.Skip("Leaf Reader not installed")
	}
	ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
	defer cancel()
	if reason := leafUnavailable(ctx, exe); reason != "" {
		t.Skip(reason)
	}
	config, err := leafReadOnlyConfig()
	if err != nil {
		t.Fatal(err)
	}
	defer os.RemoveAll(config)
	cmd := exec.CommandContext(ctx, exe, "config", "check")
	cmd.Env = leafPreviewEnvironment(viewerEnvironment(os.Environ()), config)
	out, err := cmd.CombinedOutput()
	if err != nil {
		t.Fatalf("Leaf rejected read-only config: %v: %s", err, out)
	}
	data, err := os.ReadFile(filepath.Join(config, "leaf", "config.toml"))
	if err != nil {
		t.Fatal(err)
	}
	for _, key := range []string{"ask = []", "translate = []", "edit = []", "save = []"} {
		if !strings.Contains(string(data), key) {
			t.Fatalf("missing disabled control %q", key)
		}
	}
}
