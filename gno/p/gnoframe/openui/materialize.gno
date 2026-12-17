package openui

// Lowering a statement's syntax against the library, in one pass:
// references resolved (and cycles found), component args named and checked,
// literals turned into values, and what only the runtime can work out kept as
// expressions.

// MaxLowerDepth is how deep a lowered value may nest, references followed.
const MaxLowerDepth = 200

// MaxLowerSize is how many nodes one program may lower to, references
// followed (each use counts).
const MaxLowerSize = 200000

type lowered struct {
	isNode bool
	v      Value
	n      *Node
}

type memoEntry struct {
	out  lowered
	size int
}

// orderedSet keeps names in the order added.
type orderedSet struct {
	names []string
	has   map[string]bool
}

func newOrderedSet() *orderedSet { return &orderedSet{has: map[string]bool{}} }

func (s *orderedSet) add(n string) bool {
	if s.has[n] {
		return false
	}
	s.has[n] = true
	s.names = append(s.names, n)
	return true
}

func (s *orderedSet) remove(n string) {
	if !s.has[n] {
		return
	}
	delete(s.has, n)
	out := make([]string, 0, len(s.names))
	for _, x := range s.names {
		if x != n {
			out = append(out, x)
		}
	}
	s.names = out
}

type lowerCtx struct {
	syms       map[string]*Node
	lib        *Library
	report     *Report
	unresolved []string
	unreached  *orderedSet
	visiting   map[string]bool
	memo       map[string]memoEntry
	depth      int
	size       int
	cut        bool
}

func newLowerCtx(syms map[string]*Node, lib *Library, partial bool) *lowerCtx {
	return &lowerCtx{
		syms:      syms,
		lib:       lib,
		report:    &Report{Partial: partial},
		unreached: newOrderedSet(),
		visiting:  map[string]bool{},
		memo:      map[string]memoEntry{},
	}
}

func (c *lowerCtx) cutOff(kind int) {
	if !c.cut {
		c.cut = true
		c.report.push("", "", issue{kind: kind})
	}
}

// enter counts nodes; false when past the depth or size limit.
func (c *lowerCtx) enter(cost int) bool {
	c.size += cost
	if c.size > MaxLowerSize {
		c.cutOff(issueTooLarge)
		return false
	}
	if c.depth >= MaxLowerDepth {
		c.cutOff(issueTooDeep)
		return false
	}
	return true
}

// within runs f with problems naming statement id.
func (c *lowerCtx) within(id string, f func()) {
	prev := c.report.Current
	c.report.Current = id
	f()
	c.report.Current = prev
}

func (c *lowerCtx) resolve(name string, expr bool) lowered {
	target, ok := c.syms[name]
	if !ok || c.visiting[name] {
		c.unresolved = append(c.unresolved, name)
		if expr {
			return lowered{isNode: true, n: &Node{K: NMissing, S: name}}
		}
		return lowered{v: Null()}
	}
	c.unreached.remove(name)
	if target.K == NCall && IsReserved(target.Call.Name) {
		node := &Node{K: NResult, S: name, B: target.Call.Name == "Mutation"}
		if expr {
			return lowered{isNode: true, n: node}
		}
		return lowered{v: ExprValue(node)}
	}
	key := "v:" + name
	if expr {
		key = "x:" + name
	}
	if m, ok := c.memo[key]; ok {
		// A reuse costs what the first lowering did.
		if !c.enter(m.size) {
			if expr {
				return lowered{isNode: true, n: NullNode()}
			}
			return lowered{v: Null()}
		}
		return m.out
	}
	c.visiting[name] = true
	sizeBefore := c.size
	var out lowered
	c.within(name, func() {
		before := len(c.unresolved)
		if expr {
			out = lowered{isNode: true, n: c.expr(target, nil)}
		} else {
			v := c.value(target)
			if v.K == KElem {
				el := v.E.Copy()
				el.Statement = name
				v = ElemValue(el)
			}
			out = lowered{v: v}
		}
		if len(c.unresolved) == before && !c.cut {
			c.memo[key] = memoEntry{out: out, size: c.size - sizeBefore}
		}
	})
	delete(c.visiting, name)
	return out
}

func (c *lowerCtx) runtimeCall(name string) bool {
	return c.lib.Call(name) != nil || IsReserved(name)
}

func namedArgs(params []Param, args []*Node) ([]string, []*Node) {
	keys := []string{}
	vals := []*Node{}
	for i, p := range params {
		if i >= len(args) {
			break
		}
		keys = append(keys, p.Name)
		vals = append(vals, args[i])
	}
	return keys, vals
}

// callArgs names the args of a library function or action and checks the
// literal ones. ok is false when the call is invalid.
func (c *lowerCtx) callArgs(name string, args []*Node, kind CallKind) ([]string, []*Node, bool) {
	var params []Param
	if d := c.lib.Call(name); d != nil {
		params = d.Params
	}
	if len(args) > len(params) {
		c.report.push(name, "", issue{kind: issueExcessArgs, declared: len(params), got: len(args)})
	}
	keys, vals := namedArgs(params, args)
	errorsBefore := len(c.report.Errors)
	invalid := false
	for _, p := range params {
		at := -1
		for i, k := range keys {
			if k == p.Name {
				at = i
				break
			}
		}
		lit := Null()
		if at >= 0 {
			v, ok := vals[at].Literal()
			if !ok {
				continue
			}
			lit = v
		}
		if lit.IsNull() {
			if !p.Required || p.Default != nil {
				continue
			}
			kind := issueMissingRequired
			if at >= 0 {
				kind = issueNullRequired
			}
			c.report.push(name, "/"+p.Name, issue{kind: kind, signature: Signature(name, params)})
			invalid = true
			continue
		}
		if p.Schema == nil {
			continue
		}
		res, v := checkValue(lit, *p.Schema, name, "/"+p.Name, c.lib, c.report)
		if res == checkSame {
			continue
		}
		keep := true
		if res == checkInvalid {
			d, ok, bad := resolveInvalid(p.Required, p.Default)
			if bad {
				invalid = true
				continue
			}
			keep = ok
			v = d
		}
		if keep {
			vals[at] = NodeOf(v)
		} else {
			keys = append(append([]string{}, keys[:at]...), keys[at+1:]...)
			vals = append(append([]*Node{}, vals[:at]...), vals[at+1:]...)
		}
	}
	// An action never runs with a value the model did not write.
	if kind == KindAction && len(c.report.Errors) > errorsBefore {
		invalid = true
	}
	return keys, vals, !invalid
}

func copyCall(call *Call, args []*Node) *Call {
	return &Call{Name: call.Name, Args: args, NamedKeys: call.NamedKeys, NamedVals: call.NamedVals, HasNamed: call.HasNamed, Func: call.Func}
}

func (c *lowerCtx) lowerCall(call *Call, scoped map[string]bool) *Node {
	args := make([]*Node, 0, len(call.Args))
	for _, a := range call.Args {
		args = append(args, c.expr(a, scoped))
	}
	def := c.lib.Call(call.Name)
	if def == nil || def.Lazy {
		return &Node{K: NCall, Call: copyCall(call, args)}
	}
	var keys []string
	var vals []*Node
	ok := true
	if def.Builtin {
		keys, vals = namedArgs(def.Params, args)
	} else {
		keys, vals, ok = c.callArgs(call.Name, args, def.Kind)
	}
	if ok {
		nc := copyCall(call, args)
		nc.NamedKeys, nc.NamedVals, nc.HasNamed = keys, vals, true
		return &Node{K: NCall, Call: nc}
	}
	if def.Kind == KindAction {
		// An invalid action is an empty plan.
		return &Node{K: NCall, Call: &Call{Name: "Action", Args: []*Node{{K: NList}}}}
	}
	return NullNode()
}

// lowerEach handles @Each(array, var, template): the loop variable is in
// scope inside its template.
func (c *lowerCtx) lowerEach(call *Call, scoped map[string]bool) *Node {
	def := c.lib.Call(call.Name)
	if def == nil || def.Kind != KindFunction || !def.Lazy || len(call.Args) < 3 {
		return nil
	}
	v := call.Args[1]
	if v.K != NRef && v.K != NStr {
		return nil
	}
	inner := map[string]bool{}
	for k := range scoped {
		inner[k] = true
	}
	inner[v.S] = true
	args := make([]*Node, 0, len(call.Args))
	for i, a := range call.Args {
		if i == 1 {
			args = append(args, a)
		} else {
			args = append(args, c.expr(a, inner))
		}
	}
	return &Node{K: NCall, Call: copyCall(call, args)}
}

func (c *lowerCtx) expr(node *Node, scoped map[string]bool) *Node {
	if !c.enter(1) {
		return NullNode()
	}
	c.depth++
	out := c.exprIn(node, scoped)
	c.depth--
	return out
}

func (c *lowerCtx) exprIn(node *Node, scoped map[string]bool) *Node {
	switch node.K {
	case NTooDeep:
		c.cutOff(issueTooDeep)
		return NullNode()
	case NRef:
		if scoped[node.S] {
			return node
		}
		r := c.resolve(node.S, true)
		if r.isNode {
			return r.n
		}
		return NodeOf(r.v)
	case NCall:
		call := node.Call
		if call.Func && !c.runtimeCall(call.Name) {
			c.report.push(call.Name, "", issue{kind: issueUnknownFunction})
			return NullNode()
		}
		if each := c.lowerEach(call, scoped); each != nil {
			return each
		}
		if c.runtimeCall(call.Name) {
			return c.lowerCall(call, scoped)
		}
		args := make([]*Node, 0, len(call.Args))
		for _, a := range call.Args {
			args = append(args, c.expr(a, scoped))
		}
		if def := c.lib.Component(call.Name); def != nil {
			nc := copyCall(call, args)
			nc.NamedKeys, nc.NamedVals = namedArgs(def.Params, args)
			nc.HasNamed = true
			return &Node{K: NCall, Call: nc}
		}
		c.report.push(call.Name, "", issue{kind: issueUnknownComponent, available: c.lib.ComponentNames()})
		return &Node{K: NCall, Call: copyCall(call, args)}
	case NList:
		items := make([]*Node, 0, len(node.Items))
		for _, it := range node.Items {
			items = append(items, c.expr(it, scoped))
		}
		return &Node{K: NList, Items: items}
	case NMap:
		items := make([]*Node, 0, len(node.Items))
		for _, it := range node.Items {
			items = append(items, c.expr(it, scoped))
		}
		return &Node{K: NMap, Keys: node.Keys, Items: items}
	case NBin:
		return &Node{K: NBin, Op: node.Op, A: c.expr(node.A, scoped), B2: c.expr(node.B2, scoped)}
	case NNot, NNeg:
		return &Node{K: node.K, A: c.expr(node.A, scoped)}
	case NCond:
		return &Node{K: NCond, A: c.expr(node.A, scoped), B2: c.expr(node.B2, scoped), C: c.expr(node.C, scoped)}
	case NMember:
		return &Node{K: NMember, A: c.expr(node.A, scoped), S: node.S}
	case NIndex:
		return &Node{K: NIndex, A: c.expr(node.A, scoped), B2: c.expr(node.B2, scoped)}
	case NAssign:
		return &Node{K: NAssign, S: node.S, B2: c.expr(node.B2, scoped)}
	}
	return node
}

// value lowers a node to a value: components built and checked, literals
// plain, the rest kept for the runtime.
func (c *lowerCtx) value(node *Node) Value {
	if !c.enter(1) {
		return Null()
	}
	c.depth++
	out := c.valueIn(node)
	c.depth--
	return out
}

func (c *lowerCtx) valueIn(node *Node) Value {
	switch node.K {
	case NTooDeep:
		c.cutOff(issueTooDeep)
		return Null()
	case NRef:
		r := c.resolve(node.S, false)
		if r.isNode {
			return ExprValue(r.n)
		}
		return r.v
	case NStr:
		return Str(node.S)
	case NNum:
		return Num(node.N)
	case NBool:
		return Bool(node.B)
	case NNull, NMissing:
		return Null()
	case NLit:
		return *node.Lit
	case NList:
		out := []Value{}
		for _, it := range node.Items {
			if it.K == NMissing {
				continue
			}
			v := c.value(it)
			// A dropped component, or an unresolved reference, leaves no hole.
			if v.IsNull() && (it.K == NCall || it.K == NRef) {
				continue
			}
			out = append(out, v)
		}
		return List(out)
	case NMap:
		m := NewMap()
		for i, it := range node.Items {
			m.Set(node.Keys[i], c.value(it))
		}
		return MapValue(m)
	case NCall:
		return c.component(node.Call)
	}
	return ExprValue(c.expr(node, nil))
}

func (c *lowerCtx) component(call *Call) Value {
	name := call.Name
	if call.Func && !c.runtimeCall(name) {
		c.report.push(name, "", issue{kind: issueUnknownFunction})
		return Null()
	}
	if IsReserved(name) {
		c.report.push(name, "", issue{kind: issueInlineReserved})
		return Null()
	}
	if c.runtimeCall(name) {
		node := c.lowerEach(call, nil)
		if node == nil {
			node = c.lowerCall(call, nil)
		}
		return ExprValue(node)
	}
	def := c.lib.Component(name)
	if def == nil {
		c.report.push(name, "", issue{kind: issueUnknownComponent, available: c.lib.ComponentNames()})
		return Null()
	}
	props := NewMap()
	drop := false
	for i, param := range def.Params {
		if i >= len(call.Args) {
			break
		}
		value := c.value(call.Args[i])
		props.Set(param.Name, value)
		if param.Schema == nil {
			continue
		}
		res, v := checkValue(value, *param.Schema, name, "/"+param.Name, c.lib, c.report)
		switch res {
		case checkChanged:
			props.Set(param.Name, v)
		case checkInvalid:
			d, ok, bad := resolveInvalid(param.Required, param.Default)
			switch {
			case bad:
				drop = true
			case ok:
				props.Set(param.Name, d)
			default:
				props.Delete(param.Name)
			}
		}
	}
	if len(call.Args) > len(def.Params) {
		c.report.push(name, "", issue{kind: issueExcessArgs, declared: len(def.Params), got: len(call.Args)})
	}
	missing := []Param{}
	for _, p := range def.Params {
		if !p.Required {
			continue
		}
		if v, has := props.Get(p.Name); !has || v.IsNull() {
			if p.Default != nil {
				props.Set(p.Name, *p.Default)
			} else {
				missing = append(missing, p)
			}
		}
	}
	if len(missing) > 0 {
		for _, p := range missing {
			kind := issueMissingRequired
			if props.Has(p.Name) {
				kind = issueNullRequired
			}
			c.report.push(name, "/"+p.Name, issue{kind: kind, signature: Signature(name, def.Params)})
		}
		return Null()
	}
	if drop {
		return Null()
	}
	dyn := false
	for _, k := range props.Keys() {
		if isDynamic(props.At(k)) {
			dyn = true
		}
	}
	return ElemValue(&Element{Name: name, Props: props, Partial: c.report.Partial, Dynamic: dyn})
}

// isDynamic reports whether a value still needs evaluating.
func isDynamic(v Value) bool {
	switch v.K {
	case KExpr:
		return true
	case KList:
		for _, it := range v.L {
			if isDynamic(it) {
				return true
			}
		}
	case KElem:
		return v.E.Dynamic
	case KMap:
		// {steps: [...]} is evaluated too, so data cannot pose as an action.
		if v.M.At("steps").K == KList {
			return true
		}
		for _, k := range v.M.Keys() {
			if isDynamic(v.M.At(k)) {
				return true
			}
		}
	}
	return false
}
