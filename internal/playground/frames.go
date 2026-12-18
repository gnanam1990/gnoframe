package playground

import (
	"encoding/json"
	"os"
	"strconv"
	"strings"

	"github.com/gnanam1990/gnoframe/internal/openui"
)

// Program is an OpenUI Lang program cut into the chunks a model would
// stream, one Append transaction each.
type Program struct {
	ID     string   `json:"id"`
	Title  string   `json:"title"`
	Origin string   `json:"origin"` // where the chunks come from
	Chunks []string `json:"chunks"`
	Frames []Frame  `json:"frames"`
}

// Frame is the page after one chunk landed.
type Frame struct {
	Height   int  `json:"height"`   // the Append's place in the stream, from 1
	Bytes    int  `json:"bytes"`    // the chunk's size
	Total    int  `json:"total"`    // the program's size so far
	Start    int  `json:"start"`    // where the chunk starts in the source
	Ended    bool `json:"ended"`    // End was called after this Append
	Elements int  `json:"elements"` // components drawn
	Problems int  `json:"problems"`
	// Views is Render's exact output by query: "" and, when the page has
	// tabs, "?tab=1", "?tab=2"...
	Views []View `json:"views"`
}

// View is one Render(path) answer.
type View struct {
	Path     string `json:"path"`
	Markdown string `json:"markdown"`
}

// Stream replays chunks the way the realm sees them: Append after Append,
// then End after the last one.
func Stream(chunks []string) []Frame {
	frames := make([]Frame, 0, len(chunks))
	total := 0
	for i, c := range chunks {
		start := total
		total += len(c)
		ended := i == len(chunks)-1
		md, rt := Render(chunks[:i+1], ended, map[string]string{})
		tree, _ := rt.Tree()
		f := Frame{
			Height: i + 1, Bytes: len(c), Total: total, Start: start, Ended: ended,
			Elements: countElements(openui.ElemValue(tree)), Problems: len(rt.Problems()),
			Views: []View{{Path: "", Markdown: md}},
		}
		for n := 1; n < maxTabs(openui.ElemValue(tree)); n++ {
			q := strconv.Itoa(n)
			tab, _ := Render(chunks[:i+1], ended, map[string]string{"tab": q})
			f.Views = append(f.Views, View{Path: "?tab=" + q, Markdown: tab})
		}
		frames = append(frames, f)
	}
	return frames
}

// countElements counts the components in a tree.
func countElements(v openui.Value) int {
	switch v.K {
	case openui.KElem:
		if v.E == nil {
			return 0
		}
		n := 1
		for _, k := range v.E.Props.Keys() {
			n += countElements(v.E.Props.At(k))
		}
		return n
	case openui.KList:
		n := 0
		for _, it := range v.L {
			n += countElements(it)
		}
		return n
	}
	return 0
}

// maxTabs is the most tabs any Tabs on the page has (they share ?tab=).
func maxTabs(v openui.Value) int {
	most := 0
	switch v.K {
	case openui.KElem:
		if v.E == nil {
			return 0
		}
		if v.E.Name == "Tabs" {
			if items := v.E.Props.At("items"); items.K == openui.KList {
				most = len(items.L)
			}
		}
		for _, k := range v.E.Props.Keys() {
			if n := maxTabs(v.E.Props.At(k)); n > most {
				most = n
			}
		}
	case openui.KList:
		for _, it := range v.L {
			if n := maxTabs(it); n > most {
				most = n
			}
		}
	}
	return most
}

// tourProgram uses the components the demo realm leaves out (Tag, Form,
// Select, SelectItem, Col, a link Button and a warning Callout), one
// statement per chunk.
const tourProgram = `root = Stack([title, status, signup, links, warn])
title = Text("Component tour", "heading")
status = Stack([Tag("synced", "green"), Tag("stale", "gray"), Tag("halted", "red"), Metric("Block height", 1284)], "row")
signup = Form("signup", [handle, plan, join])
handle = Input("handle", "Your handle")
plan = Select("plan", [SelectItem("free", "Free"), SelectItem("pro", "Pro")], $plan)
join = Button("Join the beta", @ToAssistant("Join the beta"), "primary")
links = Card("Read more", [Button("Open gno.land", @OpenUrl("https://gno.land")), Col("Packages", ["p/gnoframe/openui", "p/gnoframe/gnomd"])])
warn = Callout("Every click and keystroke here is a transaction.", "warning")
$plan = "free"
`

// lines cuts a program into one chunk per line.
func lines(program string) []string {
	out := []string{}
	for _, l := range strings.SplitAfter(program, "\n") {
		if l != "" {
			out = append(out, l)
		}
	}
	return out
}

// workedExample reads the chunks of OpenUI's streaming worked example
// (spec section 4), which cut statements mid-word.
func workedExample(path string) ([]string, error) {
	b, err := os.ReadFile(path)
	if err != nil {
		return nil, err
	}
	var chunks []string
	if err := json.Unmarshal(b, &chunks); err != nil {
		return nil, err
	}
	return chunks, nil
}
