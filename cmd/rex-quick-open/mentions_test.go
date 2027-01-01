package main

import (
	"html"
	"net/url"
	"os"
	"path/filepath"
	"runtime"
	"slices"
	"strings"
	"testing"
)

func TestMentionedFilesUseTerminalOrderAndWorktreePaths(t *testing.T) {
	root := t.TempDir()
	for _, name := range []string{"README.md", "docs/a b.md", "docs/guide.md", "src/main.go", "docs/sub/notes.md"} {
		put(t, root, name)
	}
	put(t, filepath.Dir(root), "outside.md")
	fileURL := func(relative, fragment string) string {
		path := filepath.ToSlash(filepath.Join(root, relative))
		if runtime.GOOS == "windows" {
			path = "/" + path
		}
		return html.EscapeString((&url.URL{Scheme: "file", Path: path, Fragment: fragment}).String())
	}
	capture := strings.Join([]string{
		`<div style="white-space: pre;">docs/guide.md:9 and src/main.go:4:2`,
		"[Start here](README.md:12) and `docs/a b.md:17-21`",
		`<a href="` + fileURL("docs/guide.md", "L9") + `">The guide</a>`,
		`"sub/notes.md" then <div style="display: inline;">src/main.go</div>:14.`,
		`<a href="` + fileURL("docs/a b.md", "L32-L35") + `">A different section</a>`,
		`ignore <a href="https://example.com/README.md">README.md</a> .git/config missing.md:2 ../outside.md`,
		`<a href="file://other-host` + filepath.ToSlash(filepath.Join(root, "README.md")) + `#L1">other host</a></div>`,
	}, "\n")
	cwd := filepath.Join(root, "docs")
	inventory := []string{"README.md", "docs/a b.md", "docs/guide.md", "src/main.go", "docs/sub/notes.md", "missing.md", "../outside.md"}
	want := []fileMention{
		{Path: "docs/a b.md", Title: "A different section", StartLine: 32, EndLine: 35},
		{Path: "src/main.go", StartLine: 14},
		{Path: "docs/sub/notes.md"},
		{Path: "docs/guide.md", Title: "The guide", StartLine: 9},
		{Path: "docs/a b.md", StartLine: 17, EndLine: 21},
		{Path: "README.md", Title: "Start here", StartLine: 12},
		{Path: "src/main.go", StartLine: 4},
	}
	if got := mentionedFiles(root, cwd, terminalMentions(capture), nil, inventory); !slices.Equal(got, want) {
		t.Fatalf("mentions = %+v, want %+v", got, want)
	}
}

func TestMentionsAcceptExplicitLinksToIgnoredWorktreeFiles(t *testing.T) {
	root := t.TempDir()
	for _, name := range []string{"dist/movie.mp4", "dist/screenshot.png", "dist/capture (phone).png", "dist/demo (round (two)).mp4", ".git/config"} {
		put(t, root, name)
	}
	outside := t.TempDir()
	put(t, outside, "outside.png")
	capture := strings.Join([]string{
		"dist/screenshot.png",
		`[outside](` + filepath.Join(outside, "outside.png") + `)`,
		`[Git config](.git/config)`,
		`<a href="dist/movie.mp4"><span>MP4</span> from live captures</a>`,
		`<a href="dist/movie.mp4">Dist movie</a>`,
		`[Phone capture](&lt;dist/capture (phone).png&gt;)`,
		`[Round two demo](dist/demo (round (two)).mp4)`,
	}, "\n")
	want := []fileMention{
		{Path: "dist/demo (round (two)).mp4", Title: "Round two demo", Linked: true},
		{Path: "dist/capture (phone).png", Title: "Phone capture", Linked: true},
		{Path: "dist/movie.mp4", Title: "Dist movie", Linked: true},
	}
	if got := mentionedFiles(root, root, terminalMentions(capture), nil, nil); !slices.Equal(got, want) {
		t.Fatalf("ignored references = %+v, want %+v", got, want)
	}
}

func TestCompilerDiagnosticsPreserveLineNumbers(t *testing.T) {
	root := t.TempDir()
	files := []string{"src/main.go", "literal:7:"}
	for _, name := range files {
		put(t, root, name)
	}
	capture := "src/main.go:12: undefined\nsrc/main.go:34:2: missing\nliteral:7:"
	want := []fileMention{{Path: "literal:7:"}, {Path: "src/main.go", StartLine: 34}, {Path: "src/main.go", StartLine: 12}}
	if got := mentionedFiles(root, root, terminalMentions(capture), nil, files); !slices.Equal(got, want) {
		t.Fatalf("diagnostic references = %+v, want %+v", got, want)
	}
}

func TestFileURLRejectsInvalidUTF8Path(t *testing.T) {
	if runtime.GOOS != "linux" {
		t.Skip("fixture requires a filesystem that permits arbitrary path bytes")
	}
	root := t.TempDir()
	invalid, valid := "sample\xff.png", "sample�.png"
	put(t, root, invalid)
	put(t, root, valid)
	link := (&url.URL{Scheme: "file", Path: filepath.Join(root, invalid)}).String()
	candidates := terminalMentions("[image](" + link + ")")
	if got := mentionedFiles(root, root, candidates, nil, []string{valid}); len(got) != 0 {
		t.Fatalf("an invalid filename became a file reference: %+v", got)
	}
}

func TestLinkedFileRestrictsSymlinksToWorktreeFiles(t *testing.T) {
	root, outside := t.TempDir(), t.TempDir()
	put(t, root, "image.png")
	put(t, root, ".git/config")
	put(t, outside, "image.png")
	for name, target := range map[string]string{
		"local.png":    filepath.Join(root, "image.png"),
		"external.png": filepath.Join(outside, "image.png"),
		"metadata":     filepath.Join(root, ".git", "config"),
	} {
		if err := os.Symlink(target, filepath.Join(root, name)); err != nil {
			t.Skipf("symlinks unavailable: %v", err)
		}
	}
	if _, err := linkedFile(root, "local.png"); err != nil {
		t.Fatal(err)
	}
	for _, name := range []string{"external.png", "metadata"} {
		if _, err := linkedFile(root, name); err == nil {
			t.Fatalf("opened %s from a link", name)
		}
	}
}

func TestSearchMentionsFiltersAndPagesInRecencyOrder(t *testing.T) {
	mentions := []fileMention{
		{Path: "docs/release-a.md"},
		{Path: "other.txt", Title: "Screen recording"},
		{Path: "docs/release-z.md", StartLine: 30},
		{Path: "release.md", StartLine: 10},
	}
	got, count := searchMentions(mentions, "rls", 1, 1)
	if count != 3 || !slices.Equal(got, mentions[2:3]) {
		t.Fatalf("mention page = %+v (%d)", got, count)
	}
	if got, count := searchMentions(mentions, "scrn rcrd", 5, 0); count != 1 || !slices.Equal(got, mentions[1:2]) {
		t.Fatalf("title matches = %+v (%d)", got, count)
	}
}

func TestExplicitMentionDestinations(t *testing.T) {
	root := t.TempDir()
	files := []string{"report", "report)", "docs/a+b c.md", "docs/a%20b.md"}
	for _, name := range files {
		put(t, root, name)
	}
	path := filepath.ToSlash(filepath.Join(root, "report"))
	if runtime.GOOS == "windows" {
		path = "/" + path
	}
	link := (&url.URL{Scheme: "file", Path: path}).String()
	for _, tc := range []struct{ input, path string }{
		{"<a href=\"" + link + ")\">open</a>", "report)"},
		{"<a href=\"" + link + "!\">open</a>", ""},
		{"report!", "report"},
		{"[manual]( report )", "report"},
		{"[manual](\t&lt;report)&gt; )", "report)"},
		{"[manual](  )", ""},
		{"[manual]( report%29 )", "report)"},
		{"[manual](docs/a+b%20c.md)", "docs/a+b c.md"},
		{"[literal](docs/a%2520b.md)", "docs/a%20b.md"},
		{"docs/a%20b.md", "docs/a%20b.md"},
		{"[outside](%2E%2E/report)", ""},
	} {
		got := mentionedFiles(root, root, terminalMentions(tc.input), nil, files)
		if tc.path == "" && len(got) == 0 {
			continue
		}
		if len(got) != 1 || got[0].Path != tc.path {
			t.Errorf("%q: %+v, want %q", tc.input, got, tc.path)
		}
	}
}

func TestMentionLineFragmentsAndLiteralHashes(t *testing.T) {
	root := t.TempDir()
	files := []string{"doc", "doc#L4", "other", "only#L4", "doc#L4-L8"}
	for _, name := range files {
		put(t, root, name)
	}
	path := filepath.ToSlash(root) + "/"
	if runtime.GOOS == "windows" {
		path = "/" + path
	}
	base := (&url.URL{Scheme: "file", Path: path}).String()
	for _, tc := range []struct {
		dest, path string
		start, end int
	}{
		{"doc#L4", "doc", 4, 0},
		{"doc#L4-L8", "doc", 4, 8},
		{"doc%23L4", "doc#L4", 0, 0},
		{"doc%23L4#L5", "doc#L4", 5, 0},
		{"doc%2523L4", "", 0, 0},
		{"only#L4", "", 0, 0},
		{"other%23L4", "", 0, 0},
	} {
		for _, input := range []string{"[label](" + tc.dest + ")", "<a href=\"" + html.EscapeString(base+tc.dest) + "\">label</a>"} {
			got := mentionedFiles(root, root, terminalMentions(input), nil, files)
			if tc.path == "" && len(got) == 0 {
				continue
			}
			want := fileMention{Path: tc.path, Title: "label", StartLine: tc.start, EndLine: tc.end}
			if len(got) != 1 || got[0] != want {
				t.Errorf("%q: got %+v, want %+v", input, got, want)
			}
		}
	}
	if got := mentionedFiles(root, root, terminalMentions("doc#L4"), nil, files); len(got) != 1 || got[0].Path != "doc#L4" {
		t.Fatalf("plain filename changed: %+v", got)
	}
}
