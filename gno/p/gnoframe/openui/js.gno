package openui

import (
	"math"
	"strconv"
	"strings"
	"unicode/utf16"
	"unicode/utf8"
)

// The JavaScript rules the language keeps (spec 3.1): ToNumber on strings,
// loose equality, Number::toString, String(), truthiness, Math.round,
// parseFloat and JS whitespace. Clients in other languages must reproduce
// them so every client agrees on every value.

// IsJSSpace is JS WhiteSpace or LineTerminator.
func IsJSSpace(c rune) bool {
	switch c {
	case '\t', '\n', 0x0B, 0x0C, '\r', ' ', 0xA0, 0x1680, 0x2028, 0x2029, 0x202F, 0x205F, 0x3000, 0xFEFF:
		return true
	}
	return c >= 0x2000 && c <= 0x200A
}

// JSTrim is String.prototype.trim.
func JSTrim(s string) string { return strings.TrimFunc(s, IsJSSpace) }

// JSTrimEnd is String.prototype.trimEnd.
func JSTrimEnd(s string) string { return strings.TrimRightFunc(s, IsJSSpace) }

func countDigits(s string, i int) int {
	j := i
	for j < len(s) && s[j] >= '0' && s[j] <= '9' {
		j++
	}
	return j - i
}

// decimalLiteral is StrDecimalLiteral over the whole text.
func decimalLiteral(b string) bool {
	i := 0
	if i < len(b) && (b[i] == '+' || b[i] == '-') {
		i++
	}
	whole := countDigits(b, i)
	i += whole
	fraction := 0
	if i < len(b) && b[i] == '.' {
		i++
		fraction = countDigits(b, i)
		i += fraction
	}
	if whole == 0 && fraction == 0 {
		return false
	}
	if i < len(b) && (b[i] == 'e' || b[i] == 'E') {
		i++
		if i < len(b) && (b[i] == '+' || b[i] == '-') {
			i++
		}
		d := countDigits(b, i)
		if d == 0 {
			return false
		}
		i += d
	}
	return i == len(b)
}

// parseDecimal reads a decimal literal Go can parse ("5." and ".5" included).
func parseDecimal(t string) float64 {
	t = strings.TrimSuffix(t, ".")
	t = strings.Replace(strings.Replace(t, ".e", "e", 1), ".E", "E", 1)
	if t == "" || t == "+" || t == "-" {
		return math.NaN()
	}
	// The text is already a valid literal, so an error is only a range
	// error, and ParseFloat then gives the infinity or zero JS gives.
	f, _ := strconv.ParseFloat(t, 64)
	return f
}

// StringToNumber is ECMA-262 StringToNumber (Number("...")).
func StringToNumber(s string) float64 {
	t := JSTrim(s)
	if t == "" {
		return 0
	}
	switch t {
	case "Infinity", "+Infinity":
		return math.Inf(1)
	case "-Infinity":
		return math.Inf(-1)
	}
	if len(t) > 2 && t[0] == '0' {
		radix := 0
		switch t[1] {
		case 'x', 'X':
			radix = 16
		case 'o', 'O':
			radix = 8
		case 'b', 'B':
			radix = 2
		}
		if radix != 0 {
			n := 0.0
			for i := 2; i < len(t); i++ {
				d := digitValue(t[i])
				if d < 0 || d >= radix {
					return math.NaN()
				}
				n = n*float64(radix) + float64(d)
			}
			return n
		}
	}
	if !decimalLiteral(t) {
		return math.NaN()
	}
	return parseDecimal(t)
}

func digitValue(c byte) int {
	switch {
	case c >= '0' && c <= '9':
		return int(c - '0')
	case c >= 'a' && c <= 'z':
		return int(c-'a') + 10
	case c >= 'A' && c <= 'Z':
		return int(c-'A') + 10
	}
	return -1
}

// ParseFloat is JS parseFloat: the longest decimal prefix, else NaN.
func ParseFloat(s string) float64 {
	t := strings.TrimLeftFunc(s, IsJSSpace)
	if strings.HasPrefix(t, "Infinity") || strings.HasPrefix(t, "+Infinity") {
		return math.Inf(1)
	}
	if strings.HasPrefix(t, "-Infinity") {
		return math.Inf(-1)
	}
	i := 0
	if i < len(t) && (t[i] == '+' || t[i] == '-') {
		i++
	}
	whole := countDigits(t, i)
	i += whole
	end := i
	fraction := 0
	if i < len(t) && t[i] == '.' {
		fraction = countDigits(t, i+1)
		if whole > 0 || fraction > 0 {
			i = i + 1 + fraction
			end = i
		}
	}
	if whole == 0 && fraction == 0 {
		return math.NaN()
	}
	if i < len(t) && (t[i] == 'e' || t[i] == 'E') {
		j := i + 1
		if j < len(t) && (t[j] == '+' || t[j] == '-') {
			j++
		}
		d := countDigits(t, j)
		if d > 0 {
			end = j + d
		}
	}
	return parseDecimal(t[:end])
}

// NumberToString is Number::toString(10).
func NumberToString(x float64) string {
	if math.IsNaN(x) {
		return "NaN"
	}
	if x == 0 {
		return "0"
	}
	if math.IsInf(x, 1) {
		return "Infinity"
	}
	if math.IsInf(x, -1) {
		return "-Infinity"
	}
	sign := ""
	if x < 0 {
		sign = "-"
		x = -x
	}
	// Shortest round-trip digits: "1.2345e+03", "5e-07".
	sci := strconv.FormatFloat(x, 'e', -1, 64)
	at := strings.IndexByte(sci, 'e')
	mantissa, expText := sci[:at], sci[at+1:]
	exponent, _ := strconv.Atoi(expText)
	digits := strings.Replace(mantissa, ".", "", 1)
	k := len(digits)
	n := exponent + 1
	var body string
	switch {
	case k <= n && n <= 21:
		body = digits + strings.Repeat("0", n-k)
	case 0 < n && n <= 21:
		body = digits[:n] + "." + digits[n:]
	case -6 < n && n <= 0:
		body = "0." + strings.Repeat("0", -n) + digits
	default:
		e := n - 1
		es := "+"
		if e < 0 {
			es = "-"
			e = -e
		}
		if k == 1 {
			body = digits + "e" + es + strconv.Itoa(e)
		} else {
			body = digits[:1] + "." + digits[1:] + "e" + es + strconv.Itoa(e)
		}
	}
	return sign + body
}

// ToNumber is the spec's toNumber: strings parse or are 0, true is 1,
// everything else 0. NaN never appears.
func ToNumber(v Value) float64 {
	switch v.K {
	case KNum:
		return v.N
	case KStr:
		n := StringToNumber(v.S)
		if math.IsNaN(n) {
			return 0
		}
		return n
	case KBool:
		if v.B {
			return 1
		}
	}
	return 0
}

// ToString is String(v): a list joins its elements with commas.
func ToString(v Value) string {
	switch v.K {
	case KNull:
		return "null"
	case KBool:
		if v.B {
			return "true"
		}
		return "false"
	case KNum:
		return NumberToString(v.N)
	case KStr:
		return v.S
	case KList:
		parts := make([]string, 0, len(v.L))
		for _, it := range v.L {
			if it.K == KNull {
				parts = append(parts, "")
			} else {
				parts = append(parts, ToString(it))
			}
		}
		return strings.Join(parts, ",")
	}
	return "[object Object]"
}

// Truthy is ToBoolean.
func Truthy(v Value) bool {
	switch v.K {
	case KNull:
		return false
	case KBool:
		return v.B
	case KNum:
		return v.N != 0 && !math.IsNaN(v.N)
	case KStr:
		return v.S != ""
	}
	return true
}

func isPrim(v Value) bool { return v.K == KNum || v.K == KStr }

// LooseEq is IsLooselyEqual (==). Two lists or objects are never equal.
func LooseEq(a, b Value) bool {
	if a.K == KNull && b.K == KNull {
		return true
	}
	if a.K == KNull || b.K == KNull {
		return false
	}
	if a.K == b.K {
		switch a.K {
		case KNum:
			return a.N == b.N
		case KStr:
			return a.S == b.S
		case KBool:
			return a.B == b.B
		}
	}
	if a.K == KNum && b.K == KStr {
		return a.N == StringToNumber(b.S)
	}
	if a.K == KStr && b.K == KNum {
		return b.N == StringToNumber(a.S)
	}
	if a.K == KBool {
		return LooseEq(boolNum(a.B), b)
	}
	if b.K == KBool {
		return LooseEq(a, boolNum(b.B))
	}
	if isPrim(a) && !isPrim(b) {
		return LooseEq(a, Str(ToString(b)))
	}
	if isPrim(b) && !isPrim(a) {
		return LooseEq(Str(ToString(a)), b)
	}
	return false
}

func boolNum(b bool) Value {
	if b {
		return Num(1)
	}
	return Num(0)
}

// JSRound is Math.round: halves toward +infinity.
func JSRound(x float64) float64 {
	if math.IsNaN(x) || math.IsInf(x, 0) || x == 0 {
		return x
	}
	f := math.Floor(x)
	if x-f >= 0.5 {
		return f + 1
	}
	return f
}

// UTF16Len is a string's .length.
func UTF16Len(s string) int {
	n := 0
	for _, r := range s {
		if r >= 0x10000 {
			n += 2
		} else {
			n++
		}
	}
	return n
}

// UTF16At is s[i] on a string: one UTF-16 unit as text.
func UTF16At(s string, i int) (string, bool) {
	units := utf16.Encode([]rune(s))
	if i < 0 || i >= len(units) {
		return "", false
	}
	u := rune(units[i])
	if u >= 0xD800 && u <= 0xDFFF {
		return string(utf8.RuneError), true
	}
	return string(u), true
}
