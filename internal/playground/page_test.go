package playground

import (
	"math"
	"regexp"
	"strconv"
	"strings"
	"testing"
)

// tokens reads the colour tokens of the light block (":root {") or the
// dark block (inside prefers-color-scheme: dark) of style.css.
func tokens(t *testing.T, dark bool) map[string][3]float64 {
	t.Helper()
	b, err := pageFiles.ReadFile("page/style.css")
	if err != nil {
		t.Fatal(err)
	}
	css := string(b)
	start := strings.Index(css, ":root {")
	if dark {
		start = strings.Index(css, "@media (prefers-color-scheme: dark)")
	}
	if start < 0 {
		t.Fatal("no token block")
	}
	block := css[start:]
	block = block[strings.Index(block, "{")+1:]
	end := regexp.MustCompile(`\n\s*color-scheme:`).FindStringIndex(block)
	if end == nil {
		t.Fatal("token block does not end in color-scheme")
	}
	block = block[:end[0]]
	out := map[string][3]float64{}
	for _, m := range regexp.MustCompile(`--([a-z0-9-]+):\s*#([0-9a-f]{6});`).FindAllStringSubmatch(block, -1) {
		var c [3]float64
		for i := 0; i < 3; i++ {
			v, _ := strconv.ParseUint(m[2][i*2:i*2+2], 16, 8)
			c[i] = float64(v) / 255
		}
		out[m[1]] = c
	}
	return out
}

func luminance(c [3]float64) float64 {
	lin := func(v float64) float64 {
		if v <= 0.03928 {
			return v / 12.92
		}
		return math.Pow((v+0.055)/1.055, 2.4)
	}
	return 0.2126*lin(c[0]) + 0.7152*lin(c[1]) + 0.0722*lin(c[2])
}

func contrast(a, b [3]float64) float64 {
	la, lb := luminance(a), luminance(b)
	if la < lb {
		la, lb = lb, la
	}
	return (la + 0.05) / (lb + 0.05)
}

// WCAG 2.2 AA: 4.5:1 for text, 3:1 for focus rings and UI parts.
func TestTokenContrast(t *testing.T) {
	pairs := []struct {
		fg, bg string
		min    float64
	}{
		{"text", "stone", 4.5}, {"text", "surface", 4.5}, {"text", "surface-2", 4.5}, {"text", "code-bg", 4.5},
		{"muted", "stone", 4.5}, {"muted", "surface", 4.5}, {"muted", "surface-2", 4.5},
		{"on-ink", "ink", 4.5}, {"on-ink-muted", "ink", 4.5}, {"on-ink-muted", "ink-2", 4.5}, {"on-ink", "mark-bg", 4.5},
		{"accent-ink", "accent", 4.5},
		{"limited", "limited-bg", 4.5},
		{"alert-note", "stone", 4.5}, {"alert-tip", "stone", 4.5}, {"alert-warn", "stone", 4.5}, {"alert-caution", "stone", 4.5},
		{"accent", "stone", 3}, {"accent", "surface", 3}, {"accent-on-ink", "ink", 3}, {"accent-on-ink", "ink-2", 3},
	}
	for _, dark := range []bool{false, true} {
		tok := tokens(t, dark)
		for _, p := range pairs {
			fg, ok1 := tok[p.fg]
			bg, ok2 := tok[p.bg]
			if !ok1 || !ok2 {
				t.Fatalf("dark=%v: missing token %s or %s", dark, p.fg, p.bg)
			}
			if c := contrast(fg, bg); c < p.min {
				t.Errorf("dark=%v: %s on %s is %.2f:1, want %.1f:1", dark, p.fg, p.bg, c, p.min)
			}
		}
	}
}

// Components use tokens only: no hex colour outside the two token blocks.
func TestNoRawColoursOutsideTokens(t *testing.T) {
	b, _ := pageFiles.ReadFile("page/style.css")
	css := string(b)
	end := strings.Index(css, "* { box-sizing")
	if end < 0 {
		t.Fatal("no rules after the tokens")
	}
	if hex := regexp.MustCompile(`#[0-9a-fA-F]{3,6}\b`).FindString(css[end:]); hex != "" {
		t.Errorf("raw colour %s outside the token blocks", hex)
	}
	for _, f := range []string{"page/index.html", "page/app.js"} {
		src, _ := pageFiles.ReadFile(f)
		if regexp.MustCompile(`(?i)(color|background)\s*:\s*#`).Match(src) {
			t.Errorf("%s sets a raw colour", f)
		}
	}
}
