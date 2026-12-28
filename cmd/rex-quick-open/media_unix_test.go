//go:build linux || darwin

package main

import (
	"bytes"
	"testing"

	"golang.org/x/sys/unix"
)

func TestMediaWaitsForStableSize(t *testing.T) {
	portrait := unix.Winsize{Col: 40, Row: 65, Xpixel: 400, Ypixel: 1170}
	landscape := unix.Winsize{Col: 118, Row: 28, Xpixel: 1180, Ypixel: 504}
	largerPortrait := unix.Winsize{Col: 58, Row: 76, Xpixel: 580, Ypixel: 1368}
	newPixelDensity := unix.Winsize{Col: 58, Row: 76, Xpixel: 1160, Ypixel: 2736}
	desktop := unix.Winsize{Col: 93, Row: 40, Xpixel: 930, Ypixel: 720}
	sizes := []unix.Winsize{portrait, landscape, largerPortrait, newPixelDensity, desktop}
	for i := 1; i < len(sizes); i++ {
		current, want := sizes[i-1], sizes[i]
		readings := []unix.Winsize{want, {}, current, want, want}
		finished := make(chan error, 1)
		got, err := waitMediaSize(t.Context(), finished, current, func() (unix.Winsize, bool) {
			if len(readings) == 0 {
				t.Fatal("resize did not settle")
			}
			value := readings[0]
			readings = readings[1:]
			return value, value.Row != 0
		})
		if err != nil || got != want || len(readings) != 0 {
			t.Fatalf("resize from %v to %v returned %v, %v with %d readings left", current, want, got, err, len(readings))
		}
	}
}

func TestVideoFramesCountSplitKittyCommands(t *testing.T) {
	var output bytes.Buffer
	frames := videoFrames{output: &output}
	chunks := []string{"\x1b_Ga", "=T,i=1,q=2;abc\x1b\\", "\x1b_Gq=2,m=0;abc\x1b\\", "\x1b_Ga=T,i=2,q=2;def\x1b\\"}
	var expected bytes.Buffer
	for _, chunk := range chunks {
		expected.WriteString(chunk)
		if _, err := frames.Write([]byte(chunk)); err != nil {
			t.Fatal(err)
		}
	}
	if frames.count != 2 || !bytes.Equal(output.Bytes(), expected.Bytes()) {
		t.Fatalf("count = %d, output = %q", frames.count, output.Bytes())
	}
}
