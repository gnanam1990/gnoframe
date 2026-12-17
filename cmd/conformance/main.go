// Command conformance runs OpenUI's conformance fixtures against Gnoframe's
// openui package (the same code the Gno realm runs) and prints the score:
//
//	go run ./cmd/conformance            # the score and each failing case
//	go run ./cmd/conformance -v         # every case and every difference
//	go run ./cmd/conformance -strict    # exit 1 unless every case passes
package main

import (
	"flag"
	"fmt"
	"os"

	"github.com/gnanam1990/gnoframe/internal/conformance"
	"github.com/gnanam1990/gnoframe/internal/fixtures"
)

func main() {
	dir := flag.String("dir", "testdata/openui-1.0", "the fixtures folder (spec/fixtures/1.0)")
	verbose := flag.Bool("v", false, "print every case and every difference")
	strict := flag.Bool("strict", false, "exit 1 unless every case passes")
	flag.Parse()

	lib, cases, err := fixtures.Load(*dir)
	if err != nil {
		fmt.Fprintln(os.Stderr, "conformance:", err)
		os.Exit(2)
	}
	s := conformance.Run(cases, lib)
	for _, r := range s.Results {
		if r.Pass() && !*verbose {
			continue
		}
		mark := "PASS"
		if !r.Pass() {
			mark = "FAIL"
		}
		fmt.Printf("%s  L%d  %s\n", mark, r.Level, r.ID)
		for _, d := range r.Diffs {
			fmt.Printf("        %s\n", d)
		}
	}
	fmt.Println(s.Line())
	if *strict && (s.L1Pass != s.L1Total || s.L2Pass != s.L2Total) {
		os.Exit(1)
	}
}
