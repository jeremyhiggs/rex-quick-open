// Command release-assets writes or verifies the checksum manifest of the six
// platform binaries produced by the existing mise build tasks.
package main

import (
	"bytes"
	"crypto/sha256"
	"flag"
	"fmt"
	"io"
	"os"
	"path/filepath"
)

var artifacts = []string{
	"rex-quick-open-darwin-amd64",
	"rex-quick-open-darwin-arm64",
	"rex-quick-open-linux-amd64",
	"rex-quick-open-linux-arm64",
	"rex-quick-open-windows-amd64.exe",
	"rex-quick-open-windows-arm64.exe",
}

func checksums(dir string) ([]byte, error) {
	var out bytes.Buffer
	for _, name := range artifacts {
		f, err := os.Open(filepath.Join(dir, name))
		if err != nil {
			return nil, err
		}
		digest := sha256.New()
		n, err := io.Copy(digest, f)
		closeErr := f.Close()
		if err != nil {
			return nil, err
		}
		if closeErr != nil {
			return nil, closeErr
		}
		if n == 0 {
			return nil, fmt.Errorf("empty release asset: %s", name)
		}
		fmt.Fprintf(&out, "%x  %s\n", digest.Sum(nil), name)
	}
	return out.Bytes(), nil
}

func manifest(dir string, check bool) error {
	data, err := checksums(dir)
	if err != nil {
		return err
	}
	path := filepath.Join(dir, "SHA256SUMS")
	if !check {
		return os.WriteFile(path, data, 0644)
	}
	actual, err := os.ReadFile(path)
	if err != nil {
		return err
	}
	if !bytes.Equal(actual, data) {
		return fmt.Errorf("release asset checksums do not match %s", path)
	}
	return nil
}

func main() {
	check := flag.Bool("check", false, "verify the existing checksum manifest")
	flag.Parse()
	if flag.NArg() != 1 {
		fmt.Fprintln(os.Stderr, "usage: release-assets [-check] DIRECTORY")
		os.Exit(2)
	}
	if err := manifest(flag.Arg(0), *check); err != nil {
		fmt.Fprintln(os.Stderr, err)
		os.Exit(1)
	}
}
