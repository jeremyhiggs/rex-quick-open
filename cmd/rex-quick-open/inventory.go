package main

import (
	"bytes"
	"container/heap"
	"context"
	"errors"
	"fmt"
	"os"
	"os/exec"
	"path"
	"runtime"
	"sort"
	"strings"
	"unicode"
	"unicode/utf8"
)

const pickerLimit = 1998 // Reserve two native picker rows for refresh and Back.

var errNotWorktree = errors.New("not a Git worktree")

type match struct {
	Path      string `json:"path"`
	Title     string `json:"title"`
	Directory string `json:"directory"`
	score     int
}

func gitOutput(ctx context.Context, cwd string, args ...string) ([]byte, error) {
	cmd := exec.CommandContext(ctx, "git", args...)
	cmd.Dir = cwd
	cmd.Env = append(os.Environ(), "LC_ALL=C")
	out, err := cmd.Output()
	if err != nil {
		var exit *exec.ExitError
		if errors.As(err, &exit) && len(exit.Stderr) > 0 {
			return nil, fmt.Errorf("git %s: %w: %s", args[0], err, strings.TrimSpace(string(exit.Stderr)))
		}
		return nil, fmt.Errorf("git %s: %w", args[0], err)
	}
	return out, nil
}

func worktree(ctx context.Context, cwd string) (string, error) {
	out, err := gitOutput(ctx, cwd, "rev-parse", "--show-toplevel")
	if err != nil {
		var exit *exec.ExitError
		if errors.As(err, &exit) && exit.ExitCode() == 128 {
			message := strings.TrimSpace(string(exit.Stderr))
			if strings.HasPrefix(message, "fatal: not a git repository (") ||
				message == "fatal: this operation must be run in a work tree" {
				return "", errNotWorktree
			}
		}
		return "", fmt.Errorf("cannot determine Git worktree: %w", err)
	}
	root := strings.TrimSuffix(string(out), "\n")
	if runtime.GOOS == "windows" {
		root = strings.TrimSuffix(root, "\r")
	}
	if !utf8.ValidString(root) {
		return "", fmt.Errorf("Git worktree path is not valid UTF-8")
	}
	return root, nil
}

func discover(ctx context.Context, root string, tracked bool) ([]byte, error) {
	if tracked {
		return gitOutput(ctx, root, "ls-files", "-z", "--cached", "--deduplicate")
	}
	return gitOutput(ctx, root, "ls-files", "-z", "--others", "--exclude-standard")
}

func discoverAll(ctx context.Context, root string) ([]byte, error) {
	return gitOutput(ctx, root, "ls-files", "-z", "--cached", "--others", "--exclude-standard", "--deduplicate")
}

func paths(data []byte) []string {
	if len(data) == 0 {
		return nil
	}
	return strings.Split(string(bytes.TrimSuffix(data, []byte{0})), "\x00")
}

// A contiguous match outranks a scattered subsequence; basename matches are
// considered in a separate tier above matches anywhere in the full path.
func fuzzy(value string, query []rune) (int, bool) {
	if len(query) == 0 {
		return 0, true
	}
	// Prefer a complete contiguous match, even if it starts after an earlier
	// occurrence of the first query character.
	lower := strings.ToLower(value)
	if start := strings.Index(lower, string(query)); start >= 0 {
		return len(query)*1000 - (len(query)-1)*4 - utf8.RuneCountInString(lower[:start]), true
	}
	j, first, last, prev, run, best := 0, 0, 0, -2, 0, 0
	i := -1
	for _, r := range lower {
		i++
		if r != query[j] {
			continue
		}
		if j == 0 {
			first = i
		}
		if i == prev+1 {
			run++
		} else {
			run = 1
		}
		best = max(best, run)
		last, prev = i, i
		j++
		if j == len(query) {
			return best*1000 - (last-first)*4 - first, true
		}
	}
	return 0, false
}

func better(a, b match) bool {
	if a.score != b.score {
		return a.score > b.score
	}
	return a.Path < b.Path
}

type matches []match

func (m matches) Len() int           { return len(m) }
func (m matches) Less(i, j int) bool { return better(m[j], m[i]) }
func (m matches) Swap(i, j int)      { m[i], m[j] = m[j], m[i] }
func (m *matches) Push(x any)        { *m = append(*m, x.(match)) }
func (m *matches) Pop() any          { n := len(*m); x := (*m)[n-1]; *m = (*m)[:n-1]; return x }

func display(s string) string {
	return strings.Map(func(r rune) rune {
		if unicode.IsControl(r) {
			return '�'
		}
		return r
	}, s)
}

func search(files []string, query string, limit int) ([]match, int) {
	q := []rune(strings.ToLower(query))
	seen := make(map[string]struct{}, len(files))
	results := make(matches, 0, limit)
	total := 0
	for _, file := range files {
		// Rex transports paths as JSON strings. Never replace invalid UTF-8
		// with U+FFFD, which could turn one file's identity into another's.
		if file == "" || !utf8.ValidString(file) {
			continue
		}
		if _, ok := seen[file]; ok {
			continue
		}
		seen[file] = struct{}{}
		name := path.Base(file)
		score, ok := fuzzy(name, q)
		if ok && len(q) > 0 {
			score += 1_000_000_000
		} else if !ok {
			score, ok = fuzzy(file, q)
		}
		if !ok {
			continue
		}
		total++
		m := match{Path: file, score: score}
		if len(results) < limit {
			heap.Push(&results, m)
		} else if better(m, results[0]) {
			results[0] = m
			heap.Fix(&results, 0)
		}
	}
	sort.Slice(results, func(i, j int) bool { return better(results[i], results[j]) })
	for i := range results {
		results[i].Title = display(path.Base(results[i].Path))
		results[i].Directory = display(path.Dir(results[i].Path))
	}
	return results, total
}
