// Package fixtures loads OpenUI's conformance fixtures from disk for the
// Go side of Gnoframe (Gno code cannot read files).
package fixtures

import (
	"os"
	"path/filepath"
	"sort"

	"github.com/gnanam1990/gnoframe/internal/conformance"
	"github.com/gnanam1990/gnoframe/internal/openui"
)

// Load reads library.json and every case folder (area/case), sorted by
// path.
func Load(dir string) (*openui.Library, []conformance.Case, error) {
	text, err := os.ReadFile(filepath.Join(dir, "library.json"))
	if err != nil {
		return nil, nil, err
	}
	lib, err := openui.LibraryFromJSON(string(text))
	if err != nil {
		return nil, nil, err
	}
	areas, err := subdirs(dir)
	if err != nil {
		return nil, nil, err
	}
	cases := []conformance.Case{}
	for _, area := range areas {
		names, err := subdirs(filepath.Join(dir, area))
		if err != nil {
			return nil, nil, err
		}
		for _, name := range names {
			c, err := readCase(filepath.Join(dir, area, name), area+"/"+name)
			if err != nil {
				return nil, nil, err
			}
			cases = append(cases, c)
		}
	}
	return lib, cases, nil
}

func subdirs(dir string) ([]string, error) {
	entries, err := os.ReadDir(dir)
	if err != nil {
		return nil, err
	}
	out := []string{}
	for _, e := range entries {
		if e.IsDir() {
			out = append(out, e.Name())
		}
	}
	sort.Strings(out)
	return out, nil
}

func readCase(dir, id string) (conformance.Case, error) {
	entries, err := os.ReadDir(dir)
	if err != nil {
		return conformance.Case{}, err
	}
	files := map[string]string{}
	for _, e := range entries {
		if e.IsDir() {
			continue
		}
		b, err := os.ReadFile(filepath.Join(dir, e.Name()))
		if err != nil {
			return conformance.Case{}, err
		}
		files[e.Name()] = string(b)
	}
	return conformance.Case{ID: id, Files: files}, nil
}
