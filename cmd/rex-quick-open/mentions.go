package main

import (
	"fmt"
	"html"
	"net/url"
	"os"
	"path/filepath"
	"regexp"
	"slices"
	"strconv"
	"strings"
	"unicode/utf8"
)

type fileMention struct {
	Path      string `json:"path"`
	Title     string `json:"title,omitempty"`
	StartLine int    `json:"start_line,omitempty"`
	EndLine   int    `json:"end_line,omitempty"`
	Linked    bool   `json:"linked,omitempty"`
}

type mentionCandidate struct {
	value, title string
	explicit     bool
}

var terminalAnchor = regexp.MustCompile(`(?s)<a href="([^"]*)">(.*?)</a>`)
var terminalTag = regexp.MustCompile(`<[^>]*>`)
var markdownLinkStart = regexp.MustCompile(`\[([^\]\n]*)\]\(`)
var referenceToken = regexp.MustCompile(`\x00([0-9]+)\x00|` + markdownLinkStart.String() + `|` +
	"`([^`\n]+)`|" + `"([^"\n]+)"|'([^'\n]+)'|[^\s\x00` + "`" + `"']+`)
var referenceLine = regexp.MustCompile(`(?i)(?:#L([0-9]+)(?:-L?([0-9]+))?|:([0-9]+)(?:-([0-9]+)|:[0-9]+)?:?)$`)

func linkedFile(root, relative string) (string, error) {
	if gitMetadataPath(relative) {
		return "", fmt.Errorf("cannot preview Git metadata: %s", relative)
	}
	path, err := selectedFile(root, relative)
	if err != nil {
		return "", err
	}
	path, err = resolvePreviewPath(root, path)
	if err != nil {
		return "", err
	}
	if gitMetadataPath(path) {
		return "", fmt.Errorf("cannot preview Git metadata: %s", relative)
	}
	return path, nil
}

func gitMetadataPath(path string) bool {
	return slices.ContainsFunc(strings.Split(filepath.ToSlash(filepath.Clean(path)), "/"), func(component string) bool {
		return strings.EqualFold(component, ".git")
	})
}

func mentionedFiles(root, cwd string, pane, saved []mentionCandidate, files []string) []fileMention {
	inventory := make(map[string]struct{}, len(files))
	for _, name := range files {
		if utf8.ValidString(name) {
			inventory[name] = struct{}{}
		}
	}
	bases := []string{root}
	if cwd != root {
		bases = []string{cwd, root}
	}
	available := make(map[string]bool)
	match := func(value string, link bool) (string, bool) {
		if !utf8.ValidString(value) {
			return "", false
		}
		path := filepath.FromSlash(value)
		absolute := filepath.IsAbs(path)
		for _, base := range bases {
			candidate := path
			if !absolute {
				candidate = filepath.Join(base, path)
			}
			relative, err := filepath.Rel(root, candidate)
			if err == nil && filepath.IsLocal(relative) {
				name := filepath.ToSlash(relative)
				if _, listed := inventory[name]; listed {
					return name, false
				}
				if link {
					exists, checked := available[name]
					if !checked {
						_, err := linkedFile(root, name)
						exists = err == nil
						available[name] = exists
					}
					if exists {
						return name, true
					}
				}
			}
			if absolute {
				break
			}
		}
		return "", false
	}

	host, _ := os.Hostname()
	results := make([]fileMention, 0)
	type location struct {
		path       string
		start, end int
	}
	seen := make(map[location]int)
	// Keep the pane's order. Saved links fill in missing titles and paths.
	for _, candidate := range slices.Backward(slices.Concat(saved, pane)) {
		ref := resolveMention(candidate, host, func(path string) (string, bool) {
			return match(path, candidate.explicit)
		})
		if ref.Path == "" {
			continue
		}
		if title := strings.Join(strings.Fields(candidate.title), " "); title != candidate.value && title != ref.Path && title != filepath.Base(ref.Path) {
			ref.Title = title
		}
		key := location{ref.Path, ref.StartLine, ref.EndLine}
		if index, ok := seen[key]; ok {
			if results[index].Title == "" {
				results[index].Title = ref.Title
			}
			continue
		}
		if !ref.Linked {
			if _, err := selectedFile(root, ref.Path); err != nil {
				continue
			}
		}
		seen[key] = len(results)
		results = append(results, ref)
	}
	return results
}

func terminalMentions(capture string) []mentionCandidate {
	capture = strings.ReplaceAll(capture, "\x00", " ")
	var anchors []mentionCandidate
	var marked strings.Builder
	last := 0
	for _, indices := range terminalAnchor.FindAllStringSubmatchIndex(capture, -1) {
		marked.WriteString(capture[last:indices[0]])
		marked.WriteString("\x00" + strconv.Itoa(len(anchors)) + "\x00")
		anchors = append(anchors, mentionCandidate{
			value:    html.UnescapeString(capture[indices[2]:indices[3]]),
			title:    flatHTML(capture[indices[4]:indices[5]]),
			explicit: true,
		})
		last = indices[1]
	}
	marked.WriteString(capture[last:])
	text := flatHTML(marked.String())
	var candidates []mentionCandidate
	ends := markdownEnds(text)
	remaining := text
	for {
		token := referenceToken.FindStringSubmatchIndex(remaining)
		if token == nil {
			return candidates
		}
		end := token[1]
		switch {
		case token[2] >= 0:
			index, err := strconv.Atoi(remaining[token[2]:token[3]])
			if err == nil && index < len(anchors) {
				candidates = append(candidates, anchors[index])
			}
		case token[4] >= 0:
			if link, consumed := ends.mention(text, len(text)-len(remaining)+end, remaining[token[4]:token[5]]); consumed > 0 {
				candidates = append(candidates, link)
				end += consumed
			}
		default:
			value := remaining[token[0]:token[1]]
			for i := 6; i < len(token); i += 2 {
				if token[i] >= 0 {
					value = remaining[token[i]:token[i+1]]
					break
				}
			}
			candidates = append(candidates, mentionCandidate{value: value})
		}
		remaining = remaining[end:]
	}
}

func flatHTML(value string) string {
	return html.UnescapeString(terminalTag.ReplaceAllString(value, ""))
}

// Match closing delimiters once so malformed links cannot repeatedly scan the same line.
type destinationEnds map[int]int

func markdownEnds(text string) destinationEnds {
	if !strings.Contains(text, "](") {
		return nil
	}
	ends := make(destinationEnds)
	var closes []int
	angleClose := -1
	for i := len(text) - 1; i >= 0; i-- {
		switch text[i] {
		case '\r', '\n', '\x00':
			closes, angleClose = closes[:0], -1
		case '>':
			angleClose = -1
			tail := strings.TrimLeft(text[i+1:], " \t")
			if strings.HasPrefix(tail, ")") {
				angleClose = len(text) - len(tail)
			}
		case ')':
			closes = append(closes, i)
		case '(':
			if i > 0 && text[i-1] == ']' {
				if strings.HasPrefix(strings.TrimLeft(text[i+1:], " \t"), "<") {
					if angleClose >= 0 {
						ends[i+1] = angleClose
					}
				} else if len(closes) > 0 {
					ends[i+1] = closes[len(closes)-1]
				}
			}
			if len(closes) > 0 {
				closes = closes[:len(closes)-1]
			}
		}
	}
	return ends
}

func (ends destinationEnds) mention(text string, start int, title string) (mentionCandidate, int) {
	end := ends[start]
	if end <= start {
		return mentionCandidate{}, 0
	}
	value := strings.Trim(text[start:end], " \t")
	if strings.HasPrefix(value, "<") && strings.HasSuffix(value, ">") {
		value = value[1 : len(value)-1]
	}
	if value == "" {
		return mentionCandidate{}, 0
	}
	return mentionCandidate{value: value, title: title, explicit: true}, end - start + 1
}

func resolveMention(candidate mentionCandidate, host string, match func(string) (string, bool)) fileMention {
	value := candidate.value
	if !candidate.explicit {
		value = strings.TrimSpace(value)
		cleaned := strings.TrimRight(strings.TrimLeft(value, "([{<"), ")]}>;,.!?")
		if value != cleaned && !strings.Contains(value, "://") {
			if path, linked := match(value); path != "" {
				return fileMention{Path: path, Linked: linked}
			}
		}
		value = cleaned
	}
	// Read line markers before decoding. An escaped hash belongs to the filename.
	var fragment []string
	groups := referenceLine.FindStringSubmatch(value)
	if strings.Contains(value, "://") {
		uri, err := url.Parse(value)
		if err != nil || !strings.EqualFold(uri.Scheme, "file") || uri.User != nil || uri.Port() != "" {
			return fileMention{}
		}
		if name := uri.Hostname(); name != "" && !strings.EqualFold(name, "localhost") && !strings.EqualFold(name, host) {
			return fileMention{}
		}
		value = uri.Path
		groups = referenceLine.FindStringSubmatch(uri.EscapedPath())
		// A Windows file URL includes a slash before the drive letter.
		if len(value) >= 3 && value[0] == '/' && filepath.VolumeName(value[1:]) != "" {
			value = value[1:]
		}
		if uri.Fragment != "" {
			suffix := "#" + uri.Fragment
			if line := referenceLine.FindStringSubmatch(suffix); line != nil && line[0] == suffix {
				fragment = line
			}
		}
	} else if candidate.explicit {
		if groups != nil && groups[1] != "" {
			fragment = groups
			value = strings.TrimSuffix(value, groups[0])
		}
		if decoded, err := url.PathUnescape(value); err == nil {
			value = decoded
		}
	}
	if fragment != nil {
		return mentionAtLine(value, fragment, match)
	}
	if path, linked := match(value); path != "" {
		return fileMention{Path: path, Linked: linked}
	}
	if groups == nil {
		return fileMention{}
	}
	return mentionAtLine(strings.TrimSuffix(value, groups[0]), groups, match)
}

func mentionAtLine(value string, groups []string, match func(string) (string, bool)) fileMention {
	first, last := groups[1], groups[2]
	if first == "" {
		first, last = groups[3], groups[4]
	}
	start, err := strconv.Atoi(first)
	if err != nil || start < 1 {
		return fileMention{}
	}
	var end int
	if last != "" {
		end, err = strconv.Atoi(last)
		if err != nil || end < start {
			return fileMention{}
		}
	}
	path, linked := match(value)
	return fileMention{Path: path, StartLine: start, EndLine: end, Linked: linked}
}

func searchMentions(mentions []fileMention, query string, limit, offset int) ([]fileMention, int) {
	results := make([]fileMention, 0, min(limit, len(mentions)))
	match := pathMatcher(query)
	count := 0
	for _, mention := range mentions {
		if _, ok := match(mention.Path); !ok {
			if _, titleMatch := match(mention.Title); !titleMatch || mention.Title == "" {
				continue
			}
		}
		if count >= offset && len(results) < limit {
			results = append(results, mention)
		}
		count++
	}
	return results, count
}
