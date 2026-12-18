package playground

import (
	"encoding/json"
	"os"
	"path/filepath"
	"regexp"
	"strings"
	"sync"
	"testing"

	"github.com/gnanam1990/gnoframe/internal/gnomd"
)

const root = "../.."

var (
	built    *Data
	buildErr error
	once     sync.Once
)

// build builds the page data once for all tests (it runs every fixture).
func build(t *testing.T) *Data {
	t.Helper()
	once.Do(func() { built, buildErr = Build(root) })
	if buildErr != nil {
		t.Fatal(buildErr)
	}
	return built
}

func TestDemoChunksAreTheRealms(t *testing.T) {
	chunks, err := DemoChunks(filepath.Join(root, RealmDir, "demo.gno"))
	if err != nil {
		t.Fatal(err)
	}
	src, err := os.ReadFile(filepath.Join(root, RealmDir, "demo.gno"))
	if err != nil {
		t.Fatal(err)
	}
	// Every string literal in demoChunks, read a second, cruder way.
	lits := regexp.MustCompile(`(?m)^\t"(.*)",$`).FindAllStringSubmatch(string(src), -1)
	if len(chunks) != len(lits) || len(chunks) < 2 {
		t.Fatalf("read %d chunks, the file has %d", len(chunks), len(lits))
	}
	if !strings.HasPrefix(chunks[0], "root = Stack(") {
		t.Errorf("first chunk %q", chunks[0])
	}
}

func TestDemoChunksRejectsAFileWithoutThem(t *testing.T) {
	path := filepath.Join(t.TempDir(), "demo.gno")
	if err := os.WriteFile(path, []byte("package frame\n\nvar other = []string{\"x\"}\n"), 0o644); err != nil {
		t.Fatal(err)
	}
	if _, err := DemoChunks(path); err == nil {
		t.Fatal("want an error")
	}
}

func TestOneFramePerChunk(t *testing.T) {
	for _, p := range build(t).Programs {
		if len(p.Frames) != len(p.Chunks) {
			t.Errorf("%s: %d frames for %d chunks", p.ID, len(p.Frames), len(p.Chunks))
		}
		total := 0
		for i, f := range p.Frames {
			if f.Height != i+1 || f.Bytes != len(p.Chunks[i]) || f.Start != total {
				t.Errorf("%s frame %d: %+v", p.ID, i, f)
			}
			total += f.Bytes
			if f.Ended != (i == len(p.Frames)-1) {
				t.Errorf("%s frame %d: ended %v", p.ID, i, f.Ended)
			}
		}
	}
}

func TestStreamingFramesSayTheyAreStreaming(t *testing.T) {
	demo := build(t).Programs[0]
	first := demo.Frames[0].Views[0].Markdown
	if !strings.Contains(first, "> [!NOTE]\n> Streaming: 1 chunk(s), ") {
		t.Errorf("first frame:\n%s", first)
	}
	last := demo.Frames[len(demo.Frames)-1].Views[0].Markdown
	if strings.Contains(last, "Streaming:") {
		t.Errorf("last frame still streaming:\n%s", last)
	}
}

// The testdata files are the realm's Render, queried from a local gnodev
// (gno commit b7190c08ceaa) through vm/qrender: "", "?tab=1" and "?tab=2".
func TestLastFrameIsTheRealmsPage(t *testing.T) {
	demo := build(t).Programs[0]
	last := demo.Frames[len(demo.Frames)-1]
	files := map[string]string{"": "gnodev-render.md", "?tab=1": "gnodev-render-tab1.md", "?tab=2": "gnodev-render-tab2.md"}
	if len(last.Views) != len(files) {
		t.Fatalf("%d views, want %d", len(last.Views), len(files))
	}
	for _, v := range last.Views {
		want, err := os.ReadFile(filepath.Join("testdata", files[v.Path]))
		if err != nil {
			t.Fatal(err)
		}
		if v.Markdown != string(want) {
			t.Errorf("Render(%q) differs from gnodev:\n--- playground\n%s\n--- gnodev\n%s", v.Path, v.Markdown, want)
		}
	}
}

// Render mirrors the realm's Render: the realm must still use the same
// strings, or the mirror is stale.
func TestRenderMirrorsTheRealmSource(t *testing.T) {
	src, err := os.ReadFile(filepath.Join(root, RealmDir, "frame.gno"))
	if err != nil {
		t.Fatal(err)
	}
	for _, s := range []string{
		`out := "# Gnoframe\n\n"`,
		`out += "> [!NOTE]\n> Streaming: " + strconv.Itoa(len(chunks)) + " chunk(s), " +`,
		`strconv.Itoa(size) + " bytes so far.\n\n"`,
		`out += gnomd.Render(tree, gnomd.Options{Runtime: rt, Exec: true, Query: query}) + "\n\n"`,
		`out += "*No program yet.*\n\n"`,
		`out += problems(rt)`,
		`out += "---\n\n[Source](:source) · To see your own state after a click, open ` + "`:u/<your address>`" + `.\n"`,
		`out := "> [!WARNING]\n> " + strconv.Itoa(len(list)) + " problem(s) in the program:\n"`,
		`out += "> - ` + "`\" + p.Code + \"` " + `" + gnomd.Escape(p.Message) + "\n"`,
		`p = s.Push(c, ended && i == len(chunks)-1, lib)`,
		`rt.SetProgram(p, !ended)`,
	} {
		if !strings.Contains(string(src), s) {
			t.Errorf("frame.gno no longer has %s", s)
		}
	}
}

func TestEmptyProgramSaysSo(t *testing.T) {
	md, _ := Render(nil, false, map[string]string{})
	if !strings.Contains(md, "*No program yet.*") {
		t.Errorf("empty page:\n%s", md)
	}
}

func TestProblemsAreListed(t *testing.T) {
	md, _ := Render([]string{"root = Stack([Nope(\"x\")])\n"}, true, map[string]string{})
	if !strings.Contains(md, "> [!WARNING]\n> 1 problem(s) in the program:") {
		t.Errorf("no problem list:\n%s", md)
	}
}

func TestCoverageListsTheWholeLibrary(t *testing.T) {
	rows := Coverage()
	names := gnomd.Library().ComponentNames()
	if len(rows) != len(names) {
		t.Fatalf("%d rows for %d components", len(rows), len(names))
	}
	for i, r := range rows {
		if r.Component != names[i] {
			t.Errorf("row %d is %s, want %s", i, r.Component, names[i])
		}
		if r.Becomes == "not described yet" || r.Sample == "" {
			t.Errorf("%s: no description or sample (%+v)", r.Component, r)
		}
		if r.Full == (r.Limit != "") {
			t.Errorf("%s: full %v but limit %q", r.Component, r.Full, r.Limit)
		}
	}
}

func TestCoverageSamplesAreGnomdOutput(t *testing.T) {
	want := map[string]string{
		"Stack":    "<gno-columns>",
		"Card":     "<gno-frame>",
		"Button":   `<gno-form exec="Click">`,
		"Input":    `<gno-form exec="Type">`,
		"Callout":  "> [!TIP]",
		"BarChart": "](data:image/svg+xml;utf8,",
		"Table":    "| Kind |",
	}
	for _, r := range Coverage() {
		if w, ok := want[r.Component]; ok && !strings.Contains(r.Sample, w) {
			t.Errorf("%s sample %q lacks %q", r.Component, r.Sample, w)
		}
	}
}

func TestScoreComesFromTheRunner(t *testing.T) {
	s := build(t).Score
	if s.L1Total == 0 || s.L2Total == 0 {
		t.Fatalf("no cases run: %+v", s)
	}
	if s.L1Pass != s.L1Total || s.L2Pass != s.L2Total {
		t.Errorf("conformance is not full: %s", s.Line)
	}
}

func TestHTMLIsSelfContained(t *testing.T) {
	page, err := HTML(build(t))
	if err != nil {
		t.Fatal(err)
	}
	s := string(page)
	for _, bad := range []string{"<script src", "<link ", "http://", "@import", "url("} {
		if strings.Contains(s, bad) {
			t.Errorf("page loads something: found %q", bad)
		}
	}
	for _, want := range []string{"<caption", `scope="col"`, `aria-live="polite"`, "Content-Security-Policy", "Level 1: 59/59"} {
		if !strings.Contains(s, want) {
			t.Errorf("page lacks %q", want)
		}
	}
}

func TestHTMLEscapesProgramText(t *testing.T) {
	evil := "x = Text(\"</script><img src=x onerror=alert(1)>\")\n"
	d := &Data{Programs: []Program{program("evil", "Evil <b>", "here", []string{"root = Stack([x])\n", evil})}, Coverage: Coverage()}
	page, err := HTML(d)
	if err != nil {
		t.Fatal(err)
	}
	s := string(page)
	if strings.Contains(s, "<img src=x") || strings.Contains(s, "Evil <b>") {
		t.Fatal("program text reached the page unescaped")
	}
	if strings.Count(s, "</script>") != 2 {
		t.Errorf("want exactly the page's two </script>, got %d", strings.Count(s, "</script>"))
	}
	// The data block still parses back to the same program.
	m := regexp.MustCompile(`(?s)<script type="application/json" id="playground-data">(.*?)</script>`).FindStringSubmatch(s)
	var back Data
	if m == nil || json.Unmarshal([]byte(m[1]), &back) != nil || back.Programs[0].Chunks[1] != evil {
		t.Fatal("the data block does not round-trip")
	}
}
