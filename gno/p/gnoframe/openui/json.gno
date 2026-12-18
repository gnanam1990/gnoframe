package openui

import (
	"errors"
	"math"
	"strconv"
	"strings"
	"unicode/utf16"
	"unicode/utf8"
)

// ParseJSON reads JSON text into a Value, keeping object keys in the order
// written (a component's props are positional in key order).
func ParseJSON(text string) (Value, error) {
	p := &jsonParser{s: text}
	p.space()
	v, err := p.value(0)
	if err != nil {
		return Null(), err
	}
	p.space()
	if p.i != len(p.s) {
		return Null(), errors.New("json: trailing text at " + strconv.Itoa(p.i))
	}
	return v, nil
}

// MustJSON reads JSON text and panics on bad input (for built-in data).
func MustJSON(text string) Value {
	v, err := ParseJSON(text)
	if err != nil {
		panic(err.Error())
	}
	return v
}

const maxJSONDepth = 256

type jsonParser struct {
	s string
	i int
}

func (p *jsonParser) space() {
	for p.i < len(p.s) {
		switch p.s[p.i] {
		case ' ', '\t', '\n', '\r':
			p.i++
		default:
			return
		}
	}
}

func (p *jsonParser) fail(what string) error {
	return errors.New("json: " + what + " at " + strconv.Itoa(p.i))
}

func (p *jsonParser) value(depth int) (Value, error) {
	if depth > maxJSONDepth {
		return Null(), p.fail("nested too deeply")
	}
	if p.i >= len(p.s) {
		return Null(), p.fail("unexpected end")
	}
	switch c := p.s[p.i]; {
	case c == '{':
		p.i++
		m := NewMap()
		p.space()
		if p.i < len(p.s) && p.s[p.i] == '}' {
			p.i++
			return MapValue(m), nil
		}
		for {
			p.space()
			if p.i >= len(p.s) || p.s[p.i] != '"' {
				return Null(), p.fail("expected a key")
			}
			k, err := p.str()
			if err != nil {
				return Null(), err
			}
			p.space()
			if p.i >= len(p.s) || p.s[p.i] != ':' {
				return Null(), p.fail("expected ':'")
			}
			p.i++
			p.space()
			v, err := p.value(depth + 1)
			if err != nil {
				return Null(), err
			}
			m.Set(k, v)
			p.space()
			if p.i < len(p.s) && p.s[p.i] == ',' {
				p.i++
				continue
			}
			if p.i < len(p.s) && p.s[p.i] == '}' {
				p.i++
				return MapValue(m), nil
			}
			return Null(), p.fail("expected ',' or '}'")
		}
	case c == '[':
		p.i++
		items := []Value{}
		p.space()
		if p.i < len(p.s) && p.s[p.i] == ']' {
			p.i++
			return List(items), nil
		}
		for {
			p.space()
			v, err := p.value(depth + 1)
			if err != nil {
				return Null(), err
			}
			items = append(items, v)
			p.space()
			if p.i < len(p.s) && p.s[p.i] == ',' {
				p.i++
				continue
			}
			if p.i < len(p.s) && p.s[p.i] == ']' {
				p.i++
				return List(items), nil
			}
			return Null(), p.fail("expected ',' or ']'")
		}
	case c == '"':
		s, err := p.str()
		if err != nil {
			return Null(), err
		}
		return Str(s), nil
	case c == 't' && strings.HasPrefix(p.s[p.i:], "true"):
		p.i += 4
		return Bool(true), nil
	case c == 'f' && strings.HasPrefix(p.s[p.i:], "false"):
		p.i += 5
		return Bool(false), nil
	case c == 'n' && strings.HasPrefix(p.s[p.i:], "null"):
		p.i += 4
		return Null(), nil
	case c == '-' || (c >= '0' && c <= '9'):
		start := p.i
		p.i++
		for p.i < len(p.s) && strings.IndexByte("0123456789.eE+-", p.s[p.i]) >= 0 {
			p.i++
		}
		f, err := strconv.ParseFloat(p.s[start:p.i], 64)
		if err != nil && !math.IsInf(f, 0) {
			return Null(), p.fail("bad number")
		}
		return Num(f), nil
	}
	return Null(), p.fail("unexpected character")
}

func (p *jsonParser) str() (string, error) {
	p.i++ // the opening quote
	var b strings.Builder
	for p.i < len(p.s) {
		c := p.s[p.i]
		if c == '"' {
			p.i++
			return b.String(), nil
		}
		if c != '\\' {
			b.WriteByte(c)
			p.i++
			continue
		}
		p.i++
		if p.i >= len(p.s) {
			break
		}
		e := p.s[p.i]
		p.i++
		switch e {
		case '"', '\\', '/':
			b.WriteByte(e)
		case 'b':
			b.WriteByte('\b')
		case 'f':
			b.WriteByte('\f')
		case 'n':
			b.WriteByte('\n')
		case 'r':
			b.WriteByte('\r')
		case 't':
			b.WriteByte('\t')
		case 'u':
			r, ok := p.hex4()
			if !ok {
				return "", p.fail("bad \\u escape")
			}
			if utf16.IsSurrogate(r) && strings.HasPrefix(p.s[p.i:], "\\u") {
				save := p.i
				p.i += 2
				r2, ok2 := p.hex4()
				if ok2 {
					if d := utf16.DecodeRune(r, r2); d != utf8.RuneError {
						b.WriteRune(d)
						continue
					}
				}
				p.i = save
			}
			b.WriteRune(r)
		default:
			return "", p.fail("bad escape")
		}
	}
	return "", p.fail("unterminated string")
}

func (p *jsonParser) hex4() (rune, bool) {
	if p.i+4 > len(p.s) {
		return 0, false
	}
	n, err := strconv.ParseUint(p.s[p.i:p.i+4], 16, 32)
	if err != nil {
		return 0, false
	}
	p.i += 4
	return rune(n), true
}

// ToJSON writes a value as JSON.stringify does: NaN and infinities are null,
// a component is its type and props, an unevaluated expression is null.
func ToJSON(v Value) string {
	var b strings.Builder
	writeJSON(&b, v)
	return b.String()
}

func writeJSON(b *strings.Builder, v Value) {
	switch v.K {
	case KNull, KExpr:
		b.WriteString("null")
	case KBool:
		if v.B {
			b.WriteString("true")
		} else {
			b.WriteString("false")
		}
	case KNum:
		if math.IsNaN(v.N) || math.IsInf(v.N, 0) {
			b.WriteString("null")
		} else {
			b.WriteString(NumberToString(v.N))
		}
	case KStr:
		b.WriteString(QuoteJSON(v.S))
	case KList:
		b.WriteByte('[')
		for i, it := range v.L {
			if i > 0 {
				b.WriteByte(',')
			}
			writeJSON(b, it)
		}
		b.WriteByte(']')
	case KMap:
		writeMap(b, v.M)
	case KElem:
		b.WriteString(`{"type":`)
		b.WriteString(QuoteJSON(v.E.Name))
		b.WriteString(`,"props":`)
		writeMap(b, v.E.Props)
		b.WriteByte('}')
	case KPlan:
		b.WriteString(`{"steps":`)
		b.WriteString(strconv.Itoa(len(v.P.Steps)))
		b.WriteByte('}')
	case KBind:
		b.WriteString(`{"$binding":`)
		b.WriteString(QuoteJSON(v.S))
		b.WriteByte('}')
	}
}

func writeMap(b *strings.Builder, m *Map) {
	b.WriteByte('{')
	for i, k := range m.Keys() {
		if i > 0 {
			b.WriteByte(',')
		}
		b.WriteString(QuoteJSON(k))
		b.WriteByte(':')
		writeJSON(b, m.At(k))
	}
	b.WriteByte('}')
}

// QuoteJSON writes a string as a JSON string literal.
func QuoteJSON(s string) string {
	var b strings.Builder
	b.WriteByte('"')
	for _, r := range s {
		switch r {
		case '"':
			b.WriteString(`\"`)
		case '\\':
			b.WriteString(`\\`)
		case '\n':
			b.WriteString(`\n`)
		case '\r':
			b.WriteString(`\r`)
		case '\t':
			b.WriteString(`\t`)
		case '\b':
			b.WriteString(`\b`)
		case '\f':
			b.WriteString(`\f`)
		default:
			if r < 0x20 {
				h := strconv.FormatInt(int64(r), 16)
				b.WriteString(`\u` + strings.Repeat("0", 4-len(h)) + h)
			} else {
				b.WriteRune(r)
			}
		}
	}
	b.WriteByte('"')
	return b.String()
}
