package openui

import (
	"strings"
)

// A tree back to source text (spec 9.2): the entry first, every other named
// component as its own statement (children before parents), props by
// position with trailing optional nulls trimmed, then state.

func serialKey(k string) string {
	plain := k != ""
	for i := 0; i < len(k); i++ {
		c := k[i]
		alpha := (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || c == '_' || c == '$'
		if !(alpha || (i > 0 && c >= '0' && c <= '9')) {
			plain = false
			break
		}
	}
	if plain {
		return k
	}
	return QuoteJSON(k)
}

type namedSet struct {
	order []string
	text  map[string]string
}

func newNamedSet() *namedSet { return &namedSet{text: map[string]string{}} }

func (n *namedSet) has(id string) bool { _, ok := n.text[id]; return ok }

func (n *namedSet) put(id, text string) {
	if !n.has(id) {
		n.order = append(n.order, id)
	}
	n.text[id] = text
}

// NodeSource is an expression's source.
func NodeSource(n *Node, lib *Library) string {
	if n == nil {
		return "null"
	}
	switch n.K {
	case NStr:
		return QuoteJSON(n.S)
	case NNum:
		return NumberToString(n.N)
	case NBool:
		if n.B {
			return "true"
		}
		return "false"
	case NNull, NTooDeep:
		return "null"
	case NMissing, NRef, NState, NResult:
		return n.S
	case NList:
		parts := make([]string, len(n.Items))
		for i, it := range n.Items {
			parts[i] = NodeSource(it, lib)
		}
		return "[" + strings.Join(parts, ", ") + "]"
	case NMap:
		parts := make([]string, len(n.Items))
		for i, it := range n.Items {
			parts[i] = serialKey(n.Keys[i]) + ": " + NodeSource(it, lib)
		}
		return "{" + strings.Join(parts, ", ") + "}"
	case NBin:
		p := n.Op.Precedence()
		return operand(n.A, p, lib) + " " + n.Op.Text() + " " + operand(n.B2, p+1, lib)
	case NNot:
		return "!" + operand(n.A, 8, lib)
	case NNeg:
		return "-" + operand(n.A, 8, lib)
	case NCond:
		return operand(n.A, 2, lib) + " ? " + operand(n.B2, 2, lib) + " : " + operand(n.C, 2, lib)
	case NMember:
		return operand(n.A, 9, lib) + "." + n.S
	case NIndex:
		return operand(n.A, 9, lib) + "[" + NodeSource(n.B2, lib) + "]"
	case NAssign:
		return n.S + " = " + NodeSource(n.B2, lib)
	case NCall:
		c := n.Call
		parts := make([]string, len(c.Args))
		for i, a := range c.Args {
			parts[i] = NodeSource(a, lib)
		}
		args := strings.Join(parts, ", ")
		if lib.Call(c.Name) != nil && c.Name != "Action" {
			return "@" + c.Name + "(" + args + ")"
		}
		return c.Name + "(" + args + ")"
	case NLit:
		return valueSource(*n.Lit, lib, newNamedSet())
	}
	return "null"
}

func operand(n *Node, min int, lib *Library) string {
	p := 10
	if n != nil {
		switch n.K {
		case NCond:
			p = 1
		case NBin:
			p = n.Op.Precedence()
		case NNot, NNeg:
			p = 8
		}
	}
	inner := NodeSource(n, lib)
	if p < min {
		return "(" + inner + ")"
	}
	return inner
}

func stepSource(s Step, lib *Library) string {
	switch s.K {
	case StepRun:
		return "@Run(" + s.Statement + ")"
	case StepToAssistant:
		if s.Context == nil {
			return "@ToAssistant(" + QuoteJSON(s.Message) + ")"
		}
		return "@ToAssistant(" + QuoteJSON(s.Message) + ", " + valueSource(*s.Context, lib, newNamedSet()) + ")"
	case StepOpenUrl:
		return "@OpenUrl(" + QuoteJSON(s.URL) + ")"
	case StepSet:
		return "@Set(" + s.Target + ", " + NodeSource(s.SetValue, lib) + ")"
	case StepReset:
		return "@Reset(" + strings.Join(s.Targets, ", ") + ")"
	case StepCustom:
		keys := []string{}
		if a := lib.Action(s.Name); a != nil {
			for _, p := range a.Params {
				keys = append(keys, p.Name)
			}
		} else if s.Params != nil {
			keys = s.Params.Keys()
		}
		args := make([]string, len(keys))
		for i, k := range keys {
			v, ok := s.Params.Get(k)
			if !ok {
				args[i] = "null"
			} else {
				args[i] = valueSource(v, lib, newNamedSet())
			}
		}
		return "@" + s.Name + "(" + strings.Join(args, ", ") + ")"
	}
	return "null"
}

func planSource(p *Plan, lib *Library) string {
	if len(p.Steps) == 1 {
		return stepSource(p.Steps[0], lib)
	}
	parts := make([]string, len(p.Steps))
	for i, s := range p.Steps {
		parts[i] = stepSource(s, lib)
	}
	return "Action([" + strings.Join(parts, ", ") + "])"
}

func valueSource(v Value, lib *Library, named *namedSet) string {
	switch v.K {
	case KNull:
		return "null"
	case KStr:
		return QuoteJSON(v.S)
	case KNum:
		return NumberToString(v.N)
	case KBool:
		if v.B {
			return "true"
		}
		return "false"
	case KElem:
		if v.E.Statement != "" {
			id := v.E.Statement
			if !named.has(id) {
				text := elementSource(v.E, lib, named)
				named.put(id, id+" = "+text)
			}
			return id
		}
		return elementSource(v.E, lib, named)
	case KExpr:
		return NodeSource(v.X, lib)
	case KList:
		parts := make([]string, len(v.L))
		for i, it := range v.L {
			parts[i] = valueSource(it, lib, named)
		}
		return "[" + strings.Join(parts, ", ") + "]"
	case KMap:
		keys := v.M.Keys()
		parts := make([]string, len(keys))
		for i, k := range keys {
			parts[i] = serialKey(k) + ": " + valueSource(v.M.At(k), lib, named)
		}
		return "{" + strings.Join(parts, ", ") + "}"
	case KPlan:
		return planSource(v.P, lib)
	case KBind:
		return v.S
	}
	return "null"
}

func elementSource(el *Element, lib *Library, named *namedSet) string {
	def := lib.Component(el.Name)
	if def == nil {
		keys := el.Props.Keys()
		args := make([]string, len(keys))
		for i, k := range keys {
			args[i] = valueSource(el.Props.At(k), lib, named)
		}
		return el.Name + "(" + strings.Join(args, ", ") + ")"
	}
	args := make([]string, len(def.Params))
	for i, p := range def.Params {
		v, ok := el.Props.Get(p.Name)
		if !ok {
			args[i] = "null"
		} else {
			args[i] = valueSource(v, lib, named)
		}
	}
	for len(args) > 0 && args[len(args)-1] == "null" && !def.Params[len(args)-1].Required {
		args = args[:len(args)-1]
	}
	return el.Name + "(" + strings.Join(args, ", ") + ")"
}

// Program is the tree's source, its non-null state declarations after it.
func Program(root *Element, state *Map, lib *Library) string {
	named := newNamedSet()
	id := root.Statement
	if id == "" {
		id = "root"
	}
	text := elementSource(root, lib, named)
	lines := []string{id + " = " + text}
	for _, k := range named.order {
		if k != id {
			lines = append(lines, named.text[k])
		}
	}
	for _, name := range state.Keys() {
		v := state.At(name)
		if !v.IsNull() {
			lines = append(lines, name+" = "+valueSource(v, lib, newNamedSet()))
		}
	}
	return strings.Join(lines, "\n")
}
