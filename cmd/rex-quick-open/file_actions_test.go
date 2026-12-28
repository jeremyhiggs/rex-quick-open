package main

import (
	"context"
	"os"
	"path/filepath"
	"runtime"
	"strings"
	"testing"
)

func TestFileActionsUseCurrentGitInventory(t *testing.T) {
	root := t.TempDir()
	git(t, root, "init", "-q")
	name := "-- [你好] notes.md"
	put(t, root, name)
	put(t, root, "ignored.md")
	if err := os.WriteFile(filepath.Join(root, ".gitignore"), []byte("ignored.md\n"), 0644); err != nil {
		t.Fatal(err)
	}
	path, err := inventoryFile(root, name)
	if err != nil || path != filepath.Join(root, name) {
		t.Fatalf("unexpected path: %q, %v", path, err)
	}
	for _, invalid := range []string{"../outside.md", "ignored.md", "missing.md"} {
		if _, err := inventoryFile(root, invalid); err == nil {
			t.Fatalf("accepted invalid path: %q", invalid)
		}
		if _, err := revealFile(context.Background(), root, invalid, false); err == nil {
			t.Fatalf("revealed invalid path: %q", invalid)
		}
	}
	if err := os.Remove(path); err != nil {
		t.Fatal(err)
	}
	if _, err := inventoryFile(root, name); err == nil {
		t.Fatal("accepted a deleted file")
	}
}

func TestPreviewPathStaysInsideWorktree(t *testing.T) {
	if runtime.GOOS == "windows" {
		t.Skip("creating symlinks can require privileges on Windows")
	}
	root, outside := t.TempDir(), t.TempDir()
	git(t, root, "init", "-q")
	put(t, root, "notes.md")
	put(t, outside, "notes.md")
	for link, target := range map[string]string{
		"internal.md": "notes.md",
		"external.md": filepath.Join(outside, "notes.md"),
	} {
		if err := os.Symlink(target, filepath.Join(root, link)); err != nil {
			t.Fatal(err)
		}
		git(t, root, "add", "--", link)
	}
	want, err := filepath.EvalSymlinks(filepath.Join(root, "notes.md"))
	if err != nil {
		t.Fatal(err)
	}
	if got, err := previewPath(root, "internal.md"); err != nil || got != want {
		t.Fatalf("previewPath for an internal link = %q, %v, want %q", got, err, want)
	}
	if got, err := previewPath(root, "external.md"); err == nil {
		t.Fatalf("previewPath accepted a link outside the worktree: %q", got)
	}
	menu, err := viewerMenu(root, "external.md", false, "")
	if err != nil || len(menu.Choices) != 0 || !strings.Contains(menu.PreviewError, "outside the worktree") {
		t.Fatalf("viewer menu did not leave the external link available for file actions only: %+v, %v", menu, err)
	}
	if _, err := viewerMenu(root, "external.md", true, ""); err == nil || !strings.Contains(err.Error(), "outside the worktree") {
		t.Fatalf("viewer menu accepted an external mentioned link: %v", err)
	}
	if err := launchViewer(root, "external.md", "bat", false); err == nil || !strings.Contains(err.Error(), "outside the worktree") {
		t.Fatalf("preview launcher did not reject an external link: %v", err)
	}
}
