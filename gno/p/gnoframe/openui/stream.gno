package openui

import "strings"

// Streaming (spec 4): a valid render after every chunk. Completed statements
// are parsed once and kept; only the pending tail is parsed again, closed as
// needed.

// Stream is a text arriving a chunk at a time.
type Stream struct {
	buf       string
	cleaned   string // buf prepared: completion is found in this
	doneTo    int    // how far into cleaned is completed
	done      *StatementMap
	doneCount int
}

// NewStream starts an empty stream.
func NewStream() *Stream { return &Stream{done: NewStatementMap()} }

// Push adds chunk; complete once the host has ended the stream.
func (s *Stream) Push(chunk string, complete bool, lib *Library) *Parsed {
	s.buf += chunk
	return s.result(complete, lib)
}

// Text is the whole text so far.
func (s *Stream) Text() string { return s.buf }

func (s *Stream) add(text string) {
	t := JSTrim(text)
	if t == "" {
		return
	}
	for _, st := range Statements(t) {
		s.done.Insert(st)
		s.doneCount++
	}
}

func (s *Stream) refresh() {
	next := Prepare(s.buf)
	end := s.doneTo
	if end > len(s.cleaned) {
		end = len(s.cleaned)
	}
	if !strings.HasPrefix(next, s.cleaned[:end]) {
		s.doneTo = 0
		s.done = NewStatementMap()
		s.doneCount = 0
	}
	s.cleaned = next
}

// scan moves newly completed statements into done and returns where the
// pending one starts.
func (s *Stream) scan() int {
	b := s.cleaned
	depth, ternary := 0, 0
	var inStr byte
	esc := false
	start := s.doneTo
	for i := s.doneTo; i < len(b); i++ {
		c := b[i]
		switch {
		case esc:
			esc = false
		case c == '\\' && inStr != 0:
			esc = true
		case inStr != 0:
			if c == inStr {
				inStr = 0
			}
		case c == '"' || c == '\'':
			inStr = c
		case c == '(' || c == '[' || c == '{':
			depth++
		case c == ')' || c == ']' || c == '}':
			depth--
			if depth < 0 {
				depth = 0
			}
		case c == '?' && depth == 0:
			ternary++
		case c == ':' && depth == 0 && ternary > 0:
			ternary--
		case c == '\n' && depth <= 0 && ternary <= 0:
			peek := i + 1
			for peek < len(b) && (b[peek] == ' ' || b[peek] == '\t' || b[peek] == '\r' || b[peek] == '\n') {
				peek++
			}
			continues := peek < len(b) && (b[peek] == '?' || (b[peek] == ':' && ternary > 0))
			if !continues {
				s.add(b[start:i])
				start = i + 1
				s.doneTo = i + 1
			}
		}
	}
	return start
}

func (s *Stream) result(complete bool, lib *Library) *Parsed {
	s.refresh()
	pendingStart := s.scan()
	if pendingStart > len(s.cleaned) {
		pendingStart = len(s.cleaned)
	}
	pending := JSTrim(s.cleaned[pendingStart:])
	if pending == "" {
		if s.doneCount == 0 {
			return emptyParsed(true)
		}
		return build(s.done.Clone(), false, s.doneCount, lib, nil)
	}
	closed, incomplete := AutoClose(pending)
	list := Statements(closed)
	if len(list) == 0 {
		if s.doneCount == 0 {
			return emptyParsed(incomplete)
		}
		return build(s.done.Clone(), incomplete, s.doneCount, lib, nil)
	}
	all := s.done.Clone()
	pendingIDs := map[string]bool{}
	for _, st := range list {
		// A statement that needed closing never replaces a completed one.
		if s.done.Has(st.ID) && incomplete {
			continue
		}
		pendingIDs[st.ID] = true
		all.Insert(st)
	}
	// A $name ending the text may still be growing ($d of $dishes).
	var partial *partialRef
	if !complete {
		if tail, ok := trailingState(s.buf); ok && strings.HasSuffix(pending, tail) &&
			!mentions(pending[:len(pending)-len(tail)], tail) {
			partial = &partialRef{name: tail, statements: pendingIDs}
		}
	}
	return build(all, incomplete, s.doneCount+len(list), lib, partial)
}

// trailingState finds a $name at the very end.
func trailingState(buf string) (string, bool) {
	i := len(buf)
	for i > 0 && wordByte(buf[i-1]) {
		i--
	}
	if i > 0 && i < len(buf) && buf[i-1] == '$' {
		return buf[i-1:], true
	}
	return "", false
}

// mentions reports name in text not followed by a word character.
func mentions(text, name string) bool {
	from := 0
	for {
		at := strings.Index(text[from:], name)
		if at < 0 {
			return false
		}
		at += from
		end := at + len(name)
		if end >= len(text) || !wordByte(text[end]) {
			return true
		}
		from = at + 1
	}
}
