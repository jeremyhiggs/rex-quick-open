package main

import (
	"context"
	"errors"
	"os/exec"
	"path/filepath"
	"runtime"
	"strconv"
	"strings"
)

// Rex can see the root-owned macOS login wrapper rather than the user process
// it launched. Only accept a single direct child and its actual cwd.
func loginCWD(ctx context.Context, pid string) (string, error) {
	unknown := errors.New("cannot determine the originating pane's working directory")
	if n, err := strconv.Atoi(pid); runtime.GOOS != "darwin" || err != nil || n <= 0 {
		return "", unknown
	}
	children, err := exec.CommandContext(ctx, "/usr/bin/pgrep", "-P", pid).Output()
	if err != nil {
		return "", unknown
	}
	ids := strings.Fields(string(children))
	if len(ids) != 1 {
		return "", unknown
	}
	if n, err := strconv.Atoi(ids[0]); err != nil || n <= 0 {
		return "", unknown
	}
	out, err := exec.CommandContext(ctx, "/usr/sbin/lsof", "-a", "-p", ids[0], "-d", "cwd", "-F0n").Output()
	if err != nil {
		return "", unknown
	}
	if cwd := lsofCWD(out); cwd != "" {
		return cwd, nil
	}
	return "", unknown
}

func lsofCWD(out []byte) string {
	for _, field := range strings.Split(string(out), "\x00") {
		if strings.HasPrefix(field, "n") && filepath.IsAbs(field[1:]) {
			return decodeLsofPath(field[1:])
		}
	}
	return ""
}

// lsof escapes names even in NUL-delimited output. Caret notation is
// ambiguous (for example, ^A can be literal or a control byte), so fail
// rather than risk searching a different worktree.
func decodeLsofPath(path string) string {
	var decoded strings.Builder
	for len(path) > 0 {
		switch path[0] {
		case '\\':
			value, multibyte, rest, err := strconv.UnquoteChar(path, 0)
			if err != nil || multibyte {
				return ""
			}
			decoded.WriteByte(byte(value))
			path = rest
		case '^':
			if len(path) > 1 && path[1] >= '?' && path[1] <= '_' {
				return ""
			}
			fallthrough
		default:
			decoded.WriteByte(path[0])
			path = path[1:]
		}
	}
	return decoded.String()
}
