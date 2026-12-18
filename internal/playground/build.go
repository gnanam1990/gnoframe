package playground

import (
	"path/filepath"

	"github.com/gnanam1990/gnoframe/internal/conformance"
	"github.com/gnanam1990/gnoframe/internal/fixtures"
)

// Score is the conformance runner's result, run while the page is built.
type Score struct {
	L1Pass  int    `json:"l1Pass"`
	L1Total int    `json:"l1Total"`
	L2Pass  int    `json:"l2Pass"`
	L2Total int    `json:"l2Total"`
	Line    string `json:"line"`
}

// Data is everything the page shows.
type Data struct {
	Programs []Program `json:"programs"`
	Coverage []Row     `json:"coverage"`
	Score    Score     `json:"score"`
	// Full counts components drawn with no known limit.
	Full int `json:"full"`
}

// FixturesDir is OpenUI's conformance fixtures, relative to the root.
const FixturesDir = "testdata/openui-1.0"

// Build streams the playground's programs and runs the conformance
// fixtures, from the repository at root.
func Build(root string) (*Data, error) {
	demo, err := DemoChunks(filepath.Join(root, RealmDir, "demo.gno"))
	if err != nil {
		return nil, err
	}
	worked, err := workedExample(filepath.Join(root, FixturesDir, "streaming", "001-worked-example", "chunks.json"))
	if err != nil {
		return nil, err
	}
	lib, cases, err := fixtures.Load(filepath.Join(root, FixturesDir))
	if err != nil {
		return nil, err
	}
	s := conformance.Run(cases, lib)
	d := &Data{
		Programs: []Program{
			program("demo", "Demo realm", RealmDir+"/demo.gno", demo),
			program("worked", "Spec streaming example", FixturesDir+"/streaming/001-worked-example", worked),
			program("tour", "Component tour", "internal/playground, one statement per chunk", lines(tourProgram)),
		},
		Coverage: Coverage(),
		Score:    Score{L1Pass: s.L1Pass, L1Total: s.L1Total, L2Pass: s.L2Pass, L2Total: s.L2Total, Line: s.Line()},
	}
	for _, r := range d.Coverage {
		if r.Full {
			d.Full++
		}
	}
	return d, nil
}

func program(id, title, origin string, chunks []string) Program {
	return Program{ID: id, Title: title, Origin: origin, Chunks: chunks, Frames: Stream(chunks)}
}
