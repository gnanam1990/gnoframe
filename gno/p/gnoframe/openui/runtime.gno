package openui

// A running page (spec 5, 6): the state store, forms, actions and queries.
// Synchronous and UI-free: every call returns the Effects the host carries
// out (fetch a tool, wake later, hand an event to the app, redraw), and the
// host answers fetches with Deliver.

// EffectKind is what the host does next.
type EffectKind int

const (
	EffFetch  EffectKind = iota // call Tool with Args, then Deliver with ID
	EffWake                     // call Tick at AtMs
	EffEvent                    // an action reached the host (spec 6.3)
	EffRedraw                   // what the page shows changed
)

// Effect is one thing for the host to do.
type Effect struct {
	K         EffectKind
	ID        int
	Statement string
	Tool      string
	Args      Value
	Mutation  bool
	AtMs      int64
	Event     *Event
}

// Event is a host event: continue_conversation, open_url, or a library
// action's name.
type Event struct {
	Kind      string
	Params    *Map
	Message   string
	FormState Value
	FormName  string // "" when none
}

// ToolError is why a fetch failed: NotFound lists the tools there are.
type ToolError struct {
	NotFound bool
	Tools    []string
	Message  string
}

// Store is the state store (spec 5.1): a flat map; a value still at its
// declared default may be replaced by a later parse, one the person changed
// never is.
type Store struct {
	values   *Map
	pristine map[string]bool
}

// NewStore makes an empty store.
func NewStore() *Store { return &Store{values: NewMap(), pristine: map[string]bool{}} }

// Get reads a $name.
func (s *Store) Get(name string) (Value, bool) { return s.values.Get(name) }

// Set writes a $name and returns whether it changed.
func (s *Store) Set(name string, value Value, pristine bool) bool {
	if pristine {
		s.pristine[name] = true
	} else {
		delete(s.pristine, name)
	}
	if have, ok := s.values.Get(name); ok && Equal(have, value) {
		return false
	}
	s.values.Set(name, value)
	return true
}

// Initialize fills what is unset or still pristine from defaults; persisted
// wins over both. Keys never go.
func (s *Store) Initialize(defaults, persisted *Map) bool {
	changed := false
	for _, k := range persisted.Keys() {
		v := persisted.At(k)
		delete(s.pristine, k)
		if have, ok := s.values.Get(k); !ok || !Equal(have, v) {
			s.values.Set(k, v)
			changed = true
		}
	}
	for _, k := range defaults.Keys() {
		v := defaults.At(k)
		have, ok := s.values.Get(k)
		if !ok {
			s.values.Set(k, v)
			s.pristine[k] = true
			changed = true
		} else if s.pristine[k] && !Equal(have, v) {
			s.values.Set(k, v)
			changed = true
		}
	}
	return changed
}

// Snapshot is every value.
func (s *Store) Snapshot() *Map { return s.values.Clone() }

// Changed is what the person changed (not at a declared default).
func (s *Store) Changed() *Map {
	out := NewMap()
	for _, k := range s.values.Keys() {
		if !s.pristine[k] {
			out.Set(k, s.values.At(k))
		}
	}
	return out
}

type queryState struct {
	hasResult  bool
	result     Value
	resultArgs string
	resultAt   int64
	asked      string
	hasAsked   bool
	inFlight   int // 0: none
	err        *Problem
	nextAt     int64 // 0: none
}

const (
	mutIdle = iota
	mutLoading
	mutSuccess
	mutError
)

type mutationState struct {
	status  int
	loading int
	data    Value
	err     string
}

type waiting struct {
	on   int
	rest []Step
	form string
}

// FunctionHost runs the library's functions for a page.
type FunctionHost func(name string, args *Map) (Value, string)

// Runtime is one running page.
type Runtime struct {
	lib        *Library
	parsed     *Parsed
	store      *Store
	queryOrder []string
	queries    map[string]*queryState
	mutOrder   []string
	mutations  map[string]*mutationState
	streaming  bool
	nextID     int
	wait       *waiting
	MinRefresh int64
	nowMs      int64
	Functions  FunctionHost
}

// NewRuntime makes a page for lib.
func NewRuntime(lib *Library) *Runtime {
	return &Runtime{lib: lib, parsed: emptyParsed(false), store: NewStore(),
		queries: map[string]*queryState{}, mutations: map[string]*mutationState{}, streaming: true}
}

// Library is the page's library.
func (r *Runtime) Library() *Library { return r.lib }

// Parsed is the current parse.
func (r *Runtime) Parsed() *Parsed { return r.parsed }

// Store is the page's state.
func (r *Runtime) Store() *Store { return r.store }

// Restore brings back state the person set.
func (r *Runtime) Restore(state *Map) { r.store.Initialize(NewMap(), state) }

func (r *Runtime) eval() *Eval { return NewEval(r.lib, page{r}) }

// SetProgram takes a new parse. streaming: queries wait for StreamEnded.
func (r *Runtime) SetProgram(p *Parsed, streaming bool) []Effect {
	r.store.Initialize(p.State, NewMap())
	keepQ := []string{}
	for _, q := range p.Queries {
		keepQ = append(keepQ, q.ID)
		if _, ok := r.queries[q.ID]; !ok {
			r.queries[q.ID] = &queryState{}
		}
	}
	for id := range r.queries {
		if !contains(keepQ, id) {
			delete(r.queries, id)
		}
	}
	r.queryOrder = keepQ
	keepM := []string{}
	for _, m := range p.Mutations {
		keepM = append(keepM, m.ID)
		if _, ok := r.mutations[m.ID]; !ok {
			r.mutations[m.ID] = &mutationState{}
		}
	}
	for id := range r.mutations {
		if !contains(keepM, id) {
			delete(r.mutations, id)
		}
	}
	r.mutOrder = keepM
	r.parsed = p
	r.streaming = streaming
	out := []Effect{{K: EffRedraw}}
	if !streaming {
		out = append(out, r.runQueries(nil)...)
	}
	return out
}

func contains(list []string, s string) bool {
	for _, x := range list {
		if x == s {
			return true
		}
	}
	return false
}

// StreamEnded lets queries run.
func (r *Runtime) StreamEnded() []Effect {
	r.streaming = false
	out := r.runQueries(nil)
	return append(out, Effect{K: EffRedraw})
}

// runQueries fetches every query whose tool or args changed, or that force
// names.
func (r *Runtime) runQueries(force map[string]bool) []Effect {
	if r.streaming {
		return nil
	}
	out := []Effect{}
	for _, q := range r.parsed.Queries {
		if contains(r.parsed.Cycles, q.ID) {
			continue
		}
		blocked := false
		for _, w := range q.WaitsFor {
			s, ok := r.queries[w]
			if contains(r.parsed.Cycles, w) || !ok || !s.hasResult {
				blocked = true
			}
		}
		if blocked {
			continue
		}
		ev := r.eval()
		tool := Null()
		if q.Tool != nil {
			tool = ev.Eval(q.Tool, false)
		}
		args := MapValue(NewMap())
		if q.Args != nil {
			args = ev.Eval(q.Args, false)
		}
		if tool.IsNull() {
			continue
		}
		name := ToString(tool)
		key := name + "\x00" + ToJSON(args)
		st := r.queries[q.ID]
		if st == nil {
			st = &queryState{}
			r.queries[q.ID] = st
		}
		if st.hasAsked && st.asked == key && !force[q.ID] {
			continue
		}
		r.nextID++
		st.asked, st.hasAsked = key, true
		st.inFlight = r.nextID
		out = append(out, Effect{K: EffFetch, ID: r.nextID, Statement: q.ID, Tool: name, Args: args})
	}
	return out
}

// Deliver hands back a fetch's answer (err nil when it worked).
func (r *Runtime) Deliver(id int, result Value, err *ToolError, nowMs int64) []Effect {
	r.nowMs = nowMs
	for _, name := range r.mutOrder {
		m := r.mutations[name]
		if m.status != mutLoading || m.loading != id {
			continue
		}
		if err == nil {
			*m = mutationState{status: mutSuccess, data: result}
		} else {
			*m = mutationState{status: mutError, err: r.toolProblem(name, *err, "mutation").Message}
		}
		out := []Effect{{K: EffRedraw}}
		if r.wait != nil && r.wait.on == id {
			w := r.wait
			r.wait = nil
			if err == nil {
				out = append(out, r.runSteps(w.rest, w.form)...)
			}
		}
		return out
	}
	name := ""
	for _, n := range r.queryOrder {
		if s := r.queries[n]; s != nil && s.inFlight == id && id != 0 {
			name = n
		}
	}
	if name == "" {
		return nil // an answer for args that have since changed
	}
	st := r.queries[name]
	st.inFlight = 0
	args := ""
	for i := 0; i < len(st.asked); i++ {
		if st.asked[i] == 0 {
			args = st.asked[i+1:]
			break
		}
	}
	if err == nil {
		st.hasResult, st.result, st.resultArgs, st.resultAt = true, result, args, nowMs
		st.err = nil
	} else {
		p := r.toolProblem(name, *err, "query")
		st.err = &p
	}
	st.nextAt = 0
	if ms, ok := r.refreshMs(name); ok {
		st.nextAt = nowMs + ms
	}
	out := []Effect{{K: EffRedraw}}
	out = append(out, r.runQueries(nil)...)
	if w, ok := r.wake(); ok {
		out = append(out, w)
	}
	return out
}

func (r *Runtime) toolProblem(statement string, e ToolError, source string) Problem {
	var tool *Node
	for _, q := range r.parsed.Queries {
		if q.ID == statement {
			tool = q.Tool
		}
	}
	if tool == nil {
		for _, m := range r.parsed.Mutations {
			if m.ID == statement {
				tool = m.Tool
			}
		}
	}
	name := ""
	if tool != nil && tool.K == NStr {
		name = tool.S
	}
	var p Problem
	if e.NotFound {
		p = Problem{Source: source, Code: "tool-not-found", Message: "No data tool \"" + name + "\""}
		tools := ""
		for i, t := range e.Tools {
			if i > 0 {
				tools += ", "
			}
			tools += t
		}
		p.Hint = "Tools: " + tools
	} else {
		p = Problem{Source: source, Code: "tool-error", Message: e.Message}
	}
	p.StatementID = statement
	p.ToolName = name
	return p
}

func (r *Runtime) refreshMs(name string) (int64, bool) {
	for _, q := range r.parsed.Queries {
		if q.ID != name || q.Refresh == nil {
			continue
		}
		secs := ToNumber(r.eval().Eval(q.Refresh, false))
		if secs > 0 {
			ms := int64(secs * 1000)
			if ms < r.MinRefresh {
				ms = r.MinRefresh
			}
			return ms, true
		}
	}
	return 0, false
}

func (r *Runtime) wake() (Effect, bool) {
	var best int64
	found := false
	for _, n := range r.queryOrder {
		s := r.queries[n]
		if s != nil && s.nextAt != 0 && (!found || s.nextAt < best) {
			best, found = s.nextAt, true
		}
	}
	return Effect{K: EffWake, AtMs: best}, found
}

// Tick says time passed: due refreshes fetch again.
func (r *Runtime) Tick(nowMs int64) []Effect {
	r.nowMs = nowMs
	due := map[string]bool{}
	for _, n := range r.queryOrder {
		s := r.queries[n]
		if s != nil && s.nextAt != 0 && s.nextAt <= nowMs && s.inFlight == 0 {
			due[n] = true
			s.nextAt = 0
		}
	}
	out := r.runQueries(due)
	if w, ok := r.wake(); ok {
		out = append(out, w)
	}
	return out
}

// Refresh fetches every query again; a failed one retries.
func (r *Runtime) Refresh() []Effect {
	all := map[string]bool{}
	for _, n := range r.queryOrder {
		all[n] = true
		r.queries[n].hasAsked = false
		r.queries[n].err = nil
	}
	return r.runQueries(all)
}

// Write sets a $name (a bound input, @Set).
func (r *Runtime) Write(name string, value Value) []Effect {
	if !r.store.Set(name, value, false) {
		return nil
	}
	return append([]Effect{{K: EffRedraw}}, r.runQueries(nil)...)
}

// Field is a form field's value (unwrapped), in form or at page level ("").
func (r *Runtime) Field(form, name string) Value {
	var raw Value
	ok := false
	if form == "" {
		raw, ok = r.store.Get(name)
	} else if f, has := r.store.Get(form); has && f.K == KMap {
		raw, ok = f.M.Get(name)
	}
	if !ok {
		return Null()
	}
	if raw.K == KMap && raw.M.Has("value") {
		return raw.M.At("value")
	}
	return raw
}

// SetField sets a form field ({value, componentType}).
func (r *Runtime) SetField(form, component, name string, value Value) []Effect {
	wrapped := NewMap()
	wrapped.Set("value", value)
	wrapped.Set("componentType", Str(component))
	key, v := name, MapValue(wrapped)
	if form != "" {
		data := NewMap()
		if f, ok := r.store.Get(form); ok && f.K == KMap {
			data = f.M.Clone()
		}
		data.Set(name, MapValue(wrapped))
		key, v = form, MapValue(data)
	}
	if r.store.Set(key, v, false) {
		return []Effect{{K: EffRedraw}}
	}
	return nil
}

func (r *Runtime) formState(form string) Value {
	if form != "" {
		if data, ok := r.store.Get(form); ok && data.K == KMap {
			m := NewMap()
			m.Set(form, MapValue(data.M.Clone()))
			return MapValue(m)
		}
	}
	return MapValue(r.store.Snapshot())
}

// Act says a control was used: runs its plan, or with none sends label
// (spec 6.3).
func (r *Runtime) Act(label, form string, action *Plan) []Effect {
	if action != nil {
		return r.runSteps(action.Steps, form)
	}
	return []Effect{{K: EffEvent, Event: &Event{Kind: "continue_conversation", Params: NewMap(),
		Message: label, FormState: r.formState(form), FormName: form}}}
}

func (r *Runtime) event(kind string, params *Map, message, form string) Effect {
	return Effect{K: EffEvent, Event: &Event{Kind: kind, Params: params, Message: message,
		FormState: r.formState(form), FormName: form}}
}

func (r *Runtime) runSteps(steps []Step, form string) []Effect {
	out := []Effect{}
	for i, step := range steps {
		switch step.K {
		case StepRun:
			if step.Mutation {
				if m := r.mutations[step.Statement]; m != nil && m.status == mutLoading {
					return out
				}
				var info *MutationInfo
				for j := range r.parsed.Mutations {
					if r.parsed.Mutations[j].ID == step.Statement {
						info = &r.parsed.Mutations[j]
					}
				}
				if info == nil {
					return out
				}
				ev := r.eval()
				tool := Null()
				if info.Tool != nil {
					tool = ev.Eval(info.Tool, false)
				}
				args := MapValue(NewMap())
				if info.Args != nil {
					args = ev.Eval(info.Args, false)
				}
				r.nextID++
				r.mutations[step.Statement] = &mutationState{status: mutLoading, loading: r.nextID}
				out = append(out, Effect{K: EffFetch, ID: r.nextID, Statement: step.Statement,
					Tool: ToString(tool), Args: args, Mutation: true})
				// The rest waits for it; a failure stops them.
				r.wait = &waiting{on: r.nextID, rest: append([]Step{}, steps[i+1:]...), form: form}
				return out
			}
			if q := r.queries[step.Statement]; q != nil {
				q.hasAsked = false
			}
			out = append(out, r.runQueries(map[string]bool{step.Statement: true})...)
		case StepToAssistant:
			params := NewMap()
			if step.Context != nil {
				params.Set("context", *step.Context)
			}
			out = append(out, r.event("continue_conversation", params, step.Message, form))
		case StepOpenUrl:
			params := NewMap()
			params.Set("url", Str(step.URL))
			out = append(out, r.event("open_url", params, "", form))
		case StepCustom:
			params := step.Params
			if params == nil {
				params = NewMap()
			}
			out = append(out, r.event(step.Name, params, "", form))
		case StepSet:
			v := r.eval().Eval(step.SetValue, false)
			out = append(out, r.Write(step.Target, v)...)
		case StepReset:
			for _, t := range step.Targets {
				d := r.parsed.State.At(t)
				if r.store.Set(t, d, true) {
					out = append(out, Effect{K: EffRedraw})
				}
			}
			out = append(out, r.runQueries(nil)...)
		}
	}
	return out
}

// Tree is the tree to draw, worked out with the current state and results.
func (r *Runtime) Tree() (*Element, []Problem) {
	ev := r.eval()
	root := ev.Root(r.parsed)
	return root, ev.Problems
}

// Problems is every problem: the parser's, the runtime's, failed fetches.
func (r *Runtime) Problems() []Problem {
	out := append([]Problem{}, r.parsed.Errors...)
	_, ps := r.Tree()
	out = append(out, ps...)
	for _, n := range r.queryOrder {
		if s := r.queries[n]; s != nil && s.err != nil {
			out = append(out, *s.err)
		}
	}
	return out
}

// QueryStatus says whether a query is fetching and whether it failed.
func (r *Runtime) QueryStatus(statement string) (bool, bool) {
	s := r.queries[statement]
	if s == nil {
		return false, false
	}
	return s.inFlight != 0, s.err != nil
}

func (r *Runtime) queryValue(name string) (Value, bool) {
	st, ok := r.queries[name]
	if !ok {
		return Null(), false
	}
	if st.hasResult {
		return st.result, true
	}
	for _, q := range r.parsed.Queries {
		if q.ID == name {
			if q.Defaults == nil {
				return Null(), true
			}
			return r.eval().Eval(q.Defaults, false), true
		}
	}
	return Null(), false
}

// page is the runtime as the evaluator's host.
type page struct{ r *Runtime }

func (p page) State(name string) Value { return p.r.store.values.At(name) }

func (p page) Result(name string) Value {
	if v, ok := p.r.queryValue(name); ok {
		return v
	}
	m, ok := p.r.mutations[name]
	if !ok {
		return Null()
	}
	status, data, errV := "idle", Null(), Null()
	switch m.status {
	case mutLoading:
		status = "loading"
	case mutSuccess:
		status, data = "success", m.data
	case mutError:
		status, errV = "error", Str(m.err)
	}
	out := NewMap()
	out.Set("status", Str(status))
	out.Set("data", data)
	out.Set("error", errV)
	return MapValue(out)
}

func (p page) Function(name string, args *Map) (Value, string) {
	if p.r.Functions == nil {
		return Null(), "no function " + name
	}
	return p.r.Functions(name, args)
}
