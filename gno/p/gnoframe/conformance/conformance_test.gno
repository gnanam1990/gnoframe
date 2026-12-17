package conformance

import (
	"strings"
	"testing"

	"gno.land/p/gnoframe/openui"
)

// The same score as `go run ./cmd/conformance`, worked out inside the Gno VM.
func TestConformanceInGno(t *testing.T) {
	lib, err := openui.LibraryFromJSON(fixtureLibrary)
	if err != nil {
		t.Fatal(err.Error())
	}
	s := Run(fixtureCases, lib)
	for _, r := range s.Results {
		if !r.Pass() {
			t.Error("L" + strings.Repeat("I", r.Level) + " " + r.ID + ":\n  " + strings.Join(r.Diffs, "\n  "))
		}
	}
	if s.Line() != "Level 1: 59/59, Level 2: 12/12" {
		t.Error("score = " + s.Line())
	}
	println(s.Line())
}
