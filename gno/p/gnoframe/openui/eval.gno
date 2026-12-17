package openui

import "math"

// Evaluation (spec 3, 6.3): expressions to values, action props to plans, a
// parsed tree to a tree of plain props ready to draw.

// Host is what the evaluator asks of the page it runs in.
type Host interface {
	// State is a $name's value (null when unset).
	State(name string) Value
	// Result is a query's or mutation's result by statement name.
	Result(name string) Value
	// Function runs one of the library's functions; a non-empty error
	// string means it failed.
	Function(name string, args *Map) (Value, string)
}

// MaxEvalSteps is how many steps one evaluation may take.
const MaxEvalSteps = 1000000

type evalAt struct {
	component string
	statement string
	prop      string
}

type local struct {
	name string
	v    Value
}

// Eval works expressions out against a host.
type Eval struct {
	Lib      *Library
	Host     Host
	steps    int
	locals   []local
	at       evalAt
	Problems []Problem
}

// NewEval makes an evaluator.
func NewEval(lib *Library, host Host) *Eval { return &Eval{Lib: lib, Host: host} }

func (e *Eval) report(message string) {
	p := Problem{Source: "runtime", Code: "runtime-error",
		Message: "Evaluating prop \"" + e.at.prop + "\" on " + e.at.component + " failed: " + message}
	p.Component = e.at.component
	p.StatementID = e.at.statement
	p.Hint = "Check the expression used for prop \"" + e.at.prop + "\""
	e.Problems = append(e.Problems, p)
}

func (e *Eval) resolve(name string) Value {
	for i := len(e.locals) - 1; i >= 0; i-- {
		if e.locals[i].name == name {
			return e.locals[i].v
		}
	}
	return e.Host.Result(name)
}

func (e *Eval) step() bool {
	e.steps++
	if e.steps == MaxEvalSteps+1 {
		e.Problems = append(e.Problems, Problem{Source: "runtime", Code: "too-large",
			Message: "The page took too long to work out; the rest is left out",
			Hint:    "Use smaller lists, and fewer nested @Each"})
	}
	return e.steps <= MaxEvalSteps
}

// Eval works a node out. schema: component props are worked out as the
// tree's are (bindings made, state read).
func (e *Eval) Eval(node *Node, schema bool) Value {
	if node == nil || !e.step() {
		return Null()
	}
	switch node.K {
	case NTooDeep, NNull, NMissing:
		return Null()
	case NStr:
		return Str(node.S)
	case NNum:
		return Num(node.N)
	case NBool:
		return Bool(node.B)
	case NLit:
		return *node.Lit
	case NState:
		return e.Host.State(node.S)
	case NRef, NResult:
		return e.resolve(node.S)
	case NList:
		items := make([]Value, 0, len(node.Items))
		for _, it := range node.Items {
			items = append(items, e.Eval(it, false))
		}
		return List(items)
	case NMap:
		m := NewMap()
		for i, it := range node.Items {
			m.Set(node.Keys[i], e.Eval(it, false))
		}
		return MapValue(m)
	case NCall:
		return e.call(node.Call, schema)
	case NBin:
		if node.Op == OpAnd {
			left := e.Eval(node.A, false)
			if Truthy(left) {
				return e.Eval(node.B2, false)
			}
			return left
		}
		if node.Op == OpOr {
			left := e.Eval(node.A, false)
			if Truthy(left) {
				return left
			}
			return e.Eval(node.B2, false)
		}
		return binary(node.Op, e.Eval(node.A, false), e.Eval(node.B2, false))
	case NNot:
		return Bool(!Truthy(e.Eval(node.A, false)))
	case NNeg:
		return Num(-ToNumber(e.Eval(node.A, false)))
	case NCond:
		if Truthy(e.Eval(node.A, false)) {
			return e.Eval(node.B2, false)
		}
		return e.Eval(node.C, false)
	case NMember:
		return member(e.Eval(node.A, false), node.S)
	case NIndex:
		return index(e.Eval(node.A, false), e.Eval(node.B2, false))
	case NAssign:
		return BindValue(node.S)
	}
	return Null()
}

func (e *Eval) args(call *Call) *Map {
	keys, vals := call.NamedKeys, call.NamedVals
	if !call.HasNamed {
		keys, vals = nil, nil
		if d := e.Lib.Call(call.Name); d != nil {
			keys, vals = namedArgs(d.Params, call.Args)
		}
	}
	m := NewMap()
	for i, k := range keys {
		m.Set(k, e.Eval(vals[i], false))
	}
	return m
}

func (e *Eval) call(call *Call, schema bool) Value {
	name := call.Name
	def := e.Lib.Call(name)
	if def != nil && def.Builtin && def.Kind == KindFunction {
		if def.Lazy {
			return e.each(call.Args, schema)
		}
		if v, ok := callBuiltin(name, e.args(call)); ok {
			return v
		}
		return Null()
	}
	if def != nil && def.Builtin && def.Kind == KindAction {
		return PlanValue(e.action(call))
	}
	if f := e.Lib.Function(name); f != nil {
		args, ok := e.libraryArgs(call, f.ParamsSchema)
		if !ok {
			return Null()
		}
		checked, ok := e.checkValue(MapValue(args), f.ParamsSchema, name, "")
		if !ok || checked.K != KMap {
			return Null()
		}
		result, err := e.Host.Function(name, checked.M)
		if err != "" {
			e.report("@" + name + " threw: " + err)
			return Null()
		}
		out, ok := e.checkValue(result, f.Returns, name, "/returns")
		if !ok {
			return Null()
		}
		return out
	}
	if a := e.Lib.Action(name); a != nil {
		// Any invalid arg is an empty plan, even an optional one with a default.
		args, ok := e.libraryArgs(call, a.ParamsSchema)
		if !ok {
			return PlanValue(&Plan{})
		}
		report := &Report{}
		params := MapValue(args)
		if a.ParamsSchema != nil {
			res, v := checkValue(params, *a.ParamsSchema, name, "", e.Lib, report)
			switch res {
			case checkChanged:
				params = v
			case checkInvalid:
				params = Null()
			}
		}
		for _, p := range report.Errors {
			e.report("@" + name + ": " + p.Message)
		}
		if params.K == KMap && len(report.Errors) == 0 {
			return PlanValue(&Plan{Steps: []Step{{K: StepCustom, Name: name, Params: params.M}}})
		}
		return PlanValue(&Plan{})
	}
	if call.HasNamed {
		comp := e.Lib.Component(name)
		props := NewMap()
		for i, key := range call.NamedKeys {
			val := call.NamedVals[i]
			bindable := comp != nil && isBindable(comp, key)
			var v Value
			switch {
			case val.K == NState && bindable && schema:
				v = BindValue(val.S)
			case val.K == NState && schema:
				v = e.Host.State(val.S)
			case val.K == NState:
				v = ExprValue(val)
			default:
				v = e.Eval(val, schema)
			}
			props.Set(key, v)
		}
		el := &Element{Name: name, Props: props, Dynamic: true}
		if schema {
			for _, k := range props.Keys() {
				v := props.At(k)
				switch v.K {
				case KElem:
					props.Set(k, ElemValue(e.Element(v.E)))
				case KList:
					items := make([]Value, len(v.L))
					for i, it := range v.L {
						if it.K == KElem {
							items[i] = ElemValue(e.Element(it.E))
						} else {
							items[i] = it
						}
					}
					props.Set(k, List(items))
				}
			}
		}
		return ElemValue(el)
	}
	return Null()
}

func isBindable(c *Component, key string) bool {
	for _, p := range c.Params {
		if p.Name == key {
			return p.Bindable
		}
	}
	return false
}

// libraryArgs names a library call's args; an explicit null for an optional
// param is left out, so its default applies. ok is false when a required one
// is null with no default.
func (e *Eval) libraryArgs(call *Call, params *Value) (*Map, bool) {
	props := NewMap()
	required := map[string]bool{}
	if params != nil && params.K == KMap {
		if p := params.M.At("properties"); p.K == KMap {
			props = p.M
		}
		if r := params.M.At("required"); r.K == KList {
			for _, x := range r.L {
				if x.K == KStr {
					required[x.S] = true
				}
			}
		}
	}
	keys, vals := call.NamedKeys, call.NamedVals
	if !call.HasNamed {
		keys, vals = nil, nil
		for i, k := range props.Keys() {
			if i >= len(call.Args) {
				break
			}
			keys = append(keys, k)
			vals = append(vals, call.Args[i])
		}
	}
	args := NewMap()
	for i, k := range keys {
		v := e.Eval(vals[i], false)
		if v.IsNull() && !required[k] {
			continue
		}
		args.Set(k, v)
	}
	for k := range required {
		if v, ok := args.Get(k); (!ok || v.IsNull()) && DefaultOf(props.At(k)) == nil {
			return nil, false
		}
	}
	return args, true
}

// checkValue checks value against schema and reports problems; ok is false
// when invalid.
func (e *Eval) checkValue(value Value, schema *Value, name, path string) (Value, bool) {
	if schema == nil {
		return value, true
	}
	report := &Report{}
	res, v := checkValue(value, *schema, name, path, e.Lib, report)
	for _, p := range report.Errors {
		e.report("@" + name + ": " + p.Message)
	}
	switch res {
	case checkSame:
		return value, true
	case checkChanged:
		return v, true
	}
	return Null(), false
}

// action turns a built-in action into a one-step plan, an invalid one into
// an empty plan, and Action([...]) into its steps flattened.
func (e *Eval) action(call *Call) *Plan {
	switch call.Name {
	case "Action":
		list := List(nil)
		if len(call.Args) > 0 {
			list = e.Eval(call.Args[0], false)
		}
		steps := []Step{}
		if list.K == KList {
			for _, v := range list.L {
				if v.K == KPlan {
					steps = append(steps, v.P.Steps...)
				}
			}
		}
		return &Plan{Steps: steps}
	case "ToAssistant":
		args := e.args(call)
		msg := args.At("message")
		message := ""
		if !msg.IsNull() {
			message = ToString(msg)
		}
		st := Step{K: StepToAssistant, Message: message}
		if c := args.At("context"); !c.IsNull() {
			cc := c
			st.Context = &cc
		}
		return &Plan{Steps: []Step{st}}
	case "OpenUrl":
		u := e.args(call).At("url")
		url := ""
		if !u.IsNull() {
			url = ToString(u)
		}
		return &Plan{Steps: []Step{{K: StepOpenUrl, URL: url}}}
	case "Run":
		if len(call.Args) > 0 && call.Args[0].K == NResult {
			a := call.Args[0]
			return &Plan{Steps: []Step{{K: StepRun, Statement: a.S, Mutation: a.B}}}
		}
	case "Set":
		if len(call.Args) >= 2 && call.Args[0].K == NState {
			return &Plan{Steps: []Step{{K: StepSet, Target: call.Args[0].S, SetValue: call.Args[1]}}}
		}
	case "Reset":
		targets := []string{}
		for _, a := range call.Args {
			if a.K == NState {
				targets = append(targets, a.S)
			}
		}
		if len(targets) > 0 {
			return &Plan{Steps: []Step{{K: StepReset, Targets: targets}}}
		}
	}
	return &Plan{}
}

// each runs @Each(array, var, template): the template once per element, the
// element put in first so an action in it captures its own.
func (e *Eval) each(args []*Node, schema bool) Value {
	if len(args) < 3 {
		return List(nil)
	}
	items := e.Eval(args[0], false)
	if items.K != KList {
		return List(nil)
	}
	if args[1].K != NRef && args[1].K != NStr {
		return List(nil)
	}
	v := args[1].S
	out := make([]Value, 0, len(items.L))
	for _, item := range items.L {
		template := substitute(args[2], v, item)
		e.locals = append(e.locals, local{name: v, v: item})
		r := e.Eval(template, schema)
		e.locals = e.locals[:len(e.locals)-1]
		if r.K == KElem && schema {
			r = ElemValue(e.Element(r.E))
		}
		out = append(out, r)
	}
	return List(out)
}

// Element works a component's props out: bindings kept on bindable props,
// everything else a plain value.
func (e *Eval) Element(el *Element) *Element {
	if !el.Dynamic || !e.step() {
		return el
	}
	comp := e.Lib.Component(el.Name)
	props := NewMap()
	for _, key := range el.Props.Keys() {
		bindable := comp != nil && isBindable(comp, key)
		prev := e.at
		e.at = evalAt{component: el.Name, statement: el.Statement, prop: key}
		v := e.prop(el.Props.At(key), bindable)
		e.at = prev
		props.Set(key, v)
	}
	out := el.Copy()
	out.Props = props
	return out
}

func (e *Eval) prop(value Value, bindable bool) Value {
	switch value.K {
	case KBind:
		if !bindable {
			return e.Host.State(value.S)
		}
		return value
	case KExpr:
		if value.X.K == NState && bindable {
			return BindValue(value.X.S)
		}
		r := e.Eval(value.X, true)
		switch r.K {
		case KElem:
			return ElemValue(e.Element(r.E))
		case KList:
			items := make([]Value, len(r.L))
			for i, it := range r.L {
				if it.K == KElem {
					items[i] = ElemValue(e.Element(it.E))
				} else {
					items[i] = it
				}
			}
			return List(items)
		case KBind:
			if !bindable {
				return e.Host.State(r.S)
			}
		}
		return r
	case KList:
		items := make([]Value, len(value.L))
		for i, it := range value.L {
			items[i] = e.prop(it, bindable)
		}
		return List(items)
	case KElem:
		return ElemValue(e.Element(value.E))
	case KMap:
		anyObject := false
		for _, k := range value.M.Keys() {
			if value.M.At(k).IsObject() {
				anyObject = true
			}
		}
		if anyObject {
			m := NewMap()
			for _, k := range value.M.Keys() {
				m.Set(k, e.prop(value.M.At(k), bindable))
			}
			return MapValue(m)
		}
	}
	return value
}

// Root is the entry's tree, worked out; nil when nothing renders.
func (e *Eval) Root(p *Parsed) *Element {
	if p.Root != nil {
		return e.Element(p.Root)
	}
	if p.RootExpr == nil {
		return nil
	}
	v := e.Eval(p.RootExpr, true)
	if v.K == KElem {
		return e.Element(v.E)
	}
	e.Problems = append(e.Problems, Problem{Source: "runtime", Code: "no-root",
		Message: "root does not evaluate to a component", StatementID: "root"})
	return nil
}

func binary(op Op, l, r Value) Value {
	switch op {
	case OpAdd:
		if l.K == KStr || r.K == KStr {
			text := func(v Value) string {
				if v.IsNull() {
					return ""
				}
				return ToString(v)
			}
			return Str(text(l) + text(r))
		}
		return Num(ToNumber(l) + ToNumber(r))
	case OpSub:
		return Num(ToNumber(l) - ToNumber(r))
	case OpMul:
		return Num(ToNumber(l) * ToNumber(r))
	case OpDiv:
		if ToNumber(r) == 0 {
			return Num(0)
		}
		return Num(ToNumber(l) / ToNumber(r))
	case OpRem:
		if ToNumber(r) == 0 {
			return Num(0)
		}
		return Num(math.Mod(ToNumber(l), ToNumber(r)))
	case OpEq:
		return Bool(LooseEq(l, r))
	case OpNe:
		return Bool(!LooseEq(l, r))
	case OpGt:
		return Bool(ToNumber(l) > ToNumber(r))
	case OpLt:
		return Bool(ToNumber(l) < ToNumber(r))
	case OpGe:
		return Bool(ToNumber(l) >= ToNumber(r))
	case OpLe:
		return Bool(ToNumber(l) <= ToNumber(r))
	}
	return Null()
}

func parseIndex(k string) (int, bool) {
	if k == "" || len(k) > 15 {
		return 0, false
	}
	n := 0
	for i := 0; i < len(k); i++ {
		if !isDigit(k[i]) {
			return 0, false
		}
		n = n*10 + int(k[i]-'0')
	}
	return n, true
}

// property is v[key] as JS reads a property, null when absent.
func property(v Value, key string) Value {
	switch v.K {
	case KMap:
		return v.M.At(key)
	case KList:
		if key == "length" {
			return Num(float64(len(v.L)))
		}
		if i, ok := parseIndex(key); ok && i < len(v.L) {
			return v.L[i]
		}
	case KStr:
		if key == "length" {
			return Num(float64(UTF16Len(v.S)))
		}
		if i, ok := parseIndex(key); ok {
			if s, found := UTF16At(v.S, i); found {
				return Str(s)
			}
		}
	}
	return Null()
}

// member is a.b (spec 3.3): on a list, the field of every element.
func member(obj Value, field string) Value {
	if obj.K == KList && field != "length" {
		out := make([]Value, len(obj.L))
		for i, it := range obj.L {
			out[i] = property(it, field)
		}
		return List(out)
	}
	if obj.K == KElem {
		return Null()
	}
	return property(obj, field)
}

// index is a[i]: lists by number, objects by string key.
func index(obj, idx Value) Value {
	if obj.IsNull() || idx.IsNull() {
		return Null()
	}
	switch obj.K {
	case KList:
		i := ToNumber(idx)
		if i >= 0 && i == math.Floor(i) && i < float64(len(obj.L)) {
			return obj.L[int(i)]
		}
		return Null()
	case KElem:
		return Null()
	}
	return property(obj, ToString(idx))
}

// substitute replaces loop variable v with value, so a deferred action
// keeps it.
func substitute(node *Node, v string, value Value) *Node {
	if node == nil {
		return nil
	}
	sub := func(n *Node) *Node { return substitute(n, v, value) }
	switch node.K {
	case NRef:
		if node.S == v {
			return NodeOf(value)
		}
	case NMember:
		o := sub(node.A)
		if o.K == NMap {
			for i, k := range o.Keys {
				if k == node.S {
					return o.Items[i]
				}
			}
		}
		return &Node{K: NMember, A: o, S: node.S}
	case NIndex:
		return &Node{K: NIndex, A: sub(node.A), B2: sub(node.B2)}
	case NBin:
		return &Node{K: NBin, Op: node.Op, A: sub(node.A), B2: sub(node.B2)}
	case NNot, NNeg:
		return &Node{K: node.K, A: sub(node.A)}
	case NCond:
		return &Node{K: NCond, A: sub(node.A), B2: sub(node.B2), C: sub(node.C)}
	case NList, NMap:
		items := make([]*Node, len(node.Items))
		for i, it := range node.Items {
			items[i] = sub(it)
		}
		return &Node{K: node.K, Keys: node.Keys, Items: items}
	case NCall:
		c := node.Call
		args := make([]*Node, len(c.Args))
		for i, a := range c.Args {
			args[i] = sub(a)
		}
		nc := &Call{Name: c.Name, Args: args, NamedKeys: c.NamedKeys, HasNamed: c.HasNamed, Func: c.Func}
		if c.NamedVals != nil {
			nc.NamedVals = make([]*Node, len(c.NamedVals))
			for i, a := range c.NamedVals {
				nc.NamedVals[i] = sub(a)
			}
		}
		return &Node{K: NCall, Call: nc}
	case NAssign:
		return &Node{K: NAssign, S: node.S, B2: sub(node.B2)}
	}
	return node
}
