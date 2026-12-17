package openui

import (
	"math"
	"strings"
	"unicode"
)

// The built-in functions (spec 3.4), except @Each, which the evaluator runs.

// accentBase maps common accented Latin letters to their base letter.
var accentFrom = "àáâãäåāăąçćĉċčďđèéêëēĕėęěĝğġģĥħìíîïĩīĭįıĵķĺļľŀłñńņňòóôõöøōŏőŕŗřśŝşšţťŧùúûüũūŭůűųŵýÿŷźżžß"
var accentTo = "aaaaaaaaacccccddeeeeeeeeegggghhiiiiiiiiijklllllnnnnoooooooooorrrssssttttuuuuuuuuuuwyyyzzzs"

var accentMap = buildAccentMap()

func buildAccentMap() map[rune]rune {
	m := map[rune]rune{}
	to := []rune(accentTo)
	i := 0
	for _, r := range accentFrom {
		if i < len(to) {
			m[r] = to[i]
		}
		i++
	}
	return m
}

// collationKey splits a rune into three levels of the Unicode Collation
// Algorithm, simplified: primary (base letter; punctuation < digits <
// letters), secondary (accent), tertiary (case).
func collationKey(r rune) (int, int, int) {
	lower := unicode.ToLower(r)
	tertiary := 0
	if lower != r {
		tertiary = 1
	}
	base, accented := accentMap[lower]
	secondary := 0
	if accented {
		secondary = 1
	} else {
		base = lower
	}
	switch {
	case unicode.IsLetter(base):
		return 3<<24 | int(base), secondary, tertiary
	case unicode.IsDigit(base):
		return 2<<24 | int(base), secondary, tertiary
	case unicode.IsSpace(base) || unicode.IsPunct(base):
		return 0<<24 | int(base), secondary, tertiary
	}
	return 1<<24 | int(base), secondary, tertiary
}

// Collate compares text the way localeCompare does in the root locale,
// approximately: letters ignore case and accents first, then accents, then
// case (lowercase first).
func Collate(a, b string) int {
	ra, rb := []rune(a), []rune(b)
	for level := 0; level < 3; level++ {
		n := len(ra)
		if len(rb) < n {
			n = len(rb)
		}
		for i := 0; i < n; i++ {
			pa, sa, ta := collationKey(ra[i])
			pb, sb, tb := collationKey(rb[i])
			x, y := pa, pb
			if level == 1 {
				x, y = sa, sb
			} else if level == 2 {
				x, y = ta, tb
			}
			if x < y {
				return -1
			}
			if x > y {
				return 1
			}
		}
		if level == 0 && len(ra) != len(rb) {
			if len(ra) < len(rb) {
				return -1
			}
			return 1
		}
	}
	return 0
}

// field reads a dot path ("customer.name") from a value.
func field(v Value, path string) (Value, bool) {
	if path == "" {
		return Null(), false
	}
	walkAt := v
	for _, part := range strings.Split(path, ".") {
		switch walkAt.K {
		case KMap:
			x, ok := walkAt.M.Get(part)
			if !ok {
				return Null(), false
			}
			walkAt = x
		case KList:
			i, ok := parseIndex(part)
			if !ok || i >= len(walkAt.L) {
				return Null(), false
			}
			walkAt = walkAt.L[i]
		default:
			return Null(), false
		}
	}
	return walkAt, true
}

func elementwise(v Value, f func(float64) float64) Value {
	if v.K == KList {
		out := make([]Value, len(v.L))
		for i, it := range v.L {
			out[i] = elementwise(it, f)
		}
		return List(out)
	}
	return Num(f(ToNumber(v)))
}

func numeric(v Value) bool {
	switch v.K {
	case KNum:
		return true
	case KStr:
		return v.S != "" && !math.IsNaN(StringToNumber(v.S))
	}
	return false
}

// stableSort is a merge sort that keeps equal items in order.
func stableSort(items []Value, cmp func(a, b Value) float64) []Value {
	if len(items) < 2 {
		return items
	}
	mid := len(items) / 2
	left := stableSort(append([]Value{}, items[:mid]...), cmp)
	right := stableSort(append([]Value{}, items[mid:]...), cmp)
	out := make([]Value, 0, len(items))
	i, j := 0, 0
	for i < len(left) && j < len(right) {
		if cmp(left[i], right[j]) > 0 {
			out = append(out, right[j])
			j++
		} else {
			out = append(out, left[i])
			i++
		}
	}
	out = append(out, left[i:]...)
	return append(out, right[j:]...)
}

func textOrEmpty(v Value) string {
	if v.IsNull() {
		return ""
	}
	return ToString(v)
}

// callBuiltin runs built-in name on its named args; ok is false when it is
// not one (or is @Each).
func callBuiltin(name string, args *Map) (Value, bool) {
	arr := args.At("array")
	nums := args.At("numbers")
	switch name {
	case "Count":
		if arr.K == KList {
			return Num(float64(len(arr.L))), true
		}
		return Num(0), true
	case "First":
		if arr.K == KList && len(arr.L) > 0 {
			return arr.L[0], true
		}
		return Null(), true
	case "Last":
		if arr.K == KList && len(arr.L) > 0 {
			return arr.L[len(arr.L)-1], true
		}
		return Null(), true
	case "Sum":
		total := 0.0
		if nums.K == KList {
			for _, it := range nums.L {
				total += ToNumber(it)
			}
		}
		return Num(total), true
	case "Avg":
		if nums.K == KList && len(nums.L) > 0 {
			total := 0.0
			for _, it := range nums.L {
				total += ToNumber(it)
			}
			return Num(total / float64(len(nums.L))), true
		}
		return Num(0), true
	case "Min", "Max":
		if nums.K != KList || len(nums.L) == 0 {
			return Num(0), true
		}
		acc := ToNumber(nums.L[0])
		for _, it := range nums.L {
			y := ToNumber(it)
			switch {
			case math.IsNaN(acc) || math.IsNaN(y):
				acc = math.NaN()
			case name == "Min" && y < acc:
				acc = y
			case name == "Max" && y > acc:
				acc = y
			}
		}
		return Num(acc), true
	case "Sort":
		if arr.K != KList {
			return arr, true
		}
		f := textOrEmpty(args.At("field"))
		desc := false
		if d := args.At("direction"); !d.IsNull() {
			desc = ToString(d) == "desc"
		}
		key := func(v Value) Value {
			if f == "" {
				return v
			}
			x, _ := field(v, f)
			return x
		}
		cmp := func(a, b Value) float64 {
			av, bv := key(a), key(b)
			order := 0.0
			if numeric(av) && numeric(bv) {
				order = ToNumber(av) - ToNumber(bv)
				if math.IsNaN(order) {
					order = 0
				}
			} else {
				order = float64(Collate(textOrEmpty(av), textOrEmpty(bv)))
			}
			if desc {
				return -order
			}
			return order
		}
		return List(stableSort(append([]Value{}, arr.L...), cmp)), true
	case "Filter":
		if arr.K != KList {
			return List(nil), true
		}
		f := textOrEmpty(args.At("field"))
		op := "=="
		if o := args.At("operator"); !o.IsNull() {
			op = ToString(o)
		}
		want := args.At("value")
		out := []Value{}
		for _, item := range arr.L {
			v := item
			if f != "" {
				v, _ = field(item, f)
			}
			keep := false
			switch op {
			case "==":
				keep = LooseEq(v, want)
			case "!=":
				keep = !LooseEq(v, want)
			case ">":
				keep = ToNumber(v) > ToNumber(want)
			case "<":
				keep = ToNumber(v) < ToNumber(want)
			case ">=":
				keep = ToNumber(v) >= ToNumber(want)
			case "<=":
				keep = ToNumber(v) <= ToNumber(want)
			case "contains":
				keep = strings.Contains(textOrEmpty(v), textOrEmpty(want))
			}
			if keep {
				out = append(out, item)
			}
		}
		return List(out), true
	case "Round":
		d := 0.0
		if x := args.At("decimals"); !x.IsNull() {
			d = ToNumber(x)
		}
		factor := math.Pow(10, d)
		return elementwise(args.At("number"), func(n float64) float64 { return JSRound(n*factor) / factor }), true
	case "Abs":
		return elementwise(args.At("number"), math.Abs), true
	case "Floor":
		return elementwise(args.At("number"), math.Floor), true
	case "Ceil":
		return elementwise(args.At("number"), math.Ceil), true
	}
	return Null(), false
}
