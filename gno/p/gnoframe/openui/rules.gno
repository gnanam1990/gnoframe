package openui

import (
	"math"
	"regexp"
	"strings"
)

// An input's validation rules (spec 5.4): { required: true, email: true,
// maxLength: 80 }.

var emailRe = regexp.MustCompile(`^[^\s@]+@[^\s@]+\.[^\s@]+$`)

// Rule is one rule and its argument (nil for a plain true).
type Rule struct {
	Kind string
	Arg  *Value
}

// ParseRules reads the rules in a rules object, in order; false or null
// ones are skipped.
func ParseRules(rules Value) []Rule {
	out := []Rule{}
	if rules.K != KMap {
		return out
	}
	for _, k := range rules.M.Keys() {
		v := rules.M.At(k)
		if v.IsNull() || (v.K == KBool && !v.B) {
			continue
		}
		r := Rule{Kind: k}
		if !(v.K == KBool && v.B) {
			vv := v
			r.Arg = &vv
		}
		out = append(out, r)
	}
	return out
}

func emptyValue(v Value) bool {
	switch v.K {
	case KNull:
		return true
	case KStr:
		return v.S == ""
	case KList:
		return len(v.L) == 0
	case KMap:
		if inner, ok := v.M.Get("value"); ok {
			return emptyValue(inner)
		}
		return v.M.Len() == 0
	}
	return false
}

func numberOf(v Value) float64 {
	if v.K == KNum {
		return v.N
	}
	return ParseFloat(ToString(v))
}

// validURL is a WHATWG-style check, simplified: a scheme, a colon, and for
// the web schemes "//" and a host.
func validURL(s string) bool {
	s = JSTrim(s)
	colon := strings.IndexByte(s, ':')
	if colon <= 0 {
		return false
	}
	scheme := strings.ToLower(s[:colon])
	for i := 0; i < len(scheme); i++ {
		c := scheme[i]
		ok := (c >= 'a' && c <= 'z') || (i > 0 && ((c >= '0' && c <= '9') || c == '+' || c == '-' || c == '.'))
		if !ok {
			return false
		}
	}
	rest := s[colon+1:]
	switch scheme {
	case "http", "https", "ftp", "ws", "wss":
		rest = strings.TrimLeft(rest, "/\\")
		host := rest
		if i := strings.IndexAny(host, "/?#\\"); i >= 0 {
			host = host[:i]
		}
		if at := strings.LastIndexByte(host, '@'); at >= 0 {
			host = host[at+1:]
		}
		if host == "" || strings.ContainsAny(host, " <>^|%") {
			return false
		}
	}
	return !strings.ContainsAny(s, " \t\n")
}

func lessOrNaN(a, b float64) bool    { return math.IsNaN(a) || math.IsNaN(b) || a < b }
func greaterOrNaN(a, b float64) bool { return math.IsNaN(a) || math.IsNaN(b) || a > b }

// CheckRules returns the first failing rule's message, or "" when value
// passes.
func CheckRules(value Value, rules []Rule) string {
	for _, rule := range rules {
		arg := math.NaN()
		if rule.Arg != nil {
			arg = ToNumber(*rule.Arg)
		}
		msg := ""
		if rule.Kind == "required" {
			if emptyValue(value) {
				msg = "This field is required"
			} else if value.K == KMap && value.M.Len() > 0 {
				allBool, anyTrue := true, false
				for _, k := range value.M.Keys() {
					x := value.M.At(k)
					if x.K != KBool {
						allBool = false
					} else if x.B {
						anyTrue = true
					}
				}
				if allBool && !anyTrue {
					msg = "At least one option is required"
				}
			}
		} else if emptyValue(value) {
			msg = ""
		} else {
			switch rule.Kind {
			case "email":
				if value.K != KStr || !emailRe.MatchString(value.S) {
					msg = "Please enter a valid email"
				}
			case "url":
				if value.K != KStr || !validURL(value.S) {
					msg = "Please enter a valid URL"
				}
			case "numeric":
				ok := (value.K == KNum && !math.IsNaN(value.N)) ||
					(value.K == KStr && !math.IsNaN(ParseFloat(value.S)) && JSTrim(value.S) != "")
				if !ok {
					msg = "Must be a number"
				}
			case "min", "max":
				n := numberOf(value)
				if !math.IsNaN(n) {
					if rule.Kind == "min" && lessOrNaN(n, arg) {
						msg = "Must be at least " + NumberToString(arg)
					} else if rule.Kind == "max" && greaterOrNaN(n, arg) {
						msg = "Must be no more than " + NumberToString(arg)
					}
				}
			case "minLength", "maxLength":
				if value.K == KStr {
					n := float64(UTF16Len(value.S))
					if rule.Kind == "minLength" && lessOrNaN(n, arg) {
						msg = "Must be at least " + NumberToString(arg) + " characters"
					} else if rule.Kind == "maxLength" && greaterOrNaN(n, arg) {
						msg = "Must be no more than " + NumberToString(arg) + " characters"
					}
				}
			case "pattern":
				if value.K == KStr && rule.Arg != nil && rule.Arg.K == KStr {
					if re, err := regexp.Compile(rule.Arg.S); err == nil && !re.MatchString(value.S) {
						msg = "Invalid format"
					}
				}
			}
		}
		if msg != "" {
			return msg
		}
	}
	return ""
}
