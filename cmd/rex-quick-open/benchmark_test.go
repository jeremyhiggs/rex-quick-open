package main

import (
	"bytes"
	"context"
	"fmt"
	"os/exec"
	"slices"
	"strings"
	"testing"
)

func BenchmarkPicker(b *testing.B) {
	for _, count := range []int{10000, 100000} {
		files := make([]string, count)
		for i := range files {
			files[i] = fmt.Sprintf("src/package-%04d/component-%06d.go", i%1000, i)
		}
		slices.Sort(files)
		b.Run(fmt.Sprint(count), func(b *testing.B) {
			for _, tc := range []struct {
				name   string
				query  string
				offset int
			}{
				{"empty", "", 0},
				{"short", "c", 0},
				{"narrow", "comp845", 0},
				{"path", "pkg74/component", 0},
				{"next-page", "comp", 50},
			} {
				b.Run(tc.name, func(b *testing.B) {
					for b.Loop() {
						search(files, tc.query, 50, tc.offset)
					}
				})
			}
		})
	}
}

func BenchmarkDiscovery(b *testing.B) {
	root := b.TempDir()
	git(b, root, "init", "-q")
	// Fill the Git index with 100k paths. Do not write files to disk.
	hash, err := gitOutput(context.Background(), root, "hash-object", "-w", "--stdin")
	if err != nil {
		b.Fatal(err)
	}
	oid := strings.TrimSpace(string(hash))
	var index bytes.Buffer
	for i := 0; i < 100000; i++ {
		fmt.Fprintf(&index, "100644 %s\ttracked/file-%06d.txt\n", oid, i)
	}
	cmd := exec.Command("git", "update-index", "--index-info")
	cmd.Dir = root
	cmd.Stdin = &index
	if out, err := cmd.CombinedOutput(); err != nil {
		b.Fatalf("index: %v %s", err, out)
	}
	// Write real files for the untracked tree. The index uses git update-index.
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
