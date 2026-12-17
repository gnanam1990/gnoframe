// Package frame is Gnoframe's demo realm: an OpenUI Lang program, streamed
// in by its owner a chunk at a time, drawn by Render as gno.land Markdown.
// Anyone can use its buttons and inputs: each caller's $state is kept apart,
// keyed by their address.
package frame

import (
	"chain"
	"chain/runtime/unsafe"
	"strconv"
	"strings"

	"gno.land/p/gnoframe/gnomd"
	"gno.land/p/gnoframe/openui"
)

const (
	// MaxChunk is the largest piece Append takes.
	MaxChunk = 8000
	// MaxProgram keeps the program, and so the page, small.
	MaxProgram = 64000
	// MaxEvents is how many host events are kept per caller.
	MaxEvents = 20
	// MaxStateBytes caps one caller's stored $state.
	MaxStateBytes = 16000
	// MaxEventBytes caps one stored event.
	MaxEventBytes = 2000
	// MaxCallers caps how many addresses can keep state, until Clear.
	MaxCallers = 2000
)

var (
	owner  address
	chunks []string
	size   int
	ended  bool
	states = map[string]string{}   // caller address -> the $state they changed, as JSON
	events = map[string][]string{} // caller address -> their latest host events, as JSON
)

func init() {
	owner = unsafe.OriginCaller()
	loadDemo()
}

func assertOwner(cur realm) {
	if cur.Previous().Address() != owner {
		panic("only the owner can change the program")
	}
}

// Append adds a chunk of OpenUI Lang to the program (owner only).
func Append(cur realm, chunk string) {
	assertOwner(cur)
	if ended {
		panic("the stream has ended: Clear it first")
	}
	if len(chunk) > MaxChunk {
		panic("chunk too large: at most " + strconv.Itoa(MaxChunk) + " bytes")
	}
	if size+len(chunk) > MaxProgram {
		panic("program too large: at most " + strconv.Itoa(MaxProgram) + " bytes")
	}
	chunks = append(chunks, chunk)
	size += len(chunk)
	chain.Emit("Append", "bytes", strconv.Itoa(len(chunk)))
}

// End marks the stream complete: queries may run, and the page stops
// showing that it is streaming (owner only).
func End(cur realm) {
	assertOwner(cur)
	ended = true
	chain.Emit("End", "bytes", strconv.Itoa(size))
}

// Clear forgets the program and every caller's state (owner only).
func Clear(cur realm) {
	assertOwner(cur)
	chunks = nil
	size = 0
	ended = false
	states = map[string]string{}
	events = map[string][]string{}
	chain.Emit("Clear")
}

// Type puts text into the input or select named id, for the caller.
func Type(cur realm, id, text string) {
	caller := cur.Previous().Address().String()
	rt := page(caller)
	c := control(rt, id)
	if c.Element.Name != "Input" && c.Element.Name != "Select" {
		panic("control " + id + " is a " + c.Element.Name + ": Type needs an Input or a Select")
	}
	var fx []openui.Effect
	if v := c.Element.Props.At("value"); v.K == openui.KBind {
		fx = rt.Write(v.S, openui.Str(text))
	} else {
		name := ""
		if n := c.Element.Props.At("name"); n.K == openui.KStr {
			name = n.S
		}
		fx = rt.SetField(c.Form, "input", name, openui.Str(text))
	}
	carryOut(caller, rt, fx)
	save(caller, rt)
}

// Click uses the button named id, for the caller: its action runs, and the
// events it sends to the host are kept and emitted.
func Click(cur realm, id string) {
	caller := cur.Previous().Address().String()
	rt := page(caller)
	c := control(rt, id)
	label := ""
	if l := c.Element.Props.At("label"); l.K == openui.KStr {
		label = l.S
	}
	var plan *openui.Plan
	if a := c.Element.Props.At("action"); a.K == openui.KPlan {
		plan = a.P
	}
	carryOut(caller, rt, rt.Act(label, c.Form, plan))
	save(caller, rt)
}

// page is the running page for a caller ("" for a visitor): the program
// replayed through a stream, and their saved $state.
func page(caller string) *openui.Runtime {
	lib := gnomd.Library()
	s := openui.NewStream()
	p := openui.Parse("", lib)
	for i, c := range chunks {
		p = s.Push(c, ended && i == len(chunks)-1, lib)
	}
	rt := openui.NewRuntime(lib)
	rt.Functions = functions
	if js, ok := states[caller]; ok && caller != "" {
		if v, err := openui.ParseJSON(js); err == nil && v.K == openui.KMap {
			rt.Restore(v.M)
		}
	}
	rt.SetProgram(p, !ended)
	return rt
}

// functions are the library's functions, run on chain.
func functions(name string, args *openui.Map) (openui.Value, string) {
	if name == "Upper" {
		return openui.Str(strings.ToUpper(openui.ToString(args.At("text")))), ""
	}
	return openui.Null(), "no function " + name
}

func control(rt *openui.Runtime, id string) gnomd.Control {
	tree, _ := rt.Tree()
	if tree == nil {
		panic("no control " + id + ": nothing is drawn")
	}
	c, ok := gnomd.Find(tree, id)
	if !ok {
		panic("no control " + id)
	}
	return c
}

// carryOut does what the page asks: there are no data tools on chain, so a
// fetch fails as "not found"; events are kept for the caller and emitted.
func carryOut(caller string, rt *openui.Runtime, fx []openui.Effect) {
	queue := fx
	for rounds := 0; len(queue) > 0 && rounds < 100; rounds++ {
		next := []openui.Effect{}
		for _, e := range queue {
			switch e.K {
			case openui.EffFetch:
				next = append(next, rt.Deliver(e.ID, openui.Null(), &openui.ToolError{NotFound: true}, 0)...)
			case openui.EffEvent:
				record(caller, e.Event)
			}
		}
		queue = next
	}
}

func record(caller string, ev *openui.Event) {
	m := openui.NewMap()
	m.Set("type", openui.Str(ev.Kind))
	m.Set("params", openui.MapValue(ev.Params))
	m.Set("humanFriendlyMessage", openui.Str(ev.Message))
	if ev.FormName != "" {
		m.Set("formName", openui.Str(ev.FormName))
	}
	js := openui.ToJSON(openui.MapValue(m))
	if len(js) > MaxEventBytes {
		m.Set("params", openui.MapValue(openui.NewMap()))
		m.Set("humanFriendlyMessage", openui.Str("(too long to keep)"))
		js = openui.ToJSON(openui.MapValue(m))
	}
	list := append(events[caller], js)
	if len(list) > MaxEvents {
		list = list[len(list)-MaxEvents:]
	}
	events[caller] = list
	chain.Emit("OpenUIEvent", "caller", caller, "type", ev.Kind, "event", js)
}

func save(caller string, rt *openui.Runtime) {
	js := openui.ToJSON(openui.MapValue(rt.Store().Changed()))
	if len(js) > MaxStateBytes {
		panic("state too large: at most " + strconv.Itoa(MaxStateBytes) + " bytes")
	}
	if _, known := states[caller]; !known && len(states) >= MaxCallers {
		panic("this page is full: the owner can Clear it")
	}
	states[caller] = js
}

// Render draws the page. Paths: "" (a visitor's view, state at its
// defaults), "u/<address>" (that caller's view, with their events),
// "source" (the program text). A ?tab=N query picks a tab.
func Render(path string) string {
	route, query := splitQuery(path)
	if route == "source" {
		return "# Gnoframe source\n\n```\n" + strings.ReplaceAll(strings.Join(chunks, ""), "```", "` ` `") +
			"\n```\n\n[Back to the page](:)\n"
	}
	caller := ""
	if strings.HasPrefix(route, "u/") {
		caller = route[2:]
	}
	rt := page(caller)
	tree, _ := rt.Tree()
	out := "# Gnoframe\n\n"
	if !ended {
		out += "> [!NOTE]\n> Streaming: " + strconv.Itoa(len(chunks)) + " chunk(s), " +
			strconv.Itoa(size) + " bytes so far.\n\n"
	}
	if caller != "" {
		out += "*The page as " + gnomd.Escape(caller) + " left it.*\n\n"
	}
	if tree != nil {
		out += gnomd.Render(tree, gnomd.Options{Runtime: rt, Exec: true, Query: query}) + "\n\n"
	} else if len(chunks) == 0 {
		out += "*No program yet.*\n\n"
	}
	out += problems(rt)
	if caller != "" {
		out += eventLog(caller)
	}
	out += "---\n\n[Source](:source) · To see your own state after a click, open `:u/<your address>`.\n"
	return out
}

func problems(rt *openui.Runtime) string {
	list := rt.Problems()
	if len(list) == 0 {
		return ""
	}
	out := "> [!WARNING]\n> " + strconv.Itoa(len(list)) + " problem(s) in the program:\n"
	for i, p := range list {
		if i == 10 {
			out += "> - ...\n"
			break
		}
		out += "> - `" + p.Code + "` " + gnomd.Escape(p.Message) + "\n"
	}
	return out + "\n"
}

func eventLog(caller string) string {
	list := events[caller]
	if len(list) == 0 {
		return ""
	}
	out := "### Events sent to the host\n\n"
	for i := len(list) - 1; i >= 0; i-- {
		out += "- `" + strings.ReplaceAll(list[i], "`", "'") + "`\n"
	}
	return out + "\n"
}

// splitQuery splits "route?a=1&b=2".
func splitQuery(path string) (string, map[string]string) {
	q := map[string]string{}
	i := strings.IndexByte(path, '?')
	if i < 0 {
		return path, q
	}
	for _, kv := range strings.Split(path[i+1:], "&") {
		if j := strings.IndexByte(kv, '='); j >= 0 {
			q[kv[:j]] = kv[j+1:]
		} else if kv != "" {
			q[kv] = ""
		}
	}
	return path[:i], q
}
