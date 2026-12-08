// Command release-plan detects manual version bumps in GitHub push events.
package main

import (
	"crypto/rand"
	"fmt"
	"os"
	"os/exec"
	"regexp"
	"strings"
)

const versionFile = "cmd/rex-quick-open/version.txt"

var stableVersion = regexp.MustCompile(`^(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)$`)
var commitID = regexp.MustCompile(`^(?:[a-f0-9]{40}|[a-f0-9]{64})$`)

func initialPush(before string) (bool, error) {
	if !commitID.MatchString(before) {
		return false, fmt.Errorf("expected GitHub push before SHA")
	}
	return before == strings.Repeat("0", len(before)), nil
}

func releasePlan(before, after, changelog string) (tag, notes string, err error) {
	if !stableVersion.MatchString(after) || (before != "" && !stableVersion.MatchString(before)) {
		return "", "", fmt.Errorf("expected stable versions, got %q and %q", before, after)
	}
	if before != "" {
		previous, next := strings.Split(before, "."), strings.Split(after, ".")
		for i := range next {
			if next[i] == previous[i] {
				if i == len(next)-1 {
					return "", "", nil
				}
				continue
			}
			if len(next[i]) < len(previous[i]) || (len(next[i]) == len(previous[i]) && next[i] < previous[i]) {
				return "", "", nil
			}
			break
		}
	}
	lines := strings.Split(strings.ReplaceAll(changelog, "\r\n", "\n"), "\n")
	for i, line := range lines {
		if strings.TrimSpace(line) != "## "+after {
			continue
		}
		end := i + 1
		for end < len(lines) && !strings.HasPrefix(lines[end], "## ") {
			end++
		}
		notes = strings.TrimSpace(strings.Join(lines[i+1:end], "\n"))
		if notes == "" {
			return "", "", fmt.Errorf("empty changelog entry for %s", after)
		}
		return "v" + after, notes, nil
	}
	return "", "", fmt.Errorf("missing changelog entry for %s", after)
}

func run() error {
	before := os.Getenv("BEFORE_SHA")
	initial, err := initialPush(before)
	if err != nil || initial {
		return err // Initial branch creation, not a version change.
	}
	var previous []byte
	entry, err := exec.Command("git", "ls-tree", "--name-only", before, "--", versionFile).Output()
	if err != nil {
		return fmt.Errorf("inspect previous commit: %w", err)
	}
	if len(entry) != 0 {
		previous, err = exec.Command("git", "show", before+":"+versionFile).Output()
		if err != nil {
			return fmt.Errorf("read previous version: %w", err)
		}
		if strings.TrimSpace(string(previous)) == "" {
			return fmt.Errorf("empty previous version")
		}
	}
	current, err := os.ReadFile(versionFile)
	if err != nil {
		return err
	}
	changelog, err := os.ReadFile("CHANGELOG.md")
	if err != nil {
		return err
	}
	tag, notes, err := releasePlan(strings.TrimSpace(string(previous)), strings.TrimSpace(string(current)), string(changelog))
	if err != nil || tag == "" {
		return err
	}
	output, err := os.OpenFile(os.Getenv("GITHUB_OUTPUT"), os.O_APPEND|os.O_WRONLY, 0)
	if err != nil {
		return err
	}
	delimiter := rand.Text()
	_, err = fmt.Fprintf(output, "tag=%s\nnotes<<%s\n%s\n%s\n", tag, delimiter, notes, delimiter)
	closeErr := output.Close()
	if err != nil {
		return err
	}
	return closeErr
}

func main() {
	if err := run(); err != nil {
		fmt.Fprintln(os.Stderr, err)
		os.Exit(1)
	}
}
