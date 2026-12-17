// Package openui reads, checks and runs OpenUI Lang (spec 1.1) without any UI.
//
// It is written in the subset of Go that Gno also runs: no fmt, no generics,
// no goroutines, no reflection. The same files build as a Go package and as
// the Gno package gno.land/p/gnoframe/openui.
//
// It is a port of the MIT Rust crate openui-lang 0.1.1, which ports OpenUI's
// own @openuidev/lang-core (MIT, Copyright Thesys Inc.).
package openui

// Kind says which field of a Value holds its data.
type Kind int

const (
	KNull Kind = iota
	KBool
	KNum
	KStr
	KList
	KMap
	KElem // a component instance
	KExpr // what only the runtime can work out
	KPlan // what an action prop runs
	KBind // a two-way binding to a $name
)

// Value is what a statement, a prop or an expression gives (spec 3.1).
type Value struct {
	K Kind
	B bool
	N float64
	S string // a string, or the $name of a binding
	L []Value
	M *Map
	E *Element
	X *Node
	P *Plan
}

// Null is the null value.
func Null() Value { return Value{K: KNull} }

// Bool makes a boolean.
func Bool(b bool) Value { return Value{K: KBool, B: b} }

// Num makes a number.
func Num(n float64) Value { return Value{K: KNum, N: n} }

// Str makes a string.
func Str(s string) Value { return Value{K: KStr, S: s} }

// List makes a list.
func List(items []Value) Value {
	if items == nil {
		items = []Value{}
	}
	return Value{K: KList, L: items}
}

// MapValue makes an object value.
func MapValue(m *Map) Value {
	if m == nil {
		m = NewMap()
	}
	return Value{K: KMap, M: m}
}

// ElemValue wraps a component instance.
func ElemValue(e *Element) Value { return Value{K: KElem, E: e} }

// ExprValue wraps an expression.
func ExprValue(n *Node) Value { return Value{K: KExpr, X: n} }

// PlanValue wraps a plan.
func PlanValue(p *Plan) Value { return Value{K: KPlan, P: p} }

// BindValue makes a binding.
func BindValue(name string) Value { return Value{K: KBind, S: name} }

// IsNull reports a null.
func (v Value) IsNull() bool { return v.K == KNull }

// IsObject is JS's typeof "object" for everything that is not a primitive.
func (v Value) IsObject() bool {
	switch v.K {
	case KList, KMap, KElem, KExpr, KPlan, KBind:
		return true
	}
	return false
}

// Equal compares two values deeply.
func Equal(a, b Value) bool {
	if a.K != b.K {
		return false
	}
	switch a.K {
	case KNull:
		return true
	case KBool:
		return a.B == b.B
	case KNum:
		return a.N == b.N
	case KStr, KBind:
		return a.S == b.S
	case KList:
		if len(a.L) != len(b.L) {
			return false
		}
		for i := range a.L {
			if !Equal(a.L[i], b.L[i]) {
				return false
			}
		}
		return true
	case KMap:
		return a.M.Equal(b.M)
	case KElem:
		return a.E.Name == b.E.Name && a.E.Props.Equal(b.E.Props) && a.E.Statement == b.E.Statement
	case KExpr:
		return NodeEqual(a.X, b.X)
	case KPlan:
		return PlanEqual(a.P, b.P)
	}
	return false
}

// Map is an object that keeps its keys in the order written.
type Map struct {
	keys []string
	vals map[string]Value
}

// NewMap makes an empty map.
func NewMap() *Map { return &Map{vals: map[string]Value{}} }

// Len is the number of keys.
func (m *Map) Len() int {
	if m == nil {
		return 0
	}
	return len(m.keys)
}

// Keys are the keys in order.
func (m *Map) Keys() []string {
	if m == nil {
		return nil
	}
	return m.keys
}

// Get reads a key.
func (m *Map) Get(k string) (Value, bool) {
	if m == nil {
		return Null(), false
	}
	v, ok := m.vals[k]
	return v, ok
}

// At reads a key, null when absent.
func (m *Map) At(k string) Value {
	v, _ := m.Get(k)
	return v
}

// Has reports a key.
func (m *Map) Has(k string) bool {
	_, ok := m.Get(k)
	return ok
}

// Set writes a key, keeping the first position of an existing key.
func (m *Map) Set(k string, v Value) {
	if _, ok := m.vals[k]; !ok {
		m.keys = append(m.keys, k)
	}
	m.vals[k] = v
}

// Delete removes a key, keeping the order of the rest.
func (m *Map) Delete(k string) {
	if _, ok := m.vals[k]; !ok {
		return
	}
	delete(m.vals, k)
	for i, key := range m.keys {
		if key == k {
			out := make([]string, 0, len(m.keys)-1)
			out = append(out, m.keys[:i]...)
			out = append(out, m.keys[i+1:]...)
			m.keys = out
			return
		}
	}
}

// Clone copies the map (values shallowly).
func (m *Map) Clone() *Map {
	out := NewMap()
	if m == nil {
		return out
	}
	for _, k := range m.keys {
		out.Set(k, m.vals[k])
	}
	return out
}

// Equal compares two maps, key order included.
func (m *Map) Equal(o *Map) bool {
	if m.Len() != o.Len() {
		return false
	}
	for i, k := range m.Keys() {
		if o.keys[i] != k || !Equal(m.vals[k], o.vals[k]) {
			return false
		}
	}
	return true
}

// Element is a component instance: its type and named props.
type Element struct {
	Name      string
	Props     *Map
	Statement string // the statement it was written as, or ""
	Partial   bool   // parsed from text that needed closing
	Dynamic   bool   // some prop needs evaluating
}

// Copy copies the element (props shallowly).
func (e *Element) Copy() *Element {
	c := *e
	c.Props = e.Props.Clone()
	return &c
}

// StepKind names an action step.
type StepKind int

const (
	StepRun StepKind = iota
	StepToAssistant
	StepOpenUrl
	StepSet
	StepReset
	StepCustom
)

// Step is one action (spec 6.3).
type Step struct {
	K         StepKind
	Statement string // Run
	Mutation  bool   // Run
	Message   string // ToAssistant
	Context   *Value // ToAssistant, when given
	URL       string // OpenUrl
	Target    string // Set
	SetValue  *Node  // Set
	Targets   []string
	Name      string // Custom
	Params    *Map   // Custom
}

// Plan is what an action prop runs, in order.
type Plan struct {
	Steps []Step
}

// PlanEqual compares two plans.
func PlanEqual(a, b *Plan) bool {
	if len(a.Steps) != len(b.Steps) {
		return false
	}
	for i := range a.Steps {
		x, y := a.Steps[i], b.Steps[i]
		if x.K != y.K || x.Statement != y.Statement || x.Message != y.Message || x.URL != y.URL ||
			x.Target != y.Target || x.Name != y.Name || len(x.Targets) != len(y.Targets) {
			return false
		}
		if (x.Context == nil) != (y.Context == nil) || (x.Context != nil && !Equal(*x.Context, *y.Context)) {
			return false
		}
		if (x.Params == nil) != (y.Params == nil) || (x.Params != nil && !x.Params.Equal(y.Params)) {
			return false
		}
		if !NodeEqual(x.SetValue, y.SetValue) {
			return false
		}
	}
	return true
}

// Op is a binary operator.
type Op int

const (
	OpAdd Op = iota
	OpSub
	OpMul
	OpDiv
	OpRem
	OpEq
	OpNe
	OpGt
	OpLt
	OpGe
	OpLe
	OpAnd
	OpOr
)

// Text is the operator as written.
func (o Op) Text() string {
	switch o {
	case OpAdd:
		return "+"
	case OpSub:
		return "-"
	case OpMul:
		return "*"
	case OpDiv:
		return "/"
	case OpRem:
		return "%"
	case OpEq:
		return "=="
	case OpNe:
		return "!="
	case OpGt:
		return ">"
	case OpLt:
		return "<"
	case OpGe:
		return ">="
	case OpLe:
		return "<="
	case OpAnd:
		return "&&"
	}
	return "||"
}

// Precedence is the binding strength (spec 1.5).
func (o Op) Precedence() int {
	switch o {
	case OpOr:
		return 2
	case OpAnd:
		return 3
	case OpEq, OpNe:
		return 4
	case OpGt, OpLt, OpGe, OpLe:
		return 5
	case OpAdd, OpSub:
		return 6
	}
	return 7
}

// NodeKind names an expression form.
type NodeKind int

const (
	NCall NodeKind = iota
	NStr
	NNum
	NBool
	NNull
	NList
	NMap
	NRef     // a statement by name
	NMissing // a reference that did not resolve
	NState   // $name
	NResult  // a query's or a mutation's result
	NBin
	NNot
	NNeg
	NCond
	NMember
	NIndex
	NAssign // $name = value inside an expression
	NLit    // a value put in place of a loop variable
	NTooDeep
)

// Node is an expression as written (spec 1.5).
type Node struct {
	K     NodeKind
	S     string  // string, name, field, target
	N     float64 // number
	B     bool    // bool; NResult: a mutation
	Items []*Node // list items; map values
	Keys  []string
	Op    Op
	A     *Node // operand, object, condition
	B2    *Node // right operand, index, then-branch, assigned value
	C     *Node // else-branch
	Call  *Call
	Lit   *Value
}

// Call is a component, built-in, function, action or reserved call.
type Call struct {
	Name      string
	Args      []*Node
	NamedKeys []string // the args by param name, once the library knows the call
	NamedVals []*Node
	HasNamed  bool
	Func      bool // written with @ and not a built-in
}

// NullNode is the null literal.
func NullNode() *Node { return &Node{K: NNull} }

// Walk visits every node in the tree, this one first.
func (n *Node) Walk(visit func(*Node)) {
	if n == nil {
		return
	}
	visit(n)
	switch n.K {
	case NCall:
		for _, a := range n.Call.Args {
			a.Walk(visit)
		}
		for _, a := range n.Call.NamedVals {
			a.Walk(visit)
		}
	case NList, NMap:
		for _, a := range n.Items {
			a.Walk(visit)
		}
	case NBin, NIndex:
		n.A.Walk(visit)
		n.B2.Walk(visit)
	case NNot, NNeg, NMember:
		n.A.Walk(visit)
	case NAssign:
		n.B2.Walk(visit)
	case NCond:
		n.A.Walk(visit)
		n.B2.Walk(visit)
		n.C.Walk(visit)
	}
}

// Literal is the node's value when it is a literal (lists and objects of
// literals too).
func (n *Node) Literal() (Value, bool) {
	switch n.K {
	case NStr:
		return Str(n.S), true
	case NNum:
		return Num(n.N), true
	case NBool:
		return Bool(n.B), true
	case NNull:
		return Null(), true
	case NList:
		out := make([]Value, 0, len(n.Items))
		for _, it := range n.Items {
			v, ok := it.Literal()
			if !ok {
				return Null(), false
			}
			out = append(out, v)
		}
		return List(out), true
	case NMap:
		m := NewMap()
		for i, it := range n.Items {
			v, ok := it.Literal()
			if !ok {
				return Null(), false
			}
			m.Set(n.Keys[i], v)
		}
		return MapValue(m), true
	}
	return Null(), false
}

// NodeOf is a node for a value.
func NodeOf(v Value) *Node {
	switch v.K {
	case KNull:
		return NullNode()
	case KStr:
		return &Node{K: NStr, S: v.S}
	case KNum:
		return &Node{K: NNum, N: v.N}
	case KBool:
		return &Node{K: NBool, B: v.B}
	case KList:
		items := make([]*Node, 0, len(v.L))
		for _, it := range v.L {
			items = append(items, NodeOf(it))
		}
		return &Node{K: NList, Items: items}
	case KMap:
		n := &Node{K: NMap}
		for _, k := range v.M.Keys() {
			n.Keys = append(n.Keys, k)
			n.Items = append(n.Items, NodeOf(v.M.At(k)))
		}
		return n
	case KExpr:
		return v.X
	}
	c := v
	return &Node{K: NLit, Lit: &c}
}

// NodeEqual compares two trees.
func NodeEqual(a, b *Node) bool {
	if a == nil || b == nil {
		return a == b
	}
	if a.K != b.K || a.S != b.S || a.B != b.B || a.Op != b.Op {
		return false
	}
	if a.K == NNum && a.N != b.N {
		return false
	}
	if len(a.Items) != len(b.Items) || len(a.Keys) != len(b.Keys) {
		return false
	}
	for i := range a.Items {
		if !NodeEqual(a.Items[i], b.Items[i]) {
			return false
		}
	}
	for i := range a.Keys {
		if a.Keys[i] != b.Keys[i] {
			return false
		}
	}
	if !NodeEqual(a.A, b.A) || !NodeEqual(a.B2, b.B2) || !NodeEqual(a.C, b.C) {
		return false
	}
	if (a.Lit == nil) != (b.Lit == nil) || (a.Lit != nil && !Equal(*a.Lit, *b.Lit)) {
		return false
	}
	if (a.Call == nil) != (b.Call == nil) {
		return false
	}
	if a.Call != nil {
		x, y := a.Call, b.Call
		if x.Name != y.Name || x.Func != y.Func || len(x.Args) != len(y.Args) {
			return false
		}
		for i := range x.Args {
			if !NodeEqual(x.Args[i], y.Args[i]) {
				return false
			}
		}
	}
	return true
}
