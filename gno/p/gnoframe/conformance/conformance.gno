// Package conformance runs OpenUI's conformance fixtures (spec/fixtures/1.0)
// against the openui package: level 1 (program cases, streamed and whole,
// and the validation cases) and level 2 (clicks and typing replayed on a
// running page). It reads no files: the caller hands each case's files in.
package conformance

import (
	"strconv"
	"strings"

	"gno.land/p/gnoframe/openui"
)

// Case is one fixture folder: its id ("entry/001-root-statement") and its
// files by name ("input.oui", "expected.json", ...).
type Case struct {
	ID    string
	Files map[string]string
}

// Result is how one case went at one level.
type Result struct {
	ID    string
	Level int
	Diffs []string
}

// Pass reports a case with no differences.
func (r Result) Pass() bool { return len(r.Diffs) == 0 }

// Summary counts passes per level.
type Summary struct {
	L1Pass, L1Total int
	L2Pass, L2Total int
	Results         []Result
}

// Run checks every case: level 1 always, level 2 when it has
// interactions.json.
func Run(cases []Case, lib *openui.Library) Summary {
	s := Summary{}
	for _, c := range cases {
		r := Result{ID: c.ID, Level: 1, Diffs: safeLevel1(c, lib)}
		s.L1Total++
		if r.Pass() {
			s.L1Pass++
		}
		s.Results = append(s.Results, r)
		if _, ok := c.Files["interactions.json"]; ok {
			r2 := Result{ID: c.ID, Level: 2, Diffs: safeLevel2(c, lib)}
			s.L2Total++
			if r2.Pass() {
				s.L2Pass++
			}
			s.Results = append(s.Results, r2)
		}
	}
	return s
}

// Line is "Level 1: X/59, Level 2: Y/12".
func (s Summary) Line() string {
	return "Level 1: " + strconv.Itoa(s.L1Pass) + "/" + strconv.Itoa(s.L1Total) +
		", Level 2: " + strconv.Itoa(s.L2Pass) + "/" + strconv.Itoa(s.L2Total)
}

func safeLevel1(c Case, lib *openui.Library) (diffs []string) {
	defer func() {
		if r := recover(); r != nil {
			diffs = []string{"panic: " + panicText(r)}
		}
	}()
	return Level1(c, lib)
}

func safeLevel2(c Case, lib *openui.Library) (diffs []string) {
	defer func() {
		if r := recover(); r != nil {
			diffs = []string{"panic: " + panicText(r)}
		}
	}()
	return Level2(c, lib)
}

func panicText(r interface{}) string {
	switch x := r.(type) {
	case string:
		return x
	case error:
		return x.Error()
	}
	return "unknown"
}

func mustJSON(text string) openui.Value {
	v, err := openui.ParseJSON(text)
	if err != nil {
		panic("bad fixture JSON: " + err.Error())
	}
	return v
}

// endHost is the page at stream end: state at its defaults, no query back
// yet.
type endHost struct {
	parsed *openui.Parsed
	lib    *openui.Library
}

func (h endHost) State(name string) openui.Value { return h.parsed.State.At(name) }

func (h endHost) Result(name string) openui.Value {
	for _, q := range h.parsed.Queries {
		if q.ID == name {
			if q.Defaults == nil {
				return openui.Null()
			}
			return openui.NewEval(h.lib, h).Eval(q.Defaults, false)
		}
	}
	for _, m := range h.parsed.Mutations {
		if m.ID == name {
			out := openui.NewMap()
			out.Set("status", openui.Str("idle"))
			out.Set("data", openui.Null())
			out.Set("error", openui.Null())
			return openui.MapValue(out)
		}
	}
	return openui.Null()
}

// Function knows the fixtures' one custom function, @Upper.
func (h endHost) Function(name string, args *openui.Map) (openui.Value, string) {
	if name == "Upper" {
		t := args.At("text")
		if t.K == openui.KStr {
			return openui.Str(strings.ToUpper(t.S)), ""
		}
		return openui.Str(""), ""
	}
	return openui.Null(), "unknown"
}

func strList(items []string) openui.Value {
	out := make([]openui.Value, len(items))
	for i, s := range items {
		out[i] = openui.Str(s)
	}
	return openui.List(out)
}

func obj(keys []string, vals []openui.Value) openui.Value {
	m := openui.NewMap()
	for i, k := range keys {
		m.Set(k, vals[i])
	}
	return openui.MapValue(m)
}

// toJSONValue is v as JSON data (what to_json gives).
func toJSONValue(v openui.Value) openui.Value { return mustJSON(openui.ToJSON(v)) }

func summarize(v openui.Value, ev *openui.Eval, lib *openui.Library) openui.Value {
	switch v.K {
	case openui.KList:
		out := make([]openui.Value, len(v.L))
		for i, it := range v.L {
			out[i] = summarize(it, ev, lib)
		}
		return openui.List(out)
	case openui.KMap:
		m := openui.NewMap()
		for _, k := range v.M.Keys() {
			m.Set(k, summarize(v.M.At(k), ev, lib))
		}
		return openui.MapValue(m)
	case openui.KElem:
		props := openui.NewMap()
		for _, k := range v.E.Props.Keys() {
			s := summarize(v.E.Props.At(k), ev, lib)
			if !s.IsNull() {
				props.Set(k, s)
			}
		}
		return obj([]string{"type", "props"}, []openui.Value{openui.Str(v.E.Name), openui.MapValue(props)})
	case openui.KPlan:
		actions := []openui.Value{}
		for _, s := range v.P.Steps {
			actions = append(actions, stepSummary(s, ev, lib))
		}
		return obj([]string{"actions"}, []openui.Value{openui.List(actions)})
	case openui.KBind:
		return obj([]string{"$binding"}, []openui.Value{openui.Str(v.S)})
	}
	return toJSONValue(v)
}

func stepSummary(s openui.Step, ev *openui.Eval, lib *openui.Library) openui.Value {
	name, args := "", []openui.Value{}
	switch s.K {
	case openui.StepToAssistant:
		name = "ToAssistant"
		args = append(args, openui.Str(s.Message))
		if s.Context != nil {
			args = append(args, summarize(*s.Context, ev, lib))
		}
	case openui.StepOpenUrl:
		name = "OpenUrl"
		args = append(args, openui.Str(s.URL))
	case openui.StepSet:
		name = "Set"
		args = append(args, openui.Str(s.Target), summarize(ev.Eval(s.SetValue, false), ev, lib))
	case openui.StepReset:
		name = "Reset"
		for _, t := range s.Targets {
			args = append(args, openui.Str(t))
		}
	case openui.StepRun:
		name = "Run"
		args = append(args, openui.Str(s.Statement))
	case openui.StepCustom:
		name = s.Name
		keys := []string{}
		if a := lib.Action(s.Name); a != nil {
			for _, p := range a.Params {
				keys = append(keys, p.Name)
			}
		} else if s.Params != nil {
			keys = s.Params.Keys()
		}
		for _, k := range keys {
			if x, ok := s.Params.Get(k); ok {
				args = append(args, summarize(x, ev, lib))
			} else {
				args = append(args, openui.Null())
			}
		}
	}
	return obj([]string{"action", "args"}, []openui.Value{openui.Str(name), openui.List(args)})
}

// result is the canonical result (README: root, errors, unresolved,
// orphans, incomplete, state).
func result(parsed *openui.Parsed, lib *openui.Library) *openui.Map {
	host := endHost{parsed: parsed, lib: lib}
	ev := openui.NewEval(lib, host)
	tree := ev.Root(parsed)
	root := openui.Null()
	if tree != nil {
		root = summarize(openui.ElemValue(tree), ev, lib)
	}
	all := append(append([]openui.Problem{}, parsed.Errors...), ev.Problems...)
	errs, objs := []openui.Value{}, []openui.Value{}
	for _, p := range all {
		id := openui.Null()
		if p.StatementID != "" {
			id = openui.Str(p.StatementID)
		}
		errs = append(errs, obj([]string{"code", "statementId"}, []openui.Value{openui.Str(p.Code), id}))
		objs = append(objs, p.ToValue())
	}
	out := openui.NewMap()
	out.Set("root", root)
	out.Set("errors", openui.List(errs))
	out.Set("errorObjects", openui.List(objs))
	out.Set("unresolved", strList(parsed.Unresolved))
	out.Set("orphans", strList(parsed.Orphans))
	out.Set("incomplete", openui.Bool(parsed.Incomplete))
	out.Set("state", toJSONValue(openui.MapValue(parsed.State)))
	return out
}

// jsonEqual compares JSON data: objects by key set, numbers by value.
func jsonEqual(a, b openui.Value) bool {
	if a.K != b.K {
		return false
	}
	switch a.K {
	case openui.KNull:
		return true
	case openui.KBool:
		return a.B == b.B
	case openui.KNum:
		return a.N == b.N
	case openui.KStr:
		return a.S == b.S
	case openui.KList:
		if len(a.L) != len(b.L) {
			return false
		}
		for i := range a.L {
			if !jsonEqual(a.L[i], b.L[i]) {
				return false
			}
		}
		return true
	case openui.KMap:
		if a.M.Len() != b.M.Len() {
			return false
		}
		for _, k := range a.M.Keys() {
			x, ok := b.M.Get(k)
			if !ok || !jsonEqual(a.M.At(k), x) {
				return false
			}
		}
		return true
	}
	return openui.Equal(a, b)
}

// claims: each expected entry claims an actual one agreeing on the keys it
// lists.
func claims(expected, actual []openui.Value) bool {
	pool := append([]openui.Value{}, actual...)
	wanted := append([]openui.Value{}, expected...)
	stableByFields(wanted)
	for _, e := range wanted {
		if e.K != openui.KMap {
			return false
		}
		found := -1
		for i, a := range pool {
			if agrees(e, a) {
				found = i
				break
			}
		}
		if found < 0 {
			return false
		}
		pool = append(pool[:found], pool[found+1:]...)
	}
	return true
}

func fieldCount(v openui.Value) int {
	if v.K == openui.KMap {
		return v.M.Len()
	}
	return 0
}

func agrees(e, a openui.Value) bool {
	for _, k := range e.M.Keys() {
		got := openui.Null()
		if a.K == openui.KMap {
			got = a.M.At(k)
		}
		if !jsonEqual(got, e.M.At(k)) {
			return false
		}
	}
	return true
}

func asSet(v openui.Value) map[string]bool {
	out := map[string]bool{}
	if v.K == openui.KList {
		for _, x := range v.L {
			out[openui.ToJSON(x)] = true
		}
	}
	return out
}

func sameSet(a, b map[string]bool) bool {
	if len(a) != len(b) {
		return false
	}
	for k := range a {
		if !b[k] {
			return false
		}
	}
	return true
}

func compare(expected openui.Value, actual *openui.Map, statements []string, haveStatements bool) []string {
	diffs := []string{}
	e := expected.M
	diff := func(k string, ok bool, got openui.Value) {
		if !ok {
			diffs = append(diffs, k+": expected "+openui.ToJSON(e.At(k))+", got "+openui.ToJSON(got))
		}
	}
	diff("root", jsonEqual(e.At("root"), actual.At("root")), actual.At("root"))
	want, got := e.At("errors"), actual.At("errors")
	wl, gl := []openui.Value{}, []openui.Value{}
	if want.K == openui.KList {
		wl = want.L
	}
	if got.K == openui.KList {
		gl = got.L
	}
	diff("errors", len(wl) == len(gl) && claims(wl, gl), got)
	diff("unresolved", sameSet(asSet(e.At("unresolved")), asSet(actual.At("unresolved"))), actual.At("unresolved"))
	diff("orphans", sameSet(asSet(e.At("orphans")), asSet(actual.At("orphans"))), actual.At("orphans"))
	diff("incomplete", jsonEqual(e.At("incomplete"), actual.At("incomplete")), actual.At("incomplete"))
	if s, ok := e.Get("state"); ok {
		diff("state", jsonEqual(s, actual.At("state")), actual.At("state"))
	}
	if s, ok := e.Get("statements"); ok {
		g := strList(nil)
		if haveStatements {
			g = strList(statements)
		}
		diff("statements", jsonEqual(s, g), g)
	}
	if objs, ok := e.Get("errorObjects"); ok && objs.K == openui.KList {
		g := actual.At("errorObjects")
		diff("errorObjects", claims(objs.L, g.L), g)
	}
	return diffs
}

func prefixed(prefix string, diffs []string) []string {
	out := make([]string, len(diffs))
	for i, d := range diffs {
		out[i] = prefix + d
	}
	return out
}

// statementHeads is the name of each line's statement: ^(\$?\w+)\s*= not
// followed by another =.
func statementHeads(text string) []string {
	out := []string{}
	for _, line := range strings.Split(text, "\n") {
		i := 0
		if i < len(line) && line[i] == '$' {
			i++
		}
		start := i
		for i < len(line) && isWord(line[i]) {
			i++
		}
		if i == start {
			continue
		}
		name := line[:i]
		for i < len(line) && (line[i] == ' ' || line[i] == '\t' || line[i] == '\r') {
			i++
		}
		if i < len(line) && line[i] == '=' && !(i+1 < len(line) && line[i+1] == '=') {
			out = append(out, name)
		}
	}
	return out
}

func isWord(c byte) bool {
	return (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9') || c == '_'
}

// Level1 checks a case's program (or its validation cases).
func Level1(c Case, lib *openui.Library) []string {
	if v, ok := c.Files["validation.json"]; ok {
		cases := mustJSON(v).M.At("cases")
		diffs := []string{}
		for i, tc := range cases.L {
			rules := openui.ParseRules(tc.M.At("rules"))
			msg := openui.CheckRules(tc.M.At("value"), rules)
			valid := tc.M.At("valid")
			if (msg == "") != (valid.K == openui.KBool && valid.B) {
				diffs = append(diffs, "case "+strconv.Itoa(i)+" "+openui.ToJSON(tc.M.At("rules"))+" "+
					openui.ToJSON(tc.M.At("value"))+": got "+strconv.Quote(msg))
			}
		}
		return diffs
	}
	expected := mustJSON(c.Files["expected.json"])
	if ch, ok := c.Files["chunks.json"]; ok {
		chunks := mustJSON(ch)
		stream := openui.NewStream()
		var last *openui.Parsed
		whole := ""
		for i, x := range chunks.L {
			last = stream.Push(x.S, i+1 == len(chunks.L), lib)
			whole += x.S
		}
		if last == nil {
			last = openui.Parse("", lib)
		}
		diffs := prefixed("streamed ", compare(expected, result(last, lib), nil, false))
		return append(diffs, prefixed("batch ", compare(expected, result(openui.Parse(whole, lib), lib), nil, false))...)
	}
	input := c.Files["input.oui"]
	patch, hasPatch := c.Files["patch.oui"]
	if hasPatch {
		merged := openui.Merge(input, patch)
		return compare(expected, result(openui.Parse(merged, lib), lib), statementHeads(merged), true)
	}
	parsed := openui.Parse(input, lib)
	diffs := compare(expected, result(parsed, lib), nil, false)
	if strings.Contains(c.ID, "-roundtrip-") {
		// The tree written back as text parses to the same tree.
		tree := openui.NewEval(lib, endHost{parsed: parsed, lib: lib}).Root(parsed)
		if tree == nil {
			return append(diffs, "roundtrip: no tree")
		}
		text := openui.Program(tree, openui.NewMap(), lib)
		again := result(openui.Parse(text, lib), lib)
		if !jsonEqual(again.At("root"), expected.M.At("root")) {
			diffs = append(diffs, "roundtrip: "+strconv.Quote(text)+" parses to "+openui.ToJSON(again.At("root")))
		}
	}
	return diffs
}

// stableByFields orders entries by field count, most first, keeping ties
// in order (an insertion sort: the lists are short).
func stableByFields(list []openui.Value) {
	for i := 1; i < len(list); i++ {
		for j := i; j > 0 && fieldCount(list[j]) > fieldCount(list[j-1]); j-- {
			list[j], list[j-1] = list[j-1], list[j]
		}
	}
}

// Canonical is a parse's canonical result as JSON text, for comparing two
// parses (streamed and whole).
func Canonical(parsed *openui.Parsed, lib *openui.Library) string {
	return openui.ToJSON(openui.MapValue(result(parsed, lib)))
}
