package main

import (
	"context"
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"testing"
)

func BenchmarkSearch100K(b *testing.B) {
	files := make([]string, 100000)
	for i := range files {
		files[i] = fmt.Sprintf("src/package-%04d/component-%06d.go", i%1000, i)
	}
	b.ResetTimer()
	for b.Loop() {
		search(files, "comp845", pickerLimit)
	}
}

func BenchmarkDiscovery(b *testing.B) {
	root := b.TempDir()
	git(b, root, "init", "-q")
	// Populate a representative tracked index without writing 100k disk files.
	cmdPath := filepath.Join(root, "index-info")
	f, err := os.Create(cmdPath)
	if err != nil {
		b.Fatal(err)
	}
	for i := 0; i < 100000; i++ {
		fmt.Fprintf(f, "100644 e69de29bb2d1d6434b8b29ae775ad8c2e48c5391\ttracked/file-%06d.txt\n", i)
	}
	if err = f.Close(); err != nil {
		b.Fatal(err)
	}
	f, err = os.Open(cmdPath)
	if err != nil {
		b.Fatal(err)
	}
	cmd := exec.Command("git", "update-index", "--index-info")
	cmd.Dir = root
	cmd.Stdin = f
	if out, err := cmd.CombinedOutput(); err != nil {
		b.Fatalf("index: %v %s", err, out)
	}
	f.Close()
	os.Remove(cmdPath)
	// Real untracked tree; index entries are created with git update-index.
	for i := 0; i < 10000; i++ {
		put(b, root, fmt.Sprintf("untracked/%03d/file-%05d.txt", i/100, i))
	}
	b.Run("tracked-100k", func(b *testing.B) {
		for b.Loop() {
			if _, err := discover(context.Background(), root, true); err != nil {
				b.Fatal(err)
			}
		}
	})
	b.Run("untracked-10k", func(b *testing.B) {
		for b.Loop() {
			if _, err := discover(context.Background(), root, false); err != nil {
				b.Fatal(err)
			}
		}
	})
}
