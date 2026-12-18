package openui

import (
	"math"
	"testing"
)

func TestStringToNumberReadsAsJavaScript(t *testing.T) {
	ins := []string{" 12 ", "", "0x1F", "1e3", ".5", "5.", "-Infinity"}
	wants := []float64{12, 0, 31, 1000, 0.5, 5, math.Inf(-1)}
	for i, in := range ins {
		if got := StringToNumber(in); got != wants[i] {
			t.Errorf("StringToNumber(%q) = %v, want %v", in, got, wants[i])
		}
	}
	for _, bad := range []string{"inf", "nan", "12abc", "1e"} {
		if !math.IsNaN(StringToNumber(bad)) {
			t.Errorf("StringToNumber(%q) should be NaN", bad)
		}
	}
	if ParseFloat("12abc") != 12 || ParseFloat("  -3.5e2x") != -350 || !math.IsNaN(ParseFloat("abc")) {
		t.Errorf("ParseFloat does not read a prefix as JavaScript does")
	}
}

func TestNumberToStringWritesAsJavaScript(t *testing.T) {
	tenth, fifth := 0.1, 0.2 // variables: constant 0.1 + 0.2 is exactly 0.3
	ins := []float64{1, tenth + fifth, 1e21, 1e20, 1.5e-7, 0.000001, 123.456, -42}
	wants := []string{"1", "0.30000000000000004", "1e+21", "100000000000000000000", "1.5e-7", "0.000001", "123.456", "-42"}
	for i, in := range ins {
		if got := NumberToString(in); got != wants[i] {
			t.Errorf("NumberToString(%v) = %q, want %q", in, got, wants[i])
		}
	}
}

func TestLooseEqualityAndRounding(t *testing.T) {
	if !LooseEq(Num(5), Str("5")) || !LooseEq(Bool(true), Num(1)) || LooseEq(Null(), Num(0)) {
		t.Errorf("loose equality is wrong for primitives")
	}
	if !LooseEq(List([]Value{Num(1), Num(2)}), Str("1,2")) {
		t.Errorf("a list compares to its string form")
	}
	if JSRound(-2.5) != -2 || JSRound(2.5) != 3 || JSRound(0.49999999999999994) != 0 {
		t.Errorf("JSRound does not round halves up")
	}
}
