package conformance

import (
	"strconv"

	"gno.land/p/gnoframe/openui"
)

// Level 2: clicks and typing replayed on a running page; the host events,
// the final state and the tool calls compared.

type toolHost struct {
	order  []string
	tools  map[string]openui.Value
	calls  []openui.Value
	events []*openui.Event
}

func (h *toolHost) set(name string, v openui.Value) {
	if _, ok := h.tools[name]; !ok {
		h.order = append(h.order, name)
	}
	h.tools[name] = v
}

// run carries out effects; fetches answer at once.
func (h *toolHost) run(rt *openui.Runtime, effects []openui.Effect) {
	queue := effects
	for len(queue) > 0 {
		next := []openui.Effect{}
		for _, e := range queue {
			switch e.K {
			case openui.EffFetch:
				if r, ok := h.tools[e.Tool]; ok {
					h.calls = append(h.calls, obj([]string{"tool", "args"},
						[]openui.Value{openui.Str(e.Tool), toJSONValue(e.Args)}))
					next = append(next, rt.Deliver(e.ID, r, nil, 0)...)
				} else {
					err := &openui.ToolError{NotFound: true, Tools: append([]string{}, h.order...)}
					next = append(next, rt.Deliver(e.ID, openui.Null(), err, 0)...)
				}
			case openui.EffEvent:
				h.events = append(h.events, e.Event)
			}
		}
		queue = next
	}
}

// findElement is the element named id and the form around it ("" when
// none).
func findElement(el *openui.Element, id, form string) (*openui.Element, string, bool) {
	if el.Statement == id {
		return el, form, true
	}
	if el.Name == "Form" {
		if n := el.Props.At("name"); n.K == openui.KStr {
			form = n.S
		}
	}
	for _, k := range el.Props.Keys() {
		if found, f, ok := findIn(el.Props.At(k), id, form); ok {
			return found, f, true
		}
	}
	return nil, "", false
}

func findIn(v openui.Value, id, form string) (*openui.Element, string, bool) {
	switch v.K {
	case openui.KElem:
		return findElement(v.E, id, form)
	case openui.KList:
		for _, it := range v.L {
			if found, f, ok := findIn(it, id, form); ok {
				return found, f, true
			}
		}
	}
	return nil, "", false
}

func eventValue(e *openui.Event) openui.Value {
	name := openui.Null()
	if e.FormName != "" {
		name = openui.Str(e.FormName)
	}
	return obj([]string{"type", "params", "humanFriendlyMessage", "formState", "formName"},
		[]openui.Value{openui.Str(e.Kind), toJSONValue(openui.MapValue(e.Params)),
			openui.Str(e.Message), toJSONValue(e.FormState), name})
}

// Level2 replays a case's interactions.json.
func Level2(c Case, lib *openui.Library) []string {
	spec := mustJSON(c.Files["interactions.json"])
	steps := spec.M.At("interactions").L
	expected := spec.M.At("expected")
	host := &toolHost{tools: map[string]openui.Value{}}
	rt := openui.NewRuntime(lib)
	// Tool steps before the first user step apply before the program mounts.
	i := 0
	for i < len(steps) && steps[i].M.Has("tool") {
		host.set(steps[i].M.At("tool").S, steps[i].M.At("result"))
		i++
	}
	host.run(rt, rt.SetProgram(openui.Parse(c.Files["input.oui"], lib), false))
	diffs := []string{}
	for k := i; k < len(steps); k++ {
		s := steps[k].M
		if s.Has("tool") {
			host.set(s.At("tool").S, s.At("result"))
			continue
		}
		id, text, typing := "", "", false
		if t := s.At("type"); t.K == openui.KList && len(t.L) == 2 {
			id, text, typing = t.L[0].S, t.L[1].S, true
		} else {
			id = s.At("click").S
		}
		tree, _ := rt.Tree()
		if tree == nil {
			diffs = append(diffs, "step "+strconv.Itoa(k)+": no tree")
			break
		}
		el, form, ok := findElement(tree, id, "")
		if !ok {
			diffs = append(diffs, "step "+strconv.Itoa(k)+": nothing rendered for "+id)
			break
		}
		var fx []openui.Effect
		if typing {
			if v := el.Props.At("value"); v.K == openui.KBind {
				fx = rt.Write(v.S, openui.Str(text))
			} else {
				name := ""
				if n := el.Props.At("name"); n.K == openui.KStr {
					name = n.S
				}
				fx = rt.SetField(form, "input", name, openui.Str(text))
			}
		} else {
			label := ""
			if l := el.Props.At("label"); l.K == openui.KStr {
				label = l.S
			}
			var plan *openui.Plan
			if a := el.Props.At("action"); a.K == openui.KPlan {
				plan = a.P
			}
			fx = rt.Act(label, form, plan)
		}
		host.run(rt, fx)
	}
	want := []openui.Value{}
	if w := expected.M.At("events"); w.K == openui.KList {
		want = w.L
	}
	got := []openui.Value{}
	for _, e := range host.events {
		got = append(got, eventValue(e))
	}
	same := len(want) == len(got)
	for j := 0; same && j < len(want); j++ {
		same = agrees(want[j], got[j])
	}
	if !same {
		diffs = append(diffs, "events: expected "+openui.ToJSON(openui.List(want))+", got "+openui.ToJSON(openui.List(got)))
	}
	if st := expected.M.At("state"); st.K == openui.KMap {
		for _, k := range st.M.Keys() {
			v, _ := rt.Store().Get(k)
			g := toJSONValue(v)
			if !jsonEqual(g, st.M.At(k)) {
				diffs = append(diffs, "state "+k+": expected "+openui.ToJSON(st.M.At(k))+", got "+openui.ToJSON(g))
			}
		}
	}
	if calls, ok := expected.M.Get("toolCalls"); ok {
		collapsed := []openui.Value{}
		for _, c := range host.calls {
			if len(collapsed) == 0 || !jsonEqual(collapsed[len(collapsed)-1], c) {
				collapsed = append(collapsed, c)
			}
		}
		if !jsonEqual(calls, openui.List(collapsed)) {
			diffs = append(diffs, "toolCalls: expected "+openui.ToJSON(calls)+", got "+openui.ToJSON(openui.List(collapsed)))
		}
	}
	return diffs
}
