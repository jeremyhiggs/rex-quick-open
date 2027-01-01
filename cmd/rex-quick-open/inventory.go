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
	"slices"
	"sort"
	"strings"
	"unicode"
	"unicode/utf8"

	"github.com/junegunn/fzf/src/algo"
	"github.com/junegunn/fzf/src/util"
)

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
		return "", fmt.Errorf("worktree path is not valid UTF-8")
	}
	return root, nil
}

func discover(ctx context.Context, root string, tracked bool) ([]byte, error) {
	if tracked {
		return gitOutput(ctx, root, "ls-files", "-z", "--cached", "--deduplicate")
	}
	return gitOutput(ctx, root, "ls-files", "-z", "--others", "--exclude-standard")
}

func listAllFiles(ctx context.Context, root string) ([]byte, error) {
	return gitOutput(ctx, root, "ls-files", "-z", "--cached", "--others", "--exclude-standard", "--deduplicate")
}

func discoverAll(ctx context.Context, root string) ([]byte, error) {
	data, err := listAllFiles(ctx, root)
	if err != nil {
		return nil, err
	}
	// Git emits untracked and tracked files separately. Sort once per scan.
	files := paths(data)
	if !slices.IsSorted(files) {
		slices.Sort(files)
		data = data[:0]
		for _, file := range files {
			data = append(data, file...)
			data = append(data, 0)
		}
	}
	return data, nil
}

func paths(data []byte) []string {
	if len(data) == 0 {
		return nil
	}
	return strings.Split(string(bytes.TrimSuffix(data, []byte{0})), "\x00")
}

func init() {
	algo.Init("path")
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

func orderedPathPage(files []string, limit, offset int) ([]match, int) {
	results := make([]match, 0, min(limit, len(files)))
	total := 0
	for i, file := range files {
		if !validPathEntry(files, i) {
			continue
		}
		if total >= offset && len(results) < limit {
			results = append(results, match{Path: file})
		}
		total++
	}
	return displayMatches(results), total
}

func validPathEntry(files []string, i int) bool {
	// Rex sends paths as JSON strings. Invalid UTF-8 would change file identities.
	return files[i] != "" && (i == 0 || files[i-1] != files[i]) && utf8.ValidString(files[i])
}

func pathMatcher(query string) func(string) (int, bool) {
	q := algo.NormalizeRunes([]rune(query))
	if len(q) == 0 {
		return func(string) (int, bool) { return 0, true }
	}
	caseSensitive := query != strings.ToLower(query)
	slab := util.MakeSlab(100*1024, 2048)
	var input []byte
	rank := func(value string) (int, bool) {
		input = append(input[:0], value...)
		text := util.ToChars(input)
		result, _ := algo.FuzzyMatchV2(caseSensitive, true, true, &text, q, false, slab)
		return result.Score, result.Start >= 0
	}
	return func(file string) (int, bool) {
		base := path.Base(file)
		if score, ok := rank(base); ok {
			return score + 1_000_000_000, true
		}
		if base == file {
			return 0, false
		}
		return rank(file)
	}
}

func search(files []string, query string, limit, offset int) ([]match, int) {
	ordered := slices.IsSorted(files)
	if query == "" && ordered {
		return orderedPathPage(files, limit, offset)
	}
	rank := pathMatcher(query)
	var seen map[string]struct{}
	if !ordered {
		seen = make(map[string]struct{}, len(files))
	}
	offset = min(offset, len(files))
	end := offset + min(limit, len(files)-offset)
	results := make(matches, 0, end)
	total := 0
	for i, file := range files {
		if !validPathEntry(files, i) {
			continue
		}
		if seen != nil {
			if _, ok := seen[file]; ok {
				continue
			}
			seen[file] = struct{}{}
		}
		score, ok := rank(file)
		if !ok {
			continue
		}
		total++
		m := match{Path: file, score: score}
		if len(results) < end {
			heap.Push(&results, m)
		} else if better(m, results[0]) {
			results[0] = m
			heap.Fix(&results, 0)
		}
	}
	sort.Slice(results, func(i, j int) bool { return better(results[i], results[j]) })
	return displayMatches(results[min(offset, len(results)):]), total
}

func displayMatches(results []match) []match {
	for i := range results {
		results[i].Title = display(path.Base(results[i].Path))
		results[i].Directory = display(path.Dir(results[i].Path))
	}
	return results
}
