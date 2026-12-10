package main

import (
	"context"
	"os"
	"path/filepath"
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
		if _, err := revealFile(context.Background(), root, invalid); err == nil {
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
