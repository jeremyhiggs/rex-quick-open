//go:build !linux && !darwin

package main

import (
	"context"
	"os/exec"
)

func showMedia(_ context.Context, command *exec.Cmd, _ bool) error {
	return command.Run()
}
