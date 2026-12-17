package openui

// A program (spec 2): statements classified, the entry picked, references
// resolved, and what the page needs to run: state defaults, queries,
// mutations.

// Statement kinds (spec 2.1).
const (
	StmtValue = iota
	StmtState
	StmtQuery
	StmtMutation
)

// Statement is a classified statement.
type Statement struct {
	Kind int
	ID   string
	Expr *Node   // the right side (a state's default)
	Args []*Node // Query and Mutation args
}

func classify(raw RawStatement, expr *Node) Statement {
	if expr.K == NCall && IsReserved(expr.Call.Name) {
		kind := StmtMutation
		if expr.Call.Name == "Query" {
			kind = StmtQuery
		}
		return Statement{Kind: kind, ID: raw.ID, Expr: expr, Args: expr.Call.Args}
	}
	if raw.State {
		return Statement{Kind: StmtState, ID: raw.ID, Expr: expr}
	}
	return Statement{Kind: StmtValue, ID: raw.ID, Expr: expr}
}

// QueryInfo is name = Query(tool, args, defaults, refreshSeconds?), lowered.
type QueryInfo struct {
	ID       string
	Tool     *Node
	Args     *Node
	Defaults *Node
	Refresh  *Node
	Deps     []string // the $names its args read
	WaitsFor []string // the queries whose results its tool or args read
}

// MutationInfo is name = Mutation(tool, args), lowered.
type MutationInfo struct {
	ID   string
	Tool *Node
	Args *Node
}

// StatementMap keeps statements by name; a later definition wins where the
// first one was.
type StatementMap struct {
	Order []string
	ByID  map[string]Statement
}

// NewStatementMap makes an empty map.
func NewStatementMap() *StatementMap { return &StatementMap{ByID: map[string]Statement{}} }

// Insert adds or replaces a statement.
func (m *StatementMap) Insert(s Statement) {
	if _, ok := m.ByID[s.ID]; !ok {
		m.Order = append(m.Order, s.ID)
	}
	m.ByID[s.ID] = s
}

// Has reports a name.
func (m *StatementMap) Has(id string) bool {
	_, ok := m.ByID[id]
	return ok
}

// Clone copies the map.
func (m *StatementMap) Clone() *StatementMap {
	out := NewStatementMap()
	for _, id := range m.Order {
		out.Insert(m.ByID[id])
	}
	return out
}

// Parsed is a parsed program.
type Parsed struct {
	Root       *Element
	RootExpr   *Node // an entry only the runtime can pick (root = $t ? A : B)
	Incomplete bool  // the text ended inside a string or a bracket
	Unresolved []string
	Orphans    []string
	Count      int
	Errors     []Problem
	State      *Map // $name -> default
	Queries    []QueryInfo
	Mutations  []MutationInfo
	Cycles     []string // queries in a cycle: they never run
	Statements *StatementMap
}

func emptyParsed(incomplete bool) *Parsed {
	return &Parsed{Incomplete: incomplete, State: NewMap(), Statements: NewStatementMap()}
}

// Statements splits prepared text into parsed statements.
func Statements(text string) []Statement {
	raws := Split(Tokenize(text))
	out := make([]Statement, 0, len(raws))
	for _, raw := range raws {
		out = append(out, classify(raw, Expression(raw.Tokens)))
	}
	return out
}

// Parse reads a whole text at once.
func Parse(input string, lib *Library) *Parsed {
	prepared := Prepare(input)
	if prepared == "" {
		return emptyParsed(true)
	}
	text, incomplete := AutoClose(prepared)
	list := Statements(text)
	if len(list) == 0 {
		return emptyParsed(incomplete)
	}
	m := NewStatementMap()
	for _, s := range list {
		m.Insert(s)
	}
	return build(m, incomplete, len(m.Order), lib, nil)
}

// partialRef is a $name at the very end of streamed text that may still
// grow, and the statements it is in.
type partialRef struct {
	name       string
	statements map[string]bool
}

func stateRefs(node *Node) []string {
	out := []string{}
	seen := map[string]bool{}
	node.Walk(func(n *Node) {
		if n.K == NState && !seen[n.S] {
			seen[n.S] = true
			out = append(out, n.S)
		}
	})
	return out
}

func queryReads(nodes []*Node) []string {
	out := []string{}
	seen := map[string]bool{}
	for _, n := range nodes {
		if n == nil {
			continue
		}
		n.Walk(func(x *Node) {
			if x.K == NResult && !x.B && !seen[x.S] {
				seen[x.S] = true
				out = append(out, x.S)
			}
		})
	}
	return out
}

// queryCycles finds loops of queries that read each other's results,
// members in statement order.
func queryCycles(queries []QueryInfo) [][]string {
	order := map[string]int{}
	for i, q := range queries {
		order[q.ID] = i
	}
	done := map[string]bool{}
	path := []string{}
	cycles := [][]string{}
	var visit func(id string)
	visit = func(id string) {
		path = append(path, id)
		var reads []string
		if i, ok := order[id]; ok {
			reads = queries[i].WaitsFor
		}
		for _, dep := range reads {
			at := -1
			for i, p := range path {
				if p == dep {
					at = i
					break
				}
			}
			if at >= 0 {
				cycle := append([]string{}, path[at:]...)
				sortByOrder(cycle, order)
				cycles = append(cycles, cycle)
			} else if _, known := order[dep]; known && !done[dep] {
				visit(dep)
			}
		}
		path = path[:len(path)-1]
		done[id] = true
	}
	for _, q := range queries {
		if !done[q.ID] {
			visit(q.ID)
		}
	}
	return cycles
}

func sortByOrder(names []string, order map[string]int) {
	rank := func(n string) int {
		if i, ok := order[n]; ok {
			return i
		}
		return 1 << 30
	}
	for i := 1; i < len(names); i++ {
		for j := i; j > 0 && rank(names[j]) < rank(names[j-1]); j-- {
			names[j], names[j-1] = names[j-1], names[j]
		}
	}
}

// defaultsHost reads the defaults declared so far; query results are null.
type defaultsHost struct{ m *Map }

func (h defaultsHost) State(name string) Value  { return h.m.At(name) }
func (h defaultsHost) Result(name string) Value { return Null() }
func (h defaultsHost) Function(name string, args *Map) (Value, string) {
	return Null(), "no implementation of @" + name
}

// stateDefault works a state default out once, with the built-ins and the
// defaults above it (spec 5.1).
func stateDefault(value Value, declared *Map, lib *Library) Value {
	switch value.K {
	case KExpr:
		onlyBuiltins := true
		value.X.Walk(func(n *Node) {
			if n.K != NCall {
				return
			}
			d := lib.Call(n.Call.Name)
			if d == nil || !d.Builtin || d.Kind != KindFunction {
				onlyBuiltins = false
			}
		})
		if !onlyBuiltins {
			return Null()
		}
		return NewEval(lib, defaultsHost{declared}).Eval(value.X, false)
	case KList:
		items := make([]Value, 0, len(value.L))
		for _, it := range value.L {
			items = append(items, stateDefault(it, declared, lib))
		}
		return List(items)
	case KMap:
		m := NewMap()
		for _, k := range value.M.Keys() {
			m.Set(k, stateDefault(value.M.At(k), declared, lib))
		}
		return MapValue(m)
	}
	return value
}

// componentCall is the name of a call to a library component: not a
// function, built-in, Query or Mutation.
func componentCall(node *Node) (string, bool) {
	if node == nil || node.K != NCall {
		return "", false
	}
	c := node.Call
	if c.Func || IsBuiltin(c.Name) || IsReserved(c.Name) {
		return "", false
	}
	return c.Name, true
}

func argAt(args []*Node, i int) *Node {
	if i < len(args) {
		return args[i]
	}
	return nil
}

// build makes the result from the statements (spec 2.2 to 2.4).
func build(m *StatementMap, incomplete bool, count int, lib *Library, partial *partialRef) *Parsed {
	entry, fallback, hasEntry := "", false, false
	if m.Has("root") {
		entry, hasEntry = "root", true
	} else if lib.Root != "" {
		for _, id := range m.Order {
			s := m.ByID[id]
			if s.Kind != StmtValue {
				continue
			}
			if name, ok := componentCall(s.Expr); ok && name == lib.Root {
				entry, fallback, hasEntry = id, true, true
				break
			}
		}
	}
	syms := map[string]*Node{}
	for _, id := range m.Order {
		syms[id] = m.ByID[id].Expr
	}
	ctx := newLowerCtx(syms, lib, incomplete)
	for _, id := range m.Order {
		if (hasEntry && id == entry) || m.ByID[id].Kind != StmtValue {
			continue
		}
		ctx.unreached.add(id)
	}
	ctx.report.Current = entry
	var root *Element
	var rootExpr *Node
	if hasEntry {
		v := ctx.value(syms[entry])
		switch v.K {
		case KElem:
			root = v.E.Copy()
			root.Statement = entry
		case KExpr:
			hasComponent := false
			v.X.Walk(func(n *Node) {
				if _, ok := componentCall(n); ok {
					hasComponent = true
				}
			})
			if hasComponent {
				rootExpr = v.X
			}
		}
	}

	// State, queries and mutations.
	state := NewMap()
	queries := []QueryInfo{}
	mutations := []MutationInfo{}
	for _, id := range m.Order {
		s := m.ByID[id]
		switch s.Kind {
		case StmtState:
			low := ctx.value(s.Expr)
			state.Set(id, stateDefault(low, state, lib))
		case StmtQuery:
			var a []*Node
			ctx.within(id, func() {
				for _, x := range s.Args {
					a = append(a, ctx.expr(x, nil))
				}
			})
			q := QueryInfo{ID: id, Tool: argAt(a, 0), Args: argAt(a, 1), Defaults: argAt(a, 2), Refresh: argAt(a, 3)}
			q.Deps = []string{}
			if q.Args != nil {
				q.Deps = stateRefs(q.Args)
			}
			q.WaitsFor = queryReads([]*Node{q.Tool, q.Args})
			queries = append(queries, q)
		case StmtMutation:
			var a []*Node
			ctx.within(id, func() {
				for _, x := range s.Args {
					a = append(a, ctx.expr(x, nil))
				}
			})
			mutations = append(mutations, MutationInfo{ID: id, Tool: argAt(a, 0), Args: argAt(a, 1)})
		}
	}
	cycles := []string{}
	for _, cycle := range queryCycles(queries) {
		for _, c := range cycle {
			found := false
			for _, x := range cycles {
				if x == c {
					found = true
				}
			}
			if !found {
				cycles = append(cycles, c)
			}
		}
		cy := cycle
		ctx.within(cycle[0], func() {
			ctx.report.push("Query", "", issue{kind: issueQueryCycle, cycle: cy})
		})
	}
	// A $name used and not declared is declared with null.
	for _, id := range m.Order {
		s := m.ByID[id]
		nodes := []*Node{s.Expr}
		if s.Kind == StmtQuery || s.Kind == StmtMutation {
			nodes = s.Args
		}
		for _, node := range nodes {
			for _, dep := range stateRefs(node) {
				if partial != nil && partial.name == dep && partial.statements[id] {
					continue
				}
				if !state.Has(dep) {
					state.Set(dep, Null())
				}
			}
		}
	}

	ctx.report.Current = entry
	rootName := lib.Root
	if !hasEntry {
		ctx.report.push(rootName, "", issue{kind: issueNoRoot, reason: noRootMissing})
	} else {
		resolves := false
		node := syms[entry]
		seen := map[string]bool{}
		for node != nil && node.K == NRef {
			if seen[node.S] {
				break
			}
			seen[node.S] = true
			node = syms[node.S]
		}
		_, resolves = componentCall(node)
		if root == nil && rootExpr == nil && !resolves {
			ctx.report.push(rootName, "", issue{kind: issueNoRoot, reason: noRootNotComponent})
		} else if fallback {
			reason := noRootMissing
			if root != nil {
				reason = noRootFallback
			}
			ctx.report.push(rootName, "", issue{kind: issueNoRoot, reason: reason})
		}
	}
	orphans := []string{}
	if hasEntry {
		orphans = append(orphans, ctx.unreached.names...)
	}
	unresolved := ctx.unresolved
	if unresolved == nil {
		unresolved = []string{}
	}
	return &Parsed{
		Root:       root,
		RootExpr:   rootExpr,
		Incomplete: incomplete,
		Unresolved: unresolved,
		Orphans:    orphans,
		Count:      count,
		Errors:     ctx.report.Errors,
		State:      state,
		Queries:    queries,
		Mutations:  mutations,
		Cycles:     cycles,
		Statements: m,
	}
}
