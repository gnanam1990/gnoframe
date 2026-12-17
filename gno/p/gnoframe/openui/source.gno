package openui

import (
	"strings"
	"unicode"
	"unicode/utf8"
)

// Preparing source text (spec 1.2): the program out of markdown fences,
// comments stripped, trimmed; and closing what a streaming text left open
// (spec 4, rule 2). Hand-written scanners stand in for the regular
// expressions of the Rust original.

func isRegexSpace(r rune) bool { return unicode.IsSpace(r) }

func skipSpace(s string, i int) int {
	for i < len(s) {
		r, size := utf8.DecodeRuneInString(s[i:])
		if !isRegexSpace(r) {
			break
		}
		i += size
	}
	return i
}

// StartsStatement reports text that starts a statement: "name =" or
// "$name =" (not "==").
func StartsStatement(text string) bool {
	i := skipSpace(text, 0)
	if i < len(text) && text[i] == '$' {
		i++
	}
	if i >= len(text) || !wordStart(text[i]) {
		return false
	}
	for i < len(text) && wordByte(text[i]) {
		i++
	}
	i = skipSpace(text, i)
	if i >= len(text) || text[i] != '=' {
		return false
	}
	return !(i+1 < len(text) && text[i+1] == '=')
}

// fenceLine matches a line that starts with ``` and returns its tag and the
// rest of the line.
func fenceLine(line string) (string, string, bool) {
	i := 0
	for i < len(line) && (line[i] == ' ' || line[i] == '\t') {
		i++
	}
	if !strings.HasPrefix(line[i:], "```") {
		return "", "", false
	}
	i += 3
	for i < len(line) && (line[i] == ' ' || line[i] == '\t') {
		i++
	}
	tagStart := i
	for i < len(line) && (wordByte(line[i]) || line[i] == '.' || line[i] == '+' || line[i] == '-') {
		i++
	}
	tag := line[tagStart:i]
	for i < len(line) && (line[i] == ' ' || line[i] == '\t') {
		i++
	}
	rest := line[i:]
	rest = strings.TrimSuffix(rest, "\r")
	rest = strings.TrimRight(rest, " \t")
	return tag, rest, true
}

// openerCode is code on a fence opener's line.
func openerCode(tag, rest string) (string, bool) {
	if StartsStatement(rest) {
		return rest, true
	}
	if tag != "" && strings.HasPrefix(rest, "=") && !strings.HasPrefix(rest, "==") {
		return tag + " " + rest, true
	}
	return "", false
}

type fenceScan struct {
	open  bool
	depth int
}

// scanCode follows a line of code's effect on an open "..." string and the
// bracket depth.
func scanCode(line string, st *fenceScan) {
	for i := 0; i < len(line); i++ {
		c := line[i]
		if st.open {
			if c == '\\' {
				i++
			} else if c == '"' {
				st.open = false
			}
		} else if c == '"' {
			st.open = true
		} else if c == '(' || c == '[' || c == '{' {
			st.depth++
		} else if (c == ')' || c == ']' || c == '}') && st.depth > 0 {
			st.depth--
		}
	}
}

// stripLeadingComments removes leading comment lines.
func stripLeadingComments(block string) string {
	for {
		i := skipSpace(block, 0)
		if !(strings.HasPrefix(block[i:], "//") || strings.HasPrefix(block[i:], "#")) {
			return block
		}
		nl := strings.IndexByte(block[i:], '\n')
		if nl < 0 {
			return block
		}
		block = block[i+nl+1:]
	}
}

func startsProgram(block string) bool { return StartsStatement(stripLeadingComments(block)) }

// StripFences takes the program out of markdown code fences, or returns the
// input when no fence holds one.
func StripFences(input string) string {
	if !strings.Contains(input, "```") {
		return input
	}
	blocks := []string{}
	outside := []string{}
	var body []string
	inBody := false
	script := false
	st := &fenceScan{}
	for _, line := range strings.Split(input, "\n") {
		tag, rest, isFence := "", "", false
		if !st.open {
			tag, rest, isFence = fenceLine(line)
		}
		if !isFence {
			if script {
				continue
			}
			if inBody {
				body = append(body, line)
			} else {
				outside = append(outside, line)
			}
			if st.open || st.depth > 0 || inBody || StartsStatement(line) {
				scanCode(line, st)
			}
			continue
		}
		st.depth = 0
		if inBody {
			if !script {
				blocks = append(blocks, strings.Join(body, "\n"))
			}
			body = nil
			inBody = false
			script = false
			continue
		}
		if strings.Contains(rest, "```") {
			continue
		}
		script = strings.EqualFold(tag, "openui-js")
		body = []string{}
		inBody = true
		if code, ok := openerCode(tag, rest); ok {
			body = append(body, code)
		}
	}
	if inBody && !script {
		blocks = append(blocks, strings.Join(body, "\n"))
	}
	for _, b := range blocks {
		if startsProgram(b) {
			return strings.Join(blocks, "\n")
		}
	}
	unfenced := false
	for _, l := range outside {
		if StartsStatement(l) {
			unfenced = true
			break
		}
	}
	allEmpty := true
	for _, b := range blocks {
		if JSTrim(b) != "" {
			allEmpty = false
			break
		}
	}
	if unfenced || allEmpty {
		return strings.Join(outside, "\n")
	}
	return strings.Join(blocks, "\n")
}

// StripComments removes // and # comments outside strings (which may span
// lines).
func StripComments(input string) string {
	var inStr byte
	lines := strings.Split(input, "\n")
	for li, line := range lines {
		i := 0
		cut := -1
		for i < len(line) {
			c := line[i]
			if inStr != 0 {
				if c == '\\' && i+1 < len(line) {
					i += 2
					continue
				}
				if c == inStr {
					inStr = 0
				}
				i++
				continue
			}
			if c == '"' || c == '\'' {
				inStr = c
			} else if (c == '/' && i+1 < len(line) && line[i+1] == '/') || c == '#' {
				cut = i
				break
			}
			i++
		}
		if cut >= 0 {
			lines[li] = JSTrimEnd(line[:cut])
		}
	}
	return strings.Join(lines, "\n")
}

// Prepare removes fences, comments and surrounding whitespace.
func Prepare(input string) string {
	return JSTrim(StripComments(StripFences(JSTrim(input))))
}

// AutoClose closes an open string and open brackets; it reports whether
// anything was open.
func AutoClose(input string) (string, bool) {
	stack := []byte{}
	var inStr byte
	esc := false
	for i := 0; i < len(input); i++ {
		c := input[i]
		if esc {
			esc = false
			continue
		}
		if c == '\\' && inStr != 0 {
			esc = true
			continue
		}
		if inStr != 0 {
			if c == inStr {
				inStr = 0
			}
			continue
		}
		top := byte(0)
		if len(stack) > 0 {
			top = stack[len(stack)-1]
		}
		switch {
		case c == '"' || c == '\'':
			inStr = c
		case c == '(' || c == '[' || c == '{':
			stack = append(stack, c)
		case c == ')' && top == '(', c == ']' && top == '[', c == '}' && top == '{':
			stack = stack[:len(stack)-1]
		}
	}
	if inStr == 0 && len(stack) == 0 {
		return input, false
	}
	var b strings.Builder
	b.WriteString(input)
	if inStr != 0 {
		if esc {
			b.WriteByte('\\')
		}
		b.WriteByte(inStr)
	}
	for i := len(stack) - 1; i >= 0; i-- {
		switch stack[i] {
		case '(':
			b.WriteByte(')')
		case '[':
			b.WriteByte(']')
		default:
			b.WriteByte('}')
		}
	}
	return b.String(), true
}
