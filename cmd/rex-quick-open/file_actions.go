package main

import (
	"context"
	"errors"
	"os"
	"os/exec"
	"runtime"
	"strings"
)

func revealFile(ctx context.Context, root, relative string, linked bool) (string, error) {
	if runtime.GOOS != "darwin" {
		return "", errors.New("revealing files in Finder requires macOS")
	}
	path, err := resolveFile(root, relative, linked)
	if err != nil {
		return "", err
	}
	return path, exec.CommandContext(ctx, "/usr/bin/open", "-R", path).Run()
}

func copyPath(ctx context.Context, path string) error {
	if runtime.GOOS != "darwin" {
		return errors.New("clipboard access requires macOS")
	}
	if path == "" {
		return errors.New("missing file path")
	}
	cmd := exec.CommandContext(ctx, "/usr/bin/pbcopy")
	cmd.Env = append(os.Environ(), "LC_ALL=en_US.UTF-8")
	cmd.Stdin = strings.NewReader(path)
	return cmd.Run()
}
