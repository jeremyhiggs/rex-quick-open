package main

import (
	"context"
	"encoding/json"
	"fmt"
	"io"
	"os"
	"path/filepath"
	"slices"
	"strings"
	"testing"
	"testing/iotest"
)

func TestCodexMentionsReadOnlyLinksFromMatchingAssistantMessages(t *testing.T) {
	const thread = "00000000-0000-7000-8000-000000000001"
	home := t.TempDir()
	t.Setenv("CODEX_HOME", home)
	dir := filepath.Join(home, "sessions", "2026", "12", "28")
	if err := os.MkdirAll(dir, 0700); err != nil {
		t.Fatal(err)
	}
	data := `{"type":"session_meta","payload":{"id":"` + thread + `"}}
{"type":"response_item","payload":{"type":"message","role":"assistant","phase":"commentary","content":[{"type":"output_text","text":"See [the readme](README.md:10)."}]}}
{"type":"response_item","payload":{"type":"message","role":"user","content":[{"type":"input_text","text":"[The ignored one](ignored.md)"}]}}
{"type":"response_item","payload":{"type":"message","role":"assistant","phase":"analysis","content":[{"type":"output_text","text":"[The ignored one](ignored.md)"}]}}
{"type":"response_item","payload":{"type":"function_call_output","text":"[Tool output](ignored.md)"}}
{"type":"response_item","payload":{"type":"message","role":"assistant","phase":"final_answer","content":[{"type":"output_text","text":"See [installation](<docs/Installation & setup.md:96>) and [Recording & screenshots](dist/demo (phone).mp4)."}]}}
{"type":"response_item","payload":`
	if err := os.WriteFile(filepath.Join(dir, "rollout-2026-12-28T12-00-00-"+thread+".jsonl"), []byte(data), 0600); err != nil {
		t.Fatal(err)
	}
	root := t.TempDir()
	files := []string{"README.md", "docs/Installation & setup.md", "ignored.md", "recent.md"}
	for _, name := range files {
		put(t, root, name)
	}
	put(t, root, "dist/demo (phone).mp4")
	pane := terminalMentions("<div>README.md:10\nrecent.md</div>")
	got := mentionedFiles(root, root, pane, codexMentionLinks(thread), files)
	want := []fileMention{
		{Path: "recent.md"},
		{Path: "README.md", Title: "the readme", StartLine: 10},
		{Path: "dist/demo (phone).mp4", Title: "Recording & screenshots", Linked: true},
		{Path: "docs/Installation & setup.md", Title: "installation", StartLine: 96},
	}
	if !slices.Equal(got, want) {
		t.Fatalf("Codex references = %+v, want %+v", got, want)
	}
	if links := readCodexMentionLinks(strings.NewReader(data), "other-thread"); len(links) != 0 {
		t.Fatal("read links from a different Codex thread")
	}
}

func TestResumedCodexUsesLatestRecordedCheckout(t *testing.T) {
	const thread = "00000000-0000-7000-8000-000000000001"
	for _, args := range [][]string{
		{"codex", "resume", "--sandbox", "workspace-write", "--ask-for-approval", "on-request", "--no-alt-screen", thread},
		{"codex", "--no-alt-screen", "--model", "sample", "resume", thread},
		{"codex", "--model", "resume", "--no-alt-screen", "resume", thread},
	} {
		if got, resumed, _ := codexResumeThread(args); got != thread || !resumed {
			t.Fatalf("resume thread for %v = %q, resumed = %v, want %q and true", args, got, resumed, thread)
		}
	}
	for _, test := range []struct {
		args          []string
		resumed       bool
		allowReported bool
	}{
		{[]string{"codex", "resume"}, true, true},
		{[]string{"codex", "resume", "--last", thread}, true, true},
		{[]string{"codex", "resume", thread, "--cd=/another-checkout"}, true, false},
		{[]string{"codex", "resume", "-C/another-checkout", thread}, true, false},
		{[]string{"codex", "resume", "--remote", "unix:///example", thread}, true, false},
		{[]string{"codex", "--cd", "/another-checkout", "resume", thread}, true, false},
		{[]string{"codex", "-C/another-checkout", "--model=sample", "resume", thread}, true, false},
		{[]string{"codex", "--model", "resume", thread}, false, false},
		{[]string{"codex", "resume", "--profile", thread}, true, true},
		{[]string{"another-program", "resume", thread}, false, false},
	} {
		thread, resumed, allowReported := codexResumeThread(test.args)
		if thread != "" || resumed != test.resumed || allowReported != test.allowReported {
			t.Fatalf("resume %v = %q, %v, %v", test.args, thread, resumed, allowReported)
		}
	}
	root := t.TempDir()
	checkout := filepath.Join(root, "checkout", "src")
	input := fmt.Sprintf(`{"type":"session_meta","payload":{"id":%q,"cwd":%q}}
{"type":"turn_context","payload":{"cwd":%q}}
{"type":"turn_context","payload":{"cwd":"relative"}}
{"type":"response_item","payload":{"cwd":%q}}
`, thread, filepath.Join(root, "original"), checkout, filepath.Join(root, "unrelated"))
	want := codexContext{Thread: thread, CWD: checkout}
	if got := readCodexContext(strings.NewReader(input), thread); got != want {
		t.Fatalf("resume context = %+v, want %+v", got, want)
	}
	if got := readCodexContext(strings.NewReader(input), "another-thread"); got != (codexContext{}) {
		t.Fatal("read the working directory from a different Codex thread")
	}
}

func TestReportedCodexThreadMustMatchShellWorktree(t *testing.T) {
	const thread = "00000000-0000-7000-8000-000000000002"
	home := t.TempDir()
	t.Setenv("CODEX_HOME", home)
	dir := filepath.Join(home, "sessions", "2026", "12", "28")
	if err := os.MkdirAll(dir, 0700); err != nil {
		t.Fatal(err)
	}
	checkout, other := t.TempDir(), t.TempDir()
	git(t, checkout, "init", "-q")
	git(t, other, "init", "-q")
	subdir := filepath.Join(checkout, "docs")
	if err := os.Mkdir(subdir, 0700); err != nil {
		t.Fatal(err)
	}
	path := filepath.Join(dir, "rollout-2026-12-28T12-00-00-"+thread+".jsonl")
	record, err := json.Marshal(map[string]any{
		"type": "session_meta", "payload": map[string]string{"id": thread, "cwd": subdir},
	})
	if err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(path, record, 0600); err != nil {
		t.Fatal(err)
	}
	ctx := context.Background()
	if got := reportedCodexContext(ctx, thread, checkout); got != (codexContext{Thread: thread, CWD: subdir}) {
		t.Fatalf("context in same worktree = %+v", got)
	}
	if got := reportedCodexContext(ctx, thread, other); got != (codexContext{}) {
		t.Fatalf("accepted a context from a different worktree: %+v", got)
	}
}

func TestRolloutReadFailureDiscardsPartialResults(t *testing.T) {
	const data = `{"type":"session_meta","payload":{"id":"t","cwd":"/old"}}
{"type":"response_item","payload":{"type":"message","role":"assistant","content":[{"type":"output_text","text":"[file](a.md)"}]}}`
	failed := func() io.Reader {
		return io.MultiReader(strings.NewReader(data), iotest.ErrReader(io.ErrUnexpectedEOF))
	}
	if got := readCodexContext(failed(), "t"); got != (codexContext{}) {
		t.Fatalf("partial context: %+v", got)
	}
	if got := readCodexMentionLinks(failed(), "t"); len(got) != 0 {
		t.Fatalf("partial links: %+v", got)
	}
	if len(readCodexMentionLinks(strings.NewReader(data), "t")) != 1 {
		t.Fatal("lost final record without a newline")
	}
}

func TestMalformedMarkdownKeepsLaterLinks(t *testing.T) {
	text := strings.Repeat("[x](", 10000) + "[good](a(b).md)"
	message, err := json.Marshal(text)
	if err != nil {
		t.Fatal(err)
	}
	payload := fmt.Appendf(nil, `{"type":"message","role":"assistant","content":[{"type":"output_text","text":%s}]}`, message)
	want := []mentionCandidate{{title: "good", value: "a(b).md", explicit: true}}
	for _, got := range [][]mentionCandidate{terminalMentions(text), appendCodexMessageLinks(nil, payload)} {
		if !slices.Equal(got, want) {
			t.Fatalf("unexpected links: %+v", got)
		}
	}
}
