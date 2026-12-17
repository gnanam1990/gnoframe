package main

import (
	"strings"
	"testing"
	"unicode/utf8"

	"github.com/gnanam1990/gnoframe/internal/conformance"
	"github.com/gnanam1990/gnoframe/internal/fixtures"
	"github.com/gnanam1990/gnoframe/internal/openui"
)

const fixturesDir = "../../testdata/openui-1.0"

// The score Gnoframe claims in its README. A change that loses a case fails
// here.
func TestConformanceScore(t *testing.T) {
	lib, cases, err := fixtures.Load(fixturesDir)
	if err != nil {
		t.Fatal(err)
	}
	s := conformance.Run(cases, lib)
	if s.L1Total != 59 || s.L2Total != 12 {
		t.Fatalf("found %d level-1 and %d level-2 cases, want 59 and 12", s.L1Total, s.L2Total)
	}
	for _, r := range s.Results {
		if !r.Pass() {
			t.Errorf("L%d %s:\n  %s", r.Level, r.ID, strings.Join(r.Diffs, "\n  "))
		}
	}
	if got := s.Line(); got != "Level 1: 59/59, Level 2: 12/12" {
		t.Errorf("score = %q", got)
	}
}

func programs(t *testing.T) (*openui.Library, map[string]string) {
	lib, cases, err := fixtures.Load(fixturesDir)
	if err != nil {
		t.Fatal(err)
	}
	out := map[string]string{}
	for _, c := range cases {
		if text, ok := c.Files["input.oui"]; ok {
			out[c.ID] = text
		} else if ch, ok := c.Files["chunks.json"]; ok {
			v := openui.MustJSON(ch)
			whole := ""
			for _, x := range v.L {
				whole += x.S
			}
			out[c.ID] = whole
		}
	}
	return lib, out
}

// Streaming equals parsing (spec 4): every fixture program, cut at every
// character into two chunks, and fed a character at a time, ends equal to a
// whole parse.
func TestAnySplitEqualsWhole(t *testing.T) {
	lib, inputs := programs(t)
	for id, text := range inputs {
		whole := conformance.Canonical(openui.Parse(text, lib), lib)
		for at := 0; at <= len(text); at++ {
			if at < len(text) && !utf8.RuneStart(text[at]) {
				continue
			}
			s := openui.NewStream()
			s.Push(text[:at], false, lib)
			if got := conformance.Canonical(s.Push(text[at:], true, lib), lib); got != whole {
				t.Errorf("%s cut at %d:\n got  %s\n want %s", id, at, got, whole)
				break
			}
		}
		s := openui.NewStream()
		var last *openui.Parsed
		runes := []rune(text)
		for i, r := range runes {
			last = s.Push(string(r), i+1 == len(runes), lib)
			conformance.Canonical(last, lib) // every frame is drawn
		}
		if last != nil && conformance.Canonical(last, lib) != whole {
			t.Errorf("%s a character at a time differs from a whole parse", id)
		}
	}
}
