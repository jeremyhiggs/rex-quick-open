//go:build linux || darwin

package main

import (
	"bytes"
	"context"
	"io"
	"os"
	"os/exec"
	"os/signal"
	"strconv"
	"syscall"
	"time"

	"golang.org/x/sys/unix"
)

func mediaSize() (unix.Winsize, bool) {
	size, err := unix.IoctlGetWinsize(int(os.Stdin.Fd()), unix.TIOCGWINSZ)
	if err != nil || size.Col == 0 || size.Row == 0 {
		return unix.Winsize{}, false
	}
	return *size, true
}

func showMedia(ctx context.Context, command *exec.Cmd, video bool) error {
	size, ok := mediaSize()
	if !ok {
		return command.Run()
	}
	ctx, stop := signal.NotifyContext(ctx, os.Interrupt)
	defer stop()
	defer func() { _, _ = io.WriteString(command.Stdout, "\x1b[?25h") }()
	var offset int
	const clearImageAndHomeCursor = "\x1b_Ga=d,d=A,q=2\x1b\\\x1b[2J\x1b[H"
	for {
		args := command.Args[1:]
		if offset > 0 {
			args = append([]string{"--frame-offset=" + strconv.Itoa(offset)}, args...)
		}
		player := exec.CommandContext(ctx, command.Path, args...)
		player.Dir = command.Dir
		player.Stdin, player.Stderr = command.Stdin, command.Stderr
		player.Env = command.Env
		frames := &videoFrames{output: command.Stdout}
		player.Stdout = command.Stdout
		if video {
			player.Env = append(player.Env, "TIMG_ALLOW_FRAME_SKIP=0")
			// A wrapper can exit while its child still holds the stdout pipe.
			player.WaitDelay = 400 * time.Millisecond
			player.Stdout = frames
		}
		if err := player.Start(); err != nil {
			return err
		}
		finished := make(chan error, 1)
		go func() { finished <- player.Wait() }()
		resized, err := waitMediaSize(ctx, finished, size, mediaSize)
		if resized == size {
			return err
		}
		// Let the viewer flush its output and restore the terminal before drawing again.
		_ = player.Process.Signal(syscall.SIGTERM)
		timer := time.NewTimer(400 * time.Millisecond)
		select {
		case <-finished:
		case <-timer.C:
			_ = player.Process.Kill()
			<-finished
		}
		timer.Stop()
		if ctx.Err() != nil {
			return nil
		}
		offset += frames.count
		size = resized
		if _, err := io.WriteString(command.Stdout, clearImageAndHomeCursor); err != nil {
			return err
		}
	}
}

func waitMediaSize(ctx context.Context, finished <-chan error, size unix.Winsize, measure func() (unix.Winsize, bool)) (unix.Winsize, error) {
	ticker := time.NewTicker(100 * time.Millisecond)
	defer ticker.Stop()
	pending := size
	for {
		select {
		case err := <-finished:
			if ctx.Err() != nil {
				return size, nil
			}
			return size, err
		case <-ticker.C:
			next, ok := measure()
			if ok && next != size && next == pending {
				return next, nil
			}
			pending = next
		}
	}
}

// timg sends one Kitty graphics command with a=T per video frame.
// Keep len(marker)-1 bytes so a marker can span two writes.
type videoFrames struct {
	output io.Writer
	tail   []byte
	count  int
}

func (frames *videoFrames) Write(data []byte) (int, error) {
	const marker = "\x1b_Ga=T,"
	const carry = len(marker) - 1
	written, err := frames.output.Write(data)
	data = data[:written]
	frames.tail = append(frames.tail, data[:min(carry, written)]...)
	frames.count += bytes.Count(frames.tail, []byte(marker)) + bytes.Count(data, []byte(marker))
	if written > carry {
		frames.tail = append(frames.tail[:0], data[written-carry:]...)
	} else {
		last := frames.tail[max(0, len(frames.tail)-carry):]
		frames.tail = frames.tail[:copy(frames.tail, last)]
	}
	return written, err
}
