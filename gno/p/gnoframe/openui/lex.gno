package openui

import (
	"strconv"
	"strings"
	"unicode/utf16"
	"unicode/utf8"
)

// Tok is a token kind (spec 1.3). Lexing never fails: a character that
// matches no rule is skipped.
type Tok int

const (
	TNewline Tok = iota
	TLParen
	TRParen
	TLBrack
	TRBrack
	TLBrace
	TRBrace
	TComma
	TColon
	TEquals
	TTrue
	TFalse
	TNull
	TEOF
	TStr
	TNum
	TIdent // lowercase or _ identifier: a reference
	TType  // uppercase identifier: a component name, or a reference
	TState // $name, with its $
	TAt    // @name, without its @
	TDot
	TPlus
	TMinus
	TStar
	TSlash
	TPercent
	TEqEq
	TNotEq
	TGt
	TLt
	TGe
	TLe
	TAnd
	TOr
	TNot
	TQuestion
)

// Token is one token and where it starts.
type Token struct {
	T     Tok
	S     string
	N     float64
	Start int
}

func wordStart(c byte) bool {
	return (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || c == '_'
}

func wordByte(c byte) bool { return wordStart(c) || (c >= '0' && c <= '9') }

func isDigit(c byte) bool { return c >= '0' && c <= '9' }

func isValueTok(t Tok) bool {
	switch t {
	case TNum, TStr, TIdent, TType, TRParen, TRBrack, TTrue, TFalse, TNull, TState, TAt:
		return true
	}
	return false
}

// Tokenize lexes src, ending with TEOF.
func Tokenize(src string) []Token {
	b := src
	n := len(b)
	out := []Token{}
	push := func(t Tok, start int) { out = append(out, Token{T: t, Start: start}) }
	i := 0
	for i < n {
		for i < n && (b[i] == ' ' || b[i] == '\t' || b[i] == '\r') {
			i++
		}
		if i >= n {
			break
		}
		start := i
		c := b[i]
		var next byte
		hasNext := i+1 < n
		if hasNext {
			next = b[i+1]
		}
		single := TEOF
		switch c {
		case '\n':
			single = TNewline
		case '(':
			single = TLParen
		case ')':
			single = TRParen
		case '[':
			single = TLBrack
		case ']':
			single = TRBrack
		case '{':
			single = TLBrace
		case '}':
			single = TRBrace
		case ',':
			single = TComma
		case ':':
			single = TColon
		case '.':
			single = TDot
		case '?':
			single = TQuestion
		case '+':
			single = TPlus
		case '*':
			single = TStar
		case '%':
			single = TPercent
		}
		if single != TEOF {
			push(single, start)
			i++
			continue
		}
		eq := hasNext && next == '='
		switch c {
		case '=', '!', '>', '<':
			one, two := TEquals, TEqEq
			switch c {
			case '!':
				one, two = TNot, TNotEq
			case '>':
				one, two = TGt, TGe
			case '<':
				one, two = TLt, TLe
			}
			if eq {
				push(two, start)
				i += 2
			} else {
				push(one, start)
				i++
			}
			continue
		case '&', '|':
			t := TAnd
			if c == '|' {
				t = TOr
			}
			push(t, start)
			if hasNext && next == c {
				i += 2
			} else {
				i++
			}
			continue
		}
		if c == '#' || (c == '/' && hasNext && next == '/') {
			for i < n && b[i] != '\n' {
				i++
			}
			continue
		}
		if c == '/' {
			push(TSlash, start)
			i++
			continue
		}
		if c == '"' {
			i++
			closed := false
			for i < n {
				if b[i] == '\\' {
					i += 2
				} else if b[i] == '"' {
					i++
					closed = true
					break
				} else {
					i++
				}
			}
			if i > n {
				i = n
			}
			out = append(out, Token{T: TStr, S: jsonString(src[start:i], closed), Start: start})
			continue
		}
		if c == '\'' {
			i++
			var text strings.Builder
			run := i
			for i < n {
				if b[i] == '\\' {
					text.WriteString(src[run:i])
					i++
					if i < n {
						r, size := utf8.DecodeRuneInString(src[i:])
						switch r {
						case 'n':
							text.WriteByte('\n')
						case 't':
							text.WriteByte('\t')
						default:
							text.WriteRune(r)
						}
						i += size
					}
					run = i
				} else if b[i] == '\'' {
					text.WriteString(src[run:i])
					i++
					run = i
					break
				} else {
					i++
				}
			}
			end := i
			if end > n {
				end = n
			}
			if run < end {
				text.WriteString(src[run:end])
			}
			out = append(out, Token{T: TStr, S: text.String(), Start: start})
			continue
		}
		if c == '-' {
			afterValue := len(out) > 0 && isValueTok(out[len(out)-1].T)
			if afterValue || !(hasNext && isDigit(next)) {
				push(TMinus, start)
				i++
				continue
			}
		}
		if isDigit(c) || c == '-' {
			if b[i] == '-' {
				i++
			}
			for i < n && isDigit(b[i]) {
				i++
			}
			if i+1 < n && b[i] == '.' && isDigit(b[i+1]) {
				i++
				for i < n && isDigit(b[i]) {
					i++
				}
			}
			if i < n && (b[i] == 'e' || b[i] == 'E') {
				i++
				if i < n && (b[i] == '+' || b[i] == '-') {
					i++
				}
				for i < n && isDigit(b[i]) {
					i++
				}
			}
			out = append(out, Token{T: TNum, N: StringToNumber(src[start:i]), Start: start})
			continue
		}
		if c == '$' && hasNext && wordStart(next) {
			i++
			for i < n && wordByte(b[i]) {
				i++
			}
			out = append(out, Token{T: TState, S: src[start:i], Start: start})
			continue
		}
		if wordStart(c) {
			for i < n && wordByte(b[i]) {
				i++
			}
			w := src[start:i]
			switch {
			case w == "true":
				push(TTrue, start)
			case w == "false":
				push(TFalse, start)
			case w == "null":
				push(TNull, start)
			case c >= 'A' && c <= 'Z':
				out = append(out, Token{T: TType, S: w, Start: start})
			default:
				out = append(out, Token{T: TIdent, S: w, Start: start})
			}
			continue
		}
		if c == '@' && hasNext && wordStart(next) {
			i++
			nameStart := i
			for i < n && wordByte(b[i]) {
				i++
			}
			out = append(out, Token{T: TAt, S: src[nameStart:i], Start: start})
			continue
		}
		// Any other character (an emoji, ';') is skipped, whole.
		_, size := utf8.DecodeRuneInString(src[i:])
		if size < 1 {
			size = 1
		}
		i += size
	}
	out = append(out, Token{T: TEOF, Start: n})
	return out
}

// jsonString is a double-quoted string's text as JSON.parse reads it; when
// JSON refuses it, the text between the quotes as written.
func jsonString(raw string, closed bool) string {
	inner := raw[1:]
	if closed && len(inner) > 0 {
		inner = inner[:len(inner)-1]
	}
	if s, ok := decodeJSONString(inner); ok {
		return s
	}
	s := raw[1:]
	return strings.TrimSuffix(s, `"`)
}

func decodeJSONString(s string) (string, bool) {
	var out strings.Builder
	pending := rune(-1)
	flush := func() {
		if pending >= 0 {
			out.WriteRune(utf8.RuneError)
			pending = -1
		}
	}
	i := 0
	for i < len(s) {
		r, size := utf8.DecodeRuneInString(s[i:])
		i += size
		if r != '\\' {
			if r < 0x20 || r == '"' {
				return "", false
			}
			flush()
			out.WriteRune(r)
			continue
		}
		if i >= len(s) {
			return "", false
		}
		e := s[i]
		i++
		simple := rune(-1)
		switch e {
		case '"':
			simple = '"'
		case '\\':
			simple = '\\'
		case '/':
			simple = '/'
		case 'b':
			simple = '\b'
		case 'f':
			simple = '\f'
		case 'n':
			simple = '\n'
		case 'r':
			simple = '\r'
		case 't':
			simple = '\t'
		case 'u':
		default:
			return "", false
		}
		if simple >= 0 {
			flush()
			out.WriteRune(simple)
			continue
		}
		if i+4 > len(s) {
			return "", false
		}
		u, err := strconv.ParseUint(s[i:i+4], 16, 32)
		if err != nil {
			return "", false
		}
		i += 4
		unit := rune(u)
		switch {
		case pending >= 0 && unit >= 0xDC00 && unit <= 0xDFFF:
			out.WriteRune(utf16.DecodeRune(pending, unit))
			pending = -1
		case unit >= 0xD800 && unit <= 0xDBFF:
			flush()
			pending = unit
		default:
			flush()
			if unit >= 0xDC00 && unit <= 0xDFFF {
				out.WriteRune(utf8.RuneError)
			} else {
				out.WriteRune(unit)
			}
		}
	}
	flush()
	return out.String(), true
}
