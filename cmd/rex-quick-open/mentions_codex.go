package main

import (
	"bufio"
	"encoding/json"
	"io"
	"io/fs"
	"os"
	"path/filepath"
	"regexp"
)

var codexThreadID = regexp.MustCompile(`(?i)^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$`)

func codexMentionLinks(thread string) []mentionCandidate {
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
	defer file.Close()
	return readCodexMentionLinks(file, thread)
}

func readCodexMentionLinks(input io.Reader, thread string) []mentionCandidate {
	reader := bufio.NewReader(input)
	var links []mentionCandidate
	var matchesThread bool
	for {
		line, readErr := reader.ReadBytes('\n')
		var record struct {
			Type    string          `json:"type"`
			Payload json.RawMessage `json:"payload"`
		}
		if json.Unmarshal(line, &record) == nil {
			switch record.Type {
			case "session_meta":
				var session struct{ ID string }
				if json.Unmarshal(record.Payload, &session) != nil || session.ID != thread {
					return nil
				}
				matchesThread = true
			case "response_item":
				if matchesThread {
					links = appendCodexMessageLinks(links, record.Payload)
				}
			}
		}
		if readErr != nil {
			return links
		}
	}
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
		for _, indices := range markdownLinkStart.FindAllStringSubmatchIndex(content.Text, -1) {
			if indices[0] < last || indices[2] == indices[3] {
				continue
			}
			if link, consumed := markdownMention(content.Text[indices[1]:], content.Text[indices[2]:indices[3]]); consumed > 0 {
				links = append(links, link)
				last = indices[1] + consumed
			}
		}
	}
	return links
}
