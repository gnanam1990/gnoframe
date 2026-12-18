package gnomd

import (
	"strconv"

	"gno.land/p/gnoframe/openui"
)

// Control is a button, input or select a person can use, with the id its
// form sends back and the OpenUI form it sits in ("" when none).
type Control struct {
	ID      string
	Element *openui.Element
	Form    string
}

func isControl(name string) bool { return name == "Button" || name == "Input" || name == "Select" }

// Controls lists the tree's controls in order. A control's id is its
// statement name when that names only it, else "#n", its place in the list.
func Controls(root *openui.Element) []Control {
	out := []Control{}
	collect(root, "", &out)
	seen := map[string]int{}
	for _, c := range out {
		if c.Element.Statement != "" {
			seen[c.Element.Statement]++
		}
	}
	for i := range out {
		if s := out[i].Element.Statement; s != "" && seen[s] == 1 {
			out[i].ID = s
		} else {
			out[i].ID = "#" + strconv.Itoa(i)
		}
	}
	return out
}

func collect(el *openui.Element, form string, out *[]Control) {
	if el == nil {
		return
	}
	if isControl(el.Name) {
		*out = append(*out, Control{Element: el, Form: form})
	}
	if el.Name == "Form" {
		if n := el.Props.At("name"); n.K == openui.KStr {
			form = n.S
		}
	}
	for _, k := range el.Props.Keys() {
		collectIn(el.Props.At(k), form, out)
	}
}

func collectIn(v openui.Value, form string, out *[]Control) {
	switch v.K {
	case openui.KElem:
		collect(v.E, form, out)
	case openui.KList:
		for _, it := range v.L {
			collectIn(it, form, out)
		}
	}
}

// Find is the control with this id.
func Find(root *openui.Element, id string) (Control, bool) {
	for _, c := range Controls(root) {
		if c.ID == id {
			return c, true
		}
	}
	return Control{}, false
}
