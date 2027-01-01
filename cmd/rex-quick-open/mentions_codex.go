package main

import (
	"bufio"
	"context"
	"encoding/json"
	"io"
	"io/fs"
	"os"
	"path/filepath"
	"regexp"
	"runtime"
	"strconv"
	"strings"
)

var codexThreadID = regexp.MustCompile(`(?i)^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$`)

func openCodexRollout(thread string) *os.File {
	if !codexThreadID.MatchString(thread) {
		return nil
	}
	home := os.Getenv("CODEX_HOME")
	if home == "" {
		userHome, err := os.UserHomeDir()
		if err != nil {
			return nil
		}
		home = filepath.Join(userHome, ".codex")
	}
	records, err := fs.Glob(os.DirFS(home), "sessions/*/*/*/rollout-*-"+thread+".jsonl")
	if err != nil || len(records) != 1 {
		return nil
	}
	path := filepath.Join(home, filepath.FromSlash(records[0]))
	info, err := os.Lstat(path)
	if err != nil || !info.Mode().IsRegular() {
		return nil
	}
	file, err := os.Open(path)
	if err != nil {
		return nil
	}
	return file
}

func codexMentionLinks(thread string) []mentionCandidate {
	file := openCodexRollout(thread)
	if file == nil {
		return nil
	}
	defer file.Close()
	return readCodexMentionLinks(file, thread)
}

func readCodexMentionLinks(input io.Reader, thread string) []mentionCandidate {
	var links []mentionCandidate
	if !readCodexRollout(input, thread, func(kind string, payload json.RawMessage) {
		if kind == "response_item" {
			links = appendCodexMessageLinks(links, payload)
		}
	}) {
		return nil
	}
	return links
}

func readCodexRollout(input io.Reader, thread string, visit func(string, json.RawMessage)) bool {
	reader := bufio.NewReader(input)
	var matchesThread bool
	for {
		line, readErr := reader.ReadBytes('\n')
		var record struct {
			Type    string          `json:"type"`
			Payload json.RawMessage `json:"payload"`
		}
		if json.Unmarshal(line, &record) == nil {
			if record.Type == "session_meta" {
				var session struct{ ID string }
				if json.Unmarshal(record.Payload, &session) != nil || session.ID != thread {
					return false
				}
				matchesThread = true
			}
			if matchesThread {
				visit(record.Type, record.Payload)
			}
		}
		if readErr != nil {
			return readErr == io.EOF && matchesThread
		}
	}
}

type codexContext struct {
	Thread  string `json:"thread,omitempty"`
	CWD     string `json:"cwd,omitempty"`
	Resumed bool   `json:"resumed,omitempty"`
}

func resumedCodexContext(ctx context.Context, pid, reportedThread, shellCWD string) codexContext {
	id, err := strconv.Atoi(pid)
	if runtime.GOOS != "linux" || err != nil || id <= 0 {
		return codexContext{}
	}
	// Linux may withhold cwd while keeping the command line readable.
	process := filepath.Join("/proc", strconv.Itoa(id))
	status, err := os.ReadFile(filepath.Join(process, "status"))
	if err != nil || !sameProcessUser(string(status)) {
		return codexContext{}
	}
	command, err := os.ReadFile(filepath.Join(process, "cmdline"))
	if err != nil {
		return codexContext{}
	}
	argv := strings.Split(strings.TrimSuffix(string(command), "\x00"), "\x00")
	thread, resumed, allowReported := codexResumeThread(argv)
	if !resumed {
		return codexContext{}
	}
	var result codexContext
	if thread != "" {
		result = savedCodexContext(thread)
	} else if allowReported && reportedThread != "" {
		result = reportedCodexContext(ctx, reportedThread, shellCWD)
	}
	result.Resumed = true
	return result
}

func savedCodexContext(thread string) codexContext {
	file := openCodexRollout(thread)
	if file == nil {
		return codexContext{}
	}
	defer file.Close()
	return readCodexContext(file, thread)
}

func reportedCodexContext(ctx context.Context, thread, shellCWD string) codexContext {
	if !filepath.IsAbs(shellCWD) {
		return codexContext{}
	}
	result := savedCodexContext(thread)
	if result.CWD == "" {
		return codexContext{}
	}
	savedRoot, err := worktree(ctx, result.CWD)
	if err != nil {
		return codexContext{}
	}
	if result.CWD != shellCWD {
		shellRoot, err := worktree(ctx, shellCWD)
		if err != nil || savedRoot != shellRoot {
			return codexContext{}
		}
	}
	return result
}

func sameProcessUser(status string) bool {
	for line := range strings.SplitSeq(status, "\n") {
		value, ok := strings.CutPrefix(line, "Uid:")
		if ok {
			ids := strings.Fields(value)
			uid := strconv.Itoa(os.Geteuid())
			return len(ids) >= 2 && ids[0] == uid && ids[1] == uid
		}
	}
	return false
}

func codexResumeThread(argv []string) (thread string, resumed, allowReported bool) {
	if len(argv) < 2 || filepath.Base(argv[0]) != "codex" {
		return "", false, false
	}
	var last, override, seenOperand bool
	for args := argv[1:]; len(args) > 0; args = args[1:] {
		arg := args[0]
		if !resumed && arg == "resume" {
			resumed = true
			continue
		}
		option, _, inline := strings.Cut(arg, "=")
		switch option {
		case "--last":
			if !resumed {
				return "", false, false
			}
			last = true
		case "--worktree", "--cloud":
			override = true
		case "--cd", "-C", "--remote":
			override = true
			if !inline && len(args) > 1 {
				args = args[1:]
			}
		case "--sandbox", "-s", "--ask-for-approval", "-a",
			"--config", "-c", "--model", "-m", "--profile", "-p",
			"--enable", "--disable", "--add-dir", "--local-provider", "--remote-auth-token-env", "--env",
			"--image", "-i":
			if !inline && len(args) > 1 {
				args = args[1:]
			}
		case "--no-alt-screen", "--no-daemon", "--all", "--include-non-interactive",
			"--search", "--oss", "--strict-config", "--approve-for-me",
			"--dangerously-bypass-approvals-and-sandbox", "--dangerously-bypass-hook-trust":
		default:
			if strings.HasPrefix(option, "-C") {
				override = true
			} else if !resumed {
				return "", false, false
			} else if !seenOperand {
				if codexThreadID.MatchString(arg) {
					thread = strings.ToLower(arg)
				}
				seenOperand = true
			}
		}
	}
	if !resumed || override {
		return "", resumed, false
	}
	if last {
		thread = ""
	}
	return thread, true, true
}

func readCodexContext(input io.Reader, thread string) codexContext {
	result := codexContext{Thread: thread}
	var initialCWD string
	if !readCodexRollout(input, thread, func(kind string, payload json.RawMessage) {
		if kind != "session_meta" && kind != "turn_context" {
			return
		}
		var record struct{ CWD string }
		if json.Unmarshal(payload, &record) == nil && filepath.IsAbs(record.CWD) {
			if kind == "session_meta" {
				initialCWD = record.CWD
			} else {
				result.CWD = record.CWD
			}
		}
	}) {
		return codexContext{}
	}
	if result.CWD == "" {
		result.CWD = initialCWD
	}
	return result
}

func appendCodexMessageLinks(links []mentionCandidate, payload json.RawMessage) []mentionCandidate {
	var message struct {
		Type    string
		Role    string
		Phase   string
		Content []struct{ Type, Text string }
	}
	if json.Unmarshal(payload, &message) != nil || message.Type != "message" || message.Role != "assistant" {
		return links
	}
	if message.Phase != "" && message.Phase != "commentary" && message.Phase != "final_answer" {
		return links
	}
	for _, content := range message.Content {
		if content.Type != "output_text" {
			continue
		}
		last := 0
		ends := markdownEnds(content.Text)
		for _, indices := range markdownLinkStart.FindAllStringSubmatchIndex(content.Text, -1) {
			if indices[0] < last || indices[2] == indices[3] {
				continue
			}
			if link, consumed := ends.mention(content.Text, indices[1], content.Text[indices[2]:indices[3]]); consumed > 0 {
				links = append(links, link)
				last = indices[1] + consumed
			}
		}
	}
	return links
}
