package main

import (
	"context"
	"errors"
	"os"
	"os/exec"
	"path/filepath"
	"reflect"
	"runtime"
	"slices"
	"strings"
	"testing"
	"time"
)

func git(t testing.TB, dir string, args ...string) {
	t.Helper()
	cmd := exec.Command("git", args...)
	cmd.Dir = dir
	if out, err := cmd.CombinedOutput(); err != nil {
		t.Fatalf("git %v: %v: %s", args, err, out)
	}
}

func TestBatInvocationWhenInstalled(t *testing.T) {
	if _, err := exec.LookPath("bat"); err != nil {
		if _, err := exec.LookPath("batcat"); err != nil {
			t.Skip("bat not installed")
		}
	}
	root := t.TempDir()
	git(t, root, "init", "-q")
	put(t, root, "hello [world].md")
	choices, err := viewers(root, "hello [world].md")
	if err != nil {
		t.Fatal(err)
	}
	ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
	defer cancel()
	cmd := exec.CommandContext(ctx, choices[0].command[0], choices[0].command[1:]...)
	cmd.Env = viewerEnvironment(os.Environ())
	output, err := cmd.CombinedOutput()
	if err != nil || !strings.Contains(string(output), "hello") {
		t.Fatalf("bat: %v: %s", err, output)
	}
}

func put(t testing.TB, dir, path string) {
	t.Helper()
	file := filepath.Join(dir, path)
	if err := os.MkdirAll(filepath.Dir(file), 0755); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(file, []byte("hello\n"), 0644); err != nil {
		t.Fatal(err)
	}
}

func TestDiscovery(t *testing.T) {
	dir := t.TempDir()
	git(t, dir, "init", "-q")
	put(t, dir, "tracked file.md")
	put(t, dir, "sub/你好 [x].txt")
	git(t, dir, "add", "--", "tracked file.md")
	if err := os.WriteFile(filepath.Join(dir, ".gitignore"), []byte("ignored/\n"), 0644); err != nil {
		t.Fatal(err)
	}
	put(t, dir, "ignored/no.txt")
	root, err := worktree(context.Background(), filepath.Join(dir, "sub"))
	if err != nil {
		t.Fatal(err)
	}
	tracked, err := discover(context.Background(), root, true)
	if err != nil {
		t.Fatal(err)
	}
	if !reflect.DeepEqual(paths(tracked), []string{"tracked file.md"}) {
		t.Fatalf("tracked = %q", paths(tracked))
	}
	other, err := discover(context.Background(), root, false)
	if err != nil {
		t.Fatal(err)
	}
	if !reflect.DeepEqual(paths(other), []string{".gitignore", "sub/你好 [x].txt"}) {
		t.Fatalf("other = %q", paths(other))
	}
	all, err := discoverAll(context.Background(), root)
	if err != nil {
		t.Fatal(err)
	}
	if got := paths(all); !slices.Equal(got, []string{".gitignore", "sub/你好 [x].txt", "tracked file.md"}) {
		t.Fatalf("combined discovery = %q", got)
	}
}

func TestWorktreeOutsideCheckout(t *testing.T) {
	ctx := context.Background()
	dir := t.TempDir()
	if _, err := worktree(ctx, dir); !errors.Is(err, errNotWorktree) {
		t.Fatalf("ordinary directory: %v", err)
	}
	git(t, dir, "init", "--bare", "-q")
	if _, err := worktree(ctx, dir); !errors.Is(err, errNotWorktree) {
		t.Fatalf("bare repository: %v", err)
	}
	if _, err := worktree(ctx, filepath.Join(dir, "missing")); err == nil || errors.Is(err, errNotWorktree) {
		t.Fatalf("missing directory should remain an operational error: %v", err)
	}
}

func TestWorktreeMissingGit(t *testing.T) {
	dir := t.TempDir()
	t.Setenv("PATH", dir)
	if _, err := worktree(context.Background(), dir); err == nil || errors.Is(err, errNotWorktree) {
		t.Fatalf("missing Git should remain an operational error: %v", err)
	}
}

func TestSearchRanksFilenameAndLimits(t *testing.T) {
	results, count := search([]string{"readme/source.txt", "src/README.md", "src/readme.txt", "src/README.md", "other.go"}, "rdme", 1)
	if count != 3 || len(results) != 1 || results[0].Path != "src/README.md" {
		t.Fatalf("got %+v (%d)", results, count)
	}
}

func TestSearchPrefersContiguousUnicodeAndLaterMatches(t *testing.T) {
	for _, tc := range []struct{ query, contiguous, scattered string }{
		{"abc", "axabc", "abxc"},
		{"你好", "zzzzz你好", "你x好"},
	} {
		results, count := search([]string{tc.scattered, tc.contiguous}, tc.query, 2)
		if count != 2 || results[0].Path != tc.contiguous {
			t.Fatalf("search %q: got %+v", tc.query, results)
		}
	}
}

func TestSearchDoesNotAlterInvalidUTF8Paths(t *testing.T) {
	results, count := search([]string{"bad-\xff.txt", "bad-�.txt"}, "bad", 10)
	if count != 1 || len(results) != 1 || results[0].Path != "bad-�.txt" {
		t.Fatalf("search returned altered filename: %+v (%d)", results, count)
	}
}

func TestDeletedFileCannotOpen(t *testing.T) {
	root := t.TempDir()
	put(t, root, "test.md")
	if _, err := selectedFile(root, "test.md"); err != nil {
		t.Fatal(err)
	}
	if err := os.Remove(filepath.Join(root, "test.md")); err != nil {
		t.Fatal(err)
	}
	if _, err := selectedFile(root, "test.md"); err == nil {
		t.Fatal("deleted file opened")
	}
	if _, err := selectedFile(root, "../other"); err == nil {
		t.Fatal("outside path opened")
	}
}

func TestViewersRejectIgnoredAndPreserveSpecialPaths(t *testing.T) {
	root := t.TempDir()
	git(t, root, "init", "-q")
	name := "-- [你好] notes.md"
	if runtime.GOOS != "windows" {
		name = "-- [你好]\t notes\n.md"
	}
	put(t, root, name)
	put(t, root, "ignored.md")
	if err := os.WriteFile(filepath.Join(root, ".gitignore"), []byte("ignored.md\n"), 0644); err != nil {
		t.Fatal(err)
	}
	vs, err := viewers(root, name)
	if err != nil || len(vs) != 3 {
		t.Fatalf("viewers: %v %v", vs, err)
	}
	for _, v := range vs {
		if v.Available && v.command[len(v.command)-1] != filepath.Join(root, name) {
			t.Fatalf("unsafe argv: %q", v.command)
		}
	}
	if _, err := viewers(root, "ignored.md"); err == nil {
		t.Fatal("ignored path accepted")
	}
	git(t, root, "add", "-f", "--", "ignored.md") // Keep tracked files in view, even if Git ignores them.
	if _, err := viewers(root, "ignored.md"); err != nil {
		t.Fatal(err)
	}
}
