package playground

import (
	"strings"

	"github.com/gnanam1990/gnoframe/internal/gnomd"
	"github.com/gnanam1990/gnoframe/internal/openui"
)

// Row is one component of Gnoframe's library and what it becomes.
type Row struct {
	Component string `json:"component"`
	Signature string `json:"signature"`
	Becomes   string `json:"becomes"` // the gno.land Markdown form, in words
	Sample    string `json:"sample"`  // gnomd's real output for a one-line program
	Full      bool   `json:"full"`    // drawn with no known limit
	Limit     string `json:"limit,omitempty"`
}

// form says, per component, what gnomd draws, a sample program, and the
// limit Markdown puts on it (from the README's Limits).
var form = map[string]struct{ becomes, sample, limit string }{
	"Stack":      {"blocks one under another; \"row\" becomes <gno-columns>, 4 per row", `Stack([Text("a"), Text("b")], "row")`, "columns do not nest: an inner row becomes a column"},
	"Card":       {"<gno-frame> with a #### title", `Card("Title", [Text("body")])`, "frames do not nest: an inner card is a titled block"},
	"Text":       {"escaped paragraph; \"heading\" becomes ###", `Text("Hello", "heading")`, ""},
	"Tag":        {"inline code with a colour dot", `Tag("live", "green")`, ""},
	"Metric":     {"label and a bold number", `Metric("Blocks", 42)`, ""},
	"Button":     {"<gno-form exec=\"Click\">; @OpenUrl becomes a link", `Button("Count", @Set($n, $n + 1))`, ""},
	"Form":       {"its inputs, each as its own form", `Form("f", [Input("email", "Email")])`, "inputs are not submitted together as one form"},
	"Input":      {"<gno-form exec=\"Type\"> with a text field", `Input("name", "Your name")`, ""},
	"Select":     {"<gno-form exec=\"Type\"> with <gno-select> options", `Select("plan", [SelectItem("a", "A")])`, "an option shows its value, not its label"},
	"SelectItem": {"a <gno-select> option inside its Select", `SelectItem("a", "Apple")`, ""},
	"Table":      {"a Markdown table, one column per Col", `Table([Col("Kind", ["Layout"])])`, ""},
	"Col":        {"a table column; alone, a bold label and a list", `Col("Kind", ["Layout"])`, ""},
	"Callout":    {"an alert: > [!NOTE], [!TIP], [!WARNING]...", `Callout("Heads up", "tip")`, ""},
	"BarChart":   {"an SVG image as a data:image/svg+xml URI", `BarChart("Kinds", ["A", "B"], [1, 2])`, ""},
	"Tabs":       {"?tab=N links, one tab drawn", `Tabs([Tab("One", [Text("a")]), Tab("Two", [Text("b")])])`, "every Tabs on a page shares the one ?tab= parameter"},
	"Tab":        {"a #### heading and its children", `Tab("One", [Text("a")])`, ""},
}

// Coverage lists every component in gnomd's library, in library order,
// with gnomd's real output for a sample. A component missing from form is
// listed as not described, so a new component cannot hide.
func Coverage() []Row {
	lib := gnomd.Library()
	rows := []Row{}
	for _, name := range lib.ComponentNames() {
		r := Row{Component: name, Signature: lib.Component(name).Signature}
		f, ok := form[name]
		if !ok {
			r.Becomes = "not described yet"
			r.Limit = "no sample in the playground"
			rows = append(rows, r)
			continue
		}
		r.Becomes, r.Limit, r.Full = f.becomes, f.limit, f.limit == ""
		r.Sample = sample(lib, f.sample)
		rows = append(rows, r)
	}
	return rows
}

// sample draws "root = <call>" and keeps its first three lines, at most
// 90 bytes.
func sample(lib *openui.Library, call string) string {
	rt := openui.NewRuntime(lib)
	rt.SetProgram(openui.Parse("root = "+call+"\n$n = 0\n", lib), false)
	tree, _ := rt.Tree()
	if tree == nil {
		return ""
	}
	out := gnomd.Render(tree, gnomd.Options{Runtime: rt, Exec: true})
	full := out
	if lines := strings.SplitN(out, "\n", 4); len(lines) == 4 {
		out = strings.Join(lines[:3], "\n")
	}
	const most = 90
	if len(out) > most {
		cut := most
		for cut > 0 && out[cut]&0xC0 == 0x80 {
			cut--
		}
		out = out[:cut]
	}
	if out != full {
		out += "…"
	}
	return out
}
